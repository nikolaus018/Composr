import Foundation

extension Song {
    /// Every drum that's written somewhere on a kit, by its track: "Drums: Kick".
    public func drumsPlayed(besides t: ID? = nil) -> [(tag: String, name: String, track: ID, pad: Int)] {
        tracks.filter { $0.kind == .drums && $0.id != t && $0.sound?.sampler == nil }.flatMap {
            d -> [(tag: String, name: String, track: ID, pad: Int)] in
            var seen: [Int: String] = [:]
            for x in sections {
                for l in x.parts[d.id]?.lanes ?? [] { if let p = l.steps.first?.notes.first?.pitch, seen[p] == nil { seen[p] = l.name } }
            }
            return seen.sorted { $0.key < $1.key }.map { ("\(d.id)|\($0.key)", "\(d.name): \($0.value)", d.id, $0.key) }
        }
    }
    /// Moves one drum of a kit to a track of its own, everywhere in the song, so it can have its own effects and fader.
    /// It keeps the kit's sound, level, effects and steps. Rows that play other drums too stay where they are.
    /// - Returns: the new track, or nil when nothing plays that drum.
    @discardableResult public mutating func ownTrack(forDrum pitch: Int, of t: ID, name: String) -> ID? {
        guard isTracked, let i = trackIndex(t), tracks[i].kind == .drums else { return nil }
        func isIt(_ l: Lane) -> Bool { !l.steps.isEmpty && l.steps.allSatisfy { $0.notes.map(\.pitch) == [pitch] } }
        let from = sections.indices.filter { sections[$0].track == t && sections[$0].parts[t]?.lanes.contains(where: isIt) == true }
        guard !from.isEmpty else { return nil }
        var new = tracks[i]
        new.id = newID()
        let taken = Set(tracks.map { $0.name.lowercased() })
        new.name = taken.contains(name.lowercased()) ? "\(name) (\(tracks[i].name))" : name
        new.alternatives = nil
        new.alternative = nil
        new.soloPads = nil
        for k in new.effects.indices { new.effects[k].id = newID() }
        tracks.insert(new, at: i + 1)
        var made: [ID: ID] = [:]
        for s in from {
            var x = sections[s]
            var p = x.parts[t]!
            p.lanes = p.lanes.filter(isIt)
            sections[s].parts[t]!.lanes.removeAll(where: isIt)
            x.id = newID()
            x.track = new.id
            x.parts = [new.id: p]
            made[sections[s].id] = x.id
            sections.append(x)
        }
        for u in arrangement {
            guard let x = made[u.section] else { continue }
            var v = u
            v.id = newID()
            v.section = x
            arrangement.append(v)
        }
        return new.id
    }
}
