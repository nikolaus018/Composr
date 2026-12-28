import Foundation

/// Another go at one track: other regions and other automation, on the same sound and effects.
public struct TrackAlternative: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    public var name: String
    /// What's on it while another one plays. The one that's playing keeps its music in the song itself, so these are empty.
    public var uses: [SectionUse] = []
    public var sections: [Section] = []
    public var rhythms: [Rhythm] = []
    public var feels: [Feel] = []
    public var automation: [AutomationLane]?
    public init(id: ID = newID(), name: String) {
        self.id = id
        self.name = name
    }
    var files: [ID] { sections.flatMap { $0.parts.values.flatMap(\.clips) }.flatMap { $0.takes.map(\.file) } }
}

extension Song {
    /// The alternatives of a track in their order, the one that's playing included. One track without any has none.
    public func alternatives(of t: ID) -> [TrackAlternative] { track(t)?.alternatives ?? [] }

    /// Takes a track's music out of the song.
    private mutating func lift(_ t: ID, into a: inout TrackAlternative) {
        let mine = sections.filter { $0.track == t }
        let ids = Set(mine.map(\.id))
        let lanes = Set(mine.flatMap { $0.parts.values.flatMap { $0.lanes.map(\.rhythm) } })
        let used = Set(mine.flatMap { $0.parts.values.compactMap(\.feel) })
        a.sections = mine
        a.uses = arrangement.filter { ids.contains($0.section) }
        a.rhythms = rhythms.filter { lanes.contains($0.id) }
        a.feels = feels.filter { used.contains($0.id) }
        guard let i = trackIndex(t) else { return }
        a.automation = tracks[i].automation
    }
    /// Puts it back. Whatever has the same name in the song by now, but isn't the same, gets a new one.
    private mutating func lay(_ a: TrackAlternative, on t: ID) {
        sections.removeAll { $0.track == t }
        let left = Set(sections.map(\.id))
        arrangement.removeAll { !left.contains($0.section) }
        var beats: [ID: ID] = [:]
        for var r in a.rhythms {
            if let there = rhythm(r.id) {
                if there == r { continue }
                beats[r.id] = newID()
                r.id = beats[r.id]!
            }
            rhythms.append(r)
        }
        for f in a.feels where feel(f.id) == nil { feels.append(f) }
        var names: [ID: ID] = [:]
        for var x in a.sections {
            if left.contains(x.id) {
                names[x.id] = newID()
                x.id = names[x.id]!
            }
            x.track = t
            for k in x.parts.keys {
                for l in x.parts[k]!.lanes.indices { if let n = beats[x.parts[k]!.lanes[l].rhythm] { x.parts[k]!.lanes[l].rhythm = n } }
            }
            sections.append(x)
        }
        let placed = Set(arrangement.map(\.id))
        for var u in a.uses {
            if placed.contains(u.id) { u.id = newID() }
            u.section = names[u.section] ?? u.section
            arrangement.append(u)
        }
        if let i = trackIndex(t) { tracks[i].automation = a.automation }
    }
    /// Starts another alternative and switches to it: empty, or with the same music to change.
    @discardableResult public mutating func addAlternative(to t: ID, copy: Bool, name: String? = nil) -> ID? {
        guard isTracked, let i = trackIndex(t), tracks[i].kind != .master, tracks[i].kind != .bus else { return nil }
        var l = tracks[i].alternatives ?? []
        if l.isEmpty { l = [TrackAlternative(name: "A")] }
        let at = l.firstIndex { $0.id == tracks[i].alternative } ?? 0
        let taken = Set(l.map(\.name))
        let next = (0..<26).map { String(UnicodeScalar(UInt8(65 + $0))) }.first { !taken.contains($0) } ?? "\(l.count + 1)"
        let new = TrackAlternative(name: name ?? next)
        lift(t, into: &l[at])
        if !copy { lay(new, on: t) }
        l.insert(new, at: at + 1)
        tracks[i].alternatives = l
        tracks[i].alternative = new.id
        return new.id
    }
    /// Plays another alternative. The one that was playing is kept as it is now.
    @discardableResult public mutating func switchAlternative(of t: ID, to id: ID) -> Bool {
        guard let i = trackIndex(t), var l = tracks[i].alternatives, let to = l.firstIndex(where: { $0.id == id }) else { return false }
        let at = l.firstIndex { $0.id == tracks[i].alternative } ?? 0
        guard at != to else { return true }
        lift(t, into: &l[at])
        lay(l[to], on: t)
        // Kept in one place only.
        l[to] = TrackAlternative(id: id, name: l[to].name)
        tracks[i].alternatives = l
        tracks[i].alternative = id
        return true
    }
    public mutating func renameAlternative(of t: ID, _ id: ID, to n: String) {
        guard let i = trackIndex(t), let k = tracks[i].alternatives?.firstIndex(where: { $0.id == id }), !n.isEmpty else { return }
        tracks[i].alternatives![k].name = n
    }
    /// Throws one away. When it's the one playing, its neighbor plays instead.
    public mutating func deleteAlternative(of t: ID, _ id: ID) {
        guard let i = trackIndex(t), let l = tracks[i].alternatives, l.count > 1, let k = l.firstIndex(where: { $0.id == id }) else {
            return
        }
        if tracks[i].alternative == id { switchAlternative(of: t, to: l[k > 0 ? k - 1 : 1].id) }
        tracks[i].alternatives!.removeAll { $0.id == id }
        if tracks[i].alternatives!.count == 1 {
            tracks[i].alternatives = nil
            tracks[i].alternative = nil
        }
    }
    /// What happens to the time of the song happens to the versions of a track that aren't playing as well. Left behind, they'd come in at the wrong bar when they're switched to.
    mutating func inAlternatives(_ f: (inout Song) -> Void) {
        for i in tracks.indices {
            for k in (tracks[i].alternatives ?? []).indices {
                let a = tracks[i].alternatives![k]
                guard a.id != tracks[i].alternative, !a.uses.isEmpty || a.automation?.isEmpty == false else { continue }
                // The version alone on its track, in this song's bars.
                var s = self
                var t = tracks[i]
                t.alternatives = nil
                t.alternative = nil
                t.automation = a.automation
                s.tracks = [t] + tracks.filter { $0.kind == .master }
                (s.sections, s.arrangement, s.rhythms, s.feels) = (a.sections, a.uses, a.rhythms, a.feels)
                (s.lyrics, s.harmony) = (nil, nil)
                f(&s)
                var b = a
                (b.sections, b.uses, b.rhythms, b.feels, b.automation) = (s.sections, s.arrangement, s.rhythms, s.feels, s.tracks[0].automation)
                tracks[i].alternatives![k] = b
            }
        }
    }
}
