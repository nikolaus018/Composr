import Foundation
import ComposrCore
import ComposrEngine

/// Where an edit lands: a section everywhere it plays, or just one of its appearances.
public struct Place: Hashable, Sendable { public var section: ID, use: ID?; public init(_ s: ID, use: ID? = nil) { section = s; self.use = use } }

/// What the musician has in front of them. Names left out of a request fall back to this.
public struct Focus: Sendable {
    public var track: ID?, section: ID?, use: ID?, onlyHere = false, picked: [GridNote] = []
    public var playing = false, looping = true, beat = 0.0
    public init(track: ID? = nil, section: ID? = nil, use: ID? = nil) { self.track = track; self.section = section; self.use = use }
}

extension Song {
    public func part(_ t: ID, _ p: Place) -> Part? { seen(p)?.parts[t] }
    /// The section as it plays there.
    public func seen(_ p: Place) -> Section? { if let u = p.use, let x = arrangement.first(where: { $0.id == u }) { return effective(x) }; return section(p.section) }
    public func context(_ p: Place) -> SectionContext? { seen(p).map { SectionContext(song: self, section: $0) } }
    public mutating func editPart(_ t: ID, _ at: Place, _ f: (inout Part, inout Song) throws -> Void) rethrows {
        guard let si = sectionIndex(at.section) else { return }
        if let u = at.use, let ui = arrangement.firstIndex(where: { $0.id == u }) {
            let base = sections[si].parts[t]; var p = effective(arrangement[ui])?.parts[t] ?? Part(feel: "straight"), s = self
            try f(&p, &s); s.arrangement[ui].variation.setPart(t, base: base, edited: p); self = s
        } else { var p = sections[si].parts[t] ?? Part(feel: "straight"), s = self; try f(&p, &s); s.sections[si].parts[t] = p.isEmpty ? nil : p; self = s }
    }
    public var parts: [Track] { tracks.filter { $0.kind != .bus && $0.kind != .master } }
    /// Where new tracks go: after the others, before buses and the master.
    var insertion: Int { tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? tracks.count }

    // MARK: Finding things by name

    public func find(track q: String?, _ f: Focus, any: Bool = false) throws -> Track {
        let all = any ? tracks : parts
        guard let q, !q.isEmpty else {
            if let t = f.track.flatMap({ track($0) }), any || t.kind != .bus && t.kind != .master { return t }
            throw AssistError("Say which track. Tracks: \(names(all)).")
        }
        if let t = all.first(where: { $0.id == q }) { return t }
        let hit = match(q, all) { $0.name }
        if hit.count == 1 { return hit[0] }
        if hit.count > 1 { throw AssistError("\"\(q)\" could be several tracks: \(hit.map { "\($0.name) (id \($0.id))" }.joined(separator: ", ")). Use the id.") }
        throw AssistError("There's no track called \"\(q)\". Tracks: \(names(all)).")
    }
    private func names(_ t: [Track]) -> String { t.isEmpty ? "none yet" : t.map(\.name).joined(separator: ", ") }
    /// "Verse" is every Verse. "Verse@2" is only the second time it plays.
    public func find(section q: String?, _ f: Focus) throws -> Place {
        guard let q, !q.isEmpty else {
            if let s = f.section, section(s) != nil { return Place(s, use: f.onlyHere ? f.use : nil) }
            if let s = sections.first { return Place(s.id) }
            throw AssistError("This song has no sections.")
        }
        let bits = q.split(separator: "@", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }, name = bits.first ?? q
        let played = arrangement.map { ($0, effective($0)?.name ?? "") }
        if bits.count == 2 {
            guard let n = Int(bits[1]), n >= 1 else { throw AssistError("After @ comes a number: \"\(name)@2\" is the second time \(name) plays.") }
            let hits = match(name, played) { $0.1 }
            guard hits.indices.contains(n - 1) else { throw AssistError("\(name) plays \(hits.count) time\(hits.count == 1 ? "" : "s"), so there's no \"\(q)\".") }
            return Place(hits[n - 1].0.section, use: hits[n - 1].0.id)
        }
        if let s = section(name) { return Place(s.id) }
        let hit = match(name, sections) { $0.name }
        if let exact = hit.first(where: { $0.name.lowercased() == name.lowercased() }) ?? (hit.count == 1 ? hit[0] : nil) { return Place(exact.id) }
        // A block can have a name of its own, like an Intro made from the Verse.
        let own = match(name, played) { $0.1 }; if own.count == 1 { return Place(own[0].0.section, use: own[0].0.id) }
        throw AssistError("\(hit.count + own.count > 1 ? "\"\(q)\" could be several sections" : "There's no section called \"\(q)\""). Sections: \(sections.map(\.name).joined(separator: ", ")).")
    }
    public func title(_ p: Place) -> String {
        let n = seen(p)?.name ?? "?"; guard let u = p.use else { return n }
        let same = arrangement.filter { effective($0)?.name == n }; return same.count > 1 ? "\(n)@\((same.firstIndex { $0.id == u } ?? 0) + 1)" : arrangement.filter { $0.section == p.section }.count > 1 ? "\(n) (only here)" : n
    }
}

