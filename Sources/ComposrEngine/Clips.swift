import Foundation
import AVFoundation
import ComposrCore

public enum AudioIOError: LocalizedError {
    case unreadable(String), long(String), empty, device(String, OSStatus)
    public var errorDescription: String? {
        switch self {
        case .unreadable(let s): "Can't read \(s)."
        case .long(let s): "\(s) is too long. Cut it into shorter pieces first."
        case .empty: "The audio is empty."
        case .device(let w, let c): "\(w) failed (\(c))."
        }
    }
}

public enum AudioFiles {
    /// Reads any format macOS understands, converted to the engine's sample rate.
    public static func read(_ url: URL) throws -> (channels: [[Float]], seconds: Double) {
        let f = try AVAudioFile(forReading: url)
        let inF = f.processingFormat, chans = min(2, inF.channelCount)
        // macOS counts a buffer's length in 32 bits. That's about a day of sound.
        guard Double(f.length) * max(1, engineRate / inF.sampleRate) < 4e9 else { throw AudioIOError.long(url.lastPathComponent) }
        guard f.length > 0, let raw = AVAudioPCMBuffer(pcmFormat: inF, frameCapacity: AVAudioFrameCount(f.length)) else { throw AudioIOError.empty }
        try f.read(into: raw)
        var buf = raw
        if inF.sampleRate != engineRate {
            guard let outF = AVAudioFormat(standardFormatWithSampleRate: engineRate, channels: inF.channelCount), let c = AVAudioConverter(from: inF, to: outF),
                  let o = AVAudioPCMBuffer(pcmFormat: outF, frameCapacity: AVAudioFrameCount(Double(raw.frameLength) * engineRate / inF.sampleRate) + 4096) else { throw AudioIOError.unreadable(url.lastPathComponent) }
            c.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            nonisolated(unsafe) var fed = false
            nonisolated(unsafe) let src = raw
            var err: NSError?
            c.convert(to: o, error: &err) { _, st in if fed { st.pointee = .endOfStream; return nil }; fed = true; st.pointee = .haveData; return src }
            if let err { throw err }
            buf = o
        }
        let n = Int(buf.frameLength), d = buf.floatChannelData!
        // A damaged file can hold values that aren't numbers. One of them would silence every filter it reaches for good.
        return ((0..<Int(chans)).map { c in UnsafeBufferPointer(start: d[c], count: n).map { $0.isFinite ? $0 : 0 } }, Double(n) / engineRate)
    }
    public enum Format: String, CaseIterable, Sendable { case wav16, wav24, wav32, aiff24, flac, m4a
        public var title: String { switch self { case .wav16: "WAV 16-bit"; case .wav24: "WAV 24-bit"; case .wav32: "WAV 32-bit float"; case .aiff24: "AIFF 24-bit"; case .flac: "FLAC lossless"; case .m4a: "AAC 256 kbps" } }
        public var ext: String { switch self { case .wav16, .wav24, .wav32: "wav"; case .aiff24: "aiff"; case .flac: "flac"; case .m4a: "m4a" } }
    }
    public static func write(_ chans: [[Float]], to url: URL, format: Format = .wav32) throws {
        var s: [String: Any] = [AVSampleRateKey: engineRate, AVNumberOfChannelsKey: chans.count]
        func pcm(_ bits: Int, float: Bool = false, big: Bool = false) { s[AVFormatIDKey] = kAudioFormatLinearPCM; s[AVLinearPCMBitDepthKey] = bits; s[AVLinearPCMIsFloatKey] = float; s[AVLinearPCMIsBigEndianKey] = big }
        switch format {
        case .wav16: pcm(16)
        case .wav24: pcm(24)
        case .wav32: pcm(32, float: true)
        case .aiff24: pcm(24, big: true)
        case .flac: s[AVFormatIDKey] = kAudioFormatFLAC; s[AVEncoderBitDepthHintKey] = 24
        case .m4a: s[AVFormatIDKey] = kAudioFormatMPEG4AAC; s[AVEncoderBitRateKey] = 256_000
        }
        try? FileManager.default.removeItem(at: url)
        let f = try AVAudioFile(forWriting: url, settings: s, commonFormat: .pcmFormatFloat32, interleaved: false)
        let n = chans[0].count, chunk = 65536
        var at = 0
        while at < n {
            let m = min(chunk, n - at), b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(m))!
            b.frameLength = AVAudioFrameCount(m)
            for (c, x) in chans.enumerated() { x.withUnsafeBufferPointer { b.floatChannelData![c].update(from: $0.baseAddress! + at, count: m) } }
            if format == .wav16 { for c in chans.indices { let p = b.floatChannelData![c]; for i in 0..<m { p[i] += (Float.random(in: -1...1) + Float.random(in: -1...1)) * 0.5 / 32768 } } }   // dither
            try f.write(from: b); at += m
        }
    }
}

