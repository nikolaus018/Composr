import AVFoundation
import ComposrCore
import Foundation
import Synchronization

public enum AudioIOError: LocalizedError {
    case unreadable(String)
    case long(String)
    case empty
    case device(String, OSStatus)
    public var errorDescription: String? {
        switch self {
        case .unreadable: "The file is damaged, or it isn't sound."
        case .long(let s): "\(s) is too long. Cut it into shorter pieces first."
        case .empty: "The audio is empty."
        case .device(let w, let c): "\(w) failed (\(c))."
        }
    }
}

public enum AudioFiles {
    /// Reads any format macOS understands, converted to the engine's sample rate.
    public static func read(_ url: URL) throws -> (channels: [[Float]], seconds: Double) {
        // What macOS says about a damaged file is a number.
        guard let f = try? AVAudioFile(forReading: url) else { throw AudioIOError.unreadable(url.lastPathComponent) }
        let inF = f.processingFormat
        let chans = min(2, inF.channelCount)
        // macOS counts a buffer's length in 32 bits. That's about a day of sound.
        guard Double(f.length) * max(1, engineRate / inF.sampleRate) < 4e9 else { throw AudioIOError.long(url.lastPathComponent) }
        guard f.length > 0, let raw = AVAudioPCMBuffer(pcmFormat: inF, frameCapacity: AVAudioFrameCount(f.length)) else {
            throw AudioIOError.empty
        }
        try f.read(into: raw)
        var buf = raw
        if inF.sampleRate != engineRate {
            guard let outF = AVAudioFormat(standardFormatWithSampleRate: engineRate, channels: inF.channelCount),
                let c = AVAudioConverter(from: inF, to: outF),
                let o = AVAudioPCMBuffer(
                    pcmFormat: outF, frameCapacity: AVAudioFrameCount(Double(raw.frameLength) * engineRate / inF.sampleRate) + 4096)
            else { throw AudioIOError.unreadable(url.lastPathComponent) }
            c.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            nonisolated(unsafe) var fed = false
            nonisolated(unsafe) let src = raw
            var err: NSError?
            c.convert(to: o, error: &err) { _, st in
                if fed {
                    st.pointee = .endOfStream
                    return nil
                }
                fed = true
                st.pointee = .haveData
                return src
            }
            if let err { throw err }
            buf = o
        }
        let n = Int(buf.frameLength)
        let d = buf.floatChannelData!
        // A damaged file can hold values that aren't numbers. One of them would silence every filter it reaches for good.
        return (
            (0..<Int(chans)).map { c in UnsafeBufferPointer(start: d[c], count: n).map { $0.isFinite ? $0 : 0 } }, Double(n) / engineRate
        )
    }
    public enum Format: String, CaseIterable, Sendable {
        case wav16, wav24, wav32, aiff24, flac, m4a, mp3
        /// The highest sample rate it can hold.
        public var most: Double { self == .mp3 || self == .m4a ? 48000 : 96000 }
        /// The ones this Mac can write.
        public static var here: [Format] { allCases.filter { $0 != .mp3 || AudioFiles.lame != nil } }
        public var title: String {
            switch self {
            case .wav16: "WAV 16-bit"
            case .wav24: "WAV 24-bit"
            case .wav32: "WAV 32-bit float"
            case .aiff24: "AIFF 24-bit"
            case .flac: "FLAC lossless"
            case .m4a: "AAC 256 kbps"
            case .mp3: "MP3 320 kbps"
            }
        }
        public var ext: String {
            switch self {
            case .wav16, .wav24, .wav32: "wav"
            case .aiff24: "aiff"
            case .flac: "flac"
            case .m4a: "m4a"
            case .mp3: "mp3"
            }
        }
    }
    public static func write(_ chans: [[Float]], to url: URL, format: Format = .wav32, rate: Double = engineRate) throws {
        var s: [String: Any] = [AVSampleRateKey: rate, AVNumberOfChannelsKey: chans.count]
        func pcm(_ bits: Int, float: Bool = false, big: Bool = false) {
            s[AVFormatIDKey] = kAudioFormatLinearPCM
            s[AVLinearPCMBitDepthKey] = bits
            s[AVLinearPCMIsFloatKey] = float
            s[AVLinearPCMIsBigEndianKey] = big
        }
        switch format {
        case .wav16: pcm(16)
        case .wav24: pcm(24)
        case .wav32: pcm(32, float: true)
        case .aiff24: pcm(24, big: true)
        case .flac:
            s[AVFormatIDKey] = kAudioFormatFLAC
            s[AVEncoderBitDepthHintKey] = 24
        case .m4a:
            s[AVFormatIDKey] = kAudioFormatMPEG4AAC
            s[AVEncoderBitRateKey] = chans.count == 1 ? 128_000 : 256_000
        case .mp3: throw FinishError.noMP3
        }
        try? FileManager.default.removeItem(at: url)
        let f = try AVAudioFile(forWriting: url, settings: s, commonFormat: .pcmFormatFloat32, interleaved: false)
        let n = chans[0].count
        let chunk = 65536
        var at = 0
        while at < n {
            let m = min(chunk, n - at)
            let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(m))!
            b.frameLength = AVAudioFrameCount(m)
            for (c, x) in chans.enumerated() {
                x.withUnsafeBufferPointer { b.floatChannelData![c].update(from: $0.baseAddress! + at, count: m) }
            }
            if format == .wav16 {
                for c in chans.indices {
                    let p = b.floatChannelData![c]
                    for i in 0..<m { p[i] += (Float.random(in: -1...1) + Float.random(in: -1...1)) * 0.5 / 32768 }
                }
            }  // dither
            try f.write(from: b)
            at += m
        }
    }
}

