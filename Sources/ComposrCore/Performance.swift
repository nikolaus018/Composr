import Foundation

/// Playing the parts of a song in any order and any mix, one bar at a time decided while it plays.
/// Every named part is a scene. What a track plays in it can also be started alone, over any other scene.
public struct Performance: Sendable, Equatable {
    /// A track playing one part round and round, from a beat on until another.
    public struct Turn: Sendable, Equatable, Identifiable {
        public var id: ID, track: ID
        /// The part it plays, or nil while it rests.
        public var part: ID?
        public var from: Double, to: Double?
        /// Started together with the whole part.
        public var whole: Bool
    }
    public private(set) var turns: [Turn] = []
    public init() {}
    public var isEmpty: Bool { turns.allSatisfy { $0.part == nil } }

    /// What a track plays at a beat, and what it goes on with next.
    public func now(_ t: ID, at b: Double) -> Turn? {
        turns.last { $0.track == t && $0.from <= b + 1e-6 && ($0.to ?? .infinity) > b + 1e-6 }
    }
    public func next(_ t: ID, at b: Double) -> Turn? { turns.last { $0.track == t && $0.from > b + 1e-6 } }

    /// From this beat on a track plays another part, or rests. Asked twice before it's time, the last wish counts.
    public mutating func start(_ part: ID?, on t: ID, at b: Double, whole: Bool = false) {
        turns.removeAll { $0.track == t && $0.from >= b - 1e-6 }
        for i in turns.indices where turns[i].track == t && (turns[i].to ?? .infinity) > b { turns[i].to = b }
        if part != nil || turns.contains(where: { $0.track == t }) {
            turns.append(Turn(id: newID(), track: t, part: part, from: b, to: nil, whole: whole))
        }
    }
    public mutating func end(at b: Double) {
        turns.removeAll { $0.from >= b - 1e-6 }
        for i in turns.indices where (turns[i].to ?? .infinity) > b { turns[i].to = b }
    }
}

extension Song {
    /// The regions a track has in a part, cut to it.
    func cell(_ t: ID, _ m: Marker) -> [(region: Placed, from: Double, to: Double)] {
        regions(on: t).compactMap { p in
            let a = max(p.start, m.at)
            let b = min(p.end, m.end)
            return b - a > 0.01 && p.use.muted != true ? (p, a, b) : nil
        }
    }
    public func plays(_ t: ID, in m: Marker) -> Bool { !cell(t, m).isEmpty }

    /// The song a performance makes: the same regions, linked, at the places where they were heard.
    /// - Parameter end: how far it's written out; what still goes round is cut there.
    public func performed(_ p: Performance, until end: Double) -> Song {
        var s = self
        s.arrangement = []
        s.markers = nil
        s.end = nil
        // One tempo, key and time signature: the ones the song begins with. Changes belong to places the performance doesn't have.
        s.tempoTrack = nil
        s.keyTrack = nil
        s.meterTrack = nil
        s.harmony = nil
        let parts = Dictionary((markers ?? []).map { ($0.id, $0) }) { a, _ in a }
        for i in s.tracks.indices { s.tracks[i].automation = nil }
        for t in p.turns {
            guard let m = t.part.flatMap({ parts[$0] }), let i = trackIndex(t.track), m.length > 0.01 else { continue }
            let stop = min(end, t.to ?? end)
            let mine = cell(t.track, m)
            var round = 0
            while t.from + Double(round) * m.length < stop - 0.01 {
                let at = t.from + Double(round) * m.length
                for (r, a, b) in mine {
                    let from = at + a - m.at
                    let to = min(stop, at + b - m.at)
                    guard to - from > 0.01 else { continue }
                    var u = r.use
                    u.id = "\(t.id)-\(round)-\(r.use.id)"
                    u.at = from
                    u.span = to - from
                    let k = r.natural > 0 ? (r.skip + a - r.start).truncatingRemainder(dividingBy: r.natural) : 0
                    u.skip = k > 1e-6 ? k : nil
                    s.arrangement.append(u)
                }
                for l in tracks[i].automation ?? [] {
                    // The curve inside the part, and where it stood when the part began.
                    var pts = l.points.filter { $0.beat > m.at + 1e-6 && $0.beat < m.end - 1e-6 && at + $0.beat - m.at < stop }
                    guard let first = l.value(at: m.at) else { continue }
                    for k in pts.indices { pts[k].beat += at - m.at }
                    pts.insert(AutomationPoint(at, first), at: 0)
                    if let k = s.tracks[i].automation?.firstIndex(where: { $0.target == l.target }) {
                        s.tracks[i].automation![k].points += pts
                    } else {
                        var n = l
                        n.points = pts
                        s.tracks[i].automation = (s.tracks[i].automation ?? []) + [n]
                    }
                }
                round += 1
            }
        }
        // Names and chords come from what was started as a whole, in the order it was.
        var scenes: [(part: Marker, from: Double)] = []
        for t in p.turns.sorted(by: { $0.from < $1.from }) where t.whole {
            guard let m = t.part.flatMap({ parts[$0] }), t.from < end - 0.01, scenes.last.map({ $0.from != t.from }) ?? true else {
                continue
            }
            scenes.append((m, t.from))
        }
        if scenes.isEmpty, let t = p.turns.first(where: { $0.part != nil }), let m = t.part.flatMap({ parts[$0] }) {
            scenes = [(m, t.from)]
        }
        var names: [Marker] = []
        var chords: [ChordEvent] = []
        for (k, x) in scenes.enumerated() {
            let to = k + 1 < scenes.count ? scenes[k + 1].from : end
            names.append(Marker(name: x.part.name, at: x.from, length: to - x.from, color: x.part.color))
            var at = x.from
            while at < to - 0.01 {
                for c in self.chords(from: x.part.at, to: x.part.end) where at + c.beat < to - 0.01 {
                    var n = c
                    n.beat = at + c.beat
                    chords.append(n)
                }
                at += x.part.length
            }
        }
        s.markers = names.isEmpty ? nil : names
        s.harmony = chords.isEmpty ? nil : chords
        return s
    }
}
