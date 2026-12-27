import ComposrEngine
import Foundation

/// How fast a recording was played, for one that was made without a click.
public enum TempoFinder {
    public struct Found: Sendable {
        /// Beats a minute, and where the first one lies in seconds.
        public var tempo: Double, first: Double
        /// How far the beats stray from an even count, in milliseconds. Below 25 one tempo fits all of it.
        public var stray: Double
    }
    /// - Parameter x: one channel at the engine's rate.
    /// - Returns: nil when no beat can be heard in it, as in most singing without music.
    public static func find(_ x: [Float]) throws -> Found? {
        guard x.count > Int(engineRate * 4) else { return nil }
        let y = try AudioFiles.convert([x], from: engineRate, to: listenRate)[0]
        return count(try BeatListener.listen(y).beats)
    }
    /// One even count through beats that may be missing here and there.
    static func count(_ beats: [Double]) -> Found? {
        guard beats.count >= 8 else { return nil }
        let gaps = zip(beats.dropFirst(), beats).map { $0 - $1 }.filter { $0 > 0.15 }.sorted()
        guard let mid = gaps.isEmpty ? nil : gaps[gaps.count / 2], mid < 3 else { return nil }
        var per = mid
        var first = beats[0]
        var left = 0.0
        // Numbered by the best guess so far, then the guess is made better. Twice is enough.
        for _ in 0..<3 {
            var n = [0.0]
            for (a, b) in zip(beats.dropFirst(), beats) { n.append(n.last! + max(1, ((a - b) / per).rounded())) }
            let mn = n.reduce(0, +) / Double(n.count)
            let mb = beats.reduce(0, +) / Double(n.count)
            let top = zip(n, beats).reduce(0) { $0 + ($1.0 - mn) * ($1.1 - mb) }
            let low = n.reduce(0) { $0 + ($1 - mn) * ($1 - mn) }
            guard low > 0 else { return nil }
            per = top / low
            first = mb - mn * per
            left = (zip(n, beats).reduce(0) { $0 + pow($1.1 - (first + $1.0 * per), 2) } / Double(n.count)).squareRoot()
        }
        // Beats that lie anywhere aren't a beat.
        guard per > 0.2, left < per * 0.2 else { return nil }
        var bpm = 60 / per
        while bpm < 65 { bpm *= 2 }
        while bpm > 190 { bpm /= 2 }
        // Music made with a computer has a whole number, and that's what it was.
        let round = bpm.rounded()
        return Found(
            tempo: abs(bpm - round) < 0.12 && left < 0.025 ? round : (bpm * 100).rounded() / 100, first: max(0, first), stray: left * 1000)
    }
}