/// Decoded project audio, plus processed clips. All work here happens off the audio thread.
public final class AudioStore: @unchecked Sendable {
    public var folder: URL?
    private let lock = NSLock()
    private var files: [ID: [[Float]]] = [:], shared: [ID: AudioData] = [:], done: [String: AudioData] = [:], order: [String] = [], latest: [ID: AudioData] = [:], busy = Set<String>()
    private var tracks: [String: PitchTrack] = [:]
    private let queue = DispatchQueue(label: "composr.clips", qos: .userInitiated, attributes: .concurrent)
    /// Called when a background clip render finishes.
    public var onReady: (@Sendable () -> Void)?
    public init(folder: URL? = nil) { self.folder = folder }

    public func reset(folder: URL?) { lock.withLock { self.folder = folder; files = [:]; cleaned = [:]; shared = [:]; done = [:]; used = [:]; order = []; latest = [:]; tracks = [:] } }
    public func url(_ id: ID) -> URL? { folder?.appendingPathComponent(id + ".wav") }
    public func insert(_ id: ID, _ chans: [[Float]]) { lock.withLock { files[id] = chans; shared[id] = nil; cleaned = cleaned.filter { !$0.key.hasPrefix(id + "|") } } }
    /// A drum hit from the user's own file: from its first sound on, as loud as the kit's own hits.
    func hit(_ id: ID) -> AudioData? {
        guard let c = channels(id), let n = c.first?.count, n > 32 else { return nil }; let r = c.count > 1 ? c[1] : c[0]
        var top: Float = 0; for i in 0..<n { top = max(top, abs(c[0][i]), abs(r[i])) }; guard top > 0.0001 else { return nil }
        let first = max(0, ((0..<n).first { max(abs(c[0][$0]), abs(r[$0])) > top * 0.02 } ?? 0) - 24), end = min(n, first + Int(12 * engineRate)), g = 0.9 / top
        return AudioData(l: c[0][first..<end].map { $0 * g }, r: r[first..<end].map { $0 * g })
    }
    public func channels(_ id: ID) -> [[Float]]? {
        if let c = lock.withLock({ files[id] }) { return c }
        guard let u = url(id), let r = try? AudioFiles.read(u) else { return nil }
        lock.withLock { files[id] = r.channels }
        return r.channels
    }
    /// A recording with its steady noise taken out, or as it is. Kept for the last few amounts, so dragging the slider doesn't pile them up.
    private var cleaned: [String: [[Float]]] = [:]
    func source(_ id: ID, _ amount: Double) -> [[Float]]? {
        guard amount > 0.005, let c = channels(id) else { return channels(id) }; let a = (amount * 100).rounded(), k = "\(id)|\(a)"
        if let d = lock.withLock({ cleaned[k] }) { return d }; let d = Denoiser.clean(c, a / 100); lock.withLock { cleaned = cleaned.filter { !$0.key.hasPrefix(id + "|") }; cleaned[k] = d }; return d
    }
    func data(_ id: ID) -> AudioData? {
        if let d = lock.withLock({ shared[id] }) { return d }
        guard let c = channels(id) else { return nil }
        let d = AudioData(l: c[0], r: c.count > 1 ? c[1] : c[0])
        lock.withLock { shared[id] = d }
        return d
    }

