import Accelerate
import ComposrCore
import Foundation

/// Pitch over time, one frame every 5⅓ ms.
public struct PitchTrack: Sendable {
    public static let hop = 256
    public var midi: [Float]  // 0 where unvoiced
    public var level: [Float]
    public func at(_ sec: Double) -> Float {
        let i = Int(sec * engineRate / Double(PitchTrack.hop))
        return i >= 0 && i < midi.count ? midi[i] : 0
    }
}
/// A sung or played note found in a recording.
public struct SungNote: Sendable, Identifiable, Hashable {
    public var start: Double, end: Double, pitch: Double
    /// Where the consonant before it begins. The same as `start` when nobody looked.
    public var entry: Double
    public var id: Double { start }
    public init(start: Double, end: Double, pitch: Double) {
        self.start = start
        self.end = end
        self.pitch = pitch
        entry = start
    }
}

public enum VoiceAnalysis {
    /// YIN on a 16 kHz copy, with parabolic refinement.
    public static func track(_ x: [Float]) -> PitchTrack {
        let dec = 3
        let fs = Float(engineRate) / Float(dec)
        var lp = Biquad()
        var lp2 = Biquad()
        lp.set(.low, 3200, 0.6)
        lp2.set(.low, 3200, 0.8)
        var y = [Float]()
        y.reserveCapacity(x.count / dec + 1)
        for (i, v) in x.enumerated() {
            let q = lp2.tick(lp.tick(v))
            if i % dec == 0 { y.append(q) }
        }
        let W = 480
        let tmin = Int(fs / 1100)
        let tmax = Int(fs / 62)
        let frames = max(0, x.count / PitchTrack.hop)
        var midi = [Float](repeating: 0, count: frames)
        var level = midi
        guard frames > 4 else { return PitchTrack(midi: midi, level: level) }  // too short to have a pitch
        let n = y.count
        y.withUnsafeBufferPointer { py in
            midi.withUnsafeMutableBufferPointer { pm in
                level.withUnsafeMutableBufferPointer { pl in
                    nonisolated(unsafe) let m = pm
                    nonisolated(unsafe) let lv = pl
                    nonisolated(unsafe) let src = py
                    DispatchQueue.concurrentPerform(iterations: (frames + 63) / 64) { chunk in
                        var d = [Float](repeating: 0, count: tmax + 2)
                        for f in chunk * 64..<min(frames, chunk * 64 + 64) {
                            let c = f * PitchTrack.hop / dec
                            let a = c - (W + tmax) / 2
                            guard a >= 0, a + W + tmax + 2 < n else { continue }
                            let p = src.baseAddress! + a
                            var rms: Float = 0
                            vDSP_rmsqv(p + tmax / 2, 1, &rms, vDSP_Length(W))
                            lv[f] = rms
                            if rms < 0.0025 { continue }
                            var run: Float = 0
                            d[0] = 1
                            for t in 1...tmax {
                                var s: Float = 0
                                vDSP_distancesq(p, 1, p + t, 1, &s, vDSP_Length(W))
                                run += s
                                d[t] = run > 0 ? s * Float(t) / run : 1
                            }
                            var best = -1
                            var t = tmin
                            while t < tmax {
                                if d[t] < 0.14 {
                                    while t + 1 < tmax, d[t + 1] < d[t] { t += 1 }
                                    best = t
                                    break
                                }
                                t += 1
                            }
                            if best < 0 {
                                var lo: Float = 0.3
                                for t in tmin..<tmax where d[t] < lo {
                                    lo = d[t]
                                    best = t
                                }
                            }
                            guard best > 1, best < tmax else { continue }
                            let a0 = d[best - 1]
                            let b0 = d[best]
                            let c0 = d[best + 1]
                            let den = a0 - 2 * b0 + c0
                            let tau = Float(best) + (abs(den) > 1e-9 ? clampf(0.5 * (a0 - c0) / den, -0.5, 0.5) : 0)
                            m[f] = 69 + 12 * log2(fs / tau / 440)
                        }
                    }
                }
            }
        }
        // A 5-frame median removes stray octave jumps without blurring note changes.
        var out = midi
        for i in 2..<max(3, frames - 2) where midi[i] > 0 {
            let w = midi[i - 2...i + 2].filter { $0 > 0 }.sorted()
            if w.count >= 3 {
                let md = w[w.count / 2]
                if abs(md - midi[i]) > 3 { out[i] = md }
            } else {
                out[i] = 0
            }
        }
        return PitchTrack(midi: steadied(out), level: level)
    }
    /// A detector sometimes hears a voice an octave too low or too high for a moment, most of all on creaky or breathy sounds. Short leaps of exactly an octave, away from everything sung around them, are put back.
    static func steadied(_ m: [Float]) -> [Float] {
        let n = m.count
        let near = 110
        let long = 60
        guard n > near else { return m }
        var out = m
        var i = 0
        // What's sung around each moment, every 16 frames.
        let around = stride(from: 0, to: n, by: 16).map { c -> Float in
            let w = m[max(0, c - near)..<min(n, c + near)].filter { $0 > 0 }.sorted()
            return w.count > 30 ? w[w.count / 2] : 0
        }
        func leap(_ k: Int) -> Float {
            let r = around[min(around.count - 1, k / 16)]
            guard m[k] > 0, r > 0 else { return 0 }
            let d = m[k] - r
            for o in [Float(12), 24] where abs(abs(d) - o) < 4.5 { return d > 0 ? -o : o }
            return 0
        }
        while i < n {
            let o = leap(i)
            guard o != 0 else {
                i += 1
                continue
            }
            var j = i
            while j < n, leap(j) == o { j += 1 }
            // Shifted back it has to join on to what comes before or after; otherwise it was really sung there.
            let before = i > 0 ? out[i - 1] : 0
            let after = j < n ? m[j] : 0
            let a = m[i] + o
            let b = m[j - 1] + o
            if j - i <= long, before > 0 && abs(before - a) < 3.5 || after > 0 && abs(after - b) < 3.5 {
                for k in i..<j { out[k] = m[k] + o }
            }
            i = j
        }
        return out
    }
    /// The notes as they were heard, then cut and joined the way somebody did by hand.
    public static func notes(_ t: PitchTrack, _ edits: [PitchEdit]) -> [SungNote] {
        var o = notes(t)
        let h = Double(PitchTrack.hop) / engineRate
        /// The middle of what's sung between two moments.
        func pitch(_ a: Double, _ b: Double, _ or: Double) -> Double {
            let i = max(0, Int(a / h))
            let j = min(t.midi.count, Int(b / h))
            guard j > i else { return or }
            let v = t.midi[i..<j].filter { $0 > 0 }.sorted()
            return v.isEmpty ? or : Double(v[v.count / 2])
        }
        for e in edits.filter({ $0.kind == .split || $0.kind == .join }).sorted(by: { $0.time < $1.time }) {
            if e.kind == .split {
                guard let i = o.firstIndex(where: { $0.start < e.time - 0.05 && $0.end > e.time + 0.05 }) else { continue }
                let n = o[i]
                o[i] = SungNote(start: n.start, end: e.time, pitch: pitch(n.start, e.time, n.pitch))
                o.insert(SungNote(start: e.time, end: n.end, pitch: pitch(e.time, n.end, n.pitch)), at: i + 1)
            } else {
                guard let i = o.firstIndex(where: { abs($0.start - e.time) < 0.05 }), i > 0 else { continue }
                let n = o.remove(at: i)
                o[i - 1] = SungNote(start: o[i - 1].start, end: n.end, pitch: pitch(o[i - 1].start, n.end, o[i - 1].pitch))
            }
        }
        return o
    }
    public static func notes(_ t: PitchTrack) -> [SungNote] {
        let h = Double(PitchTrack.hop) / engineRate
        var out: [SungNote] = []
        var i = 0
        while i < t.midi.count {
            guard t.midi[i] > 0 else {
                i += 1
                continue
            }
            var j = i
            var sum = 0.0
            var cnt = 0.0
            var away = 0
            while j < t.midi.count, t.midi[j] > 0 {
                let v = Double(t.midi[j])
                let mean = cnt > 0 ? sum / cnt : v
                // Vibrato crosses the line briefly; a new note stays across it.
                if abs(v - mean) > 0.62 {
                    away += 1
                    if away > 9 {
                        j -= 9
                        break
                    }
                } else {
                    away = 0
                    sum += v
                    cnt += 1
                }
                j += 1
            }
            if Double(j - i) * h > 0.06 { out.append(SungNote(start: Double(i) * h, end: Double(j) * h, pitch: sum / max(1, cnt))) }
            i = max(j, i + 1)
        }
        return out
    }
    /// Level in dB of five bands split at 120 Hz, 500 Hz, 2 kHz and 8 kHz.
    public static func bands(_ x: [Float]) -> [Double] {
        var f = (0..<4).map { i in
            var a = SVF()
            a.set([120, 500, 2000, 8000][i], 0.7)
            return a
        }
        var e = [Double](repeating: 0, count: 5)
        for v in x {
            var r = v
            for k in 0..<4 {
                let o = f[k].tick(r)
                e[k] += Double(o.lp * o.lp)
                r = o.hp
            }
            e[4] += Double(r * r)
        }
        return e.map { 10 * log10($0 / Double(max(1, x.count)) + 1e-12) }
    }
    /// Where to cut a stretch of audio for playing on keys: at its hits, or in eight equal pieces if it has none.
    public static func slices(_ x: [Float], from: Double, length: Double) -> [Double] {
        var s = onsets(x).filter { $0 >= from - 0.01 && $0 < from + length - 0.03 }
        if s.count < 2 { return (0..<8).map { from + Double($0) * length / 8 } }
        if s[0] - from > 0.03 { s.insert(from, at: 0) }  // sound already under way at the start
        return Array(s.prefix(64))
    }
    /// Attack times in seconds.
    public static func onsets(_ x: [Float], sensitivity: Double = 0.5) -> [Double] {
        let hop = 128
        let n = x.count / hop
        guard n > 8 else { return [] }
        var hp = Biquad()
        hp.set(.high, 180, 0.7)
        var e = [Float](repeating: 0, count: n)
        var hi = e
        var prev: Float = 0
        for i in 0..<n {
            var a: Float = 0
            var b: Float = 0
            for k in 0..<hop {
                let v = hp.tick(x[i * hop + k])
                a += v * v
                let d = v - prev
                prev = v
                b += d * d
            }
            e[i] = log10(1e-7 + a / Float(hop))
            hi[i] = log10(1e-8 + b / Float(hop))
        }
        var flux = [Float](repeating: 0, count: n)
        for i in 3..<n { flux[i] = max(0, e[i] - max(e[i - 2], e[i - 3])) + max(0, hi[i] - max(hi[i - 2], hi[i - 3])) }
        let floorDb = (e.max() ?? -7) - 3.2
        var out: [Double] = []
        var last = -100
        let th = Float(1.1 - sensitivity * 0.9)
        for i in 4..<n - 2
        where flux[i] > th && e[min(n - 1, i + 2)] > floorDb && flux[i] >= flux[i - 1] && flux[i] >= flux[i + 1] && i - last > 20 {
            // Walk back to where the rise began.
            var k = i
            while k > i - 4, k > 1, e[k - 1] < e[k] { k -= 1 }
            out.append(Double(k * hop) / engineRate)
            last = i
        }
        return out
    }
}

