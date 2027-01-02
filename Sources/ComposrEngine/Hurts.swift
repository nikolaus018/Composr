import ComposrCore
import Foundation

/// The single moments of a voice that sting: an S or a breath as loud as the singing, or a vowel that turns shrill.
/// A measure of the whole take can't say where they are, and treating the whole voice for a few of them dulls every word.
public enum Hurts {
    public enum Kind: String, Sendable {
        case hiss, shrill
        /// Above which frequency it's turned down.
        public var above: Double { self == .hiss ? 4200 : 2200 }
        public var title: String { self == .hiss ? "sharp S or breath" : "shrill" }
    }
    public struct Spot: Sendable, Equatable {
        /// In seconds from the start of what was listened to.
        public var from: Double, to: Double
        public var kind: Kind
        /// Decibels past what's comfortable.
        public var over: Double
        /// What taking it away asks for, in decibels of the upper part.
        public var cut: Double { kind == .hiss ? -min(6, max(2, (over + 2).rounded())) : -min(6, max(3, (over + 2).rounded())) }
    }
    /// A voice as it comes out of its effects, without the fader and without echo and room, which would blur where a moment is.
    public static func heard(_ t: ID, in song: Song, store: AudioStore) -> [Float]? {
        var s = song
        guard let i = s.trackIndex(t) else { return nil }
        s.tracks[i].sends = [:]
        s.tracks[i].output = nil
        s.tracks[i].volume = 0
        s.tracks[i].pan = 0
        s.tracks[i].mute = false
        s.tracks[i].effects.removeAll { ["reverb", "delay", "doubler", "chorus"].contains($0.type) }
        let y = Exporter.render(s, store: store, stem: t, tail: 0)
        return y[0].indices.map { (y[0][$0] + y[1][$0]) / 2 }
    }
    static let hop = 480
    /// Every 10 ms: the whole voice, its body, the range ears feel most, and where the S sounds are, in decibels.
    static func frames(_ x: [Float]) -> [(all: Float, body: Float, ear: Float, top: Float)] {
        var bodyLow = SVF(), bodyHigh = SVF(), earLow = SVF(), earHigh = SVF(), top = SVF()
        bodyLow.set(150, 0.7)
        bodyHigh.set(1800, 0.7)
        earLow.set(2200, 0.7)
        earHigh.set(5000, 0.7)
        top.set(5000, 0.7)
        return (0..<x.count / hop).map { i in
            var a: Float = 0
            var b: Float = 0
            var e: Float = 0
            var t: Float = 0
            for k in 0..<hop {
                let v = x[i * hop + k]
                a += v * v
                let q = bodyHigh.tick(bodyLow.tick(v).hp).lp
                b += q * q
                let w = earHigh.tick(earLow.tick(v).hp).lp
                e += w * w
                let u = top.tick(v).hp
                t += u * u
            }
            func db(_ s: Float) -> Float { 10 * log10(s / Float(hop) + 1e-12) }
            return (db(a), db(b), db(e), db(t))
        }
    }
    /// The sharpest moments first.
    public static func find(_ x: [Float]) -> [Spot] {
        let f = frames(x)
        let sorted = f.map(\.all).filter { $0 > -60 }.sorted()
        guard sorted.count > 50 else { return [] }
        // How loud the singing itself is: what's quiet or silent doesn't count.
        let loud = sorted[sorted.count * 4 / 5]
        func over(_ i: Int, _ k: Kind) -> Float {
            let q = f[i]
            guard q.all > loud - 24 else { return 0 }
            switch k {
            case .hiss: return min(q.top - (loud - hissUnder), q.top - q.body)
            case .shrill: return min(q.ear - (loud - shrillUnder), q.ear - q.body + shrillOverBody)
            }
        }
        var spots: [Spot] = []
        for k in [Kind.hiss, .shrill] {
            var i = 0
            while i < f.count {
                guard over(i, k) > 0 else {
                    i += 1
                    continue
                }
                var j = i
                var last = i
                var most: Float = 0
                while j < f.count, j - last <= 3 {
                    let o = over(j, k)
                    if o > 0 {
                        last = j
                        most = max(most, o)
                    }
                    j += 1
                }
                // A click is over before the ear minds.
                if last - i >= 2 {
                    spots.append(
                        Spot(
                            from: Double(max(0, i - 1) * hop) / engineRate, to: Double((last + 2) * hop) / engineRate, kind: k,
                            over: Double(most)))
                }
                i = j
            }
        }
        // An S that's also shrill is one moment.
        var one: [Spot] = []
        for q in spots.sorted(by: { $0.from < $1.from }) {
            if var last = one.last, q.from < last.to {
                // The stronger of the two says how far down it has to be turned, and from where.
                if q.over > last.over { (last.over, last.kind) = (q.over, q.kind) }
                last.to = max(last.to, q.to)
                one[one.count - 1] = last
            } else {
                one.append(q)
            }
        }
        return one.sorted { $0.over > $1.over }
    }
    /// How much of what was sung is gone afterwards: moments whose highs, or whose whole sound, fell by more than 9 dB against the rest of the voice.
    /// Consonants live there, so that's where words begin to slur. Breaths and pauses don't count.
    public static func lost(_ x: [Float], _ y: [Float]) -> String {
        let a = frames(x)
        let b = frames(y)
        let v = a.map(\.all).filter { $0 > -60 }.sorted()
        guard v.count > 100 else { return "" }
        let loud = v[v.count * 4 / 5]
        let on = a.indices.filter { $0 < b.count && a[$0].all > loud - 22 }
        let shift = on.map { b[$0].all - a[$0].all }.sorted()[on.count / 2]
        let top = on.filter { a[$0].top > loud - 24 }
        let whole = on.filter { b[$0].all - a[$0].all - shift < -9 }.count
        let high = top.filter { b[$0].top - a[$0].top - shift < -9 }.count
        return String(format: "gone: %4.1f%% whole, %4.1f%% of the highs", Double(whole) / Double(on.count) * 100, Double(high) / Double(max(1, top.count)) * 100)
    }
    /// How often moments count as painful in a minute of singing, and how shrill loud vowels are: the range ears feel most against the body of the voice, and against the loud notes.
    public static func moments(_ x: [Float]) -> String {
        let f = frames(x)
        let v = f.map(\.all).filter { $0 > -60 }.sorted()
        guard v.count > 200 else { return "" }
        let loud = v[v.count * 4 / 5]
        let on = f.filter { $0.all > loud - 12 && $0.body > $0.top }
        let a = on.map { $0.ear - $0.body }.sorted()
        let b = on.map { $0.ear - loud }.sorted()
        let s = find(x)
        let min = Double(on.count) / 6000
        func q(_ x: [Float], _ k: Double) -> Float { x[Int(Double(x.count - 1) * k)] }
        return String(
            format: "in a minute %.0f sharp, %.0f shrill; ear-body half %.1f 90%% %.1f 99%% %.1f, ear-loud 90%% %.1f 99%% %.1f", Double(s.filter { $0.kind == .hiss }.count) / min,
            Double(s.filter { $0.kind == .shrill }.count) / min, q(a, 0.5), q(a, 0.9), q(a, 0.99), q(b, 0.9), q(b, 0.99))
    }
    /// The S sounds in a voice on its own: each one's loudest 10 ms above 5 kHz, against the loud notes.
    public static func sibilance(_ x: [Float]) -> String? {
        let f = frames(x)
        let v = f.map(\.all).filter { $0 > -60 }.sorted()
        guard v.count > 200 else { return nil }
        let loud = v[v.count * 4 / 5]
        var each: [Float] = []
        var i = 0
        while i < f.count {
            guard f[i].top > f[i].body + 3, f[i].top > loud - 32 else {
                i += 1
                continue
            }
            var j = i
            while j < f.count, f[j].top > f[j].body + 3, f[j].top > loud - 32 { j += 1 }
            if j - i >= 4 { each.append(f[i..<j].map(\.top).max()! - loud) }
            i = j
        }
        guard each.count > 5 else { return nil }
        each.sort()
        return String(
            format: "%d S sounds: quiet tenth %.1f, middle %.1f, loud tenth %.1f, loudest %.1f dB", each.count, each[each.count / 10], each[each.count / 2],
            each[each.count * 9 / 10], each.last!)
    }
    /// The S sounds of a voice against its loud notes, stage by stage, for measuring. The places are found in the recording as it was sung.
    public static func sibilants(_ t: ID, in song: Song, store: AudioStore) -> String {
        guard let list = stages(t, in: song, store: store) else { return "too little" }
        return "\(list[0].count) frames of S\n" + list.map {
            String(format: "%@: S %.1f dB against loud notes (loudest tenth %.1f), above 5 kHz %.1f, 2 to 4 kHz %.1f", $0.name, $0.middle, $0.most, $0.top, $0.low)
        }.joined(separator: "\n")
    }
    public struct Stage: Sendable { public var name: String, count: Int, middle: Float, most: Float, top: Float, low: Float }
    /// As sung, after repairs, and as heard through the effects. Nil with too little singing or hardly an S in it.
    public static func stages(_ t: ID, in song: Song, store: AudioStore) -> [Stage]? {
        var raw = song
        guard let i = raw.trackIndex(t) else { return nil }
        raw.tracks[i].effects = []
        for k in raw.sections.indices {
            for c in raw.sections[k].parts[t]?.clips.indices ?? 0..<0 {
                raw.sections[k].parts[t]!.clips[c].repair = nil
                raw.sections[k].parts[t]!.clips[c].levels = nil
                raw.sections[k].parts[t]!.clips[c].denoise = nil
            }
        }
        var mended = song
        mended.tracks[i].effects = []
        func bands(_ s: Song) -> [(all: Float, low: Float, top: Float)] {
            guard let x = heard(t, in: s, store: store) else { return [] }
            var a = SVF(), b = SVF(), c = SVF(), d = SVF()
            a.set(2000, 0.7)
            b.set(4000, 0.7)
            c.set(5000, 0.7)
            d.set(5000, 0.7)
            return (0..<x.count / hop).map { i in
                var e: (Float, Float, Float) = (0, 0, 0)
                for k in 0..<hop {
                    let v = x[i * hop + k]
                    let l = b.tick(a.tick(v).hp).lp
                    let h = d.tick(c.tick(v).hp).hp
                    e.0 += v * v
                    e.1 += l * l
                    e.2 += h * h
                }
                func db(_ s: Float) -> Float { 10 * log10(s / Float(hop) + 1e-12) }
                return (db(e.0), db(e.1), db(e.2))
            }
        }
        let list = [("as sung", bands(raw)), ("mended", bands(mended)), ("as heard", bands(song))]
        let first = list[0].1
        let l0 = first.map(\.all).filter { $0 > -60 }.sorted()
        guard l0.count > 50 else { return nil }
        let on = first.indices.filter { first[$0].all > l0[l0.count * 4 / 5] - 30 && first[$0].top > first[$0].all - 3 }
        guard on.count > 20 else { return nil }
        return list.compactMap { n, f in
            let v = f.map(\.all).filter { $0 > -60 }.sorted()
            guard !v.isEmpty else { return nil }
            let loud = v[v.count * 4 / 5]
            func at(_ part: Int, _ g: (Int) -> Float) -> Float {
                let l = on.filter { $0 < f.count }.map(g).sorted()
                return l.isEmpty ? 0 : l[l.count * part / 10]
            }
            return Stage(name: n, count: on.count, middle: at(5) { f[$0].all - loud }, most: at(9) { f[$0].all - loud }, top: at(5) { f[$0].top - loud }, low: at(5) { f[$0].low - loud })
        }
    }
    /// Between 2 and 5 kHz a released voice comes within 2 dB of its loud notes. With a limit 12 dB lower, every "sch" and "ch" counted as shrill and was slurred.
    /// Measured in released songs: an S usually peaks 3 to 4 dB under the loud notes, and the sharpest ones just reach them.
    /// This was 17 once, by guess. Then nearly every S counted as painful, and what was done about it left a lisp.
    static let hissUnder: Float = 0, shrillUnder: Float = 0, shrillOverBody: Float = -1

