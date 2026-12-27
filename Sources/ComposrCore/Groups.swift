import Foundation

/// Tracks whose faders, mutes and solos move together.
extension Song {
    /// Names of the groups in this song, in the order of their first tracks.
    public var groups: [String] { tracks.compactMap(\.group).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    /// Shows a group as one row, or all its tracks again.
    public mutating func fold(_ g: String, _ on: Bool) {
        var f = (folded ?? []).filter { $0 != g && groups.contains($0) }
        if on, groups.contains(g) { f.append(g) }
        folded = f.isEmpty ? nil : f
    }
    public mutating func rename(group g: String, to n: String) {
        guard !n.isEmpty, n != g else { return }
        for i in tracks.indices where tracks[i].group == g { tracks[i].group = n }
        folded = folded.map { f in f.map { $0 == g ? n : $0 } }
    }
    /// The other tracks of a track's group.
    public func linked(to id: ID) -> [ID] {
        guard let g = track(id)?.group else { return [] }
        return tracks.filter { $0.group == g && $0.id != id }.map(\.id)
    }
    /// Where a grouped fader goes when another one moves: by as many dB, and all the way down with it.
    public static func along(_ v: Double, with now: Double, from was: Double) -> Double {
        if now <= -59.5 { return -60 }
        if was <= -59.5 { return v <= -59.5 ? now : v }
        return v <= -59.5 ? v : min(12, max(-60, v + now - was))
    }
    /// Takes the rest of a group along after one of its tracks was changed.
    /// - Parameter base: the song when the fader was taken hold of, so that nothing gets lost at the ends of the scale.
    public mutating func follow(_ id: ID, from base: Song) {
        guard let t = track(id), let g = t.group, let was = base.track(id) else { return }
        for i in tracks.indices where tracks[i].group == g && tracks[i].id != id {
            guard let o = base.track(tracks[i].id) else { continue }
            if t.volume != was.volume { tracks[i].volume = Song.along(o.volume, with: t.volume, from: was.volume) }
            if t.mute != was.mute { tracks[i].mute = t.mute }
            if t.solo != was.solo {
                tracks[i].solo = t.solo
                tracks[i].soloPads = nil
            }
        }
    }
}
