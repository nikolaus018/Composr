import Foundation

/// A note as it appears on the grid, free of repeats: what you see is what you can move.
public struct GridNote: Hashable, Sendable {
    public var lane: ID
    /// Where it was put or played, in beats from the section start.
    public var time: Double
    /// Written pitch, before any block transpose.
    public var pitch: Int
    public var velocity: Double
    /// Chosen by hand; nil lets the part's length setting decide.
    public var length: Double?
    /// How long the key was held, for "as played".
    public var held: Double?
    /// Put exactly here on purpose, so tightening leaves it alone.
    public var exact: Bool
    /// Written but silent.
    public var muted = false
    /// The syllable that's sung on it.
    public var lyric: String?
    public init(lane: ID, time: Double, pitch: Int, velocity: Double = 0.8, length: Double? = nil, held: Double? = nil, exact: Bool = false,
        lyric: String? = nil
    ) {
        self.lyric = lyric
        self.lane = lane
        self.time = time
        self.pitch = pitch
        self.velocity = velocity
        self.length = length
        self.held = held
        self.exact = exact
    }
}
public struct NoteKey: Hashable, Sendable {
    public var lane: ID, at: Int, pitch: Int
    public init(_ n: GridNote) {
        lane = n.lane
        at = Int((n.time * 960).rounded())
        pitch = n.pitch
    }
}

/// Lets a part be edited note by note. Repeating rhythms and chord-driven lines are written out only when something is changed.
public enum NoteEdit {
    public static func notes(_ part: Part, in cx: SectionContext, rhythms: [Rhythm]) -> [GridNote] {
        var c = cx
        c.transpose = 0
        var out: [GridNote] = []
        for lane in part.lanes {
            guard let r = rhythms.first(where: { $0.id == lane.rhythm }) else { continue }
            var l = lane
            l.muted = false
            let occ = Dictionary(uniqueKeysWithValues: Resolver.occurrences(r, length: cx.length).map { ($0.ordinal, $0.hit) })
            for n in Resolver.resolve(l, rhythm: r, feel: Feel(name: "", tighten: 0), in: c) {
                let chosen =
                    lane.source == .written && !lane.steps.isEmpty
                    ? lane.steps[n.step % lane.steps.count].notes.first { $0.length != nil }?.length : nil
                var g = GridNote(
                    lane: lane.id, time: n.start, pitch: n.pitch, velocity: min(1, n.velocity / max(0.05, lane.velocity)),
                    length: lane.tweaks[n.ordinal]?.length ?? (chosen != nil ? n.length : nil), held: occ[n.ordinal]?.length,
                    exact: occ[n.ordinal]?.exact == true)
                g.muted = n.muted
                g.lyric = n.lyric
                out.append(g)
            }
        }
        return out.sorted { ($0.time, $0.pitch) < ($1.time, $1.pitch) }
    }

    /// Where each note sits and how long it lasts, tightened but without swing and drift, so a picture of it stays readable.
    public static func spans(_ notes: [GridNote], _ part: Part, in cx: SectionContext, rhythms: [Rhythm], feels: [Feel]) -> [NoteKey: (
        start: Double, length: Double
    )] {
        var p = part
        var c = cx
        c.transpose = 0
        p.muted = false
        p.push = 0
        for i in p.lanes.indices { p.lanes[i].muted = false }
        var f = feels.first { $0.id == p.feel } ?? Feel(name: "")
        f.swing = 50
        f.push = 0
        f.human = 0
        f.groove = []
        f.accents = []
        p.feel = f.id
        var left = Dictionary(grouping: Resolver.resolve(p, in: c, rhythms: rhythms, feels: [f], silent: true)) { "\($0.lane)|\($0.pitch)" }
        var o: [NoteKey: (start: Double, length: Double)] = [:]
        for n in notes {
            let k = "\(n.lane)|\(n.pitch)"
            guard let i = left[k]?.indices.min(by: { abs(left[k]![$0].start - n.time) < abs(left[k]![$1].start - n.time) }) else {
                continue
            }
            let x = left[k]!.remove(at: i)
            o[NoteKey(n)] = (x.start, x.length)
        }
        return o
    }
    /// The notes with the lengths they really have, so changing one never changes another.
    public static func solid(_ part: Part, in cx: SectionContext, rhythms: [Rhythm], feels: [Feel]) -> [GridNote] {
        let n = notes(part, in: cx, rhythms: rhythms)
        let s = spans(n, part, in: cx, rhythms: rhythms, feels: feels)
        return n.map {
            var x = $0
            if x.length == nil { x.length = s[NoteKey(x)]?.length }
            return x
        }
    }

