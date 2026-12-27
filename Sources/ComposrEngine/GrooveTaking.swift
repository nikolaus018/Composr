import ComposrCore
import Foundation

/// A groove taken from something that was played: where its hits lie against the grid, and which of them are strong.
extension AudioStore {
    /// - Returns: nil when there's too little in the region to tell.
    public func groove(of u: ID, in s: Song, named n: String) -> Feel? {
        guard let p = s.region(u), let x = s.effective(p.use), let t = x.track, let part = x.parts[t], let cx = s.regionContext(u) else {
            return nil
        }
        // In beats of the song, how strong.
        var hits: [(at: Double, v: Double)] = []
        for c in part.clips {
            let y = flatten(c)
            let spb = 60 / c.tempo
            for o in VoiceAnalysis.onsets(y[0]) {
                let i = Int(o * engineRate)
                let e = y[0][min(i, y[0].count)..<min(y[0].count, i + 1920)].reduce(Float(0)) { max($0, abs($1)) }
                hits.append((p.origin + c.start + o / spb, Double(e)))
            }
        }
        for h in Resolver.resolve(part, in: cx, rhythms: s.rhythms, feels: s.feels) { hits.append((p.origin + h.start, h.velocity)) }
        guard hits.count >= 4 else { return nil }
        let grid = 0.25
        let steps = max(1, Int((cx.bar / grid).rounded()))
        var off = [(sum: Double, n: Double)](repeating: (0, 0), count: steps)
        var loud = off
        let line = s.barStart(p.origin)
        for h in hits {
            let pos = (h.at - line) / grid
            let k = pos.rounded()
            let i = mod(Int(k), steps)
            off[i].sum += pos - k
            off[i].n += 1
            loud[i].sum += h.v
            loud[i].n += 1
        }
        let mean = loud.reduce(0) { $0 + $1.sum } / max(1, loud.reduce(0) { $0 + $1.n })
        /// A step nobody played takes after those in the same place of the other beats, or of the other pairs.
        func like(_ i: Int, _ v: [(sum: Double, n: Double)], _ or: Double) -> Double {
            if v[i].n > 0 { return v[i].sum / v[i].n }
            for every in [4, 2] {
                let q = v.indices.filter { $0 % every == i % every && v[$0].n > 0 }
                if !q.isEmpty { return q.reduce(0) { $0 + v[$1].sum / v[$1].n } / Double(q.count) }
            }
            return or
        }
        return Feel(
            name: n, tighten: 1, grid: grid, groove: (0..<steps).map { (like($0, off, 0) * 1000).rounded() / 1000 },
            accents: mean > 0 ? (0..<steps).map { (min(1.4, max(0.5, like($0, loud, mean) / mean)) * 100).rounded() / 100 } : [])
    }
}
