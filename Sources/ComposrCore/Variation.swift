import Foundation

/// Fields of a lane that one section use changes. `nil` means "whatever the section says".
public struct LanePatch: Codable, Hashable, Sendable {
    public var name: String?
    public var source: NoteSource?
    public var steps: [NoteStep]?
    public var rhythm: ID?
    public var articulation: Articulation?
    public var follow: Follow?
    public var restart: NoteRestart?
    public var center: Int?
    public var velocity: Double?
    public var muted: Bool?
    public var tweaks: [Int: Tweak]?
    public init() {}
    public var isEmpty: Bool { self == LanePatch() }

    init(from a: Lane, to b: Lane) {
        func d<T: Equatable>(_ k: KeyPath<Lane, T>) -> T? { a[keyPath: k] == b[keyPath: k] ? nil : b[keyPath: k] }
        name = d(\.name)
        source = d(\.source)
        steps = d(\.steps)
        rhythm = d(\.rhythm)
        articulation = d(\.articulation)
        follow = d(\.follow)
        restart = d(\.restart)
        center = d(\.center)
        velocity = d(\.velocity)
        muted = d(\.muted)
        tweaks = d(\.tweaks)
    }
    func apply(to l: Lane) -> Lane {
        var l = l
        if let name { l.name = name }
        if let source { l.source = source }
        if let steps { l.steps = steps }
        if let rhythm { l.rhythm = rhythm }
        if let articulation { l.articulation = articulation }
        if let follow { l.follow = follow }
        if let restart { l.restart = restart }
        if let center { l.center = center }
        if let velocity { l.velocity = velocity }
        if let muted { l.muted = muted }
        if let tweaks { l.tweaks = tweaks }
        return l
    }
    var changedFields: [String] {
        var o: [String] = []
        if source != nil || steps != nil || center != nil || follow != nil || restart != nil { o.append("notes") }
        if rhythm != nil { o.append("rhythm") }
        if articulation != nil { o.append("articulation") }
        if tweaks != nil { o.append("nudges") }
        if velocity != nil { o.append("level") }
        if muted == true { o.append("muted") }
        return o
    }
}

public struct PartPatch: Codable, Hashable, Sendable {
    public var lanes: [ID: LanePatch] = [:]
    public var added: [Lane] = []
    public var removed: Set<ID> = []
    public var feel: ID?
    public var push: Double?
    public var muted: Bool?
    public var automation: [AutomationLane]?
    /// Wheels and pedal of just this use; empty when it has none and the section does.
    public var controls: [ControlLane]?
    /// Audio recorded in just this use. Section clips keep playing unless `removedClips` lists them.
    public var clips: [AudioClip] = []
    public var removedClips: Set<ID> = []
    public init() {}
    public var isEmpty: Bool { self == PartPatch() }

    public init(from a: Part, to b: Part) {
        let old = Dictionary(uniqueKeysWithValues: a.lanes.map { ($0.id, $0) })
        for l in b.lanes {
            if let o = old[l.id] {
                let p = LanePatch(from: o, to: l)
                if !p.isEmpty { lanes[l.id] = p }
            } else {
                added.append(l)
            }
        }
        removed = Set(old.keys).subtracting(b.lanes.map(\.id))
        if a.feel != b.feel { feel = b.feel }
        if a.push != b.push { push = b.push }
        if a.muted != b.muted { muted = b.muted }
        if a.automation != b.automation { automation = b.automation }
        if a.controls != b.controls { controls = b.controls ?? [] }
        let oldClips = Dictionary(uniqueKeysWithValues: a.clips.map { ($0.id, $0) })
        clips = b.clips.filter { oldClips[$0.id] != $0 }
        removedClips = Set(oldClips.keys).subtracting(b.clips.map(\.id))
    }

    public func apply(to p: Part) -> Part {
        var p = p
        p.lanes = p.lanes.filter { !removed.contains($0.id) }.map { lanes[$0.id]?.apply(to: $0) ?? $0 } + added
        if let feel { p.feel = feel }
        if let push { p.push = push }
        if let muted { p.muted = muted }
        if let automation { p.automation = automation }
        if let controls { p.controls = controls.isEmpty ? nil : controls }
        let replaced = Set(clips.map(\.id))
        p.clips = p.clips.filter { !removedClips.contains($0.id) && !replaced.contains($0.id) } + clips
        return p
    }
    public var changedFields: [String] {
        var o = Set(lanes.values.flatMap(\.changedFields))
        if !added.isEmpty { o.insert("added lines") }
        if !removed.isEmpty { o.insert("removed lines") }
        if feel != nil || push != nil { o.insert("feel") }
        if muted == true { o.insert("muted") }
        if automation != nil || controls != nil { o.insert("automation") }
        if !clips.isEmpty || !removedClips.isEmpty { o.insert("audio") }
        return o.sorted()
    }
}

/// Everything one use of a section changes. Later edits to the section still reach it, except where it differs.
public struct Variation: Codable, Hashable, Sendable {
    public var name: String?
    public var parts: [ID: PartPatch] = [:]
    public var chords: [ChordEvent]?
    public var transpose = 0
    public var tempo: Double?
    public init() {}
    public var isEmpty: Bool { self == Variation() }

    public func apply(to s: Section) -> Section {
        var s = s
        if let name { s.name = name }
        for (id, p) in parts {
            let r = p.apply(to: s.parts[id] ?? Part())
            s.parts[id] = r.isEmpty ? nil : r
        }
        if let chords { s.chords = chords }
        if let tempo { s.tempo = tempo }
        return s
    }
    public mutating func setPart(_ id: ID, base: Part?, edited: Part) {
        let p = PartPatch(from: base ?? Part(), to: edited)
        parts[id] = p.isEmpty ? nil : p
    }
}