/// Decoded project audio, plus processed clips. All work here happens off the audio thread.
public final class AudioStore: @unchecked Sendable {
    public var folder: URL?
    private let lock = NSLock()
    /// Every recording once, in the form it's played from.
    private var files: [ID: AudioData] = [:], done: [String: AudioData] = [:], order: [String] = [], latest: [ID: AudioData] = [:],
        busy = Set<String>()
    private var tracks: [String: PitchTrack] = [:]
    private let queue = DispatchQueue(label: "composr.clips", qos: .userInitiated, attributes: .concurrent)
    /// Called when a background clip render finishes.
    public var onReady: (@Sendable () -> Void)?
    public init(folder: URL? = nil) { self.folder = folder }

    public func reset(folder: URL?) {
        lock.withLock {
            self.folder = folder
            files = [:]
            cleaned = [:]
            done = [:]
            used = [:]
            order = []
            latest = [:]
            tracks = [:]
        }
    }
    public func url(_ id: ID) -> URL? { folder?.appendingPathComponent(id + ".wav") }
    public func insert(_ id: ID, _ chans: [[Float]]) {
        let d = AudioData(chans)
        lock.withLock {
            files[id] = d
            cleaned = cleaned.filter { !$0.key.hasPrefix(id + "|") }
        }
    }
    /// A drum hit from the user's own file: from its first sound on, as loud as the kit's own hits.
    func hit(_ id: ID) -> AudioData? {
        guard let c = channels(id), let n = c.first?.count, n > 32 else { return nil }
        let r = c.count > 1 ? c[1] : c[0]
        var top: Float = 0
        for i in 0..<n { top = max(top, abs(c[0][i]), abs(r[i])) }
        guard top > 0.0001 else { return nil }
        let first = max(0, ((0..<n).first { max(abs(c[0][$0]), abs(r[$0])) > top * 0.02 } ?? 0) - 24)
        let end = min(n, first + Int(120 * engineRate))
        let g = 0.9 / top
        return AudioData(l: c[0][first..<end].map { $0 * g }, r: r[first..<end].map { $0 * g })
    }
    public func channels(_ id: ID) -> [[Float]]? {
        if let d = lock.withLock({ files[id] }) { return d.arrays }
        guard let u = url(id), let r = try? AudioFiles.read(u) else { return nil }
        let d = AudioData(r.channels)
        lock.withLock { files[id] = d }
        return r.channels
    }
    /// A recording with its steady noise taken out, or as it is. Kept for the last few amounts, so dragging the slider doesn't pile them up.
    /// The first step of a repair is kept beside the last: isolation takes longest, and changing a later step shouldn't start it again.
    private var cleaned: [String: [[Float]]] = [:]
    private let mending = NSLock()
    func source(_ id: ID, _ clip: AudioClip) -> [[Float]]? {
        let steps = Repair.steps(clip.repair ?? VoiceRepair(), noise: clip.denoise ?? 0)
        guard !steps.isEmpty, var c = channels(id) else { return channels(id) }
        let names = steps.indices.map { i in id + "|" + steps[...i].map(\.name).joined(separator: ",") }
        if let d = lock.withLock({ cleaned[names.last!] }) { return d }
        // One at a time, or several looks at the same recording would each start the same work.
        return mending.withLock {
            var from = 0
            for i in steps.indices.reversed() {
                if let d = lock.withLock({ cleaned[names[i]] }) {
                    c = d
                    from = i + 1
                    break
                }
            }
            for i in from..<max(from, steps.count) {
                let run = steps[i].run
                c = c.map(run)
                let d = c
                lock.withLock { cleaned[names[i]] = d }
            }
            lock.withLock { cleaned = cleaned.filter { !$0.key.hasPrefix(id + "|") || $0.key == names.first || $0.key == names.last } }
            return c
        }
    }
    /// A few samples of a recording's first side, for drawing. What lies outside is silent.
    public func samples(_ id: ID, from a: Int, count n: Int) -> [Float]? {
        guard n > 0, let d = data(id) else { return nil }
        return (a..<a + n).map { $0 >= 0 && $0 < d.count ? d.l[$0] : 0 }
    }
    func data(_ id: ID) -> AudioData? {
        if let d = lock.withLock({ files[id] }) { return d }
        guard channels(id) != nil else { return nil }
        return lock.withLock { files[id] }
    }

