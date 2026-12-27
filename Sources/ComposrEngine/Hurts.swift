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
        public var cut: Double { -min(12, max(4, (over + 4).rounded())) }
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
    static let hissUnder: Float = 17, shrillUnder: Float = 12, shrillOverBody: Float = 0

    /// Turns down the upper part of a stretch of a recording and leaves the rest of the voice as it is.
    static func soften(_ x: inout [Float], _ a: Int, _ b: Int, above: Double, gain: Double) {
        let a = max(0, a)
        let b = min(x.count, b)
        guard b - a > 96 else { return }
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
