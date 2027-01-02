import ComposrCore
import ComposrEngine
import Foundation

/// Something an assistant put into a song that wasn't there before: a sound of its own, or an effect that colours one.
/// Nearly everything people threw out again was of this kind, so it's kept count of, can be switched off one by one, and isn't added without being asked for.
public struct Added: Codable, Hashable, Identifiable, Sendable {
    public var track: ID
    /// Nil when the whole track is what was added.
    public var effect: ID?
    public var name: String
    /// How the musician got rid of it, in words. Nil while it's still there and wanted.
    public var out: String?
    public var id: String { track + "|" + (effect ?? "") }
    public init(track: ID, effect: ID? = nil, name: String, out: String? = nil) {
        self.track = track
        self.effect = effect
        self.name = name
        self.out = out
    }
    /// Whether it plays right now. Nil when it's no longer in the song.
    public func plays(in s: Song) -> Bool? {
        guard let t = s.track(track) else { return nil }
        guard let effect else { return !t.mute }
        return t.effects.first { $0.id == effect }.map { !$0.bypass }
    }
    /// The switch beside it in the conversation. It's the track's own mute, or the effect's own power button.
    public func turn(_ on: Bool, in s: inout Song) {
        guard let i = s.trackIndex(track) else { return }
        if let effect {
            if let k = s.tracks[i].effects.firstIndex(where: { $0.id == effect }) { s.tracks[i].effects[k].bypass = !on }
        } else {
            s.tracks[i].mute = !on
        }
    }
}

