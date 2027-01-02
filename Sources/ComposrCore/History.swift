import CryptoKit
import Foundation

public struct Commit: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var parents: [String]
    public var date: Date
    public var message: String
    /// Content hash of the song snapshot. Identical songs share one object.
    public var object: String
}

/// Version history in the shape of git: snapshots, branches and a HEAD, over a song instead of files.
public struct History: Codable, Sendable {
    public private(set) var commits: [String: Commit] = [:]
    public private(set) var branches: [String: String] = [:]
    public private(set) var head = "main"
    /// Encoded songs by hash; stored as separate files, not in the history index.
    public var objects: [String: Data] = [:]

    enum CodingKeys: String, CodingKey { case commits, branches, head }
    public init() {}

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return e
    }()

    public var headCommit: Commit? { branches[head].flatMap { commits[$0] } }

    @discardableResult
    public mutating func commit(_ song: Song, message: String, date: Date = Date(), merging other: String? = nil) throws -> Commit {
        let data = try History.encoder.encode(song)
        let object = History.hash(data)
        let parents = [branches[head], other].compactMap { $0 }
        if other == nil, let h = headCommit, h.object == object { return h }
        objects[object] = data
        let id = History.hash(Data((parents.joined() + object + message + String(date.timeIntervalSince1970)).utf8))
        let c = Commit(id: id, parents: parents, date: date, message: message, object: object)
        commits[id] = c
        branches[head] = id
        return c
    }
    static func hash(_ d: Data) -> String { SHA256.hash(data: d).prefix(8).map { String(format: "%02x", $0) }.joined() }

    public func song(at id: String) throws -> Song {
        guard let c = commits[id], let d = objects[c.object] else { throw CocoaError(.fileNoSuchFile) }
        var song = try JSONDecoder().decode(Song.self, from: d)
        song.keepItsSound()
        song.repair()
        song.numberTakes()
        return song
    }
    public func isClean(_ song: Song) -> Bool {
        guard let h = headCommit, let d = try? History.encoder.encode(song) else { return false }
        return h.object == History.hash(d)
    }

    // MARK: Branches

    public mutating func branch(_ name: String, at commit: String? = nil) -> Bool {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, branches[n] == nil, let c = commit ?? branches[head], commits[c] != nil else { return false }
        branches[n] = c
        head = n
        return true
    }
    public mutating func checkout(_ name: String) throws -> Song {
        guard let c = branches[name] else { throw CocoaError(.fileNoSuchFile) }
        let s = try song(at: c)
        head = name
        return s
    }
    public mutating func rename(_ a: String, to b: String) -> Bool {
        guard let c = branches[a], branches[b] == nil, !b.isEmpty else { return false }
        branches[a] = nil
        branches[b] = c
        if head == a { head = b }
        return true
    }
    /// Removes the name only; its versions stay reachable from the log.
    public mutating func deleteBranch(_ name: String) -> Bool {
        guard name != head, branches[name] != nil else { return false }
        branches[name] = nil
        return true
    }
    /// Newest first, across all branches.
    public var log: [Commit] { commits.values.sorted { ($0.date, $0.id) > ($1.date, $1.id) } }
}

// MARK: - Comparing

public struct SongChange: Hashable, Identifiable, Sendable {
    public enum Kind: String, Sendable { case added, removed, changed }
    public var kind: Kind
    public var what: String
    public var detail: String
    public var track: ID?
    public var section: ID?
    public var id: String { "\(kind)\(what)\(detail)\(track ?? "")\(section ?? "")" }
}