    /// Puts edited notes back into a lane, as one step per moment and one rhythm the length of the section.
    public static func write(_ notes: [GridNote], to lane: Lane, in cx: SectionContext, grid: Double, name: String? = nil) -> (Lane, Rhythm)
    {
        var l = lane
        let mine = notes.filter { $0.lane == lane.id && $0.time < cx.length - 0.001 }.sorted { ($0.time, $0.pitch) < ($1.time, $1.pitch) }
        var steps: [NoteStep] = []
        var hits: [Hit] = []
        var i = 0
        while i < mine.count {
            let t = max(0, mine[i].time)
            var g: [GridNote] = []
            while i < mine.count, mine[i].time - t < 0.07, !g.contains(where: { $0.pitch == mine[i].pitch }) {
                g.append(mine[i])
                i += 1
            }
            let top = max(0.02, g.map(\.velocity).max()!)
            let nominal = (t / 0.25).rounded() * 0.25
            var s = NoteStep([], over: cx.chord(at: min(nominal, cx.length - 0.01)))
            s.notes = g.sorted { $0.pitch < $1.pitch }.map {
                var n = StepNote($0.pitch, offset: max(0, $0.time - t), velocity: $0.velocity / top, length: $0.length)
                n.muted = $0.muted ? true : nil
                n.lyric = $0.lyric
                return n
            }
            steps.append(s)
            hits.append(Hit(t, velocity: top, length: g.compactMap(\.held).max(), exact: g[0].exact ? true : nil))
        }
        // From here on these are the notes, whatever the chords are called later.
        l.source = .written
        l.steps = steps
        l.restart = .flow
        l.tweaks = [:]
        l.follow = .off
        let r = Rhythm(name: name ?? lane.name, length: cx.length, grid: grid, hits: hits)
        l.rhythm = r.id
        return (l, r)
    }
}

// MARK: - Listening to what was played

public enum Listen {
    /// The key that fits a set of notes best (Krumhansl–Kessler profiles, weighted by how long each note sounds).
    public static func key(_ notes: [PlayedNote]) -> Key? {
        var w = [Double](repeating: 0, count: 12)
        for n in notes { w[mod(n.pitch, 12)] += min(2, n.length) * (0.5 + n.velocity) }
        guard w.filter({ $0 > 0 }).count >= 4 else { return nil }
        if let low = notes.min(by: { $0.start < $1.start }) { w[mod(low.pitch, 12)] *= 1.15 }
        let maj = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
        let min_ = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
        func corr(_ p: [Double], _ t: Int) -> Double {
            let mw = w.reduce(0, +) / 12
            let mp = p.reduce(0, +) / 12
            var a = 0.0
            var b = 0.0
            var c = 0.0
            for i in 0..<12 {
                let x = w[mod(i + t, 12)] - mw
                let y = p[i] - mp
                a += x * y
                b += x * x
                c += y * y
            }
            return a / max(1e-9, (b * c).squareRoot())
        }
        return (0..<12).flatMap { t in [(Key(t, .major), corr(maj, t)), (Key(t, .minor), corr(min_, t))] }.max { $0.1 < $1.1 }!.0
    }

