import Foundation

/// A key press as it arrived, in beats from the start of the section.
public struct PlayedNote: Hashable, Sendable {
    public var pitch: Int, start: Double, length: Double, velocity: Double
    /// The syllable that's sung on it.
    public var lyric: String?
    public init(pitch: Int, start: Double, length: Double, velocity: Double, lyric: String? = nil) {
        self.lyric = lyric
        self.pitch = pitch
        self.start = start
        self.length = length
        self.velocity = velocity
    }
}

public enum Capture {
    /// Taps become a rhythm with their raw timing intact. Taps from several loop passes are merged onto one pass.
    public static func rhythm(taps: [PlayedNote], name: String, length: Double, grid: Double = 0.25) -> Rhythm {
        var hits: [Hit] = []
        for t in taps.sorted(by: { $0.start < $1.start }) {
            var time = t.start.truncatingRemainder(dividingBy: length)
            if time < 0 { time += length }
            // A tap just before the loop point is an early downbeat.
            if length - time < grid * 0.5 { time = 0 }
            let h = Hit(time, velocity: min(1, max(0.1, t.velocity)), length: max(0.05, t.length))
            // A later pass replaces an earlier tap on the same step.
            hits.removeAll { Int(($0.time / grid).rounded()) == Int((time / grid).rounded()) }
            hits.append(h)
        }
        return Rhythm(name: name, length: length, grid: grid, hits: hits.sorted { $0.time < $1.time })
    }

    /// Splits a two-handed performance at a pitch so each hand gets its own rhythm.
    public static func hands(_ played: [PlayedNote]) -> (low: [PlayedNote], high: [PlayedNote])? {
        let ps = played.map(\.pitch).sorted()
        guard let lo = ps.first, let hi = ps.last, hi - lo >= 19 else { return nil }
        // The widest empty band near the middle of the keyboard separates the hands.
        var best = (gap: 0, at: 0)
        let uniq = Array(Set(ps)).sorted()
        for (a, b) in zip(uniq, uniq.dropFirst()) where b - a > best.gap && a >= 40 && b <= 76 { best = (b - a, b) }
        guard best.gap >= 5 else { return nil }
        let low = played.filter { $0.pitch < best.at }
        let high = played.filter { $0.pitch >= best.at }
        return low.count > 1 && high.count > 1 ? (low, high) : nil
    }
}

extension Capture {
    /// Whether playing falls more naturally on a triplet grid.
    public static func isTriplet(_ times: [Double]) -> Bool {
        guard times.count >= 4 else { return false }
        func err(_ g: Double) -> Double { times.reduce(0) { $0 + abs($1 - ($1 / g).rounded() * g) / g } / Double(times.count) }
        return err(1.0 / 3) < err(0.25) * 0.6
    }
}
