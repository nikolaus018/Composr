import Accelerate
import ComposrCore
import Foundation

/// Finds where a recording is silent. A loop can be four strums and then nothing for three bars: its length, its key and its loudness say nothing about that.
public enum Gaps {
    /// Whether anything is heard in each of `count` equally long stretches. What lies 36 dB under the loud moments is a tail nobody hears once drums play.
    public static func quiet(_ x: [[Float]], each seconds: Double, count: Int, rate: Double = engineRate) -> [Bool] {
        guard let first = x.first, count > 0, seconds > 0 else { return [] }
        let level = (0..<count).map { k -> Float in
            let a = min(first.count, Int(Double(k) * seconds * rate))
            let b = min(first.count, Int(Double(k + 1) * seconds * rate))
            guard b - a > 32 else { return 0 }
            return x.reduce(0) { top, c in
                var r: Float = 0
                c.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + a, 1, &r, vDSP_Length(b - a)) }
                return max(top, r)
            }
        }
        let loud = level.sorted()[max(0, level.count * 9 / 10 - (level.count % 10 == 0 ? 1 : 0))]
        guard loud > 1e-4 else { return level.map { _ in true } }
        return level.map { $0 < loud * 0.0158 }
    }
    /// Numbers from 1, told as stretches: "3, 6–8".
    public static func told(_ at: [Int]) -> String {
        var o: [(Int, Int)] = []
        for i in at.sorted() { if let l = o.last, l.1 == i - 1 { o[o.count - 1].1 = i } else { o.append((i, i)) } }
        return o.map { $0.0 == $0.1 ? "\($0.0)" : "\($0.0)–\($0.1)" }.joined(separator: ", ")
    }
}
