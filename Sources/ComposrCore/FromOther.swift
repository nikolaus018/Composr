import Foundation

extension Song {
    /// Takes a track over from another song, with its sound, effects and level.
    /// - Parameter content: also what's on it, at the same bars. Its recordings then have to be copied: their ids are returned.
    /// - Returns: the new track, and the sound files it needs from the other song.
    @discardableResult public mutating func bring(track id: ID, from o: Song, content: Bool) -> (track: ID, files: [AudioFile])? {
        guard var t = o.track(id), t.kind != .master else { return nil }
        var need = Set<ID>()
        t.id = newID()
        let taken = Set(tracks.map { $0.name.lowercased() })
        let base = t.name
        var k = 2
        while taken.contains(t.name.lowercased()) {
            t.name = "\(base) \(k)"
            k += 1
        }
        // Sends and the output go to the bus of the same name here, or nowhere.
        func bus(_ b: ID) -> ID? { o.track(b).flatMap { x in buses.first { $0.name.lowercased() == x.name.lowercased() }?.id } }
        t.sends = t.sends.reduce(into: [:]) { d, s in if let b = bus(s.key) { d[b] = s.value } }
        t.preSends = t.preSends.map { Set($0.compactMap(bus)) }
        t.output = t.output.flatMap(bus)
        t.solo = false
        t.soloPads = nil
        t.group = nil
        t.automation = nil
        t.alternatives = nil
        t.alternative = nil
        t.locked = nil
        for i in t.effects.indices {
            t.effects[i].id = newID()
            // What it was keyed by isn't here.
            t.effects[i].sidechain = nil
        }
        t.layers = t.layers?.map {
            var l = $0
            l.id = newID()
            return l
        }
        for s in [t.sound].compactMap({ $0 }) + (t.layers ?? []).map(\.sound) {
            if let m = s.sampler { need.formUnion(m.files) }
            for f in (s.pads ?? [:]).values { need.insert(f) }
        }
        let new = t.id
        tracks.insert(t, at: tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? tracks.count)
        if content, isTracked, o.isTracked {
            var made: [ID: ID] = [:]
            for p in o.regions(on: id) {
                guard let x = o.section(p.use.section), let q = x.parts[id] else { continue }
                if made[x.id] == nil {
                    var y = x
                    y.id = newID()
                    y.track = new
                    var part = q
                    for i in part.lanes.indices {
                        guard var r = o.rhythm(part.lanes[i].rhythm) else { continue }
                        r.id = newID()
                        rhythms.append(r)
                        part.lanes[i].rhythm = r.id
                    }
                    if let f = part.feel, feel(f) == nil, let y = o.feel(f) { feels.append(y) }
                    for i in part.clips.indices {
                        part.clips[i].id = newID()
                        for f in part.clips[i].takes.map(\.file) { need.insert(f) }
                    }
                    y.parts = [new: part]
                    sections.append(y)
                    made[x.id] = y.id
                }
                var u = SectionUse(section: made[x.id]!, at: p.use.at)
                u.span = p.use.span
                u.skip = p.use.skip
                u.muted = p.use.muted
                u.variation.transpose = p.use.variation.transpose
                arrangement.append(u)
            }
        }
        let f = o.files.filter { need.contains($0.id) }
        for x in f where !files.contains(where: { $0.id == x.id }) { files.append(x) }
        return (new, f)
    }
    /// Every sound file the song plays from.
    public var usedFiles: Set<ID> {
        var u = Set<ID>()
        func own(_ s: Sound?) {
            if let m = s?.sampler { u.formUnion(m.files) }
            for f in (s?.pads ?? [:]).values { u.insert(f) }
        }
        for t in tracks {
            own(t.sound)
            for l in t.layers ?? [] { own(l.sound) }
            for a in t.alternatives ?? [] { u.formUnion(a.files) }
        }
        for s in sections { for p in s.parts.values { for c in p.clips { for t in c.takes { u.insert(t.file) } } } }
        for a in arrangement { for p in a.variation.parts.values { for c in p.clips { for t in c.takes { u.insert(t.file) } } } }
        return u
    }
}