    /// Everything that's heard in a recording as one piece, with short crossfades at the joins.
    public func flatten(_ clip: AudioClip) -> [[Float]] { flatten(clip, clip.heard) }
    func flatten(_ clip: AudioClip, _ regions: [AudioClip.Region]) -> [[Float]] {
        let spb = 60 / clip.tempo * engineRate, n = max(1, Int(clip.length * spb)), xf = 240
        var out = [[Float](repeating: 0, count: n), [Float](repeating: 0, count: n)], stereo = false
        for rg in regions {
            guard let c = source(rg.take.file, clip.denoise ?? 0) else { continue }
            stereo = stereo || c.count > 1
            let a = Int(rg.start * spb), b = min(n, Int(rg.end * spb)), off = Int(rg.take.offset * engineRate)
            let lo = a <= 0 ? a : max(0, a - xf), hi = b >= n ? b : min(n, b + xf)
            for ch in 0..<2 {
                let s = c[min(ch, c.count - 1)], level = Float(pow(10, (rg.take.gain ?? 0) / 20))
                for i in lo..<max(lo, hi) {
                    let q = i + off
                    guard q >= 0, q < s.count else { continue }
                    var g: Float = 1
                    if a > 0, i < a + xf { g = sin(Float(i - lo) / Float(2 * xf) * .pi / 2) }
                    if b < n, i > b - xf { g *= cos(Float(i - (b - xf)) / Float(2 * xf) * .pi / 2) }
                    out[ch][i] += s[q] * g * level
                }
            }
        }
        return stereo ? out : [out[0]]
    }
    /// The pitch of one of the voices in a recording. Two at once have no pitch of their own.
    public func pitch(_ clip: AudioClip, voice n: Int = 0) -> PitchTrack {
        let v = clip.voices, r = v.indices.contains(n) ? v[n] : [], k = "\(r.map { "\($0.take.file)\($0.take.offset)\($0.take.gain ?? 0)|\($0.start)|\($0.end)" })\(clip.length)\(clip.tempo)\(clip.denoise ?? 0)"
        if let t = lock.withLock({ tracks[k] }) { return t }
        let t = VoiceAnalysis.track(flatten(clip, r)[0])
        lock.withLock { tracks[k] = t }
        return t
    }

    struct Job { var clip: AudioClip, tempo: Double, feel: Feel?, chords: [ChordEvent], key: Key, startInSection: Double }
    /// A recording that plays as it is, from one take, needs no copy of its own: where it starts in the file, in samples.
    func direct(_ j: Job) -> (data: AudioData, source: Int)? {
        let all = j.clip.heard; guard AudioStore.plain(j), all.count == 1, let only = all.first, only.start < 1e-9, only.end > j.clip.length - 1e-6, case let t = only.take, let d = data(t.file) else { return nil }; return (d, Int(t.offset * engineRate))
    }
    static func plain(_ j: Job) -> Bool { (j.clip.denoise ?? 0) == 0 && still(j) }
    /// Neither its pitch nor its timing changes.
    static func still(_ j: Job) -> Bool { !(j.clip.tuning.on || j.clip.tuning.transpose != 0 || j.clip.tuning.formant != 0) && (j.clip.stretch == .off || (abs(j.clip.tempo - j.tempo) < 1e-6 && !j.clip.useFeel)) }

