import ComposrCore
import Foundation

/// Puts the best lines of several takes together, as an engineer does after a session: every line from the take that sang it best, and cuts only where nobody sings.
public struct BestLines: Sendable {
    public struct Line: Sendable {
        /// Beats from the start of the recording.
        public var start: Double, end: Double
        public var take: ID, name: String
        /// How much of the time it's close to the note, before pitch correction, and the same for the take that was heard there.
        public var pitch: Double, was: Double
    }
    public var lines: [Line] = []
    /// Of how many takes.
    public var takes = 0

    private struct Heard {
        var take: Take
        /// Every 10 ms: how loud, against the loud moments of this take. Nil where it has nothing.
        var level: [Float?]
        var clear: [Float]
        var clip: [Bool]
        var notes: [(from: Double, to: Double, cents: Double, pitch: Double)]
    }
    static let step = 0.01
    /// - Parameter at: where the recording starts in the song, in beats.
    public init?(_ clip: AudioClip, at: Double, song: Song, store: AudioStore) {
        // What was layered on purpose goes on playing, and what was silenced stays silent.
        let all = clip.takes.filter { $0.hear == nil }
        guard all.count > 1, clip.backwards != true else { return nil }
        let spb = 60 / clip.tempo
        let n = Int(clip.length * spb / Self.step)
        guard n > 100 else { return nil }
        let key = song.key(at: at)
        let guide = song.guide.map { song.melody(on: $0.id) } ?? []
        var heard: [Heard] = []
        for t in all {
            guard let x = store.channels(t.file)?.first else { continue }
            let reach = clip.reach(of: t)
            let hop = Int(engineRate * Self.step)
            var hp = SVF()
            var lp = SVF()
            hp.set(1500, 0.7)
            lp.set(5000, 0.7)
            var level = [Float?](repeating: nil, count: n)
            var clear = [Float](repeating: -100, count: n)
            var over = [Bool](repeating: false, count: n)
            for i in 0..<n {
                let b = Double(i) * Self.step / spb
                let from = Int((t.offset + Double(i) * Self.step) * engineRate)
                guard b >= reach.lowerBound, b < reach.upperBound, from >= 0, from + hop <= x.count else { continue }
                var (s, c, run): (Float, Float, Int) = (0, 0, 0)
                for v in x[from..<(from + hop)] {
                    let y = lp.tick(hp.tick(v).hp).lp
                    s += v * v
                    c += y * y
                    run = abs(v) > 0.985 ? run + 1 : 0
                    if run > 2 { over[i] = true }
                }
                level[i] = 10 * log10(s / Float(hop) + 1e-10)
                clear[i] = 10 * log10(c / Float(hop) + 1e-10)
            }
            let l = level.compactMap { $0 }.sorted()
            guard l.count > 50 else { continue }
            let loud = l[l.count * 9 / 10]
            for i in 0..<n {
                clear[i] -= level[i] ?? 0
                level[i] = level[i].map { $0 - loud }
            }
            // Measured on this take alone, as it was sung.
            var one = clip
            one.takes = [t]
            one.comp = [CompSpan(start: 0, take: t.id)]
            one.timing = nil
            one.levels = nil
            let track = store.pitch(one)
            let h = Double(PitchTrack.hop) / engineRate
            let notes = VoiceAnalysis.notes(track).filter { $0.end - $0.start >= 0.13 }.compactMap { q -> (from: Double, to: Double, cents: Double, pitch: Double)? in
                let a = min(track.midi.count, max(0, Int(q.start / h)))
                let b = min(track.midi.count, Int(q.end / h))
                let f = Array(track.midi[a..<max(a, b)])
                guard !f.isEmpty else { return nil }
                let core = f[(f.count / 5)..<max(f.count / 5 + 1, f.count * 17 / 20)].filter { $0 > 0 }.sorted()
                guard !core.isEmpty else { return nil }
                let p = Double(core[core.count / 2])
                return (q.start, q.end, (p - Tuner.target(p, .key, key, nil)) * 100, p)
            }
            heard.append(Heard(take: t, level: level, clear: clear, clip: over, notes: notes))
        }
        guard heard.count > 1 else { return nil }
        takes = heard.count

        // A cut is possible where every take that's there is quiet, at the quietest place of that gap.
        func sings(_ h: Heard, _ i: Int) -> Bool { (h.level[i] ?? -100) > -27 }
        var cuts: [(at: Int, gap: Int)] = []
        var i = 0
        while i < n {
            guard !heard.contains(where: { sings($0, i) }) else {
                i += 1
                continue
            }
            let a = i
            while i < n, !heard.contains(where: { sings($0, i) }) { i += 1 }
            guard i - a >= 12, a > 0, i < n else { continue }
            let quiet = (a..<(i - 2)).min { p, q in
                func sum(_ k: Int) -> Float { heard.reduce(0) { o, h in o + (k..<(k + 3)).reduce(0) { $0 + pow(10, (h.level[$1] ?? -100) / 10) } } }
                return sum(p) < sum(q)
            }!
            cuts.append((quiet + 1, i - a))
        }
        // Lines shorter than a second and a bit belong to the one they're closest to. Taken word by word it sounds pieced together.
        var edges = [0] + cuts.map(\.at) + [n]
        let gap = Dictionary(cuts.map { ($0.at, $0.gap) }) { a, _ in a }
        while edges.count > 2, let k = (0..<(edges.count - 1)).filter({ edges[$0 + 1] - edges[$0] < 120 }).min(by: { edges[$0 + 1] - edges[$0] < edges[$1 + 1] - edges[$1] }) {
            let left = k > 0 ? gap[edges[k]] ?? 0 : .max
            let right = k + 1 < edges.count - 1 ? gap[edges[k + 1]] ?? 0 : .max
            edges.remove(at: left <= right ? k : k + 1)
        }
        let spans = zip(edges, edges.dropFirst()).map { ($0, $1) }

        func middle(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[v.count / 2] }
        func pitch(_ h: Heard, _ a: Int, _ b: Int) -> Double? {
            let q = h.notes.filter { ($0.from + $0.to) / 2 >= Double(a) * Self.step && ($0.from + $0.to) / 2 < Double(b) * Self.step }
            let w = q.reduce(0) { $0 + min(1, $1.to - $1.from) }
            guard w > 0.1 else { return nil }
            return q.reduce(0) { $0 + min(1, $1.to - $1.from) * max(0, min(1, (60 - abs($1.cents)) / 40)) } / w
        }
        /// How many notes of the guide melody were sung there, an octave lower or higher counting as well. Nil without one.
        func followed(_ h: Heard, _ a: Int, _ b: Int) -> Double? {
            let want = guide.filter { g in
                let t = (g.time - at) * spb / Self.step
                return t >= Double(a) && t < Double(b)
            }
            guard want.count > 2 else { return nil }
            let hit = want.filter { g in
                let t = (g.time - at) * spb
                let e = t + (g.length ?? 0.25) * spb
                return h.notes.contains { q in
                    let d = abs(q.pitch - Double(g.pitch)).truncatingRemainder(dividingBy: 12)
                    return q.from < e && q.to > t && min(d, 12 - d) < 0.7
                }
            }
            return Double(hit.count) / Double(want.count)
        }
        let scores = spans.map { a, b -> [Double] in
            let long = heard.map { h in Double((a..<b).filter { sings(h, $0) }.count) * Self.step }
            let usual = middle(long)
            let first = heard.map { h in (a..<b).first { sings(h, $0) }.map { Double($0) * Self.step } }
            let begin = middle(first.compactMap { $0 })
            let clear = heard.map { h -> Double in
                let on = (a..<b).filter { sings(h, $0) }
                return on.isEmpty ? -40 : Double(on.reduce(0) { $0 + h.clear[$1] }) / Double(on.count)
            }
            let typical = middle(clear)
            return heard.indices.map { k in
                let h = heard[k]
                guard usual > 0.25 else { return 0 }
                var s = 0.6 * (pitch(h, a, b) ?? 0.5)
                if let f = followed(h, a, b) { s += 0.4 * f }
                // A word that's missing can't be tuned back in.
                if long[k] < usual * 0.8 { s -= 1.5 * (1 - long[k] / usual) }
                if (a..<b).contains(where: { h.clip[$0] }) { s -= 0.4 }
                // Sung with more strength a voice has more between 1.5 and 5 kHz.
                s += 0.12 * max(-1, min(1, (clear[k] - typical) / 6))
                if heard.count > 2, let f = first[k] { s -= min(0.3, max(0, abs(f - begin) - 0.06) * 2) }
                // Whoever sings a line again had a reason.
                return s + 0.01 * Double(k)
            }
        }
        // As few changes as it takes: another take has to be clearly better.
        let change = 0.05
        var best = scores[0]
        var from: [[Int]] = []
        for s in scores.dropFirst() {
            let top = best.indices.max { best[$0] < best[$1] }!
            from.append(best.indices.map { best[$0] >= best[top] - change ? $0 : top })
            best = s.indices.map { max(best[$0], best[top] - change) + s[$0] }
        }
        var way = [best.indices.max { best[$0] < best[$1] }!]
        for f in from.reversed() { way.append(f[way.last!]) }
        way.reverse()

        func beat(_ i: Int) -> Double { i == n ? clip.length : Double(i) * Self.step / spb }
        for (k, (a, b)) in spans.enumerated() {
            let h = heard[way[k]]
            let mid = (beat(a) + beat(b)) / 2
            let now = clip.compRegions.last { $0.start <= mid }?.take.id
            let p = pitch(h, a, b) ?? 0
            let w = heard.first { $0.take.id == now }.flatMap { pitch($0, a, b) } ?? 0
            if var l = lines.last, l.take == h.take.id {
                let (x, y) = (l.end - l.start, beat(b) - beat(a))
                l.pitch = (l.pitch * x + p * y) / (x + y)
                l.was = (l.was * x + w * y) / (x + y)
                l.end = beat(b)
                lines[lines.count - 1] = l
            } else {
                lines.append(Line(start: beat(a), end: beat(b), take: h.take.id, name: h.take.name, pitch: p, was: w))
            }
        }
    }
    /// Whether anything else would be heard than now.
    public func changes(_ c: AudioClip) -> Bool {
        c.comp.map(\.take) != lines.map(\.take) || zip(c.comp, lines).contains { abs($0.start - $1.start) > 0.02 }
    }
    public func apply(to c: inout AudioClip) {
        guard !lines.isEmpty, lines.allSatisfy({ l in c.takes.contains { $0.id == l.take } }) else { return }
        c.comp = lines.map { CompSpan(start: $0.start, take: $0.take) }
    }
    /// "Best lines: 2 from Take 1, 3 from Take 3."
    public var said: String {
        var n: [(String, Int)] = []
        for l in lines {
            if let i = n.firstIndex(where: { $0.0 == l.name }) { n[i].1 += 1 } else { n.append((l.name, 1)) }
        }
        return n.count == 1 ? "\(n[0].0) is the best all the way through." : "Best lines: " + n.map { "\($0.1) from \($0.0)" }.joined(separator: ", ") + "."
    }
}