    /// Turns down the upper part of a stretch of a recording and leaves the rest of the voice as it is.
    static func soften(_ x: inout [Float], _ a: Int, _ b: Int, above: Double, gain: Double) {
        let a = max(0, a)
        let b = min(x.count, b)
        guard b - a > 96 else { return }
        // An S is turned down as a whole. With only its top gone, what's left between 2 and 4 kHz sounds like a "th".
        let s = above >= 4000
        let above = s ? 1500 : above
        let gain = s ? max(gain, -6) : gain
        let pad = 2400
        let lo = max(0, a - pad)
        let hi = min(x.count, b + pad)
        // Split off forwards and backwards, so nothing shifts in time and the two parts add up to what was there.
        var low = Array(x[lo..<hi])
        var f = SVF()
        f.set(Float(above), 0.6)
        for i in low.indices { low[i] = f.tick(low[i]).lp }
        f = SVF()
        f.set(Float(above), 0.6)
        for i in low.indices.reversed() { low[i] = f.tick(low[i]).lp }
        let g = Float(pow(10, gain / 20))
        let edge = max(1, min(384, (b - a) / 3))
        for i in a..<b {
            let k = min(1, Float(min(i - a, b - 1 - i)) / Float(edge))
            x[i] -= (x[i] - low[i - lo]) * (1 - g) * k
        }
    }
}