/// Output seconds → source seconds, piecewise linear.
struct TimeMap {
    var out: [Double], src: [Double]
    func source(_ t: Double) -> Double {
        if out.count < 2 { return t }
        var i = out.partitionIndex { $0 > t } - 1
        i = min(max(i, 0), out.count - 2)
        let d = out[i + 1] - out[i]
        return src[i] + (d > 0 ? (t - out[i]) / d : 0) * (src[i + 1] - src[i])
    }
}
extension Array {
    func partitionIndex(_ p: (Element) -> Bool) -> Int {
        var lo = 0
        var hi = count
        while lo < hi {
            let m = (lo + hi) / 2
            if p(self[m]) { hi = m } else { lo = m + 1 }
        }
        return lo
    }
}

enum Stretcher {
    /// Pitch-synchronous overlap-add: moves pitch and time of a single voice while keeping its character.
    static func voice(
        _ chans: [[Float]], track: PitchTrack, map: TimeMap, length: Int, shift: (Double) -> Double, formant: (Double) -> Double
    )
        -> [[Float]]
    {
        let mono = chans[0]
        let n = mono.count
        // Analysis marks: one per pitch period on the strongest nearby peak, or every 5 ms where unvoiced.
        var marks: [Int] = []
        var periods: [Double] = []
        var voiced: [Bool] = []
        var t = 0.0
        var last = 240.0
        while Int(t) < n {
            let m = track.at(t / engineRate)
            let v = m > 0
            let p = v ? engineRate / Pitch.frequency(Double(m)) : 240
            var at = Int(t)
            if v {
                let w = Int(p * (voiced.last == true ? 0.18 : 0.5))
                var best = -Float.infinity
                for k in max(0, at - w)...min(n - 1, at + w) where mono[k] > best {
                    best = mono[k]
                    at = k
                }
            }
            if let l = marks.last, at <= l { at = l + max(1, Int(p * 0.5)) }
            marks.append(min(at, n - 1))
            periods.append(p)
            voiced.append(v)
            last = p
            t = Double(at) + p
        }
        _ = last
        guard !marks.isEmpty else { return chans.map { _ in [Float](repeating: 0, count: length) } }
        var out = chans.map { _ in [Float](repeating: 0, count: length + 4096) }
        var pos = 0.0
        var j = 0
        while pos < Double(length) {
            let s = map.source(pos / engineRate) * engineRate
            while j + 1 < marks.count, abs(Double(marks[j + 1]) - s) <= abs(Double(marks[j]) - s) { j += 1 }
            while j > 0, abs(Double(marks[j - 1]) - s) < abs(Double(marks[j]) - s) { j -= 1 }
            let p = periods[j]
            let ratio = voiced[j] ? pow(2, shift(s / engineRate) / 12) : 1
            let step = p / ratio
            let fr = voiced[j] ? pow(2, formant(s / engineRate) / 12) : 1
            // Grains span two source periods; their spacing sets the new pitch.
            let half = Int(p)
            let c = marks[j]
            let o = Int(pos)
            let g = Float(min(1.4, max(0.7, step / p)))
            if s < Double(n) {
                for k in -half...half {
                    let di = o + k
                    guard di >= 0, di < length else { continue }
                    let w = 0.5 + 0.5 * cos(Float(k) / Float(half + 1) * .pi)
                    let sp = Double(c) + Double(k) * fr
                    let si = Int(sp.rounded(.down))
                    guard si >= 0, si + 1 < n else { continue }
                    let f = Float(sp - Double(si))
                    for ch in chans.indices { out[ch][di] += (chans[ch][si] * (1 - f) + chans[ch][si + 1] * f) * w * g }
                }
            }
            pos += max(8, step)
        }
        for ch in out.indices { out[ch].removeLast(4096) }
        return out
    }