    /// Returns the clip ready to play. While a slow version renders in the background, the last good one stands in.
    func ready(_ j: Job, wait: Bool) -> AudioData? {
        var c = j.clip; c.gain = 0; c.fadeIn = 0; c.fadeOut = 0; c.name = ""; c.start = 0
        if !c.useFeel && !c.tuning.on { c.tuning = c.tuning.transpose == 0 && c.tuning.formant == 0 ? PitchCorrection() : c.tuning }
        // The order has to be fixed. Without that the same recording got another name every time, was never found again, and was worked out for ever.
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys; let key = String(decoding: (try? e.encode(c)) ?? Data(), as: UTF8.self) + "|\(AudioStore.plain(j) ? 0 : j.tempo)|\(j.clip.useFeel ? "\(j.feel?.hashValue ?? 0)\(j.startInSection)" : "")|\(c.tuning.on ? "\(j.chords.hashValue)\(j.key)\(j.startInSection)" : "")"
        // What's still in use moves to the back of the line, so a song with many recordings never throws away what it's playing.
        if let d = lock.withLock({ () -> AudioData? in guard let d = done[key] else { return nil }; used[key] = round; if let i = order.lastIndex(of: key), i < order.count - 1 { order.remove(at: i); order.append(key) }; return d }) { return d }
        if wait || AudioStore.plain(j) { let d = render(j); keep(key, d, j.clip.id); return d }
        if lock.withLock({ busy.insert(key).inserted }) {
            queue.async { [self] in let d = render(j); keep(key, d, j.clip.id); lock.withLock { _ = busy.remove(key) }; onReady?() }
        }
        if let d = lock.withLock({ latest[j.clip.id] }) { return d }
        let f = flatten(j.clip); return AudioData(l: f[0], r: f.last!)
    }
    /// Processed recordings in memory, by which version of the song last played them.
    private var used: [String: Int] = [:], round = 0
    /// A new version of the song is being put together. What it doesn't ask for may go.
    func begin() { lock.withLock { round += 1 } }
    /// Dragging a tuning slider makes a new copy at every step. Old ones go as soon as they take up real room, but never one that's playing.
    private func trim() {
        var bytes = done.values.reduce(0) { $0 + $1.count * 8 }; var i = 0
        while bytes > 256_000_000, i < order.count { let k = order[i]; if used[k] ?? 0 >= round - 1 { i += 1; continue }; bytes -= (done[k]?.count ?? 0) * 8; done[k] = nil; used[k] = nil; order.remove(at: i) }
    }
    /// How much room they take, for tests.
    var held: Int { lock.withLock { done.values.reduce(0) { $0 + $1.count * 8 } } }
    private func keep(_ k: String, _ d: AudioData, _ clip: ID) {
        lock.withLock { done[k] = d; latest[clip] = d; order.removeAll { $0 == k }; order.append(k); used[k] = round; trim() }
    }