    static let shapes: [(String, Double)] = [
        ("", 0), ("m", 0), ("7", 0.12), ("maj7", 0.12), ("m7", 0.1), ("sus4", 0.14), ("sus2", 0.16), ("dim", 0.12), ("m7b5", 0.18),
        ("aug", 0.22), ("9", 0.24), ("maj9", 0.24), ("m9", 0.22), ("add9", 0.2), ("6", 0.22), ("5", 0.2),
    ]
    /// Reads a chord per bar, or two where the harmony clearly changes halfway.
    public static func chords(_ notes: [PlayedNote], length: Double, bar: Double, key: Key) -> [ChordEvent] {
        func best(_ a: Double, _ b: Double) -> (Chord, Double)? {
            var w = [Double](repeating: 0, count: 12)
            var low = 999
            var lowW = 0.0
            for n in notes {
                // Early downbeats belong to the bar they lead into.
                let s = n.start + 0.12
                let e = n.start + max(0.25, n.length)
                let o = min(e, b) - max(s, a)
                guard o > 0.05, s < b - 0.05 else { continue }
                w[mod(n.pitch, 12)] += min(o, bar) * (0.4 + n.velocity)
                if n.pitch < low { low = n.pitch }
            }
            let sum = w.reduce(0, +)
            guard sum > 0.2 else { return nil }
            for n in notes where n.pitch == low && n.start < b && n.start + n.length > a { lowW += 1 }
            let diatonic = Set(key.scale.steps.map { mod($0 + key.tonic, 12) })
            var top: (Chord, Double)?
            for r in 0..<12 {
                for (q, cost) in shapes {
                    let c = Chord(root: r, suffix: q)
                    let pcs = c.pitchClasses
                    let inside = pcs.reduce(0) { $0 + w[$1] } / sum
                    let missing = pcs.filter { w[$0] < sum * 0.03 }.count
                    var s = inside * 1.2 - (1 - inside) * 0.8 - Double(missing) * 0.17 - cost
                    if mod(low, 12) == r { s += 0.28 } else if pcs.contains(mod(low, 12)) { s += 0.05 }
                    s += Double(pcs.filter { diatonic.contains($0) }.count) / Double(pcs.count) * 0.12
                    if top == nil || s > top!.1 { top = (c, s) }
                }
            }
            if var t = top {
                if mod(low, 12) != t.0.root, t.0.pitchClasses.contains(mod(low, 12)) { t.0.bass = mod(low, 12) }
                return t
            }
            return nil
        }
        var out: [ChordEvent] = []
        var at = 0.0
        while at < length - 0.01 {
            let end = min(length, at + bar)
            let mid = at + bar / 2
            if let whole = best(at, end) {
                if end - at > bar * 0.9, let a = best(at, mid), let b = best(mid, end), a.0.root != b.0.root,
                    (a.1 + b.1) / 2 > whole.1 + 0.16
                {
                    out += [ChordEvent(beat: at, chord: a.0), ChordEvent(beat: mid, chord: b.0)]
                } else {
                    out.append(ChordEvent(beat: at, chord: whole.0))
                }
            }
            at = end
        }
        return out.enumerated().filter { i, c in i == 0 || out[i - 1].chord != c.chord }.map(\.1)
    }
    /// Whole bars that hold everything played, ignoring a final note that just touches the next bar.
    public static func bars(_ notes: [PlayedNote], bar: Double) -> Int {
        guard let last = notes.map(\.start).max() else { return 4 }
        let n = Int((last / bar + 1 - 0.1).rounded(.down))
        let b = max(1, last - Double(n) * bar > 0 ? n + 1 : n)
        // One stray bar past a round number is usually the final chord ringing into silence; keep it, but never leave 3, 5 or 7 where 4 or 8 was meant.
        for r in [1, 2, 4, 8, 16, 32] where b <= r { return Double(b) >= Double(r) * 0.74 ? r : b }
        return b
    }
}

extension NoteEdit {
    /// The same rhythm written out, or cut, to a length.
    public static func repeated(_ r: Rhythm, to n: Double) -> Rhythm {
        guard abs(r.length - n) > 0.001, r.length > 0.01 else { return r }
        var o = r
        var k = 0.0
        o.hits = []
        o.length = n
        while k * r.length < n - 0.001 {
            o.hits += r.hits.map {
                var h = $0
                h.time += k * r.length
                return h
            }.filter { $0.time < n - 0.001 }
            k += 1
        }
        return o
    }
}
