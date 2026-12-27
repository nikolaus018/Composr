import ComposrCore
import ComposrEngine
import Foundation

/// How fast a recording was played, for one that was made without a click.
public enum TempoFinder {
    public struct Found: Sendable {
        /// Beats a minute, and where the first one lies in seconds.
        public var tempo: Double, first: Double
        /// How far the beats stray from an even count, in milliseconds. Below 25 one tempo fits all of it.
        public var stray: Double
        /// Where one of its bars begins, in seconds, and how long a bar lasts. Nil when the bars can't be told.
        public var bar: Double?, bars = 0.0
        /// The same count, half or twice as fast, whichever is closest to a tempo: 66 in a song at 130 is 132.
        public func near(_ bpm: Double) -> Found {
            var f = self
            while f.tempo * 1.42 < bpm { f.tempo *= 2 }
            while f.tempo > bpm * 1.42 { f.tempo /= 2 }
            return f
        }
        /// How many beats after a line of its own a moment lies, and how far apart the lines are.
        public func place(_ t: Double, bars wanted: Bool) -> (at: Double, every: Double) {
            let spb = 60 / tempo
            guard wanted, let bar, bars > 0 else { return ((t - first) / spb, 1) }
            return ((t - bar) / spb, bars / spb)
        }
        func moved(_ by: Double) -> Found {
            var f = self
            f.first += by
            f.bar = f.bar.map { $0 + by }
            return f
        }
    }
    /// How fast a recording in a song was played. A voice that was split out of something is heard with everything else that was, because a voice alone has no beat to go by.
    /// - Returns: with its times counted from the start of the file.
    public static func find(_ c: AudioClip, in s: Song, store: AudioStore) throws -> Found? {
        guard let t = c.heard.first?.take ?? c.takes.first, let x = store.channels(t.file), let all = x.first?.count else { return nil }
        let from = max(0, t.offset)
        let to = min(Double(all) / engineRate, t.offset + c.length * 60 / c.tempo)
        func hear(_ files: [ID], _ a: Double, _ b: Double) throws -> Found? {
            let lo = max(0, Int(a * engineRate))
            let hi = min(all, Int(b * engineRate))
            guard hi > lo else { return nil }
            var y = [Float](repeating: 0, count: hi - lo)
            for f in files {
                for z in store.channels(f) ?? [] { for i in lo..<min(hi, z.count) { y[i - lo] += z[i] / 2 } }
            }
            return try find(y)?.moved(Double(lo) / engineRate)
        }
        let wide = (from - 40, to + 40)
        let mates = s.splitTogether(with: t.file)
        if mates.count > 1, let f = try hear(mates, wide.0, wide.1) { return f }
        // Too short on its own, the rest of the recording it was cut from may tell.
        return try hear([t.file], from, to) ?? hear([t.file], wide.0, wide.1)
    }
    /// - Parameter x: one channel at the engine's rate.
    /// - Returns: nil when no beat can be heard in it, as in most singing without music.
    public static func find(_ x: [Float]) throws -> Found? {
        guard x.count > Int(engineRate * 4) else { return nil }
        let y = try AudioFiles.convert([x], from: engineRate, to: listenRate)[0]
        let l = try BeatListener.listen(y)
        return count(l.beats, bars: l.firsts)
    }
    /// One even count through beats that may be missing here and there.
    static func count(_ beats: [Double], bars firsts: [Double] = []) -> Found? {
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
        var f = Found(
            tempo: abs(bpm - round) < 0.12 && left < 0.025 ? round : (bpm * 100).rounded() / 100, first: max(0, first), stray: left * 1000)
        // Where bars begin is heard wrong now and then, so the most of them decide.
        let at = firsts.map { Int((($0 - first) / per).rounded()) }
        let steps = zip(at.dropFirst(), at).map { $0 - $1 }.filter { $0 > 1 }
        if let n = Dictionary(grouping: steps) { $0 }.max(by: { $0.value.count < $1.value.count })?.key, (2...7).contains(n) {
            let votes = Dictionary(grouping: at) { (($0 % n) + n) % n }
            if let v = votes.max(by: { $0.value.count < $1.value.count }), v.value.count >= 2, v.value.count * 10 >= at.count * 6 {
                f.bar = first + Double(v.key) * per
                f.bars = Double(n) * per
            }
        }
        return f
    }
}
