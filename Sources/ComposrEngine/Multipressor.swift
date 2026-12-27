import Foundation

/// Divides a sound steeply in two (Linkwitz-Riley, 24 dB per octave). Both halves add up to every frequency as loud as it was.
private struct Split {
    var a = SVF(), b = SVF()
    mutating func set(_ hz: Float) {
        a.set(hz, 0.70710678)
        b.copyCoefs(a)
    }
    @inline(__always) mutating func tick(_ x: Float) -> (low: Float, high: Float) {
        let t = a.tick(x)
        let low = b.tick(t.lp).lp
        return (low, t.lp - a.k * t.bp + t.hp - low)
    }
    /// What a sound that isn't divided here needs to stay in step with those that are.
    @inline(__always) mutating func pass(_ x: Float) -> Float {
        let t = a.tick(x)
        return t.lp - a.k * t.bp + t.hp
    }
}
/// Four bands, each with a compressor of its own. At rest every frequency comes out as loud as it went in.
final class Multipressor: Effect, @unchecked Sendable {
    static let specs: [ParamSpec] = {
        var s = [
            ParamSpec("x1", "Low Split", 40, 400, 120, .log, "Hz"), ParamSpec("x2", "Middle Split", 200, 2500, 700, .log, "Hz"),
            ParamSpec("x3", "High Split", 1500, 14000, 4500, .log, "Hz"),
            ParamSpec("attack", "Attack", 0.0005, 0.1, 0.012, .log, "s"), ParamSpec("release", "Release", 0.02, 1, 0.15, .log, "s"),
        ]
        for (i, n) in ["Low", "Low Mid", "High Mid", "High"].enumerated() {
            s.append(ParamSpec("t\(i + 1)", "\(n) Threshold", -60, 0, -20, .linear, "dB"))
            s.append(ParamSpec("r\(i + 1)", "\(n) Ratio", 1, 20, 2, .log, ":1"))
            s.append(ParamSpec("g\(i + 1)", "\(n) Gain", -12, 12, 0, .linear, "dB"))
        }
        return s
    }()
    private var x = [Split](repeating: Split(), count: 10), g = SIMD4<Float>(repeating: 0), up = SIMD4<Float>(repeating: 0), fresh = true
    private let bands = (0..<4).map { _ in RTFloat() }
    override var reductions: [RTFloat] { bands }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        // However the splits are set, they stay in their order.
        let f1 = p(0)
        let f2 = max(f1 * 1.2, p(1))
        let f3 = max(f2 * 1.2, p(2))
        // Per side: the middle first, then each half once more. What the other half goes through is made up for.
        for s in 0..<2 { for (i, f) in [f2, f3, f1, f1, f3].enumerated() { x[s * 5 + i].set(f) } }
        // Low notes need longer: a compressor faster than the wave would bend it.
        let at = SIMD4<Float>(pole(p(3) * 2), pole(p(3) * 1.4), pole(p(3)), pole(p(3) * 0.6))
        let rl = SIMD4<Float>(pole(p(4) * 1.4), pole(p(4) * 1.1), pole(p(4)), pole(p(4) * 0.8))
        let th = SIMD4<Float>(p(5), p(8), p(11), p(14))
        let slope = SIMD4<Float>(repeating: 1) - SIMD4<Float>(1 / p(6), 1 / p(9), 1 / p(12), 1 / p(15))
        let mk = SIMD4<Float>(p(7), p(10), p(13), p(16))
        if fresh {
            up = mk
            fresh = false
        }
        x.withUnsafeMutableBufferPointer { x in
            for i in 0..<n {
                let a = x[0].tick(l[i])
                let b = x[5].tick(r[i])
                let la = x[3].tick(x[1].pass(a.low))
                let lb = x[8].tick(x[6].pass(b.low))
                let ha = x[4].tick(x[2].pass(a.high))
                let hb = x[9].tick(x[7].pass(b.high))
                let L = SIMD4<Float>(la.low, la.high, ha.low, ha.high)
                let R = SIMD4<Float>(lb.low, lb.high, hb.low, hb.high)
                up += (mk - up) * 0.002
                var sl: Float = 0
                var sr: Float = 0
                for k in 0..<4 {
                    let w = compCurve(gainToDb(max(abs(L[k]), abs(R[k]))), th[k], slope[k], 8)
                    g[k] += (w - g[k]) * (w < g[k] ? at[k] : rl[k])
                    let q = dbToGainFine(g[k] + up[k])
                    sl += L[k] * q
                    sr += R[k] * q
                }
                l[i] = sl
                r[i] = sr
            }
        }
        meter.value = g.min()
        for k in 0..<4 { bands[k].value = g[k] }
    }
}