    /// Everything that's heard in a recording as one piece, with short crossfades at the joins.
    public func flatten(_ clip: AudioClip) -> [[Float]] { flatten(clip, clip.heard) }
    func flatten(_ clip: AudioClip, _ regions: [AudioClip.Region]) -> [[Float]] {
        let spb = 60 / clip.tempo * engineRate
        let n = max(1, Int(clip.material * spb))
        let xf = 240
        var out = [[Float](repeating: 0, count: n), [Float](repeating: 0, count: n)]
        var stereo = false
        var had: [ID: [[Float]]] = [:]
        for rg in regions {
            // The same file can hold several takes, each with a colour of its own.
            let name = rg.take.file + (rg.take.tone.map { "\($0)" } ?? "")
            guard let c = had[name] ?? source(rg.take.file, clip).map({ x in rg.take.tone.map { AudioStore.toned(x, $0) } ?? x }) else {
                continue
            }
            had[name] = c
            stereo = stereo || c.count > 1
            let a = Int(rg.start * spb)
            // What was pulled forward at the end comes from beyond it.
            let b = min(n, rg.end > clip.length - 1e-6 ? n : Int(rg.end * spb))
            let off = Int(rg.take.offset * engineRate)
            let lo = a <= 0 ? a : max(0, a - xf)
            let hi = b >= n ? b : min(n, b + xf)
            for ch in 0..<2 {
                let s = c[min(ch, c.count - 1)]
                let level = Float(pow(10, (rg.take.gain ?? 0) / 20))
                for i in lo..<max(lo, hi) {
                    let q = i + off
                    guard q >= 0, q < s.count else { continue }
                    var g: Float = 1
                    if a > 0, i < a + xf { g = sin(Float(i - lo) / Float(2 * xf) * .pi / 2) }
                    if b < n, i > b - xf { g *= cos(Float(i - (b - xf)) / Float(2 * xf) * .pi / 2) }
                    out[ch][i] += s[q] * g * level
                }
            }
            leveled(&out, clip, rg, lo, hi)
        }
        if clip.backwards == true { for ch in 0..<2 { out[ch].reverse() } }
        return stereo ? out : [out[0]]
    }
    /// Stretches made louder, quieter or silent by hand, with short slopes so nothing clicks.
    private func leveled(_ out: inout [[Float]], _ clip: AudioClip, _ rg: AudioClip.Region, _ lo: Int, _ hi: Int) {
        for e in clip.levels ?? [] where e.take == nil || e.take == rg.take.id {
            let back = clip.backwards == true
            let a = max(lo, back ? out[0].count - Int(e.to * engineRate) : Int(e.from * engineRate))
            let b = min(hi, back ? out[0].count - Int(e.from * engineRate) : Int(e.to * engineRate))
            guard b > a else { continue }
            if e.mend == true {
                for ch in 0..<2 { Repair.mend(&out[ch], a, b) }
                continue
            }
            if let hz = e.soften {
                for ch in 0..<2 { Hurts.soften(&out[ch], a, b, above: hz, gain: e.gain) }
                continue
            }
            let g = e.gain <= LevelEdit.silent ? 0 : Float(pow(10, e.gain / 20))
            let edge = min(480, (b - a) / 2)
            for i in a..<b {
                let k = edge > 0 ? min(1, Float(min(i - a, b - 1 - i)) / Float(edge)) : 1
                let v = 1 + (g - 1) * k
                out[0][i] *= v
                out[1][i] *= v
            }
        }
    }
    /// The pitch of one of the voices in a recording. Two at once have no pitch of their own.
    public func pitch(_ clip: AudioClip, voice n: Int = 0) -> PitchTrack {
        let v = clip.voices
        let r = v.indices.contains(n) ? v[n] : []
        let k =
            "\(r.map { "\($0.take.file)\($0.take.offset)\($0.take.gain ?? 0)|\($0.start)|\($0.end)" })\(clip.material)\(clip.tempo)\(clip.denoise ?? 0)\(clip.repair?.hashValue ?? 0)\(clip.backwards == true)\((clip.levels ?? []).filter { $0.mend == true }.map { "\($0.from)-\($0.to)" })"
        if let t = lock.withLock({ tracks[k] }) { return t }
        // A note that was silenced by hand is still there, or nobody could take hold of it again.
        var clip = clip
        clip.levels = clip.levels?.filter { $0.mend == true }
        var x = flatten(clip, r)[0]
        // Cut in the middle of a note, the first moments can't be told on their own. What was sung just before helps.
        let before = 16 * PitchTrack.hop
        var known = 0
        if goesOn(clip, r), let f = r.first, f.start < 1e-6, let s = source(f.take.file, clip)?.first {
            let at = Int(f.take.offset * engineRate)
            if at >= before, at <= s.count {
                let g = Float(pow(10, (f.take.gain ?? 0) / 20))
                x = s[at - before..<at].map { $0 * g } + x
                known = 16
            }
        }
        var t = VoiceAnalysis.track(x)
        t.midi.removeFirst(min(known, t.midi.count))
        t.level.removeFirst(min(known, t.level.count))
        lock.withLock { tracks[k] = t }
        return t
    }