public enum SongDiff {
    public static func changes(from a: Song, to b: Song) -> [SongChange] {
        var out: [SongChange] = []
        func add(_ k: SongChange.Kind, _ w: String, _ d: String = "", track: ID? = nil, section: ID? = nil) {
            out.append(SongChange(kind: k, what: w, detail: d, track: track, section: section))
        }
        if a.tempo != b.tempo { add(.changed, "Tempo", "\(fmt(a.tempo)) → \(fmt(b.tempo))") }
        if a.key != b.key { add(.changed, "Key", "\(a.key.name) → \(b.key.name)") }
        if a.meterTop != b.meterTop || a.meterBottom != b.meterBottom { add(.changed, "Meter", "\(a.meterTop)/\(a.meterBottom) → \(b.meterTop)/\(b.meterBottom)") }

        if a.tempoTrack != b.tempoTrack { add(.changed, "Tempo Changes", "\(a.tempoTrack?.count ?? 0) → \(b.tempoTrack?.count ?? 0)") }
        if a.keyTrack != b.keyTrack { add(.changed, "Key Changes", "\(a.keyTrack?.count ?? 0) → \(b.keyTrack?.count ?? 0)") }
        if a.meterTrack != b.meterTrack { add(.changed, "Time Signatures", "\(a.meterTrack?.count ?? 0) → \(b.meterTrack?.count ?? 0)") }
        if (a.lyrics ?? "") != (b.lyrics ?? "") { add(.changed, "Lyrics") }
        if (a.harmony ?? []) != (b.harmony ?? []) { add(.changed, "Chords") }
        if (a.markers ?? []) != (b.markers ?? []) {
            func names(_ s: Song) -> String { (s.markers ?? []).isEmpty ? "none" : s.markers!.map(\.name).joined(separator: ", ") }
            add(.changed, "Parts", names(a) == names(b) ? "moved" : "\(names(a)) → \(names(b))")
        }
        if a.tuning != b.tuning { add(.changed, "Concert Pitch") }
        // Songs made of tracks hold regions, the ones from before patterns.
        let piece = b.isTracked ? "region" : "pattern"

        for t in b.tracks {
            guard let o = a.track(t.id) else {
                add(.added, t.name, "track", track: t.id)
                continue
            }
            var d: [String] = []
            if o.sound != t.sound || o.layers != t.layers || o.noteEffects != t.noteEffects || o.low != t.low || o.high != t.high {
                d.append("sound")
            }
            if o.effects != t.effects { d.append("effects") }
            if o.volume != t.volume || o.pan != t.pan || o.sends != t.sends || o.mute != t.mute || o.solo != t.solo
                || o.soloPads != t.soloPads || o.output != t.output
            {
                d.append("mix")
            }
            if (o.automation ?? []) != (t.automation ?? []) { d.append("automation") }
            if o.guide != t.guide { d.append(t.guide == true ? "a guide melody" : "no guide melody") }
            if o.name != t.name { d.append("renamed from \(o.name)") }
            if !d.isEmpty { add(.changed, t.name, d.joined(separator: ", "), track: t.id) }
        }
        for t in a.tracks where b.track(t.id) == nil { add(.removed, t.name, "track", track: t.id) }

        let changedRhythms = Set(b.rhythms.filter { r in a.rhythm(r.id).map { $0 != r } ?? false }.map(\.id))
        let changedFeels = Set(b.feels.filter { f in a.feel(f.id).map { $0 != f } ?? false }.map(\.id))
        for s in b.sections {
            guard let o = a.section(s.id) else {
                add(.added, s.name, piece, section: s.id)
                continue
            }
            if o.name != s.name { add(.changed, s.name, "renamed from \(o.name)", section: s.id) }
            if o.tempo != s.tempo {
                add(.changed, s.name, "tempo \(o.tempo.map(fmt) ?? "as the song") → \(s.tempo.map(fmt) ?? "as the song")", section: s.id)
            }
            if o.chords != s.chords { add(.changed, s.name, "chords", section: s.id) }
            if o.bars != s.bars { add(.changed, s.name, "\(o.bars) → \(s.bars) bars", section: s.id) }
            for id in Set(o.parts.keys).union(s.parts.keys).sorted() {
                let name = (b.track(id) ?? a.track(id))?.name ?? "?"
                let pa = o.parts[id] ?? Part()
                let pb = s.parts[id] ?? Part()
                var fields = PartPatch(from: pa, to: pb).changedFields
                if pb.lanes.contains(where: { changedRhythms.contains($0.rhythm) }), !fields.contains("rhythm") { fields.append("rhythm") }
                if let f = pb.feel, changedFeels.contains(f), !fields.contains("feel") { fields.append("feel") }
                if !fields.isEmpty {
                    add(
                        pa.isEmpty ? .added : pb.isEmpty ? .removed : .changed, "\(s.name) · \(name)", fields.joined(separator: ", "),
                        track: id, section: s.id)
                }
            }
        }
        for s in a.sections where b.section(s.id) == nil { add(.removed, s.name, piece, section: s.id) }
        if a.arrangement != b.arrangement {
            add(
                .changed, "Playlist",
                a.arrangement.count == b.arrangement.count
                    ? "\(b.isTracked ? "regions" : "blocks") moved or changed"
                    : "\(a.arrangement.count) → \(b.arrangement.count) \(b.isTracked ? "regions" : "blocks")")
        }
        return out
    }
    static func fmt(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(format: "%.1f", d) }