    /// How many recordings have been worked out so far, for tests: it has to stand still when nothing changes.
    public var renders: Int { lock.withLock { made } }
    private var made = 0
    private func render(_ j: Job) -> AudioData {
        lock.withLock { made += 1 }
        let v = j.clip.voices; guard v.count > 1, !AudioStore.still(j) else { return render(j, v.first ?? [], 0) }
        // Takes that sound together are tuned and timed one by one, and then added up.
        let all = v.indices.map { render(j, v[$0], $0) }, n = all.map(\.count).max() ?? 0; var l = [Float](repeating: 0, count: n), r = l
        for d in all { for i in 0..<d.count { l[i] += d.l[i]; r[i] += d.r[i] } }; return AudioData(l: l, r: r)
    }
    private func render(_ j: Job, _ regions: [AudioClip.Region], _ voice: Int) -> AudioData {
        let flat = flatten(j.clip, AudioStore.still(j) ? j.clip.heard : regions)
        if AudioStore.still(j) { return AudioData(l: flat[0], r: flat.last!) }
        let secs = Double(flat[0].count) / engineRate, ratio = j.clip.stretch == .off ? 1 : j.clip.tempo / j.tempo, outLen = Int(secs * ratio * engineRate)
        var map = TimeMap(out: [0, secs * ratio], src: [0, secs])
        if j.clip.useFeel, let feel = j.feel, j.clip.stretch != .off {
            var still = feel; still.push = 0   // the push moves the whole clip; only relative timing is warped
            let on = VoiceAnalysis.onsets(flat[0]), sb = j.clip.tempo / 60
            var o = [0.0], s = [0.0]
            for (i, t) in on.enumerated() where t > 0.02 && t < secs - 0.05 {
                let beat = t * sb + j.startInSection, moved = still.time(beat, tempo: j.tempo, seed: UInt64(i)) - j.startInSection, out = moved * 60 / j.tempo
                // Keep every stretch between ×⅓ and ×3 so bunched onsets can't turn inside out.
                let d = t - s.last!, e = min(max(out - o.last!, d * ratio / 3), d * ratio * 3)
                if o.last! + e < secs * ratio - 0.02 { o.append(o.last! + e); s.append(t) }
            }
            o.append(secs * ratio); s.append(secs); map = TimeMap(out: o, src: s)
        }
        let tu = j.clip.tuning, pitched = tu.on || tu.transpose != 0 || tu.formant != 0
        var out: [[Float]]
        if j.clip.stretch == .instrument, !tu.on, tu.formant == 0, tu.transpose != 0 {
            // Chords and whole loops: stretched as one piece, then played faster or slower. Following a single voice would tear them apart.
            let k = pow(2, tu.transpose / 12), long = Int(Double(outLen) * k) + 8, m = TimeMap(out: map.out.map { $0 * k }, src: map.src), y = Stretcher.instrument(flat, map: m, length: long)
            out = y.map { c in Stretcher.resample(c, by: k, length: outLen) }
        } else if j.clip.stretch == .voice || pitched {
            var tu = tu; tu.edits = j.clip.pins(in: regions); let tr = pitch(j.clip, voice: voice), curve = Tuner.curve(tr, tuning: tu, key: j.key, chords: j.chords) { $0 * j.clip.tempo / 60 + j.startInSection }
            out = Stretcher.voice(flat, track: tr, map: map, length: outLen, shift: { s in let i = Int(s * engineRate / Double(PitchTrack.hop)); return i >= 0 && i < curve.count ? Double(curve[i]) : tu.transpose }, formant: tu.formant)
        } else { out = Stretcher.instrument(flat, map: map, length: outLen) }
        return AudioData(l: out[0], r: out.last!)
    }
}

public enum Tuner {
    /// Semitones to move each analysis frame.
    public static func curve(_ t: PitchTrack, tuning: PitchCorrection, key: Key, chords: [ChordEvent], beat: (Double) -> Double) -> [Float] {
        var out = [Float](repeating: Float(tuning.transpose), count: t.midi.count)
        guard tuning.on else { return out }
        let h = Double(PitchTrack.hop) / engineRate, smooth = tuning.glide < 1 ? 1 : Float(1 - exp(-h * 1000 / tuning.glide))
        for n in VoiceAnalysis.notes(t) {
            let a = Int(n.start / h), b = min(t.midi.count, Int(n.end / h))
            let goal = tuning.edits.min { abs($0.time - n.start) < abs($1.time - n.start) }.flatMap { abs($0.time - n.start) < 0.05 ? $0.pitch : nil } ?? target(n.pitch, tuning.target, key, chords.last { $0.beat <= beat((n.start + n.end) / 2) }?.chord ?? chords.first?.chord)
            var off: Float = 0
            for i in a..<b {
                // Move the note's centre, then flatten what remains around it by however much vibrato should go.
                let wobble = t.midi[i] - Float(n.pitch), want = Float(goal - n.pitch) - wobble * Float(1 - tuning.vibrato)
                off += (want - off) * smooth
                out[i] = off * Float(tuning.strength) + Float(tuning.transpose)
            }
        }
        return out
    }
    public static func target(_ p: Double, _ t: PitchCorrection.Target, _ key: Key, _ chord: Chord?) -> Double {
        let pcs: Set<Int>
        switch t { case .chromatic: return p.rounded(); case .key: pcs = Set(key.scale.steps.map { mod($0 + key.tonic, 12) }); case .chords: pcs = chord.map { Set($0.pitchClasses) } ?? Set(key.scale.steps.map { mod($0 + key.tonic, 12) }) }
        return (Int(p) - 7...Int(p) + 8).filter { pcs.contains(mod($0, 12)) }.map(Double.init).min { abs($0 - p) < abs($1 - p) } ?? p.rounded()
    }
}
