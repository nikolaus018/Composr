import Foundation

/// A whole channel, kept for every song: its effects, how much goes to the reverb and the echo, level, pan, and how a voice on it is tuned and mended.
/// What a microphone needs is the same every time, so it's set up once.
public struct SavedChannel: Codable, Hashable, Sendable {
    /// A shared effect it sends to. One the other song doesn't have comes along with it.
    public struct Send: Codable, Hashable, Sendable {
        public var bus: ID, name: String, level: Double, early: Bool, effects: [EffectSlot], volume: Double
        public init(bus: ID, name: String, level: Double, early: Bool = false, effects: [EffectSlot] = [], volume: Double = 0) {
            (self.bus, self.name, self.level, self.early, self.effects, self.volume) = (bus, name, level, early, effects, volume)
        }
    }
    public var kind: TrackKind
    public var effects: [EffectSlot]
    public var sends: [Send]
    public var volume: Double, pan: Double, panWhole: Bool?
    /// Pitch correction, noise reduction and repairs.
    public var voice: TakeStyle?
    /// A voice's channel on a voice, a bus's on a bus.
    public func fits(_ k: TrackKind) -> Bool { kind == k }
}
extension EffectSlot {
    /// The same effect without the track it listened to: another song doesn't have that one.
    fileprivate var free: EffectSlot { EffectSlot(type, params, bypass: bypass) }
}
extension Song {
    /// Nil for instruments and drums: they keep their effects together with their sound.
    public func saved(channel t: ID) -> SavedChannel? {
        guard let k = track(t), k.kind != .instrument, k.kind != .drums else { return nil }
        var v = k.kind == .audio ? takeStyle(of: t) : nil
        // How loud one take was, who sang along and whom it followed belong to that take.
        v?.gain = 0
        v?.harmonies = nil
        v?.align = nil
        v?.tuning.transpose = 0
        return SavedChannel(
            kind: k.kind, effects: k.effects.map(\.free),
            sends: buses.compactMap { b in
                k.sends[b.id].map {
                    .init(
                        bus: b.id, name: b.name, level: $0, early: k.preSends?.contains(b.id) == true, effects: b.effects.map(\.free),
                        volume: b.volume)
                }
            }, volume: k.volume, pan: k.pan, panWhole: k.panWhole, voice: v)
    }
    /// Sets a channel up as it was kept. What's recorded stays, with its own level and the notes that were tuned by hand.
    /// Fader and pan are only for a voice with nothing on it yet: a mix that somebody made stays theirs, and buses and the master always belong to one.
    public mutating func use(_ c: SavedChannel, on t: ID) {
        guard let i = trackIndex(t), c.fits(tracks[i].kind) else { return }
        let gone = Set(tracks[i].effects.map(\.id))
        tracks[i].effects = c.effects.map { EffectSlot($0.type, $0.params, bypass: $0.bypass) }
        // Curves of effects that aren't there any more would only lie around.
        tracks[i].automation?.removeAll { l in gone.contains { l.target.hasPrefix("fx.\($0).") } }
        if tracks[i].automation?.isEmpty == true { tracks[i].automation = nil }
        tracks[i].panWhole = c.panWhole
        let blank = c.kind == .audio && sections.allSatisfy { $0.parts[t].map(silent) ?? true }
        if blank {
            tracks[i].volume = c.volume
            tracks[i].pan = c.pan
        }
        tracks[i].sends = [:]
        tracks[i].preSends = nil
        for s in c.sends {
            let there = buses.first { $0.id == s.bus } ?? buses.first { $0.name.lowercased() == s.name.lowercased() }
            let to: ID
            if let there {
                to = there.id
            } else {
                let b = Track(
                    name: s.name, kind: .bus, color: tracks.count % 10,
                    effects: s.effects.map { EffectSlot($0.type, $0.params, bypass: $0.bypass) },
                    volume: s.volume)
                tracks.insert(b, at: tracks.firstIndex { $0.kind == .master } ?? tracks.count)
                to = b.id
            }
            guard let i = trackIndex(t), to != t, canSend(t, to: to) else { continue }
            tracks[i].sends[to] = s.level
            if s.early { tracks[i].preSends = (tracks[i].preSends ?? []).union([to]) }
        }
        guard c.kind == .audio, let v = c.voice, let i = trackIndex(t) else { return }
        if tracks[i].takes != nil || blank {
            var n = v
            n.gain = tracks[i].takes?.gain ?? 0
            tracks[i].takes = n
        }
        for s in sections.indices {
            guard var q = sections[s].parts[t] else { continue }
            for k in q.clips.indices where q.clips[k].stretch == .voice { q.clips[k].sound(like: v) }
            sections[s].parts[t] = q
        }
    }
}
extension Song {
    /// Every recording of a voice tuned and mended like one of them, and the next ones too.
    /// - Returns: how many others there are.
    @discardableResult public mutating func spread(voiceOf clip: ID, on t: ID) -> Int {
        guard let i = trackIndex(t), let c = sections.lazy.compactMap({ $0.parts[t]?.clips.first { $0.id == clip } }).first else {
            return 0
        }
        var v = TakeStyle(c)
        v.tuning.transpose = 0
        var n = 0
        for s in sections.indices {
            guard var q = sections[s].parts[t] else { continue }
            for k in q.clips.indices where q.clips[k].id != clip && q.clips[k].stretch == .voice {
                q.clips[k].sound(like: v)
                n += 1
            }
            sections[s].parts[t] = q
        }
        if tracks[i].takes != nil {
            v.gain = tracks[i].takes!.gain
            tracks[i].takes = v
        }
        return n
    }
}
extension AudioClip {
    /// Tuned and mended like another one, with its own level, timing, transposition and the notes that were set by hand.
    fileprivate mutating func sound(like v: TakeStyle) {
        var t = v.tuning
        t.edits = tuning.edits
        t.transpose = tuning.transpose
        // Without correction, notes that were moved by hand still are.
        if !t.on, tuning.on, !tuning.edits.isEmpty {
            t.on = true
            t.strength = 0
        }
        tuning = t
        denoise = v.denoise
        repair = v.repair
    }
}