    /// Copies one track, with everything it plays in every section, from another version.
    public static func take(track id: ID, from src: Song, into dst: Song) -> Song {
        var d = dst
        if let t = src.track(id) {
            if let i = d.trackIndex(id) {
                d.tracks[i] = t
            } else {
                d.tracks.insert(t, at: d.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? d.tracks.count)
            }
        } else {
            d.tracks.removeAll { $0.id == id }
        }
        if src.isTracked, d.isTracked {
            // Its regions are the track's own, so they come as a whole, each where it was.
            let mine = Set(d.sections.filter { $0.track == id }.map(\.id))
            d.sections.removeAll { mine.contains($0.id) }
            d.arrangement.removeAll { mine.contains($0.section) }
            for var s in src.sections where s.track == id {
                for (t, p) in s.parts { s.parts[t] = bring(p, from: src, into: &d) }
                d.sections.append(s)
                d.arrangement += src.arrangement.filter { $0.section == s.id }
            }
            for f in src.files where !d.files.contains(where: { $0.id == f.id }) { d.files.append(f) }
            return d
        }
        for i in d.sections.indices {
            guard let s = src.section(d.sections[i].id) else { continue }
            d.sections[i].parts[id] = s.parts[id].map { bring($0, from: src, into: &d) }
        }
        for i in d.arrangement.indices {
            guard let u = src.arrangement.first(where: { $0.id == d.arrangement[i].id }) else { continue }
            guard var q = u.variation.parts[id] else {
                d.arrangement[i].variation.parts[id] = nil
                continue
            }
            // A rhythm that has changed since comes along under a new id, or the block would play today's version of it.
            func own(_ r: ID) -> ID {
                guard var x = src.rhythm(r), d.rhythm(r) != x else { return r }
                if d.rhythm(r) != nil { x.id = newID() }
                d.rhythms.append(x)
                return x.id
            }
            for k in q.lanes.keys.sorted() { if let r = q.lanes[k]?.rhythm { q.lanes[k]?.rhythm = own(r) } }
            for k in q.added.indices { q.added[k].rhythm = own(q.added[k].rhythm) }
            d.arrangement[i].variation.parts[id] = q
            do {
                let p = q
                if let f = p.feel, d.feel(f) == nil, let x = src.feel(f) { d.feels.append(x) }
            }
        }
        for f in src.files where !d.files.contains(where: { $0.id == f.id }) { d.files.append(f) }
        return d
    }
    public static func take(section id: ID, from src: Song, into dst: Song) -> Song {
        var d = dst
        guard var s = src.section(id) else { return d }
        for (t, p) in s.parts {
            s.parts[t] = bring(p, from: src, into: &d)
            if d.track(t) == nil, let tr = src.track(t) {
                d.tracks.insert(tr, at: d.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? d.tracks.count)
            }
        }
        if let i = d.sectionIndex(id) { d.sections[i] = s } else { d.sections.append(s) }
        if src.isTracked, d.isTracked, !d.arrangement.contains(where: { $0.section == id }) {
            // It was deleted from the song, so it goes back where it lay.
            let back = src.arrangement.filter { $0.section == id }
            d.arrangement += back
            d.makeRoom(for: back.map(\.id))
        }
        for f in src.files where !d.files.contains(where: { $0.id == f.id }) { d.files.append(f) }
        return d
    }
    /// Shared rhythms and feels that differ between versions are copied under new ids, so other parts keep theirs.
    private static func bring(_ p: Part, from src: Song, into d: inout Song) -> Part {
        var p = p
        for i in p.lanes.indices {
            guard var r = src.rhythm(p.lanes[i].rhythm), d.rhythm(r.id) != r else { continue }
            if d.rhythm(r.id) != nil {
                if let same = d.rhythms.first(where: { $0.name == r.name && $0.hits == r.hits && $0.length == r.length }) {
                    p.lanes[i].rhythm = same.id
                    continue
                }
                r.id = newID()
            }
            d.rhythms.append(r)
            p.lanes[i].rhythm = r.id
        }
        if var f = src.feel(p.feel), d.feel(f.id) != f {
            if d.feel(f.id) != nil { f.id = newID() }
            d.feels.append(f)
            p.feel = f.id
        }
        return p
    }
}