    struct Job {
        var clip: AudioClip, tempo: Double, feel: Feel?, chords: [ChordEvent], key: Key, startInSection: Double
        /// The chords of the whole song around it, for harmonies. The voice it's aligned to, with its recordings where they lie in the pattern.
        var around: [ChordEvent] = [], lead: [AudioClip] = []
        /// Semitones the song's A is higher than 440 Hz. Corrected singing goes along.
        var concert = 0.0
        /// The song's tempo changes under it, if there are any. Then `tempo` is only where it begins.
        var flow: Flow?
    }
    /// A recording that plays as it is, from one take, needs no copy of its own: where it starts in the file, in samples.
    func direct(_ j: Job) -> (data: AudioData, source: Int)? {
        let all = j.clip.heard
        guard AudioStore.plain(j), j.clip.levels == nil, j.clip.backwards != true, all.count == 1, let only = all.first, only.start < 1e-9,
            only.end > j.clip.length - 1e-6,
            case let t = only.take, let d = data(t.file)
        else { return nil }
        return (d, Int(t.offset * engineRate))
    }
    /// A sound with the levels of its half octaves moved.
    static func toned(_ x: [[Float]], _ tone: [Double]) -> [[Float]] {
        x.map { c in
            var y = c
            for (b, hz) in VoiceEffects.matchBands.enumerated() where b < tone.count && abs(tone[b]) > 0.03 {
                var f = Biquad()
                f.set(.peak, hz, MatchEQ.q, Float(tone[b]))
                for i in y.indices { y[i] = f.tick(y[i]) }
            }
            return y
        }
    }
    static func plain(_ j: Job) -> Bool {
        !j.clip.takes.contains { $0.tone != nil } && (j.clip.denoise ?? 0) == 0 && j.clip.repair?.isOff != false && still(j)
    }
    /// Neither its pitch nor its timing changes.
    static func still(_ j: Job) -> Bool { j.clip.harmonies?.voices.isEmpty != false && unmoved(j) }
    static func unmoved(_ j: Job) -> Bool {
        !aligned(j) && !bent(j.clip)
            && !(j.clip.tuning.on || j.clip.tuning.transpose != 0 || j.clip.tuning.formant != 0
                || j.clip.tuning.edits.contains { $0.kind == .formant })
            && (j.clip.stretch == .off || (abs(j.clip.tempo - j.tempo) < 1e-6 && !j.clip.useFeel && j.flow == nil))
    }

    static func aligned(_ j: Job) -> Bool { (j.clip.align?.amount ?? 0) > 0.005 && !j.lead.isEmpty }