/// Turns one good loop into a whole song by deciding who plays when.
public enum Arranger {
    enum Role { case drums, bass, chords, lead, pad, voice, other }
    static func role(_ t: Track, _ p: Part?) -> Role {
        if t.kind == .drums { return .drums }; if t.kind == .audio { return .voice }
        let c = Library.preset(t.sound?.preset ?? "").category
        if c == "Bass" { return .bass }; if ["Pads", "Voices", "Textures", "Strings"].contains(c) { return .pad }
        guard let l = p?.lanes.first else { return .other }
        switch l.source { case .chords: return .chords; case .arp: return .lead; case .root: return .bass; case .written: return l.steps.filter { $0.notes.count > 2 }.count * 2 > l.steps.count ? .chords : .lead }
    }
    public enum Shape: String, CaseIterable, Sendable { case song, short, dance
        public var title: String { switch self { case .song: "Verses and Choruses"; case .short: "Short Beat"; case .dance: "Build-Ups and Drops" } } }
    /// Every block plays the same section with some parts resting, so changing the loop still changes the whole song.
    public static func build(_ song: Song, from id: ID, shape: Shape = .song) throws -> Song {
        guard let base = song.section(id) else { throw AssistError("That section is gone.") }
        let playing = song.parts.filter { base.parts[$0.id]?.isEmpty == false }; guard playing.count > 1 else { throw AssistError("A whole song needs at least two parts to bring in and out. Add another one first.") }
        let roles = Dictionary(uniqueKeysWithValues: playing.map { ($0.id, role($0, base.parts[$0.id])) }), have = Set(roles.values)
        // How many times the loop runs so a block lasts about eight bars.
        let n = max(1, Int((8 / Double(base.bars)).rounded(.down)))
        let quiet: Set<Role> = !have.isDisjoint(with: [.chords, .pad]) ? [.chords, .pad, .other] : !have.isDisjoint(with: [.lead, .voice]) ? [.lead, .voice, .other] : [.drums]
        // A verse without any harmony sounds empty, so a pad stands in for missing chords.
        let verse: Set<Role> = Set([.drums, .bass, .chords, .voice, .other]).union(have.contains(.chords) || !have.contains(.pad) ? [] : [.pad]), all: Set<Role> = [.drums, .bass, .chords, .lead, .pad, .voice, .other]
        let half = max(1, n / 2), plan: [(String, Int, Set<Role>)]
        switch shape {
        case .song: plan = [("Intro", half, quiet), ("Verse", n, verse), ("Chorus", n, all), ("Verse", n, verse), ("Chorus", n, all), ("Break", half, quiet.union([.lead])), ("Chorus", n, all), ("Outro", half, quiet)]
        case .short: plan = [("Intro", half, quiet), ("Main", n, all), ("Break", half, verse.subtracting([.drums])), ("Main", n, all), ("Outro", half, quiet)]
        case .dance: plan = [("Intro", n, [.drums]), ("Groove", n, [.drums, .bass]), ("Build", half, quiet.union([.lead])), ("Drop", n * 2, all), ("Break", n, quiet), ("Build", half, quiet.union([.lead])), ("Drop", n * 2, all), ("Outro", n, [.drums, .bass])]
        }
        var s = song; s.arrangement = []
        for (name, times, on) in plan {
            // A block nobody plays in would be silence; let everything play instead.
            let on = roles.values.contains { on.contains($0) } ? on : all
            for _ in 0..<times {
                var v = Variation(); if name != base.name { v.name = name }
                for t in playing where !on.contains(roles[t.id]!) { var p = base.parts[t.id]!; p.muted = true; v.setPart(t.id, base: base.parts[t.id], edited: p) }
                s.arrangement.append(SectionUse(section: id, variation: v))
            }
        }
        return s
    }
}

/// Sets every fader from how loud each part really is.
public enum Balancer {
    static func target(_ t: Track, _ p: Part?) -> Double {
        switch Arranger.role(t, p) { case .drums: -17; case .bass: -19; case .voice: -18; case .lead: -21; case .chords, .other: -22.5; case .pad: -26 }
    }
    /// New volumes in decibels. Renders the busiest section, so call it off the main thread.
    public static func levels(_ song: Song, store: AudioStore) -> [ID: Double] {
        guard let sec = song.sections.max(by: { a, b in a.parts.values.filter { !$0.isEmpty && !$0.muted }.count < b.parts.values.filter { !$0.isEmpty && !$0.muted }.count }) else { return [:] }
        var out: [ID: Double] = [:], jobs: [(Track, Section)] = []
        for t in song.parts where !t.mute { if let s = sec.parts[t.id]?.isEmpty == false ? sec : song.sections.first(where: { $0.parts[t.id]?.isEmpty == false }) { jobs.append((t, s)) } }
        let drumRows = Double(jobs.filter { $0.0.kind == .drums }.count), got = parallel(jobs) { t, s -> Double in Exporter.measure(Exporter.render(song, store: store, scope: .section(s.id, use: nil), stem: t.id, tail: 0)).integrated }
        for ((t, s), m) in zip(jobs, got) where m > -70 {
            // Several drum tracks share one drummer's place in the mix.
            let want = target(t, s.parts[t.id]) - (t.kind == .drums && drumRows > 1 ? 10 * log10(drumRows) : 0)
            out[t.id] = ((min(9, max(-40, t.volume + want - m))) * 10).rounded() / 10
        }
        return out
    }
}
/// Runs `f` for every item at once, keeping the order.
func parallel<A, B>(_ x: [A], _ f: (A) -> B) -> [B] {
    var out = [B?](repeating: nil, count: x.count)
    out.withUnsafeMutableBufferPointer { b in nonisolated(unsafe) let o = b; nonisolated(unsafe) let g = f; nonisolated(unsafe) let q = x; DispatchQueue.concurrentPerform(iterations: q.count) { o[$0] = g(q[$0]) } }
    return out.map { $0! }
}