public enum Additions {
    /// Whether somebody asked for a real song as it is. Then the original is right, also where it repeats for 32 bars or two notes rub.
    /// Rules for writing something new once sent such copies back until they were no copies any more.
    public static func copies(_ said: String) -> Bool {
        let s = " " + plain(said) + " "
        // "1:1" is also the first beat of the song, so "at 1:1" and "bar 1:1" don't count.
        let w = said.lowercased().split(whereSeparator: { $0.isWhitespace || ",.!?()\"".contains($0) }).map(String.init)
        for (i, x) in w.enumerated()
        where ["1:1", "1-1", "1zu1", "1to1"].contains(x) && !(i > 0 && ["at", "bar", "from", "bei", "ab", "takt"].contains(w[i - 1]))
            && !(i + 1 < w.count && ["to", "bis"].contains(w[i + 1]))
        { return true }
        if s.contains(" 1 zu 1 ") || s.contains(" 1 to 1 ") { return true }
        return [
            "clone", "cloned", "exact copy", "copy this song", "copy that song", "remake", "recreate", "replicate", "note for note",
            "nachbauen", "nachbau",
            "eins zu eins", "exactly like the original", "genau wie das original", "cover of",
        ].contains { s.contains(" " + $0 + " ") }
    }
    /// Effects you hear as an effect. Levels, tone and space belong to mixing.
    static func colours(_ type: String) -> Bool {
        type == "pitch" || EffectKind.all.first { $0.id == type }.map { ["Colour", "Movement"].contains($0.category) } == true
    }
    private static func sounds(_ t: Track) -> Bool { t.kind == .instrument || t.kind == .drums || t.kind == .audio }
    private static func empty(_ t: Track, _ s: Song) -> Bool { !s.sections.contains { $0.parts[t.id]?.isEmpty == false } }
    /// What a track is made of, to tell a second copy for width from a new sound.
    private static func source(_ t: Track, _ s: Song) -> Set<String> {
        if t.kind == .audio {
            return Set(s.sections.flatMap { $0.parts[t.id]?.clips ?? [] }.flatMap { $0.takes.map(\.file) })
        }
        return [t.sound?.preset ?? ""]
    }
    /// A track with its sound, unless that's what it's called.
    public static func name(_ t: Track) -> String {
        guard let p = t.sound?.preset, t.kind != .audio, p.lowercased() != t.name.lowercased() else { return t.name }
        return "\(t.name) (\(p))"
    }
    /// What's new in a song. Tracks to sing on, buses and the master don't count, and neither does a copy or a drum on a track of its own.
    public static func find(from old: Song, to new: Song) -> [Added] {
        var o: [Added] = []
        for t in new.parts where sounds(t) && !new.isVoice(t) && t.guide != true {
            guard let was = old.track(t.id), !empty(was, old) else {
                let own = source(t, new)
                if empty(t, new) || old.parts.contains(where: { !empty($0, old) && !source($0, old).isDisjoint(with: own) }) { continue }
                if o.contains(where: { q in q.effect == nil && new.track(q.track).map { !source($0, new).isDisjoint(with: own) } == true })
                {
                    continue
                }
                o.append(Added(track: t.id, name: name(t)))
                continue
            }
            for e in t.effects where colours(e.type) && !e.bypass && !was.effects.contains(where: { $0.type == e.type && !$0.bypass }) {
                let n = EffectKind.all.first { $0.id == e.type }?.name ?? e.type
                o.append(Added(track: t.id, effect: e.id, name: "\(n) on \(t.name)"))
            }
        }
        return o
    }
    /// How many different things those are. The same effect on three tracks is one idea.
    static func ideas(_ a: [Added], _ s: Song) -> [String] {
        var o: [String] = []
        for x in a {
            let n = x.effect.flatMap { e in s.track(x.track)?.effects.first { $0.id == e }.map(\.type) }
            let label = n.map { t in EffectKind.all.first { $0.id == t }?.name ?? t } ?? x.name
            if !o.contains(label) { o.append(label) }
        }
        return o
    }
    /// Sounds that played before and don't any more. Swapping one for another isn't adding.
    static func gone(from old: Song, to new: Song) -> Int {
        old.parts.filter { t in
            sounds(t) && !old.isVoice(t) && !t.mute && !empty(t, old) && (new.track(t.id).map { $0.mute || empty($0, new) } ?? true)
        }.count
    }
    static func plain(_ t: String) -> String {
        t.lowercased().folding(options: .diacriticInsensitive, locale: nil).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }
    /// The quotes that really are the musician's words, each counted once.
    static func real(_ quotes: [String], in said: String) -> Set<String> {
        let s = " " + plain(said) + " "
        return Set(quotes.map(plain).filter { $0.count >= 3 && s.contains(" " + $0 + " ") })
    }
    /// Why a request has to wait, or nil. `old` is the song as it was when the musician wrote their message, so several small requests count together.
    /// `plus` is something that's about to come in.
    public static func unasked(from old: Song, to new: Song, plus: String? = nil, quotes: [String], said: String) -> String? {
        let found = find(from: old, to: new)
        let what = ideas(found, new) + [plus].compactMap { $0 }
        let tracks = Set(found.filter { $0.effect == nil }.map(\.name) + [plus].compactMap { $0 })
        let swapped = min(gone(from: old, to: new), what.filter(tracks.contains).count)
        let left = what.count - swapped - real(quotes, in: said).count
        guard left > 0 else { return nil }
        return
            "This adds \(what.joined(separator: ", ")), and the musician didn't clearly ask for \(what.count - swapped == 1 ? "it" : "all of that"). What people throw out again is nearly always something extra. Work on what's there: repair it, swap it for something better (mute or delete the old part first, or in the same request), or take it out. If they did ask for something new, or left it to you to decide, \(plus == nil ? "send fix true with an empty do and" : "send this again with") \"asked\": their own words for it, copied from their message, one quote for each new thing."
    }
    /// Whether somebody asked for a song and not for a beat to begin with. "make a new song, title: …" was answered with eight bars, and they had to ask again, angrily.
    public static func wantsSong(_ said: String) -> Bool {
        let w = plain(said).split(separator: " ").map(String.init)
        let make: Set<String> = ["make", "write", "build", "create", "produce", "finish", "do", "want", "need", "mach", "mache", "schreib", "bau", "erstell", "erstelle", "will", "brauch", "brauche"]
        // What may stand between: "make me an entire new song". Not "a beat like this song", where the song is the model.
        let between: Set<String> = [
            "me", "us", "a", "an", "the", "new", "whole", "full", "entire", "complete", "finished", "real", "proper", "good", "sad", "great", "perfect", "actual", "actually", "just", "another", "emo", "rap",
            "trap", "pop", "mir", "uns", "ein", "einen", "eine", "nen", "n", "neuen", "neues", "ganzen", "ganzes", "fertigen", "fertiges", "kompletten", "komplettes", "richtigen", "richtiges",
        ]
        for (i, x) in w.enumerated() where x == "song" || x == "track" || x == "lied" {
            var k = i - 1
            while k >= 0, between.contains(w[k]) { k -= 1 }
            // A "track" for the voice or the drums is no song.
            if x == "track", !(i > 0 && ["full", "whole", "entire", "complete", "finished"].contains(w[i - 1])) { continue }
            if k >= 0, make.contains(w[k]) { return true }
            if i > 0, ["full", "whole", "entire", "complete", "ganzen", "ganzes", "ganzer", "kompletten", "komplettes"].contains(w[i - 1]) { return true }
        }
        return false
    }
    /// A new beat is its core first, so nobody has to wait for a whole song on the wrong loop.
    public static func tooMuch(_ s: Song, quotes: [String], said: String) -> String? {
        guard real(quotes, in: said).isEmpty, !wantsSong(said) else { return nil }
        let s = s.withoutGuides()
        // Whoever sang first gets a beat as long as what they sang, and their voice is no part of the beat.
        // Nine bars of a voice alone were once sent back three times as too long a beat.
        func end(voices: Bool) -> Double {
            s.placed.filter { p in s.track(of: p.use).flatMap { s.track($0) }.map { s.isVoice($0) == voices } == true }.map(\.end).max()
                ?? 0
        }
        let bars = (end(voices: false) / s.barLength - 0.01).rounded(.up)
        let sung = (end(voices: true) / s.barLength / 4 - 0.01).rounded(.up) * 4
        let n = s.parts.filter { sounds($0) && !s.isVoice($0) && !empty($0, s) }.count
        guard bars > max(8, sung) || n > 5 else { return nil }
        return
            "A new beat starts as its core: 8 bars, with the main loop, drums, bass and at most one or two more tracks. This is \(Int(bars)) bars with \(n) tracks. Make the core, then stop and let them hear it. If they asked for a whole song, a finished one or a copy of one, send fix true with an empty do and \"asked\": their own words for that, copied from their message."
    }
}

