import Foundation

/// A key press as it arrived, in beats from the start of the section.
public struct PlayedNote: Hashable, Sendable {
    public var pitch: Int, start: Double, length: Double, velocity: Double
    public init(pitch: Int, start: Double, length: Double, velocity: Double) { self.pitch = pitch; self.start = start; self.length = length; self.velocity = velocity }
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

    /// Splits a performance into its notes and its rhythm. Near-simultaneous keys become one step, keeping their spread.
    public static func split(_ played: [PlayedNote], name: String, length: Double, grid: Double, chords: [ChordEvent],
                             window: Double = 0.09) -> (steps: [NoteStep], rhythm: Rhythm) {
        let sorted = played.sorted { $0.start < $1.start }
        var groups: [[PlayedNote]] = []
        for n in sorted {
            if let g = groups.last, n.start - g[0].start <= window, !g.contains(where: { $0.pitch == n.pitch }) { groups[groups.count - 1].append(n) } else { groups.append([n]) }
        }
        var steps: [NoteStep] = [], hits: [Hit] = []
        for g in groups {
            var t = g[0].start
            if t < 0 || length - t < grid * 0.25 { if t < 0 { t = 0 } else { continue } }
            guard t < length else { continue }
            let top = g.map(\.velocity).max()!
            let nominal = (t / grid).rounded() * grid
            let over = chords.last { $0.beat <= nominal + 1e-6 }?.chord ?? chords.first?.chord
            var s = NoteStep([], over: over)
            s.notes = g.sorted { $0.pitch < $1.pitch }.map { StepNote($0.pitch, offset: $0.start - g[0].start, velocity: $0.velocity / max(0.01, top)) }
            steps.append(s)
            hits.append(Hit(t, velocity: top, length: g.map(\.length).max()!))
        }
        return (steps, Rhythm(name: name, length: length, grid: grid, hits: hits))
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
        let low = played.filter { $0.pitch < best.at }, high = played.filter { $0.pitch >= best.at }
        return low.count > 1 && high.count > 1 ? (low, high) : nil
    }
}

extension Capture {
    /// Shortens a rhythm that merely repeats: four identical bars become one.
    public static func compact(_ r: Rhythm, bar: Double) -> Rhythm {
        for n in [1.0, 2, 4] {
            let len = bar * n
            guard len < r.length - 0.01, (r.length / len).truncatingRemainder(dividingBy: 1) < 0.01 else { continue }
            let per = Int((len / r.grid).rounded())
            var passes: [Int: Set<Int>] = [:]
            for h in r.hits { let s = Int((h.time / r.grid).rounded()); passes[s / per, default: []].insert(s % per) }
            let count = Int((r.length / len).rounded())
            guard passes.count == count, Set(passes.values).count == 1 else { continue }
            var o = r; o.length = len; o.hits = r.hits.filter { Int(($0.time / r.grid).rounded()) < per }
            return o
        }
        return r
    }
    /// Tapped just one or two bars of a longer section, wherever they were? Then those bars are the rhythm.
    public static func crop(_ r: Rhythm, bar: Double) -> Rhythm {
        guard let a = r.hits.first?.time, let b = r.hits.last?.time else { return r }
        let first = ((a + r.grid / 2) / bar).rounded(.down) * bar
        for n in [1.0, 2] where bar * n < r.length - 0.01 && b < first + bar * n - r.grid / 2 {
            var o = r; o.length = bar * n; o.hits = r.hits.map { var h = $0; h.time = max(0, h.time - first); return h }
            return o
        }
        return r
    }
    /// Whether playing falls more naturally on a triplet grid.
    public static func isTriplet(_ times: [Double]) -> Bool {
        guard times.count >= 4 else { return false }
        func err(_ g: Double) -> Double { times.reduce(0) { $0 + abs($1 - ($1 / g).rounded() * g) / g } / Double(times.count) }
        return err(1.0 / 3) < err(0.25) * 0.6
    }
}
