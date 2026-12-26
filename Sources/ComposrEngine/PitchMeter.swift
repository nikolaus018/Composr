import Foundation

/// Reads the pitch of what's coming in right now, for a tuner.
public enum PitchMeter {
    /// The note as a MIDI number with cents after the point, or nil when there's no clear pitch. From a low B on a five-string bass up to a flute.
    public static func read(_ x: [Float], rate: Double) -> Double? {
        // Some of the samples are enough to find it, all of them to place it exactly.
        guard x.count > 4096, rate > 8000 else { return nil }
        var top: Float = 0
        for v in x { top = max(top, abs(v)) }
        guard top > 0.003 else { return nil }
        let step = max(1, Int(rate / 22_000))
        let k = Double(step)
        // Averages of neighbours, so what's too high for the coarse look doesn't fold down into it.
        let y = stride(from: 0, to: x.count - step, by: step).map { i in x[i..<i + step].reduce(0, +) / Float(step) }
        let r = rate / k
        let lo = Int(r / 1300)
        let hi = min(y.count / 2, Int(r / 29))
        guard hi > lo + 4 else { return nil }
        let n = y.count - hi
        func likeness(_ z: [Float], _ n: Int, _ lag: Int) -> Float {
            var a: Float = 0
            var e: Float = 0
            for i in 0..<n {
                a += z[i] * z[i + lag]
                e += z[i] * z[i] + z[i + lag] * z[i + lag]
            }
            return e > 0 ? 2 * a / e : 0
        }
        let s = (lo...hi).map { likeness(y, n, $0) }
        // The first peak that's nearly as good as the best one: later ones are the same wave, twice over.
        var peaks: [(Int, Float)] = []
        for i in 1..<s.count - 1 where s[i] > 0.5 && s[i] >= s[i - 1] && s[i] > s[i + 1] {
            // As high as the peak is between the samples: a short wave falls beside them.
            let d = s[i - 1] - 2 * s[i] + s[i + 1]
            let u = d < -1e-9 ? 0.5 * (s[i - 1] - s[i + 1]) / d : 0
            peaks.append((i, s[i] - 0.25 * (s[i - 1] - s[i + 1]) * u))
        }
        guard let best = peaks.map(\.1).max(), best > 0.86, let p = peaks.first(where: { $0.1 > best * 0.93 }) else { return nil }
        // Placed exactly with every sample.
        let about = Double(lo + p.0) * k
        let m = x.count - Int(about) - 2 * step - 2
        guard m > 1000 else { return nil }
        let from = max(2, Int(about) - 2 * step)
        let q = (from...Int(about) + 2 * step).map { likeness(x, m, $0) }
        guard let i = q.indices.max(by: { q[$0] < q[$1] }) else { return nil }
        var lag = Double(from + i)
        if i > 0, i < q.count - 1 {
            let a = Double(q[i - 1])
            let b = Double(q[i])
            let c = Double(q[i + 1])
            let d = a - 2 * b + c
            if abs(d) > 1e-12 { lag += 0.5 * (a - c) / d }
        }
        return 69 + 12 * log2(rate / lag / 440)
    }
}