/// What somebody changed by hand, told in a few lines. It's the clearest verdict there is: nobody mutes what they like.
public enum HandEdits {
    private static func music(_ s: Song, _ t: ID) -> [String] {
        s.placed.filter { s.track(of: $0.use) == t }.map { p in
            let x = s.effective(p.use)?.parts[t]
            let lanes = (x?.lanes ?? []).map { l in
                "\(l.steps)\(l.muted)" + (s.rhythm(l.rhythm).map { "\($0.hits)" } ?? "")
            }.joined()
            let clips = (x?.clips ?? []).map { "\($0.start)\($0.length)\($0.gain)\($0.takes.map(\.id))\($0.comp)" }.joined()
            return "\(p.start)|\(p.length)|\(p.use.muted == true)|\(lanes)|\(clips)"
        }
    }
    public static func text(from a: Song, to b: Song) -> [String] {
        var o: [String] = []
        func db(_ x: Double) -> String { Notation.short(x, 1) }
        for t in a.tracks where b.track(t.id) == nil { o.append("deleted the track \(Additions.name(t))") }
        for t in b.tracks {
            guard let w = a.track(t.id) else {
                o.append("added the track \(Additions.name(t))")
                continue
            }
            let n = w.name
            if t.name != w.name { o.append("renamed \(n) to \(t.name)") }
            if t.mute != w.mute { o.append("\(t.mute ? "muted" : "unmuted") \(n)") }
            if t.solo != w.solo { o.append("\(t.solo ? "soloed" : "ended the solo of") \(n)") }
            if t.sound?.preset != w.sound?.preset {
                o.append("changed the sound of \(n) from \(w.sound?.preset ?? "none") to \(t.sound?.preset ?? "none")")
            }
            if abs(t.volume - w.volume) >= 0.5 {
                o.append("turned \(n) \(t.volume < w.volume ? "down" : "up") from \(db(w.volume)) to \(db(t.volume)) dB")
            }
            if abs(t.pan - w.pan) >= 0.05 { o.append("panned \(n) somewhere else") }
            func called(_ e: EffectSlot) -> String { EffectKind.all.first { $0.id == e.type }?.name ?? e.type }
            for e in w.effects where !t.effects.contains(where: { $0.id == e.id }) { o.append("removed \(called(e)) from \(n)") }
            for e in t.effects {
                guard let v = w.effects.first(where: { $0.id == e.id }) else {
                    o.append("added \(called(e)) to \(n)")
                    continue
                }
                if e.bypass != v.bypass {
                    o.append("switched \(called(e)) on \(n) \(e.bypass ? "off" : "on")")
                } else if e.params != v.params {
                    o.append("changed the settings of \(called(e)) on \(n)")
                }
            }
            let x = music(a, t.id)
            let y = music(b, t.id)
            if x != y {
                o.append(y.isEmpty ? "removed everything on \(n)" : x.isEmpty ? "put something on \(n)" : "changed what plays on \(n)")
            }
            if t.automation != w.automation { o.append("changed the automation of \(n)") }
            // How a voice is tuned and mended belongs to its recordings, not to its effects.
            func voice(_ s: Song) -> [AudioClip] { s.sections.flatMap { $0.parts[t.id]?.clips ?? [] } }
            let (u, v) = (voice(a), voice(b))
            if u.count == v.count {
                if zip(u, v).contains(where: { $0.tuning != $1.tuning }) { o.append("changed the pitch correction of \(n)") }
                if zip(u, v).contains(where: { $0.repair != $1.repair || $0.denoise != $1.denoise }) {
                    o.append("changed the repairs of \(n)")
                }
                if zip(u, v).contains(where: { $0.harmonies != $1.harmonies }) { o.append("changed the harmonies of \(n)") }
            }
        }
        if abs(a.tempo - b.tempo) > 0.01 { o.append("changed the tempo from \(Notation.short(a.tempo)) to \(Notation.short(b.tempo)) bpm") }
        if a.key != b.key { o.append("changed the key to \(b.key.name)") }
        if a.lyrics != b.lyrics { o.append("wrote in the lyrics") }
        return o
    }
}