    /// Returns the clip ready to play. While a slow version renders in the background, the last good one stands in.
    func ready(_ j: Job, wait: Bool) -> AudioData? {
        var c = j.clip
        c.gain = 0
        c.fadeIn = 0
        c.fadeInCurve = nil
        c.fadeOutCurve = nil
        c.fadeOut = 0
        c.name = ""
        c.start = 0
        if !c.useFeel && !c.tuning.on {
            c.tuning =
                c.tuning.transpose == 0 && c.tuning.formant == 0 && !c.tuning.edits.contains { $0.kind == .formant }
                ? PitchCorrection() : c.tuning
        }
        // The order has to be fixed. Without that the same recording got another name every time, was never found again, and was worked out for ever.
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        let key =
            String(decoding: (try? e.encode(c)) ?? Data(), as: UTF8.self)
            + "|\(AudioStore.plain(j) ? 0 : j.tempo)|\(j.clip.useFeel ? "\(j.feel?.hashValue ?? 0)\(j.startInSection)" : "")|\(c.tuning.on ? "\(j.chords.hashValue)\(j.key)\(j.startInSection)" : "")|\(c.harmonies != nil ? "\(j.around.hashValue)\(j.chords.hashValue)\(j.key)\(j.startInSection)" : "")|\(AudioStore.aligned(j) ? "\(j.lead.map { "\($0.takes)\($0.comp)\($0.start)\($0.length)\($0.tempo)" }.hashValue)\(j.startInSection)" : "")"
            + (j.concert == 0 ? "" : "|\(j.concert)") + (j.flow.map { "|flow\($0.hashValue)" } ?? "")
        // What's still in use moves to the back of the line, so a song with many recordings never throws away what it's playing.
        if let d = lock.withLock({ () -> AudioData? in
            guard let d = done[key] else { return nil }
            used[key] = round
            if let i = order.lastIndex(of: key), i < order.count - 1 {
                order.remove(at: i)
                order.append(key)
            }
            return d
        }) {
            return d
        }
        if wait || AudioStore.plain(j) {
            let d = render(j)
            keep(key, d, j.clip.id)
            return d
        }
        if lock.withLock({ busy.insert(key).inserted }) {
            queue.async { [self] in
                let d = render(j)
                keep(key, d, j.clip.id)
                lock.withLock { _ = busy.remove(key) }
                onReady?()
            }
        }
        if let d = lock.withLock({ latest[j.clip.id] }) { return d }
        // The recording as it is will do until then. Mending it here would hold everything up.
        var raw = j.clip
        raw.repair = nil
        raw.denoise = nil
        return AudioData(flatten(raw))
    }
    /// Processed recordings in memory, by which version of the song last played them.
    private var used: [String: Int] = [:], round = 0
    /// A new version of the song is being put together. What it doesn't ask for may go.
    func begin() { lock.withLock { round += 1 } }
    /// Dragging a tuning slider makes a new copy at every step. Old ones go as soon as they take up real room, but never one that's playing.
    private func trim() {
        var bytes = done.values.reduce(0) { $0 + $1.bytes }
        var i = 0
        while bytes > 256_000_000, i < order.count {
            let k = order[i]
            if used[k] ?? 0 >= round - 1 {
                i += 1
                continue
            }
            bytes -= done[k]?.bytes ?? 0
            done[k] = nil
            used[k] = nil
            order.remove(at: i)
        }
    }
    /// Whether something is still being worked out.
    public var working: Bool { lock.withLock { !busy.isEmpty } }
    /// How much room they take, for tests.
    var held: Int { lock.withLock { done.values.reduce(0) { $0 + $1.bytes } } }
    /// The same for the recordings themselves.
    var stored: Int { lock.withLock { files.values.reduce(0) { $0 + $1.bytes } } }
    private func keep(_ k: String, _ d: AudioData, _ clip: ID) {
        lock.withLock {
            done[k] = d
            latest[clip] = d
            order.removeAll { $0 == k }
            order.append(k)
            used[k] = round
            trim()
        }
    }