    /// Plays a sound `k` times as fast, with nothing left above what the speakers can carry.
    /// Like a tape whose speed changes on the way.
    static func follow(_ x: [Float], _ map: TimeMap, length: Int) -> [Float] {
        (0..<max(0, length)).map { i in
            let p = map.source(Double(i) / engineRate) * engineRate
            let k = Int(p.rounded(.down))
            func at(_ i: Int) -> Float { x.indices.contains(i) ? x[i] : 0 }
            let f = Float(p - Double(k))
            let (a, b, c, d) = (at(k - 1), at(k), at(k + 1), at(k + 2))
            return b + 0.5 * f * (c - a + f * (2 * a - 5 * b + 4 * c - d + f * (3 * (b - c) + d - a)))
        }
    }
    static func resample(_ x: [Float], by k: Double, length: Int) -> [Float] {
        let n = x.count
        let taps = 16
        let cut = min(1, 1 / k) * 0.96
        var out = [Float](repeating: 0, count: length)
        let w = (0...(taps * 2 * 256)).map { i -> Float in
            let t = Double(i) / 256 - Double(taps)
            let a = t * cut * .pi
            return Float((abs(a) < 1e-9 ? 1 : sin(a) / a) * cut * (0.5 + 0.5 * cos(.pi * t / Double(taps))))
        }
        x.withUnsafeBufferPointer { s in
            w.withUnsafeBufferPointer { h in
                out.withUnsafeMutableBufferPointer { o in
                    nonisolated(unsafe) let s = s
                    nonisolated(unsafe) let h = h
                    nonisolated(unsafe) let o = o
                    DispatchQueue.concurrentPerform(iterations: (length + 8191) / 8192) { c in
                        for i in c * 8192..<min(length, c * 8192 + 8192) {
                            let p = Double(i) * k
                            let b = Int(p)
                            let f = p - Double(b)
                            var y: Float = 0
                            for j in (1 - taps)...taps where b + j >= 0 && b + j < n {
                                y += s[b + j] * h[min(taps * 512, max(0, Int(((Double(j) - f + Double(taps)) * 256).rounded())))]
                            }
                            o[i] = y
                        }
                    }
                }
            }
        }
        return out
    }
    /// Waveform-similarity overlap-add for chords, drums and anything polyphonic.
    static func instrument(_ chans: [[Float]], map: TimeMap, length: Int) -> [[Float]] {
        let n = chans[0].count
        let win = 2048
        let hop = 1024
        let seek = 480
        let mono = chans.count > 1 ? zip(chans[0], chans[1]).map { ($0 + $1) * 0.5 } : chans[0]
        var out = chans.map { _ in [Float](repeating: 0, count: length + win) }
        let w = (0..<win).map { Float(0.5 - 0.5 * cos(2 * .pi * (Double($0) + 0.5) / Double(win))) }
        var o = -hop
        var follow = 0
        var first = true
        while o < length {
            let want = Int(map.source(Double(o) / engineRate) * engineRate)
            var at = want
            if !first, abs(want - follow) > 0 {
                // Best continuation of what was just written, near where the map wants to be.
                if abs(want - follow) <= 2 {
                    at = follow
                } else {
                    var best = -Float.infinity
                    for d in stride(from: -seek, through: seek, by: 4) {
                        let s = want + d
                        var c: Float = 0
                        var e: Float = 1e-6
                        if s >= 0, s + hop < n, follow >= 0, follow + hop < n {
                            for k in stride(from: 0, to: hop, by: 6) {
                                c += mono[s + k] * mono[follow + k]
                                e += mono[s + k] * mono[s + k]
                            }
                        }
                        let q = c / sqrt(e)
                        if q > best {
                            best = q
                            at = s
                        }
                    }
                }
            }
            for k in 0..<win {
                let di = o + k
                let si = at + k
                if di >= 0, di < length, si >= 0, si < n { for ch in chans.indices { out[ch][di] += chans[ch][si] * w[k] } }
            }
            follow = at + hop
            o += hop
            first = false
        }
        for ch in out.indices { out[ch].removeLast(win) }
        return out
    }
}
