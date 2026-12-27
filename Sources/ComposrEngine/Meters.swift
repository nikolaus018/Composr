import Accelerate
import Foundation

/// Loudness while it plays, as streaming services and broadcasters measure it (ITU-R BS.1770, EBU R 128).
public final class LoudnessMeter {
    /// The last 0.4 seconds, the last three, and everything since the start, in LUFS. −120 is silence.
    public private(set) var momentary = -120.0, short = -120.0, integrated = -120.0
    /// The highest peak between the samples, in dB, since the start.
    public private(set) var truePeak = -120.0
    /// 1 is the same on both sides, 0 unrelated, below it parts cancel out in mono.
    public private(set) var correlation = 1.0
    private struct K { var a = (0.0, 0.0), b = (0.0, 0.0) }
    private var k = [K(), K()]
    private var acc = 0.0, n = 0, power: [Double] = []
    private var ll = 0.0, rr = 0.0, lr = 0.0
    private var top: Float = 0
    /// The last samples of each side, for reading between them.
    private var tail = [[Float]](repeating: [Float](repeating: 0, count: 11), count: 2)
    private static let hop = 4800
    /// Three points between each two samples, twelve taps each.
    private static let between: [[Float]] = (1...3).map { p in
        let d = Double(p) / 4
        let h = (0..<12).map { i -> Double in
            let x = Double(i) - 5 - d
            let w = 0.5 + 0.5 * cos(.pi * x / 6.5)
            return (abs(x) < 1e-9 ? 1 : sin(.pi * x) / (.pi * x)) * w
        }
        let s = h.reduce(0, +)
        return h.map { Float($0 / s) }
    }
    public init() {}
    public func reset() {
        momentary = -120
        short = -120
        integrated = -120
        truePeak = -120
        correlation = 1
        k = [K(), K()]
        acc = 0
        n = 0
        power = []
        ll = 0
        rr = 0
        lr = 0
        top = 0
        tail = [[Float]](repeating: [Float](repeating: 0, count: 11), count: 2)
    }
    private static func lufs(_ p: Double) -> Double { -0.691 + 10 * log10(max(p, 1e-12)) }
    public static func truePeak(_ x: [Float]) -> Float {
        var m = vDSP.maximumMagnitude(x)
        guard x.count > 12 else { return m }
        for h in between { m = max(m, vDSP.maximumMagnitude(vDSP.convolve(x, withKernel: h))) }
        return m
    }
    public func feed(_ x: [SIMD2<Float>]) {
        guard !x.isEmpty else { return }
        for c in 0..<2 {
            let y = tail[c] + x.map { $0[c] }
            top = max(top, Self.truePeak(y))
            tail[c] = Array(y.suffix(11))
        }
        truePeak = 20 * log10(Double(max(top, 1e-6)))
        for v in x {
            for c in 0..<2 {
                let i = Double(v[c])
                let y = 1.53512485958697 * i + k[c].a.0
                k[c].a.0 = -2.69169618940638 * i + 1.69065929318241 * y + k[c].a.1
                k[c].a.1 = 1.19839281085285 * i - 0.73248077421585 * y
                let z = y + k[c].b.0
                k[c].b.0 = -2 * y + 1.99004745483398 * z + k[c].b.1
                k[c].b.1 = y - 0.99007225036621 * z
                acc += z * z
            }
            let l = Double(v[0])
            let r = Double(v[1])
            // About a third of a second.
            ll += (l * l - ll) * 6e-5
            rr += (r * r - rr) * 6e-5
            lr += (l * r - lr) * 6e-5
            n += 1
            if n == Self.hop {
                power.append(acc / Double(Self.hop))
                acc = 0
                n = 0
                hopped()
            }
        }
        correlation = ll * rr > 1e-14 ? max(-1, min(1, lr / (ll * rr).squareRoot())) : 1
    }
    private func hopped() {
        func mean(_ k: Int) -> Double { power.suffix(k).reduce(0, +) / Double(min(k, power.count)) }
        momentary = Self.lufs(mean(4))
        short = Self.lufs(mean(30))
        // The long one is worked out twice a second; nobody reads faster.
        guard power.count >= 4, power.count % 5 == 0 || power.count == 4 else { return }
        var b: [Double] = []
        b.reserveCapacity(power.count)
        for i in 0...(power.count - 4) { b.append((power[i] + power[i + 1] + power[i + 2] + power[i + 3]) / 4) }
        let g = b.filter { Self.lufs($0) > -70 }
        guard !g.isEmpty else { return }
        let th = Self.lufs(g.reduce(0, +) / Double(g.count)) - 10
        let h = g.filter { Self.lufs($0) > th }
        integrated = Self.lufs(h.reduce(0, +) / Double(max(1, h.count)))
    }
}

/// How loud each pitch range is right now, for drawing.
public final class SpectrumMeter {
    static let size = 4096
    private var x = [Float](repeating: 0, count: SpectrumMeter.size)
    private let dft = try! vDSP.DiscreteFourierTransform(
        count: SpectrumMeter.size, direction: .forward, transformType: .complexComplex, ofType: Float.self)
    private let window = vDSP.window(
        ofType: Float.self, usingSequence: .hanningDenormalized, count: SpectrumMeter.size, isHalfWindow: false)
    private let quiet = [Float](repeating: 0, count: SpectrumMeter.size)
    /// Level in dB at each of `count` pitches from 20 Hz to 20 kHz, evenly spaced as we hear them.
    public private(set) var levels: [Float]
    public init(count: Int = 120) { levels = [Float](repeating: -120, count: count) }
    /// - Parameter fall: how many dB the picture may fall since last time.
    public func feed(_ new: [Float], fall: Float = 2) {
        if new.count >= x.count { x = Array(new.suffix(x.count)) } else { x = Array(x.dropFirst(new.count)) + new }
        let (re, im) = dft.transform(real: vDSP.multiply(x, window), imaginary: quiet)
        let n = Self.size
        let c = levels.count
        for i in 0..<c {
            let f0 = 20 * powf(1000, (Float(i) - 0.5) / Float(c - 1))
            let f1 = 20 * powf(1000, (Float(i) + 0.5) / Float(c - 1))
            let a = max(1, Int(f0 * Float(n) / 48000))
            let b = min(n / 2 - 1, max(a, Int(f1 * Float(n) / 48000)))
            var p: Float = 0
            for k in a...b { p = max(p, re[k] * re[k] + im[k] * im[k]) }
            let d = 10 * log10(max(p, 1e-12)) - 20 * log10(Float(n) / 4)
            levels[i] = max(d, levels[i] - fall)
        }
    }
}