    /// How many recordings have been worked out so far, for tests: it has to stand still when nothing changes.
    public var renders: Int { lock.withLock { made } }
    private var made = 0
    private func render(_ j: Job) -> AudioData {
        lock.withLock { made += 1 }
        let v = j.clip.voices
        guard v.count > 1, !AudioStore.still(j) else { return render(j, v.first ?? [], 0) }
        // Takes that sound together are tuned and timed one by one, and then added up.
        let all = v.indices.map { render(j, v[$0], $0) }
        let n = all.map(\.count).max() ?? 0
        var l = [Float](repeating: 0, count: n)
        var r = l
        for d in all {
            for i in 0..<d.count {
                l[i] += d.l[i]
                r[i] += d.r[i]
            }
        }
        return AudioData(l: l, r: r)
    }
    private func render(_ j: Job, _ regions: [AudioClip.Region], _ voice: Int) -> AudioData {
        let flat = flatten(j.clip, AudioStore.still(j) ? j.clip.heard : regions)
        if AudioStore.still(j) { return AudioData(flat) }
        let secs = Double(flat[0].count) / engineRate
        // Over tempo changes it's first timed at its own tempo, and then laid along the song's.
        let pace = j.flow == nil ? j.tempo : j.clip.tempo
        let ratio = j.clip.stretch == .off ? 1 : j.clip.tempo / pace
        var outLen = Int((AudioStore.bent(j.clip) ? j.clip.seconds : secs) * ratio * engineRate)
        var map = TimeMap(out: [0, secs * ratio], src: [0, secs])
        if j.clip.useFeel, let feel = j.feel, j.clip.stretch != .off {
            var still = feel
            still.push = 0  // the push moves the whole clip; only relative timing is warped
            let on = VoiceAnalysis.onsets(flat[0])
            let sb = j.clip.tempo / 60
            var o = [0.0]
            var s = [0.0]
            for (i, t) in on.enumerated() where t > 0.02 && t < secs - 0.05 {
                let beat = t * sb + j.startInSection
                let moved = still.time(beat, tempo: pace, seed: UInt64(i)) - j.startInSection
                let out = moved * 60 / pace
                // Keep every stretch between ×⅓ and ×3 so bunched onsets can't turn inside out.
                let d = t - s.last!
                let e = min(max(out - o.last!, d * ratio / 3), d * ratio * 3)
                if o.last! + e < secs * ratio - 0.02 {
                    o.append(o.last! + e)
                    s.append(t)
                }
            }
            o.append(secs * ratio)
            s.append(secs)
            map = TimeMap(out: o, src: s)
        }
        if AudioStore.aligned(j) { map = AudioStore.stretched(moved(flat[0], j, regions), secs, ratio) }
        let bend = j.clip.bend(in: regions)
        if !bend.isStraight {
            map = AudioStore.bend(map, bend, ratio: ratio, track: j.clip.stretch == .instrument ? nil : pitch(j.clip, voice: voice))
        }
        var straight = false
        if let flow = j.flow, j.clip.stretch != .off {
            let end = Double(outLen) / engineRate
            let marks = (map.out + flow.beats.map { $0 * 60 / j.clip.tempo } + [end]).filter { $0 >= 0 && $0 <= end + 1e-9 }.sorted()
            var o: [Double] = []
            var s: [Double] = []
            for m in marks where o.isEmpty || m > marks[0] {
                let x = flow.seconds(m * j.clip.tempo / 60)
                if let l = o.last, x < l + 1e-6 { continue }
                o.append(x)
                s.append(map.source(m))
            }
            if o.count > 1 {
                map = TimeMap(out: o, src: s)
                outLen = Int(flow.seconds(end * j.clip.tempo / 60) * engineRate)
                // Sung over these very changes: it already fits, and is played as it is.
                straight = zip(o, s).allSatisfy { abs($0 - $1) < 0.001 }
            }
        }
        let tu = j.clip.tuning
        let own = j.clip.marks(in: regions).filter { $0.kind == .formant }
        let pitched = tu.on || tu.transpose != 0 || tu.formant != 0 || !own.isEmpty
        let beat = { (t: Double) in bend.heard(t) * j.clip.tempo / 60 + j.startInSection }
        var pins = tu
        pins.edits = j.clip.marks(in: regions)
        let set = pins
        func at(_ c: [Float], _ s: Double) -> Double { Tuner.at(c, s, or: tu.transpose) }
        var out: [[Float]]
        if AudioStore.unmoved(j) {
            out = flat
        } else if straight, !pitched, !AudioStore.aligned(j) {
            out = flat.map { Array($0.prefix(outLen)) + [Float](repeating: 0, count: max(0, outLen - $0.count)) }
        } else if j.clip.stretch == .tape {
            // Like a tape at another speed. A transposition on top is one of its own, or it wouldn't fit the bars any more.
            let k = Double(flat[0].count) / Double(max(1, outLen))
            out = flat.map { j.flow == nil ? Stretcher.resample($0, by: k, length: outLen) : Stretcher.follow($0, map, length: outLen) }
            if tu.transpose != 0 {
                let up = pow(2, tu.transpose / 12)
                let long = Double(outLen) / engineRate
                let y = Stretcher.instrument(out, map: TimeMap(out: [0, long * up], src: [0, long]), length: Int(Double(outLen) * up) + 8)
                out = y.map { Stretcher.resample($0, by: up, length: outLen) }
            }
        } else if j.clip.stretch == .instrument, !tu.on, tu.formant == 0, tu.transpose != 0 {
            // Chords and whole loops: stretched as one piece, then played faster or slower. Following a single voice would tear them apart.
            let k = pow(2, tu.transpose / 12)
            let long = Int(Double(outLen) * k) + 8
            let m = TimeMap(out: map.out.map { $0 * k }, src: map.src)
            let y = Stretcher.instrument(flat, map: m, length: long)
            out = y.map { c in Stretcher.resample(c, by: k, length: outLen) }
        } else if j.clip.stretch != .instrument || pitched || AudioStore.aligned(j) {
            let tr = pitch(j.clip, voice: voice)
            var curve = Tuner.curve(tr, tuning: set, key: j.key, chords: j.chords, going: goesOn(j.clip, regions), beat: beat)
            if tu.on, j.concert != 0 { for i in curve.indices { curve[i] += Float(j.concert) } }
            let size = Tuner.formants(tr, set, own)
            out = Stretcher.voice(
                flat, track: tr, map: map, length: outLen, shift: { at(curve, $0) },
                formant: { t in size.isEmpty ? tu.formant : size.last { $0.at <= t }?.by ?? tu.formant })
        } else {
            out = Stretcher.instrument(flat, map: map, length: outLen)
        }
        guard let h = j.clip.harmonies, !h.voices.isEmpty else { return AudioData(out) }
        // Harmonies sing to the notes the lead ends up on, a little behind it and never twice the same, like other people would.
        let tr = pitch(j.clip, voice: voice)
        let chords = j.chords.isEmpty ? j.around : j.chords
        let goals = Tuner.goals(tr, tuning: set, key: j.key, chords: chords, beat: beat)
        var l = out[0]
        var r = out.last!
        let n = l.count
        let made = Mutex([Int: [Float]]())
        let mono = flat.count > 1 ? zip(flat[0], flat[1]).map { ($0 + $1) * 0.5 } : flat[0]
        let still = AudioStore.unmoved(j) ? TimeMap(out: [0, secs], src: [0, secs]) : map
        DispatchQueue.concurrentPerform(iterations: h.voices.count) { v in
            let q = h.voices[v]
            var t = PitchCorrection()
            t.on = true
            t.strength = 1
            t.glide = 35 + Double(v % 3) * 12
            t.vibrato = 0.7
            t.formant = q.formant
            t.transpose = tu.transpose
            t.edits =
                goals.map {
                    PitchEdit(
                        time: $0.note.start,
                        pitch: Tuner.harmony(to: $0.goal, steps: q.steps, key: j.key, chord: h.chords ? $0.chord : nil) + sin(
                            $0.note.start * 7 + Double(v) * 2) * 0.05)
                } + set.edits.filter { $0.kind == .split || $0.kind == .join }
            var c = Tuner.curve(tr, tuning: t, key: j.key, chords: chords, going: goesOn(j.clip, regions), beat: beat)
            if j.concert != 0 { for i in c.indices { c[i] += Float(j.concert) } }
            let late = 0.009 + 0.007 * Double(v % 4)
            let wait = TimeMap(out: still.out.map { $0 + late }, src: still.src)
            var y = Stretcher.voice([mono], track: tr, map: wait, length: n, shift: { at(c, $0) }, formant: { _ in q.formant })[0]
            if let on = h.only {
                let per = Double(n) / max(0.01, j.clip.length)
                let edge = 1440
                var i = 0
                for s in on + [Harmonies.Stretch(.infinity, .infinity)] {
                    func here(_ b: Double) -> Int { j.flow.map { Int($0.seconds(b) * engineRate) } ?? Int(b * per) }
                    let a = s.from.isFinite ? min(n, max(i, here(s.from))) : n
                    let z = s.to.isFinite ? min(n, here(s.to)) : n
                    for k in i..<a { y[k] = 0 }
                    if z > a {
                        for k in 0..<min(edge, (z - a) / 2) {
                            let g = Float(k) / Float(edge)
                            y[a + k] *= g
                            y[z - 1 - k] *= g
                        }
                    }
                    i = max(i, z)
                }
            }
            let ready = y
            made.withLock { $0[v] = ready }
        }
        for (v, q) in h.voices.enumerated() {
            guard let y = made.withLock({ $0[v] }) else { continue }
            let g = pow(10, q.level / 20)
            let a = Float(cos((q.pan + 1) * .pi / 4) * g * 2.0.squareRoot())
            let b = Float(sin((q.pan + 1) * .pi / 4) * g * 2.0.squareRoot())
            for i in 0..<n {
                l[i] += y[i] * a
                r[i] += y[i] * b
            }
        }
        return AudioData(l: l, r: r)
    }
    /// Whether somebody is already singing where a recording was cut: just before it's about as loud as just after.
    private func goesOn(_ c: AudioClip, _ v: [AudioClip.Region]) -> Bool {
        guard let r = v.first, c.backwards != true, let x = channels(r.take.file)?.first else { return false }
        let at = Int((r.take.offset + r.start * 60 / c.tempo) * engineRate)
        let n = Int(0.03 * engineRate)
        guard at >= n, at + n <= x.count else { return false }
        func loud(_ a: Int) -> Float { x[a..<a + n].reduce(0) { $0 + $1 * $1 } }
        let (a, b) = (loud(at - n), loud(at))
        return b > 1e-5 * Float(n) && a > b * 0.1
    }
    /// Where each moment of a recording belongs to fall together with the voice it follows, in its own seconds.
    private func moved(_ x: [Float], _ j: Job, _ regions: [AudioClip.Region]) -> [(at: Double, to: Double)] {
        let a = Aligner.features(x)
        let spb = 60 / j.clip.tempo
        let n = a.count + 60
        let hush = SIMD8<Float>(-1.6, -1.6, -1.6, -1.6, -1.6, 0, 0, 0)
        var b = [SIMD8<Float>](repeating: hush, count: n)
        for c in j.lead {
            let f = Aligner.features(flatten(c)[0])
            let bend = c.bend
            for i in 0..<n {
                let beat = Double(i) * Aligner.step / spb + j.startInSection - c.start
                let t = Int(bend.sung(beat * 60 / c.tempo) / Aligner.step)
                if beat >= 0, f.indices.contains(t) { b[i] = f[t] }
            }
        }
        guard b.contains(where: { $0 != hush }) else { return [] }
        let by = min(1, j.clip.align?.amount ?? 1)
        return Aligner.map(a, onto: b).map { ($0.at, $0.at + ($0.to - $0.at) * by) }
    }
    private static func stretched(_ p: [(at: Double, to: Double)], _ secs: Double, _ ratio: Double) -> TimeMap {
        var o = [0.0]
        var s = [0.0]
        for q in p where q.at > s.last! + 0.005 && q.to > o.last! / ratio + 0.002 && q.at < secs - 0.03 && q.to < secs - 0.01 {
            s.append(q.at)
            o.append(q.to * ratio)
        }
        s.append(secs)
        o.append(secs * ratio)
        return TimeMap(out: o, src: s)
    }
}

public enum Tuner {
    /// Semitones to move each analysis frame.
    /// - Parameter going: the first note was cut in the middle, so its correction doesn't start anew.
    public static func curve(
        _ t: PitchTrack, tuning: PitchCorrection, key: Key, chords: [ChordEvent], going: Bool = false, beat: (Double) -> Double
    ) -> [Float] {
        var out = [Float](repeating: Float(tuning.transpose), count: t.midi.count)
        guard tuning.on else { return out }
        let h = Double(PitchTrack.hop) / engineRate
        let smooth = tuning.glide < 1 ? 1 : Float(1 - exp(-h * 1000 / tuning.glide))
        let pins = tuning.edits.filter { $0.kind == nil }
        // Notes that follow each other without a break are sung in one go, and so is their correction: starting anew at each one made the voice jump.
        var off: Float = 0
        var till = -1
        for n in VoiceAnalysis.notes(t, tuning.edits) {
            let a = Int(n.start / h)
            let b = min(t.midi.count, Int(n.end / h))
            // A note moved by hand goes all the way there. The amount is for the ones that are only corrected; it once held both back, so a moved note was drawn in tune and sounded flat.
            let put = pins.min { abs($0.time - n.start) < abs($1.time - n.start) }.flatMap {
                abs($0.time - n.start) < 0.05 ? $0.pitch : nil
            }
            let much = Float(put == nil ? tuning.strength : 1)
            let chord = chords.last { $0.beat <= beat((n.start + n.end) / 2) }?.chord ?? chords.first?.chord
            let far = Float(put.map { $0 - n.pitch } ?? pull(target(n.pitch, tuning.target, key, chord) - n.pitch, tuning.strength))
            if till < 0 || a - till > 8 { off = 0 } else if till < a { for i in till..<a { out[i] = off + Float(tuning.transpose) } }
            // On the way from one note to the next there's nothing to land on.
            let passing = put == nil && tuning.glide >= 10 && n.end - n.start < 0.09 && off != 0
            till = b
            for i in a..<b {
                // Move the note's centre, then flatten what remains around it by however much vibrato should go.
                let wobble = t.midi[i] - Float(n.pitch)
                let want = passing ? off : far - wobble * Float(1 - tuning.vibrato) * much
                off = going && i == a && n.start < 0.03 ? want : off + (want - off) * smooth
                out[i] = off + Float(tuning.transpose)
            }
        }
        return out
    }
    /// Where the size of the voice changes, for notes that have a formant of their own.
    static func formants(_ t: PitchTrack, _ tuning: PitchCorrection, _ own: [PitchEdit]) -> [(at: Double, by: Double)] {
        guard !own.isEmpty else { return [] }
        return VoiceAnalysis.notes(t, tuning.edits).flatMap { n -> [(at: Double, by: Double)] in
            guard let e = own.min(by: { abs($0.time - n.start) < abs($1.time - n.start) }), abs(e.time - n.start) < 0.05 else { return [] }
            return [(n.start, tuning.formant + e.pitch), (n.end, tuning.formant)]
        }
    }
    /// How far a note is moved that lies `d` semitones beside its goal. The amount leaves small misses their character. A big one isn't character:
    /// at 60% a note that was a semitone off stayed 40 cents off and still sounded wrong, so what's left is never more than what can hardly be heard.
    public static func pull(_ d: Double, _ amount: Double) -> Double {
        guard amount > 0.005 else { return 0 }
        let left = min(abs(d) * (1 - min(1, amount)), 0.12 / amount)
        return d < 0 ? d + left : d - left
    }
    /// The note someone was aiming for. Between two notes of the key, the one the chord has is the likelier one.
    public static func target(_ p: Double, _ t: PitchCorrection.Target, _ key: Key, _ chord: Chord?) -> Double {
        let pcs: Set<Int>
        switch t {
        case .chromatic: return p.rounded()
        case .key: pcs = Set(key.scale.steps.map { mod($0 + key.tonic, 12) })
        case .chords: pcs = chord.map { Set($0.pitchClasses) } ?? Set(key.scale.steps.map { mod($0 + key.tonic, 12) })
        }
        return (Int(p) - 7...Int(p) + 8).filter { pcs.contains(mod($0, 12)) }.map(Double.init).min {
            func far(_ q: Double) -> Double { abs(q - p) + (t == .key && chord?.pitchClasses.contains(mod(Int(q), 12)) == false ? 0.3 : 0) }
            return far($0) < far($1)
        } ?? p.rounded()
    }
}
