import ComposrCore
import ComposrEngine
import Foundation

/// Applies a list of requests to a song: all of them, or none.
public enum Changes {
    /// How a track gets another sound. The op called sound only turns knobs, and an assistant once tried it three ways without being told.
    private static func another(_ n: String) -> String {
        "To give a track another sound or drum kit, use the op edit_track with sound: \"\(n)\"."
    }
    /// What somebody probably wanted who used a field that isn't there.
    private static func meant(_ op: String, _ extra: [String]) -> String {
        if op == "balance" { return " It sets the level of every track by itself. For one track use edit_track with volume, in dB." }
        let names = ["sound", "preset", "kit", "instrument"]
        guard extra.contains(where: names.contains) else { return "" }
        return op == "sound"
            ? " " + another("its exact name")
            : ["add_track", "edit_track"].contains(op) ? " The name of an instrument or a drum kit goes in \"sound\"." : ""
    }
    /// - Returns: one line per request saying what is now true, with anything worth a second look.
    @discardableResult public static func apply(
        _ list: [JSON], to song: inout Song, _ focus: Focus, volumes: [ID: Double]? = nil, store: AudioStore? = nil
    ) throws -> [String] {
        guard !list.isEmpty else { throw AssistError("There's nothing in \"do\". Give a list of changes, each with an \"op\".") }
        // Names and fields first, all of them: found one at a time, three slips cost three rounds of thinking.
        let slips = list.enumerated().compactMap { i, j -> (at: Int, text: String)? in
            guard let o = j.object else { return (i, "Change \(i + 1) isn't an object with an \"op\".") }
            let op = o["op"]?.text ?? ""
            guard let f = all[op] else {
                return (i, "Change \(i + 1): there's no op called \"\(op)\". Ops: \(all.keys.sorted().joined(separator: ", ")).")
            }
            let more = song.isTracked && (inRegions.contains(op) || op == "chords") ? addressing + ["pattern"] : []
            let extra = o.keys.filter { $0 != "op" && !f.keys.contains($0) && !more.contains($0) }.sorted()
            return extra.isEmpty
                ? { $0.isEmpty ? nil : (i, "Change \(i + 1) (\(op)): \($0.joined(separator: " "))") }(
                    o.keys.sorted().compactMap { k in Fields.wrong(op, k, o[k]!) })
                : (
                    i,
                    "Change \(i + 1) (\(op)) doesn't take \(extra.map { "\"\($0)\"" }.joined(separator: " or ")). \(f.keys.isEmpty ? "It takes nothing." : "It takes: \((f.keys + more.filter { !f.keys.contains($0) }).joined(separator: ", ")).")"
                        + meant(op, extra) + (f.keys.isEmpty ? "" : " find with kind ops and query \"\(op)\" explains them.")
                )
        }
        if let first = slips.first {
            throw AssistError(
                (slips.count == 1
                    ? "One change didn't work, so none were made. " : "\(slips.count) changes didn't work, so none were made.\n")
                    + slips.map(\.text).joined(separator: "\n"), at: first.at, more: slips.dropFirst().map(\.at))
        }
        var s = song
        var said: [String] = []
        var waiting: [(Int, ID)] = []
        // Mistakes that only show while it's carried out. All of them are told at once: nine of the same kind once took nine rounds.
        var wrong: [(at: Int, op: String, text: String)] = []
        for (i, j) in list.enumerated() {
            let o = j.object ?? [:]
            let op = o["op"]?.text ?? ""
            guard let f = all[op] else { continue }
            do {
                var c = Call(o: Fields(.object(o)), song: s, focus: focus, volumes: volumes, store: store)
                // Bars are the song's, except in a pattern that's written in the same request and counts from its own start.
                let loose =
                    o["pattern"]?.text.map { n in s.sections.contains { $0.track == nil && $0.name.lowercased() == n.lowercased() } }
                    == true
                try Notation.$lines.withValue(s.meterTrack == nil || loose ? nil : s.barLines) {
                    if s.isTracked, op == "recording", c.text("bar")?.lowercased() == "all" {
                        try everywhere(&c, f)
                    } else if s.isTracked, throughout.contains(op), c.text("bar")?.lowercased() == "all" {
                        try eachRegion(&c, op, f)
                    } else if s.isTracked, inRegions.contains(op), let r = try region(&c, op) {
                        c.at = r.place
                        try Notation.$before.withValue(r.from) { try f.run(&c) }
                    } else if try !overSong(op, &c) {
                        try f.run(&c)
                    }
                }
                s = c.song
                if c.notes.contains(unplaced), let n = c.text("pattern"),
                    let x = s.sections.first(where: { $0.track == nil && $0.name.lowercased() == n.lowercased() })
                {
                    waiting.append((said.count, x.id))
                }
                let unread = o.keys.sorted().filter { $0 != "op" && !c.o.seen.keys.contains($0) && !Fields.empty(o[$0]!) }
                if !unread.isEmpty {
                    c.notes.append("\(unread.map { "\"\($0)\"" }.joined(separator: ", ")) did nothing here")
                }
                said.append(c.said + (c.notes.isEmpty ? "" : " — note: " + c.notes.joined(separator: "; ")))
            } catch let e as AssistError {
                wrong.append((i, op, e.message))
                // What comes after a track or pattern that wasn't made would fail for no reason of its own.
                if op.hasPrefix("add_") || op.hasPrefix("duplicate")
                    || ["song", "time", "region", "parts", "playlist", "alternative", "chain", "channel_preset"].contains(op)
                {
                    break
                }
            }
        }
        if let first = wrong.first {
            throw AssistError(
                wrong.count == 1
                    ? "Change \(first.at + 1) (\(first.op)) didn't work, so none were made. \(first.text)"
                    : "\(wrong.count) changes didn't work, so none were made.\n"
                        + wrong.map { "Change \($0.at + 1) (\($0.op)): \($0.text)" }.joined(separator: "\n"),
                at: first.at, more: wrong.dropFirst().map(\.at))
        }
        // What a later change of the same request puts in its place needn't be said.
        for (i, x) in waiting where s.arrangement.contains(where: { $0.section == x }) {
            said[i] = said[i].replacingOccurrences(of: "; " + unplaced, with: "").replacingOccurrences(of: " — note: " + unplaced, with: "")
        }
        s.prune()
        if let n = Song.broken(lock: song, s) {
            throw AssistError(
                "\(n) is locked by the musician, so its regions stay as they are and nothing was changed. Leave it out, or ask them to unlock it."
            )
        }
        song = s
        return said
    }
    public static func needsLevels(_ list: [JSON]) -> Bool { list.contains { $0["op"].text == "balance" } }

    struct Call {
        var o: Fields, song: Song, focus: Focus, volumes: [ID: Double]?, store: AudioStore?, said = "", notes: [String] = []
        func text(_ k: String) -> String? {
            let t = o[k].text?.trimmingCharacters(in: .whitespacesAndNewlines)
            return t?.isEmpty == false ? t : nil
        }
        func need(_ k: String) throws -> String {
            guard let t = text(k) else { throw AssistError("It needs \"\(k)\".") }
            return t
        }
        func number(_ k: String, _ r: ClosedRange<Double>) throws -> Double? {
            let j = o[k]
            if j.isNull { return nil }
            guard let n = j.number, r.contains(n) else {
                throw AssistError("\"\(k)\" has to be a number from \(Notation.short(r.lowerBound)) to \(Notation.short(r.upperBound)).")
            }
            return n
        }
        /// A place in the song: a bar like 9 or 9.5, or a beat in it like "9:3.5", the way notes are written.
        func beat(_ k: String) throws -> Double? {
            guard let t = text(k), t.contains(":") else { return try number(k, 1...4000).map { song.beat(bar: $0) } }
            guard let b = Notation.beat(t, song.barLines), b < song.beat(bar: 4000) else {
                throw AssistError("\"\(k)\" is a bar, like 9, or a beat in it, like \"9:3\".")
            }
            return b
        }
        func track(any: Bool = false) throws -> Track { try song.find(track: text("track"), focus, any: any) }
        /// A drum row by the name it has there, or by the drum it plays.
        func row(_ t: Track, _ at: Place, _ q: String) throws -> (pitch: Int, name: String) {
            if t.sound?.sampler != nil { return (60, t.name) }
            return try Notation.drum(q, in: song.part(t.id, at))
        }
        /// A bar where the region lies that it's about, in quarter notes.
        var bar: Double { Notation.lines == nil ? song.barLength : song.barLength(at: Notation.before) }
        /// The region it's about, when the song is made of tracks.
        var at: Place?
        func place() throws -> Place { try at ?? song.find(section: text("pattern"), focus) }
        mutating func edit(_ t: ID, _ f: (inout Track) throws -> Void) throws {
            guard let i = song.trackIndex(t) else { return }
            try f(&song.tracks[i])
        }
    }
    /// The fields of one request. It remembers which were read, so that one nobody looked at can be told instead of passed over.
    struct Fields {
        final class Seen { var keys: Set<String> = [] }
        var json: JSON
        let seen = Seen()
        init(_ j: JSON) { json = j }
        subscript(_ k: String) -> JSON {
            seen.keys.insert(k)
            return json[k]
        }
        /// Left out, or as good as: some assistants fill in every field they know.
        static func empty(_ j: JSON) -> Bool {
            switch j {
            case .null, .bool(false): true
            case .string(let t): t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            default: false
            }
        }
        /// Yes or no, whichever op they belong to.
        private static let flags: Set<String> = [
            "best_lines", "double", "dry", "guide", "hear_input", "stereo_input", "replace", "muted", "reset", "on", "hold", "folded", "hidden", "locked",
            "mute", "pan_both_sides", "solo", "write_notes", "unique", "drop_silent_takes", "normalize", "phrases", "reverse", "off",
            "on_keys", "slices", "automation", "join", "linked", "unlink", "unloop", "put_words",
        ]
        /// Yes or no here, and a name or a number elsewhere.
        private static let flagsIn: [String: Set<String>] = [
            "chords": ["repeat"], "edit_pattern": ["clear"], "playlist": ["add"], "chain": ["add"], "effect": ["remove"],
            "drum_row": ["remove"], "layer": ["remove"], "note_effect": ["remove"], "edit_block": ["remove", "copy"],
            "recording": ["remove", "quantize"], "region": ["remove", "copy"],
        ]
        /// Several values with names of their own.
        private static let groups: Set<String> = ["set", "sends", "tune", "cues", "name_takes", "nudge"]
        /// These read such values too, and say themselves what's wrong with them.
        private static let either: Set<String> = [
            "settings", "lines", "harmonies", "use_takes", "level_at", "sung_notes", "zones", "changes", "blocks", "add", "line_up",
        ]
        /// One value or a list of them.
        private static let lists: Set<String> = [
            "tracks", "at", "bars", "notes", "hits", "points", "sends_before_fader", "pitch_bend", "mod_wheel", "sustain", "hear",
            "silence",
        ]
        /// What's wrong with the kind of value given. Such fields were once passed over, and the musician was told it's done.
        static func wrong(_ op: String, _ k: String, _ j: JSON) -> String? {
            if groups.contains(k), j.bool != nil, j.number == nil {
                return "\"\(k)\" takes several values by name" + (k == "tune" ? ", like {\"on\": false}." : ".")
            }
            if empty(j) { return nil }
            if op == "recording", k == "quantize", j.bool == nil || j.number.map({ $0 != 0 && $0 != 1 }) == true {
                // Asked for half of it, a voice was once put on the grid all the way.
                return
                    "\"quantize\" is true or false: the recording follows the track's groove. For the sung notes it's quantize_notes: \"1/8\" with quantize_strength: 50."
            }
            if flags.contains(k) || flagsIn[op]?.contains(k) == true {
                if let n = j.number, n != 0, n != 1 { return "\"\(k)\" is true or false." }
                return j.bool == nil ? "\"\(k)\" is true or false." : nil
            }
            var several = false
            if case .array(let l) = j {
                several = true
                if l.isEmpty { return nil }
            }
            if groups.contains(k) {
                let named = j.list?.allSatisfy { $0.object != nil } == true
                let ok = j.object != nil || named && ["set", "cues"].contains(k)
                return ok
                    ? nil
                    : "\"\(k)\" takes several values by name, like {\"name\": value}."
                        + (op == "sound" ? " For another sound or kit it's edit_track with sound." : "")
            }
            if op == "effect", k == "add", j.bool == nil, j.text == nil { return "\"add\" is true, or the effect's name." }
            if either.contains(k) { return nil }
            if j.object != nil { return "\"\(k)\" is a word or a number, not an object." }
            if several, !lists.contains(k), !(op == "copy_part" && k == "to") { return "\"\(k)\" is a single word or number, not a list." }
            return nil
        }
    }
    struct Op {
        var keys: [String]
        var run: (inout Call) throws -> Void
    }

    public static var names: [String] { all.keys.sorted() }
    static let all = basic.merging(more) { a, _ in a }.merging(onTracks) { a, _ in a }.merging(forGuides) { a, _ in a }
    private static let basic: [String: Op] = [
        "song": Op(keys: ["tempo", "key", "meter", "transpose", "a4", "temperament", "notes"]) { c in
            var did: [String] = []
            if let t = try c.number("tempo", 20...300) {
                c.song.tempo = t
                did.append("\(Notation.short(t)) bpm")
            }
            if c.text("key")?.lowercased() == "find" {
                guard let k = Balancer.key(c.song) else { throw AssistError("There aren't enough different notes yet to tell the key.") }
                c.song.key = k
                did.append("it sounds like \(k.name)")
            } else if let k = c.text("key") {
                guard let k = Key.parse(k) else {
                    throw AssistError("\"\(k)\" isn't a key. Write it like \"F minor\", \"Eb major\" or \"D dorian\".")
                }
                c.song.key = k
                did.append(k.name)
            }
            if let m = c.text("meter") {
                let p = m.split(separator: "/").compactMap { Int($0) }
                guard p.count == 2, (1...15).contains(p[0]), [2, 4, 8, 16].contains(p[1]) else {
                    throw AssistError("\"\(m)\" isn't a time signature like 4/4 or 6/8.")
                }
                c.song.setMeter(p[0], p[1])
                did.append(m)
            }
            if let n = try c.number("transpose", -12...12), n != 0 {
                c.song.transpose(Int(n))
                let sung = c.song.tracks.filter { t in t.kind == .audio && c.song.sections.contains { $0.parts[t.id]?.clips.isEmpty == false } }.map(\.name)
                did.append(
                    "\(sung.isEmpty ? "everything" : "all notes") moved \(Int(abs(n))) semitone\(abs(n) == 1 ? "" : "s") \(n > 0 ? "up" : "down"), now in \(c.song.key.name)"
                        + (sung.isEmpty
                            ? ""
                            : ". Recordings stay at the pitch they were sung in (\(sung.joined(separator: ", "))), so they don't fit until they're sung again or moved with the recording op, tune transpose \(Int(n)). Tell them which"))
            }
            // Only words change the notepad. A false from an assistant that fills in every field isn't a wish to empty it.
            if let l = c.o["notes"].list?.compactMap(\.text), !l.isEmpty {
                let n = l.joined(separator: "\n")
                c.song.notes = n.trimmingCharacters(in: .whitespacesAndNewlines)
                did.append(c.song.notes.isEmpty ? "notes about the song cleared" : "notes about the song written down")
            }
            if let v = try c.number("a4", 380...480) {
                var t = c.song.tuning ?? SongTuning()
                t.a4 = v
                c.song.tuning = t.isStandard ? nil : t
                did.append("A is \(Notation.short(v)) Hz")
            }
            if let q = c.text("temperament") {
                guard let v = SongTuning.Temperament(rawValue: q.lowercased()) else {
                    throw AssistError("temperament is equal, just, pythagorean or meantone.")
                }
                var t = c.song.tuning ?? SongTuning()
                t.temperament = v
                c.song.tuning = t.isStandard ? nil : t
                did.append("\(v.title.lowercased()) temperament")
            }
            guard !did.isEmpty else { throw AssistError("Give it a tempo, key, meter, transpose, a4, temperament or notes.") }
            c.said = "Song: " + did.joined(separator: ", ")
        },
        "chords": Op(keys: ["pattern", "chords", "repeat", "read_from"]) { c in
            let at = try c.place()
            let bar = c.bar
            var t = c.o["chords"].text ?? ""
            if let q = c.text("read_from") {
                let k = try c.song.find(track: q, c.focus)
                guard let p = c.song.part(k.id, at), let cx = c.song.context(at) else {
                    throw AssistError("\(k.name) has nothing in \(c.song.title(at)).")
                }
                let h = Listen.chords(
                    NoteEdit.solid(p, in: cx, rhythms: c.song.rhythms, feels: c.song.feels).map {
                        PlayedNote(pitch: $0.pitch, start: $0.time, length: $0.length ?? 1, velocity: $0.velocity)
                    }, length: cx.length, bar: bar, key: c.song.key)
                guard !h.isEmpty else { throw AssistError("There are no clear chords in \(k.name).") }
                t = Progression.format(h, barLength: bar, length: cx.length, flats: false)
            }
            guard let sec = c.song.seen(at), let p = Progression.parse(t, barLength: bar) else {
                throw AssistError(
                    "Can't read the chords \"\(t)\". Write one per bar like \"Am7 | F C/E | G\", with | between bars. Chord names look like Am7, Bbmaj9, F#m7b5, C/E."
                )
            }
            let len = c.song.length(of: sec)
            var ev = p
            let bars = Double(Progression.bars(t)) * bar
            if c.o["repeat"].bool != false, !p.isEmpty {
                var k = 1.0
                while bars * k < len - 0.01 {
                    ev += p.map { ChordEvent(beat: $0.beat + bars * k, chord: $0.chord) }
                    k += 1
                }
            }
            if bars > len + 0.01 {
                c.notes.append("the progression is \(Notation.short(bars / bar)) bars but the pattern has \(sec.bars), so the end was cut")
            }
            ev = ev.filter { $0.beat < len - 0.01 }
            c.song.setChords(ev, section: at.section, use: at.use)
            c.said = "\(c.song.title(at)) chords: \(Progression.format(ev, barLength: bar, length: len, flats: c.song.key.prefersFlats))"
        },
        "add_pattern": Op(keys: ["name", "bars", "copy", "chords", "bar", "row", "color"]) { c in
            let name = try c.need("name")
            guard !c.song.sections.contains(where: { $0.name.lowercased() == name.lowercased() }) else {
                throw AssistError("There's already a pattern called \(name). To play it again, use the playlist op.")
            }
            guard !name.contains("@") else { throw AssistError("Pattern names can't contain @.") }
            var n = Section(name: name, bars: 4, color: c.song.sections.count)
            if let q = c.text("copy") {
                let p = try c.song.find(section: q, c.focus)
                if let x = c.song.seen(p) {
                    n = x
                    n.id = newID()
                    n.name = name
                    n.color = c.song.sections.count
                }
            }
            if let b = try c.number("bars", 1...512) {
                n.bars = Int(b)
                let len = c.song.length(of: n)
                n.chords = n.chords.filter { $0.beat < len - 0.01 }
            }
            if let v = try c.number("color", 0...9) { n.color = Int(v) }
            c.song.pin()
            c.song.sections.append(n)
            if let b = try c.number("bar", 1...2000) {
                let at = (b - 1) * c.song.barLength
                c.song.arrangement.append(SectionUse(section: n.id, at: at, row: max(0, Int(try c.number("row", 1...200) ?? 1) - 1)))
            }
            c.said = "New pattern \(name), \(n.bars) bars" + (c.text("copy").map { ", starting as a copy of \($0)" } ?? ", empty")
            if c.text("chords") != nil {
                var d = c
                d.o.json = ["pattern": .string(name), "chords": c.o["chords"]]
                try Changes.all["chords"]!.run(&d)
                c.song = d.song
                c.said += "; " + d.said
                c.notes += d.notes
            }
        },
        "edit_pattern": Op(keys: ["pattern", "name", "bars", "tempo", "transpose", "color", "steps", "swing", "double", "clear", "chords"])
        { c in
            let at = try c.place()
            let old = c.song.title(at)
            guard let i = c.song.sectionIndex(at.section) else { return }
            var did: [String] = []
            if let n = c.text("name") {
                if let u = at.use, let k = c.song.arrangement.firstIndex(where: { $0.id == u }) {
                    c.song.arrangement[k].variation.name = n
                } else {
                    c.song.sections[i].name = n
                }
                did.append("called \(n)")
            }
            if let b = try c.number("bars", 1...512) {
                let was = Set(c.song.arrangement.filter { $0.section == at.section && $0.span == nil }.map(\.id))
                c.song.setBars(Int(b), section: at.section)
                did.append("\(Int(b)) bars")
                let cut = c.song.placed.filter { was.contains($0.use.id) && $0.use.span != nil }
                if !cut.isEmpty {
                    c.notes.append(
                        "its block at bar \(cut.map { Notation.short($0.start / c.song.barLength + 1) }.joined(separator: ", ")) stays \(Notation.short(cut[0].length / c.song.barLength)) bars, because another block follows in that row; use the playlist op to make room"
                    )
                }
            }
            if !c.o["tempo"].isNull {
                let t = try c.number("tempo", 0...300) ?? 0
                guard t == 0 || t >= 20 else { throw AssistError("A pattern's tempo is 20 to 300, or 0 for the song's own.") }
                c.song.sections[i].tempo = t == 0 ? nil : t
                did.append(t == 0 ? "the song's tempo" : "\(Notation.short(t)) bpm")
            }
            if let n = try c.number("transpose", -24...24) {
                let us = c.song.arrangement.indices.filter {
                    at.use == nil ? c.song.arrangement[$0].section == at.section : c.song.arrangement[$0].id == at.use
                }
                for k in us { c.song.arrangement[k].variation.transpose = Int(n) }
                did.append("raised \(Int(n)) semitones")
            }
            if let n = try c.number("color", 0...9) {
                c.song.sections[i].color = Int(n)
                did.append("recolored")
            }
            if let g = try Notation.grid(c.text("steps")) {
                c.song.setGrid(g, section: at.section)
                did.append("\(c.text("steps")!) steps")
            }
            if let v = try c.number("swing", 50...75) {
                c.song.setSwing(v, section: at.section)
                did.append("swing \(Notation.short(v, 0))%")
            }
            if c.o["double"].bool == true {
                c.song.double(section: at.section)
                did.append("twice as long, repeating what's there")
            }
            if c.o["clear"].bool == true {
                c.song.clear(section: at.section)
                did.append("emptied")
            }
            if c.text("chords") != nil {
                var d = c
                d.o.json = ["pattern": .string(c.song.title(at)), "chords": c.o["chords"]]
                try Changes.all["chords"]!.run(&d)
                c.song = d.song
                did.append("chords " + (d.said.components(separatedBy: "chords: ").last ?? ""))
                c.notes += d.notes
            }
            guard !did.isEmpty else {
                throw AssistError("Give it a name, bars, tempo, transpose, color, steps, swing, chords, double or clear.")
            }
            c.said = "\(old): " + did.joined(separator: ", ")
        },
        "delete_pattern": Op(keys: ["pattern"]) { c in
            let at = try c.place()
            let n = c.song.title(at)
            if let u = at.use {
                guard c.song.arrangement.count > 1 else { throw AssistError("It's the only block in the song.") }
                c.song.arrangement.removeAll { $0.id == u }
            } else {
                guard c.song.sections.count > 1 else {
                    throw AssistError("It's the only pattern, so it can't go. Clear its parts instead.")
                }
                c.song.sections.removeAll { $0.id == at.section }
                c.song.arrangement.removeAll { $0.section == at.section }
            }
            c.said = "Removed \(n)"
        },
        "playlist": Op(keys: ["blocks", "add"]) { c in
            guard let list = c.o["blocks"].list?.map({ $0.object ?? [:] }), !list.isEmpty else {
                throw AssistError("\"blocks\" is a list like [{\"pattern\": \"Pattern 1\", \"bar\": 1, \"bars\": 8, \"row\": 1}].")
            }
            var out: [SectionUse] = []
            let bar = c.bar
            for b in list {
                if let x = b.keys.first(where: { !["pattern", "bar", "bars", "row", "transpose", "muted"].contains($0) }) {
                    throw AssistError("A block doesn't take \"\(x)\". It takes pattern, bar, bars, row, transpose, muted.")
                }
                let p = try c.song.find(section: b["pattern"]?.text ?? { throw AssistError("Every block needs a \"pattern\".") }(), c.focus)
                guard let at = b["bar"]?.number, at >= 1, at <= 2000 else {
                    throw AssistError("Every block needs the \"bar\" it starts in, counting from 1.")
                }
                let n = b["bars"]?.number
                let full = c.song.section(p.section).map(c.song.length) ?? bar
                if let n, n <= 0 || n > 500 { throw AssistError("\"bars\" is how long the block lasts.") }
                func number(_ k: String, _ d: Double) -> Double? { b[k]?.isNull == false ? b[k]!.number : d }
                guard let up = number("transpose", 0), abs(up) <= 24 else {
                    throw AssistError("A block's \"transpose\" goes from -24 to 24 semitones.")
                }
                guard let row = number("row", 1), (1...200).contains(row) else {
                    throw AssistError("A block's \"row\" goes from 1 to 200.")
                }
                var v = Variation()
                v.transpose = Int(up)
                let span = n.map { $0 * bar }
                out.append(
                    SectionUse(
                        section: p.section, variation: v, at: (at - 1) * bar, row: Int(row) - 1,
                        span: span.flatMap { abs($0 - full) < 0.01 ? nil : $0 }))
                if b["muted"]?.bool == true { out[out.count - 1].muted = true }
            }
            if c.o["add"].bool == true {
                c.song.pin()
                c.song.arrangement += out
            } else {
                // Regions that lie on tracks already stay, except where the new blocks go over them.
                let there = c.song.isTracked ? c.song.arrangement.filter { c.song.track(of: $0) != nil && !c.song.isEmptyRegion($0) } : []
                c.song.arrangement = there + out
            }
            c.said =
                "Playlist: "
                + c.song.placed.sorted { $0.start < $1.start }.map {
                    "\(c.song.section($0.use.section)?.name ?? "") \(Int($0.start / bar) + 1)–\(Int(($0.end / bar).rounded(.up)))"
                }.joined(separator: ", ")
        },
        "add_track": Op(keys: ["name", "sound", "kind", "like", "dry", "volume", "pan", "reverb", "echo", "color"]) { c in
            let kind = c.text("kind") ?? "sound"
            guard ["sound", "voice", "audio", "bus", "guide"].contains(kind) else {
                throw AssistError(
                    "\"kind\" is sound (the default), voice for singing, audio for other recordings, guide for a melody to sing along to, or bus for shared effects."
                )
            }
            if kind == "guide" {
                guard c.song.isTracked else { throw AssistError("Only songs made of tracks have a guide melody.") }
                let id = c.song.addGuide(named: c.text("name"))
                if let q = c.text("sound") {
                    let p = try sound(q)
                    guard !p.isDrums else { throw AssistError("\(p.name) is a drum kit, and a guide sings notes.") }
                    try c.edit(id) { $0.sound = Sound(preset: p.name) }
                }
                _ = try mix(&c, id)
                c.said = "New guide track \(c.song.track(id)!.name), empty so far. What's on it plays along, and exports leave it out"
                return
            }
            var t: Track
            var fresh: SavedChannel?
            if let l = c.text("like") {
                let o = try c.song.find(track: l, c.focus, any: true)
                guard o.kind == .audio else { throw AssistError("\"like\" is for another voice. \(o.name) isn't a recording.") }
                t = c.song.voice(like: o, named: c.text("name"))
            } else if kind == "voice", c.o["dry"].bool == true {
                // Asked for a voice without anything on it, nothing may come along from the last one: not its effects, and not its tuning, timing or gain either.
                t = c.song.voice(like: nil, named: c.text("name"))
                t.effects = []
                t.sends = [:]
            } else if kind == "voice" {
                let o = c.song.tracks.first(where: c.song.isVoice)
                t = c.song.voice(like: o, named: c.text("name"))
                // The first one starts with what the musician set up for their microphone.
                if o == nil { fresh = Shelf.now.firstVoice }
            } else if kind == "sound" {
                let p = try sound(c.need("sound"))
                t = Track(
                    name: c.text("name") ?? p.name, kind: p.isDrums ? .drums : .instrument, color: c.song.parts.count % 10,
                    sound: Sound(preset: p.name), volume: -6)
                t.effects = p.effects.map { EffectSlot($0.type, $0.params, bypass: $0.bypass) }
                if c.song.track("reverb") != nil, p.category != "Bass" { t.sends["reverb"] = p.isDrums ? -30 : -18 }
            } else {
                t = Track(
                    name: c.text("name") ?? (kind == "bus" ? "Bus" : "Audio"), kind: kind == "bus" ? .bus : .audio,
                    color: c.song.parts.count % 10, volume: kind == "bus" ? 0 : -6)
            }
            // A new song begins with drums nobody has touched. Asked for drums with another kit, those are meant, and not a second track beside them.
            if kind == "sound", c.text("like") == nil,
                let i = c.song.tracks.firstIndex(where: { $0.name.lowercased() == t.name.lowercased() && $0.kind == t.kind }),
                c.song.isEmpty(c.song.tracks[i].id), c.song.tracks[i].effects.isEmpty, c.song.tracks[i].automation == nil
            {
                let id = c.song.tracks[i].id
                c.song.tracks[i].sound = t.sound
                c.song.tracks[i].effects = t.effects
                c.song.tracks[i].sends = t.sends
                _ = try mix(&c, id)
                c.said = "\(c.song.tracks[i].name) was empty, so it's this track, with \(t.sound?.preset ?? "") now"
                return
            }
            if c.song.tracks.contains(where: { $0.name.lowercased() == t.name.lowercased() }) {
                let b = t.name
                var k = 2
                while c.song.tracks.contains(where: { $0.name.lowercased() == "\(b) \(k)".lowercased() }) { k += 1 }
                t.name = "\(b) \(k)"
                c.notes.append("\(b) was taken, so it's called \(t.name)")
            }
            c.song.tracks.insert(t, at: c.song.insertion)
            if let fresh { c.song.use(fresh, on: t.id) }
            _ = try mix(&c, t.id)
            let n = c.song.track(t.id)!
            c.said = "New track \(n.name)" + (n.sound.map { " with \($0.preset)" } ?? "") + ", \(Notation.short(n.volume, 1)) dB"
            // What the next take gets without anybody asking has to be said, or it's found by ear.
            if let k = n.takes {
                let w = [
                    abs(k.gain) > 0.05 ? "\(Notation.short(k.gain, 1)) dB gain" : nil,
                    k.tuning.on ? "pitch correction \(Int((k.tuning.strength * 100).rounded()))%" : nil,
                    k.useFeel ? "timing quantized" : nil,
                    (k.denoise ?? 0) > 0 ? "noise reduction" : nil, k.repair?.isOff == false ? "repairs" : nil,
                ].compactMap { $0 }
                if !w.isEmpty { c.said += ". What's sung on it gets, like the voice before: " + w.joined(separator: ", ") }
            }
        },
        "edit_track": Op(keys: [
            "track", "name", "sound", "volume", "pan", "pan_both_sides", "mute", "solo", "reverb", "echo", "sends", "output", "position",
            "color", "input",
            "stereo_input", "hear_input", "guide", "group", "folded", "midi_out", "midi_channel", "sends_before_fader", "hidden", "locked",
            "notes",
        ]) { c in
            let t = try c.track(any: true)
            var did: [String] = []
            if let n = c.text("name") {
                try c.edit(t.id) { $0.name = n }
                did.append("called \(n)")
            }
            if let q = c.text("sound") {
                let p = try sound(q)
                guard t.kind == .instrument || t.kind == .drums else {
                    throw AssistError("\(t.name) isn't an instrument, so it has no sound.")
                }
                guard p.isDrums == (t.kind == .drums) else {
                    throw AssistError(
                        "\(p.name) is \(p.isDrums ? "a drum kit" : "not a drum kit"), and \(t.name) is \(t.kind == .drums ? "a drum track" : "an instrument"). Add a new track for it."
                    )
                }
                try c.edit(t.id) { $0.take(p) }
                did.append("plays \(p.name)")
            }
            did += try mix(&c, t.id)
            if let n = try c.number("position", 1...200) {
                guard t.kind != .master, t.kind != .bus, let i = c.song.trackIndex(t.id) else {
                    throw AssistError("Only instruments and recordings can be moved.")
                }
                let x = c.song.tracks.remove(at: i)
                c.song.tracks.insert(x, at: min(Int(n) - 1, c.song.insertion))
                did.append("moved to row \(Int(n))")
            }
            if let b = c.o["guide"].bool {
                guard t.kind == .instrument else { throw AssistError("Only an instrument can be a guide melody.") }
                try c.edit(t.id) { $0.guide = b ? true : nil }
                did.append(b ? "a guide to sing along to, left out of exports" : "part of the song, no guide any more")
            }
            if t.kind == .audio {
                if let w = c.text("input"), Double(w) == nil {
                    c.o.json = .object((c.o.json.object ?? [:]).filter { $0.key != "input" })
                    did.append("records the microphone chosen in the settings")
                    c.notes.append("which microphone is a setting (settings, input); here goes only its channel number")
                }
                if let n = try c.number("input", 1...64) {
                    try c.edit(t.id) { $0.input = Int(n) - 1 }
                    did.append("records input \(Int(n))")
                }
                if let b = c.o["stereo_input"].bool {
                    try c.edit(t.id) { $0.stereoInput = b }
                    did.append(b ? "in stereo" : "in mono")
                }
                if let b = c.o["hear_input"].bool {
                    try c.edit(t.id) { $0.monitor = b }
                    did.append(b ? "you hear yourself" : "you don't hear yourself")
                }
            }
            guard !did.isEmpty else { throw AssistError("Say what to change about it.") }
            c.said = "\(t.name): " + did.joined(separator: ", ")
        },
        "duplicate_track": Op(keys: ["track", "name"]) { c in
            var t = try c.track()
            let old = t.id
            let n = t.name
            t = t.copied()
            t.name = c.text("name") ?? "\(n) 2"
            c.song.tracks.insert(t, at: (c.song.trackIndex(old) ?? 0) + 1)
            if c.song.isTracked {
                let keep = c.song.tracks
                c.song.copyRegions(c.song.regions(on: old).map(\.use.id), to: t.id)
                c.song.tracks = keep
            } else {
                for i in c.song.sections.indices { c.song.sections[i].parts[t.id] = c.song.sections[i].parts[old] }
                for i in c.song.arrangement.indices {
                    c.song.arrangement[i].variation.parts[t.id] = c.song.arrangement[i].variation.parts[old]
                }
            }
            c.said = "Copied \(n) to \(t.name)"
        },
        "delete_track": Op(keys: ["track"]) { c in
            let t = try c.song.find(track: c.need("track"), c.focus, any: true)
            guard t.kind != .master else { throw AssistError("The master can't be deleted.") }
            c.song.remove(track: t.id)
            c.said = "Deleted \(t.name)"
        },
        "drums": Op(keys: ["track", "pattern", "lines", "steps", "replace", "groove", "bars"]) { c in
            let t = try c.track()
            let at = try c.place()
            let grid = try Notation.grid(c.text("steps")) ?? 0.25
            let bar = c.bar
            guard t.kind == .drums else {
                throw AssistError(
                    "\(t.name) isn't a drum track. Drum tracks: \(c.song.parts.filter { $0.kind == .drums }.map(\.name).joined(separator: ", "))."
                )
            }
            guard let lines = c.o["lines"].object, !lines.isEmpty else {
                throw AssistError("\"lines\" maps drums to patterns, like {\"Kick\": \"X...x...\"}.")
            }
            let len = c.song.context(at)?.length ?? bar
            // A number is how long the beat goes on. Only a list means single bars.
            let long = c.o["bars"].number != nil
            let only = try (long ? nil : c.o["bars"].list)?.map { j -> Int in
                guard let b = j.number.map({ Int($0) }), b >= 1, Double(b - 1) * bar < len - 0.01 else {
                    throw AssistError("\"bars\" are bar numbers inside the pattern, like [4, 8].")
                }
                return b
            }
            var pads: Set<Int>?
            if let s = t.sound, case .drums(let k) = Library.preset(s.preset).engine { pads = Set(k.pads.map(\.pitch)) }
            var notes: [String] = []
            var did: [String] = []
            var w = c.song
            try w.editPart(t.id, at) { p, s in
                if c.o["replace"].bool == true { p.lanes = [] }
                for (n, j) in lines.sorted(by: { order($0.key, p) < order($1.key, p) }) {
                    let d = try Notation.drum(n, in: p)
                    let i = p.lanes.firstIndex { $0.steps.first?.notes.first?.pitch == d.pitch }
                    if let only {
                        // Just these bars; the rest of the pattern is written out around them.
                        let new = try j.text.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }.map {
                            try Notation.rhythm($0, name: d.name, grid: grid)
                        }
                        if let new, new.length > bar + 0.001 {
                            throw AssistError("\(d.name) has \(new.stepCount) steps. With \"bars\", write one bar.")
                        }
                        if let pads, !pads.contains(d.pitch) { throw AssistError("\(t.sound?.preset ?? "This kit") has no \(d.name).") }
                        var r =
                            i.flatMap { s.rhythm(p.lanes[$0].rhythm) }.map { NoteEdit.repeated($0, to: len) }
                            ?? Rhythm(name: d.name, length: len, grid: grid)
                        r.id = newID()
                        if let new, new.grid < r.grid { r.grid = new.grid }
                        for b in only {
                            let a = Double(b - 1) * bar
                            r.hits.removeAll { $0.time >= a - 0.03 && $0.time < a + bar - 0.03 }
                            r.hits += (new.map { NoteEdit.repeated($0, to: bar).hits } ?? []).map {
                                var h = $0
                                h.time += a
                                return h
                            }
                        }
                        r.hits.sort { $0.time < $1.time }
                        s.rhythms.append(r)
                        if let i {
                            p.lanes[i].rhythm = r.id
                        } else {
                            p.lanes.append(
                                Lane(
                                    name: d.name, steps: [NoteStep([d.pitch])], rhythm: r.id, articulation: Articulation(.ring),
                                    follow: .off))
                        }
                        did.append("\(d.name) in bar \(only.map(String.init).joined(separator: ", ")) \(new?.pattern ?? "rests")")
                        continue
                    }
                    guard let text = j.text, !text.trimmingCharacters(in: .whitespaces).isEmpty else {
                        if let i {
                            p.lanes.remove(at: i)
                            did.append("\(d.name) removed")
                        }
                        continue
                    }
                    if let pads, !pads.contains(d.pitch) { throw AssistError("\(t.sound?.preset ?? "This kit") has no \(d.name).") }
                    let r = try Notation.rhythm(text, name: d.name, grid: grid)
                    s.rhythms.append(r)
                    if abs((r.length / bar) - (r.length / bar).rounded()) > 0.001,
                        abs((bar / r.length) - (bar / r.length).rounded()) > 0.001
                    {
                        notes.append(
                            "\(d.name) has \(r.stepCount) steps (\(Notation.short(r.length)) beats), which doesn't line up with the \(Notation.short(bar))-beat bar"
                        )
                    }
                    if let i {
                        p.lanes[i].rhythm = r.id
                        p.lanes[i].muted = false
                    } else {
                        p.lanes.append(
                            Lane(name: d.name, steps: [NoteStep([d.pitch])], rhythm: r.id, articulation: Articulation(.ring), follow: .off))
                    }
                    did.append("\(d.name) \(r.pattern)")
                }
                if let f = c.text("groove") {
                    p.feel = try feel(f, s).id
                    p.push = 0
                }
            }
            c.song = w
            c.notes += notes + quiet(c.song, t, at)
            c.said = "\(t.name) in \(c.song.title(at)): " + did.joined(separator: " | ")
        },
        "notes": Op(keys: ["track", "pattern", "notes", "mode", "from", "to"]) { c in
            let t = try c.track()
            let at = try c.place()
            let bar = c.bar
            guard t.kind == .instrument else {
                throw AssistError("\(t.name) doesn't play notes\(t.kind == .drums ? ". Use the drums op" : "").")
            }
            guard let cx = c.song.context(at) else { return }
            let mode = c.text("mode") ?? "replace"
            guard ["replace", "add", "remove"].contains(mode) else { throw AssistError("\"mode\" is replace, add or remove.") }
            func edge(_ k: String, _ d: Double) throws -> Double {
                guard let v = c.text(k) else { return d }
                guard let b = Notation.beat(v, bar: bar) else { throw AssistError("\"\(k)\" is a position like \"3:1\".") }
                return b
            }
            let lo = try edge("from", 0)
            let hi = try edge("to", cx.length)
            guard hi > lo else { throw AssistError("\"to\" has to come after \"from\".") }
            let text = c.o["notes"].list?.compactMap(\.text).joined(separator: "\n") ?? ""
            let art = Library.preset(t.sound?.preset ?? "").articulation
            var warn: [String] = []
            var count = 0
            var w = c.song
            try w.editPart(t.id, at) { p, s in
                let had = NoteEdit.solid(p, in: cx, rhythms: s.rhythms, feels: s.feels)
                let id = p.lanes.first?.id ?? newID()
                var new = try Notation.notes(text, lane: id, bar: bar, length: cx.length)
                // Counted from the region's own beginning instead of the song's: it's clear what was meant, so it isn't sent back.
                if mode != "remove", Notation.before > 0.01, new.contains(where: { $0.time < lo - 1e-6 }),
                    new.allSatisfy({ $0.time + Notation.before >= lo - 1e-6 && $0.time + Notation.before < hi - 1e-6 })
                {
                    for i in new.indices { new[i].time += Notation.before }
                    warn.append("the places were counted from the start of this region")
                }
                if p.lanes.isEmpty {
                    p.lanes = [
                        Lane(id: id, name: t.name, rhythm: "", articulation: art.style == .cut ? Articulation(.legato) : art, follow: .off)
                    ]
                }
                var all: [GridNote]
                switch mode {
                case "remove":
                    let gone = new
                    all = had.filter { n in
                        !(text.isEmpty
                            ? n.time >= lo - 0.02 && n.time < hi - 0.02
                            : gone.contains { $0.pitch == n.pitch && abs($0.time - n.time) < 0.07 })
                    }
                case "add": all = had.filter { n in !new.contains { $0.pitch == n.pitch && abs($0.time - n.time) < 0.02 } } + new
                default:
                    guard !new.isEmpty else { throw AssistError("There are no notes. To empty a part, use the clear op.") }
                    let whole = c.text("from") == nil && c.text("to") == nil
                    if whole { p.lanes = [p.lanes[0]] }
                    if let x = new.first(where: { $0.time < lo - 1e-6 || $0.time >= hi - 1e-6 }) {
                        throw AssistError("The note at \(Notation.position(x.time, bar: bar)) is outside the part being replaced.")
                    }
                    all = (whole ? [] : had.filter { $0.time < lo - 0.02 || $0.time >= hi - 0.02 }) + new
                }
                count = all.count
                let g = s.feel(p.feel)?.grid ?? 0.25
                for i in p.lanes.indices {
                    let (l, r) = NoteEdit.write(all, to: p.lanes[i], in: cx, grid: g)
                    p.lanes[i] = l
                    s.rhythms.append(r)
                }
                p.lanes.removeAll { $0.source == .written && $0.steps.isEmpty }
                let out = Set(
                    new.filter { n in
                        !s.key(at: Notation.before + n.time).contains(n.pitch)
                            && cx.chord(at: n.time)?.pitchClasses.contains(mod(n.pitch, 12)) != true
                    }
                    .map { mod($0.pitch, 12) })
                if !out.isEmpty {
                    warn.append(
                        "\(out.sorted().map { Pitch.className($0, flats: s.key.prefersFlats) }.joined(separator: ", ")) \(out.count == 1 ? "isn't" : "aren't") in \(s.key(at: Notation.before + lo).name) or the chord there"
                    )
                }
            }
            c.song = w
            c.notes += warn + quiet(c.song, t, at)
            c.said = "\(t.name) in \(c.song.title(at)): \(count) note\(count == 1 ? "" : "s")"
        },
        "groove": Op(keys: ["track", "pattern", "preset", "swing", "delay", "quantize", "humanize", "like"]) { c in
            let at = try c.place()
            let every = c.text("track")?.lowercased() == "all"
            let list = every ? c.song.parts.filter { c.song.part($0.id, at)?.isEmpty == false } : [try c.track()]
            var f =
                try c.text("preset").map { try feel($0, c.song) } ?? c.song.feel(list.first.flatMap { c.song.part($0.id, at)?.feel })
                ?? FeelLibrary.all[0]
            var own = false
            // How another track was played, taken as a groove.
            if let q = c.text("like") {
                let t = try c.song.find(track: q, c.focus)
                let all = c.song.regions(on: t.id)
                guard let st = c.store,
                    let u = all.first(where: { $0.start <= Notation.before + 0.01 && $0.end > Notation.before }) ?? all.first,
                    let g = st.groove(of: u.use.id, in: c.song, named: "\(t.name) Groove")
                else { throw AssistError("There's too little on \(t.name) to take a groove from.") }
                f = g
                c.song.feels.append(g)
            }
            if let v = try c.number("swing", 50...75) {
                f.swing = v
                own = true
            }
            if let v = try c.number("delay", -40...40) {
                f.push = v
                own = true
            }
            if let v = try c.number("quantize", 0...100) {
                f.tighten = v / 100
                own = true
            }
            if let v = try c.number("humanize", 0...25) {
                f.human = v
                f.humanVelocity = v / 120
                own = true
            }
            guard own || c.text("preset") != nil || c.text("like") != nil else {
                throw AssistError("Give it a preset by name, another track to be like, or swing, delay, quantize or humanize.")
            }
            if own {
                f.id = newID()
                f.name = every ? "Shared groove" : "\(list[0].name) groove"
                c.song.feels.append(f)
            }
            for t in list {
                guard c.song.part(t.id, at)?.isEmpty == false else {
                    throw AssistError("\(t.name) has nothing in \(c.song.title(at)) yet.")
                }
                c.song.editPart(t.id, at) { p, _ in
                    p.feel = f.id
                    p.push = 0
                }
            }
            c.said = "\(every ? "Every part" : list[0].name) in \(c.song.title(at)): \(Describe.feel(f))"
        },
        "velocity": Op(keys: ["track", "pattern", "amount", "drum"]) { c in
            let t = try c.track()
            let at = try c.place()
            guard let k = try c.number("amount", 10...300) else {
                throw AssistError("\"amount\" is a percentage: 80 is softer, 120 is harder.")
            }
            let only = try c.text("drum").map { try Notation.drum($0, in: c.song.part(t.id, at)).pitch }
            c.song.editPart(t.id, at) { p, s in
                for i in p.lanes.indices where only == nil || p.lanes[i].steps.first?.notes.first?.pitch == only {
                    if var r = s.rhythm(p.lanes[i].rhythm) {
                        r.id = newID()
                        for h in r.hits.indices { r.hits[h].velocity = min(1, max(0.05, r.hits[h].velocity * k / 100)) }
                        s.rhythms.append(r)
                        p.lanes[i].rhythm = r.id
                    }
                }
            }
            c.said = "\(t.name) in \(c.song.title(at)) is played at \(Int(k))% of its velocity"
        },
        "move_notes": Op(keys: ["track", "pattern", "semitones", "beats"]) { c in
            let t = try c.track()
            let at = try c.place()
            guard t.kind == .instrument, let cx = c.song.context(at) else { throw AssistError("\(t.name) doesn't play notes.") }
            let n = Int(try c.number("semitones", -48...48) ?? 0)
            let b = try c.number("beats", -64...64) ?? 0
            guard n != 0 || b != 0 else { throw AssistError("Say how far: semitones, beats, or both.") }
            var lost = 0
            c.song.editPart(t.id, at) { p, s in
                let g = s.feel(p.feel)?.grid ?? 0.25
                let all = NoteEdit.solid(p, in: cx, rhythms: s.rhythms, feels: s.feels).map {
                    var x = $0
                    x.time += b
                    x.pitch = min(127, max(0, x.pitch + n))
                    return x
                }
                let kept = all.filter { $0.time > -0.01 && $0.time < cx.length - 0.01 }
                lost = all.count - kept.count
                for i in p.lanes.indices {
                    let (l, r) = NoteEdit.write(kept, to: p.lanes[i], in: cx, grid: g)
                    p.lanes[i] = l
                    s.rhythms.append(r)
                }
            }
            if lost > 0 { c.notes.append("\(lost) note\(lost == 1 ? "" : "s") went past the edge and disappeared") }
            c.said = "Moved \(t.name) in \(c.song.title(at))"
        },
        "quantize": Op(keys: ["track", "pattern", "grid", "strength"]) { c in
            let much = (try c.number("strength", 1...100) ?? 100) / 100
            let t = try c.track()
            let at = try c.place()
            let g = try Notation.grid(c.text("grid")) ?? 0.25
            guard let cx = c.song.context(at), c.song.part(t.id, at)?.lanes.isEmpty == false else {
                throw AssistError("\(t.name) has no notes in \(c.song.title(at)).")
            }
            c.song.editPart(t.id, at) { p, s in
                if t.kind == .drums {
                    for i in p.lanes.indices {
                        if var r = s.rhythm(p.lanes[i].rhythm) {
                            r.id = newID()
                            for h in r.hits.indices {
                                let t = r.hits[h].time
                                r.hits[h].time = min(r.length - g, max(0, t + ((t / g).rounded() * g - t) * much))
                                r.hits[h].exact = true
                            }
                            s.rhythms.append(r)
                            p.lanes[i].rhythm = r.id
                        }
                    }
                    return
                }
                let all = NoteEdit.solid(p, in: cx, rhythms: s.rhythms, feels: s.feels).map { n -> GridNote in
                    var n = n
                    n.time = min(cx.length - g, max(0, n.time + ((n.time / g).rounded() * g - n.time) * much))
                    n.exact = true
                    return n
                }
                for i in p.lanes.indices {
                    let (l, r) = NoteEdit.write(all, to: p.lanes[i], in: cx, grid: g)
                    p.lanes[i] = l
                    s.rhythms.append(r)
                }
            }
            c.said =
                "\(t.name) in \(c.song.title(at)) \(much < 1 ? "is \(Int(much * 100))% closer to" : "sits exactly on") the \(Notation.gridName(g)) grid"
        },
        "clear": Op(keys: ["track", "pattern"]) { c in
            let t = try c.track()
            let at = try c.place()
            c.song.editPart(t.id, at) { p, _ in p = Part(feel: p.feel) }
            c.said = "\(t.name) is empty in \(c.song.title(at))"
        },
        "copy_part": Op(keys: ["track", "from", "to", "to_track"]) { c in
            let t = try c.track()
            let a = try c.song.find(section: c.need("from"), c.focus)
            let into = try c.text("to_track").map { try c.song.find(track: $0, c.focus) } ?? t
            guard into.kind == t.kind else { throw AssistError("\(t.name) and \(into.name) are different kinds of track.") }
            guard let p = c.song.part(t.id, a), !p.isEmpty else { throw AssistError("\(t.name) has nothing in \(c.song.title(a)).") }
            guard let to = c.o["to"].list?.compactMap(\.text), !to.isEmpty else {
                throw AssistError("\"to\" is a pattern, or a list of them.")
            }
            let ps = try to.map { try c.song.find(section: $0, c.focus) }
            for b in ps { c.song.editPart(into.id, b) { q, _ in q = p } }
            c.said =
                "Copied \(t.name) from \(c.song.title(a)) to \(into.id == t.id ? "" : into.name + " in ")\(ps.map { c.song.title($0) }.joined(separator: ", "))"
        },
        "mute_part": Op(keys: ["track", "pattern", "muted"]) { c in
            let t = try c.track()
            let at = try c.place()
            let m = c.o["muted"].bool ?? true
            guard c.song.part(t.id, at)?.isEmpty == false else { throw AssistError("\(t.name) has nothing in \(c.song.title(at)).") }
            c.song.editPart(t.id, at) { p, _ in p.muted = m }
            c.said = "\(t.name) \(m ? "sits out" : "plays in") \(c.song.title(at))"
        },
        "sound": Op(keys: ["track", "set", "reset", "save", "use", "forget", "new_tracks"]) { c in
            if let q = c.text("forget") {
                guard let n = Shelf.now.soundNames.first(where: { $0.lowercased() == q.lowercased() }) else {
                    throw AssistError("There's no saved sound called \"\(q)\".")
                }
                Shelf.change { $0.forget(sound: n) }
                c.said = "The saved sound \(n) is gone"
                return
            }
            let t = try c.track()
            if let q = c.text("new_tracks") {
                guard t.kind != .audio else { throw AssistError("What new voices start with is set with channel_preset.") }
                let n = Shelf.now.soundNames.first { $0.lowercased() == q.lowercased() }
                guard n != nil || q.lowercased() == "none" else { throw AssistError("There's no saved sound called \"\(q)\".") }
                let k =
                    n.flatMap { Shelf.now.sounds?[$0] }.map { Library.preset($0.sound.preset).isDrums ? TrackKind.drums : .instrument }
                    ?? t.kind
                Shelf.change { $0.starts = ($0.starts ?? [:]).merging([k.rawValue: n ?? ""]) { $1 }.filter { !$0.value.isEmpty } }
                c.said =
                    "New \(k == .drums ? "drum" : "instrument") tracks start with \(n ?? (k == .drums ? "808 Kit" : "Grand Piano")) from now on"
                return
            }
            if let n = c.text("save") {
                guard SavedSound.can(t) else {
                    throw AssistError("\(t.name) is made of recordings in this song, so only this song can play it.")
                }
                Shelf.change { $0.sounds = ($0.sounds ?? [:]).merging([n: SavedSound(t)]) { $1 } }
                c.said = "The sound of \(t.name) is kept for every song as \(n). The musician finds it under My Sounds in the browser"
                return
            }
            if let q = c.text("use") {
                let all = Shelf.now.soundNames
                guard let n = all.first(where: { $0.lowercased() == q.lowercased() }), let s = Shelf.now.sounds?[n] else {
                    if let p = Library.presets.first(where: { $0.name.lowercased() == q.lowercased() }) {
                        throw AssistError("\(p.name) isn't one of the musician's saved sounds but one of Composr's own. " + another(p.name))
                    }
                    throw AssistError(
                        "There's no saved sound called \"\(q)\". "
                            + (all.isEmpty ? "None are saved yet." : "Saved: \(all.joined(separator: ", "))."))
                }
                guard Library.preset(s.sound.preset).isDrums == (t.kind == .drums) else {
                    throw AssistError("\(n) is \(t.kind == .drums ? "an instrument, not a drum kit" : "a drum kit, not an instrument").")
                }
                try c.edit(t.id) { s.apply(to: &$0) }
                c.said = "\(t.name) plays \(n) now, one of the musician's own sounds"
                return
            }
            guard let s = t.sound else { throw AssistError("\(t.name) has no sound controls.") }
            let p = s.sampler == nil ? Library.preset(s.preset) : .userAudio
            var did: [String] = []
            if c.o["reset"].bool == true {
                try c.edit(t.id) {
                    $0.sound?.params = [:]
                    $0.sound?.macros = [:]
                }
                did.append("back to the preset")
            }
            for (k, v) in (c.o["set"].object ?? [:]).sorted(by: { $0.key < $1.key }) {
                switch try Controls.find(k, in: p) {
                case .macro(let i, let name, let sp):
                    guard let n = v.number ?? v.text.flatMap({ Double($0.replacingOccurrences(of: "%", with: "")) }), (0...100).contains(n)
                    else { throw AssistError("\(name) goes from 0 to 100.") }
                    try c.edit(t.id) { if $0.sound != nil { p.turn(i, to: n / 100, &$0.sound!) } }
                    did.append("\(name) \(Int(n))%" + (sp.map { " (\($0.text($0.value(Float(n / 100)))))" } ?? ""))
                case .param(let sp):
                    let n = try Value.parse(v, sp)
                    try c.edit(t.id) { $0.sound?.params[sp.id] = n }
                    did.append("\(sp.group.isEmpty ? "" : sp.group + " ")\(sp.name) \(sp.text(Float(n)))")
                }
            }
            guard !did.isEmpty else {
                let n = c.text("set").flatMap { q in Library.presets.first { $0.name.lowercased() == q.lowercased() }?.name }
                throw AssistError("\"set\" maps controls to values, like {\"Brightness\": 60}. " + another(n ?? "its exact name"))
            }
            c.said = "\(t.name) sound: " + did.joined(separator: ", ")
        },
        "channel_preset": Op(keys: ["track", "save", "use", "forget", "new_voices"]) { c in
            func kept(_ q: String) throws -> String {
                let all = (Shelf.now.channels ?? [:]).keys.sorted()
                guard let n = all.first(where: { $0.lowercased() == q.lowercased() }) else {
                    throw AssistError(
                        "There's no channel preset called \"\(q)\". "
                            + (all.isEmpty ? "None are saved yet." : "Saved: \(all.joined(separator: ", ")).")
                            + " Ready-made ones for voices are set with vocal_preset.")
                }
                return n
            }
            if let q = c.text("forget") {
                let n = try kept(q)
                Shelf.change { $0.forget(channel: n) }
                c.said = "The channel preset \(n) is gone"
                return
            }
            if let q = c.text("new_voices") {
                let n = q.lowercased() == "none" ? nil : try kept(q)
                if let n, Shelf.now.channels?[n]?.kind != .audio { throw AssistError("\(n) isn't for recordings.") }
                Shelf.change {
                    $0.starts = ($0.starts ?? [:]).merging([TrackKind.audio.rawValue: n ?? ""]) { $1 }.filter { !$0.value.isEmpty }
                }
                c.said =
                    n.map { "The first voice of a song starts with \($0) from now on" }
                    ?? "New voices start with the basic vocal chain again"
                return
            }
            let t = try c.track(any: true)
            if let n = c.text("save") {
                guard let x = c.song.saved(channel: t.id) else {
                    throw AssistError("\(t.name) plays a sound: the sound op with save keeps it together with its effects.")
                }
                Shelf.change { $0.channels = ($0.channels ?? [:]).merging([n: x]) { $1 } }
                c.said =
                    "The whole channel \(t.name) is kept for every song as \(n): effects, sends, level"
                    + (t.kind == .audio ? ", pitch correction and repairs" : "") + ". \(Describe.whereSaved)"
                return
            }
            let n = try kept(c.need("use"))
            guard let x = Shelf.now.channels?[n] else { return }
            guard x.fits(t.kind) else {
                let w: [TrackKind: String] = [.audio: "recordings", .bus: "a bus", .master: "the master"]
                throw AssistError("\(n) was made for \(w[x.kind] ?? "something else"), and \(t.name) is something else.")
            }
            c.song.use(x, on: t.id)
            c.said =
                "\(t.name) is set up like \(n): "
                + (c.song.track(t.id)?.effects.compactMap { EffectKind.find($0.type)?.name }.joined(separator: " → ") ?? "")
        },
        "chain": Op(keys: ["track", "from", "use", "save", "add", "forget"]) { c in
            if let q = c.text("forget") {
                guard let n = Shelf.now.chainNames.first(where: { $0.lowercased() == q.lowercased() }) else {
                    throw AssistError("There's no saved chain called \"\(q)\".")
                }
                Shelf.change { $0.chains[n] = nil }
                c.said = "The saved chain \(n) is gone"
                return
            }
            let t = try c.track(any: true)
            if let n = c.text("save") {
                guard !t.effects.isEmpty else { throw AssistError("\(t.name) has no effects to save.") }
                Shelf.change { $0.chains[n] = t.effects }
                c.said = "Saved \(t.name)'s effects as the chain \(n), for every song"
                return
            }
            let chain: [EffectSlot]
            let name: String
            if let f = c.text("from") {
                let o = try c.song.find(track: f, c.focus, any: true)
                chain = o.effects
                name = "\(o.name)'s effects"
            } else {
                let q = try c.need("use")
                guard let n = Shelf.now.chainNames.first(where: { $0.lowercased() == q.lowercased() }) else {
                    throw AssistError(
                        "There's no saved chain called \"\(q)\". "
                            + (Shelf.now.chains.isEmpty ? "None are saved yet." : "Saved: \(Shelf.now.chainNames.joined(separator: ", ")).")
                    )
                }
                chain = Shelf.now.chains[n] ?? []
                name = "the chain \(n)"
            }
            let adding = c.o["add"].bool == true
            try c.edit(t.id) { $0.take(chain, adding: adding) }
            c.said =
                "\(t.name) has \(name) now: "
                + (c.song.track(t.id)?.effects.compactMap { EffectKind.find($0.type)?.name }.joined(separator: " → ") ?? "")
        },
        "effect": Op(keys: [
            "track", "effect", "which", "set", "reset", "on", "remove", "duck_to", "carrier", "add", "position", "settings",
            "save_settings",
        ]) { c in
            let t = try c.track(any: true)
            // {add: "Reverb", settings: {…}} came from an assistant that guessed. The effect was added, and its values were dropped without a word.
            if c.text("effect") == nil, let n = c.text("add"), n.lowercased() != "true", var o = c.o.json.object {
                o["effect"] = .string(n)
                o["add"] = true
                c.o.json = .object(o)
            }
            if c.text("effect") != nil, let n = c.text("add"), c.o["add"].bool == nil, var o = c.o.json.object {
                // Named twice it's one more of the same. Two different names are two requests.
                guard n.lowercased() == c.text("effect")?.lowercased() else {
                    throw AssistError("\"add\" is true for another \(c.text("effect")!). For \(n), write an effect of its own.")
                }
                o["add"] = true
                c.o.json = .object(o)
            }
            let values = (c.o["settings"].object ?? [:]).merging(c.o["set"].object ?? [:]) { $1 }
            for k in ["set", "settings"] where !c.o[k].isNull && c.o[k].object == nil && (k == "set" || c.o[k].text == nil) {
                throw AssistError("\"\(k)\" maps controls to values, like {\"Mix\": \"20%\"}.")
            }
            let k = try effect(c.need("effect"))
            let same = t.effects.filter { $0.type == k.id }
            let w = Int(try c.number("which", 1...20) ?? 1)
            guard c.o["which"].isNull || same.indices.contains(w - 1) else { throw AssistError("\(t.name) has \(same.count) of those.") }
            let had = c.o["add"].bool == true ? nil : same.indices.contains(w - 1) ? same[w - 1] : nil
            if c.o["remove"].bool == true {
                guard let had else {
                    c.said = "\(t.name) has no \(k.name), so there was nothing to remove"
                    return
                }
                try c.edit(t.id) { $0.effects.removeAll { $0.id == had.id } }
                c.said = "\(t.name): \(k.name) removed"
                return
            }
            var e = had ?? .fresh(k.id)
            var did: [String] = []
            if c.o["reset"].bool == true {
                e.params = [:]
                did.append("reset")
            }
            if let q = c.text("settings") {
                let ready = ReadySettings.of(k.id)
                let all = Shelf.now.names(k.id) + ready.map(\.name)
                guard let n = all.first(where: { $0.lowercased() == q.lowercased() }) else {
                    throw AssistError(
                        "There are no \(k.name) settings called \"\(q)\". "
                            + (all.isEmpty ? "None are saved yet." : "There are: \(all.joined(separator: ", "))."))
                }
                e.params = Shelf.now.settings[k.id]?[n] ?? ready.first { $0.name == n }?.params ?? [:]
                did.append("settings \(n)")
            }
            for (n, v) in values.sorted(by: { $0.key < $1.key }) {
                let sp = try spec(n, k)
                let x = try Value.parse(v, sp)
                e.params[sp.id] = x
                did.append("\(sp.name) \(sp.text(Float(x)))")
            }
            if let b = c.o["on"].bool {
                e.bypass = !b
                did.append(b ? "on" : "off")
            }
            if let d = c.text("duck_to") ?? c.text("carrier") {
                guard ["comp", "gate", "expander", "vocoder"].contains(k.id) else {
                    throw AssistError("Only a Compressor, Gate, Expander or Vocoder can listen to another track.")
                }
                if d.lowercased() == "none" {
                    e.sidechain = nil
                    e.sidechainPad = nil
                    did.append(k.id == "vocoder" ? "sings the song's chords" : "listens to itself")
                } else {
                    // "Drums: Kick" is that drum alone. So is "Kick", when no track is called that.
                    let q = d.lowercased()
                    let one =
                        c.song.tracks.contains { $0.name.lowercased() == q }
                        ? nil
                        : c.song.drumsPlayed(besides: t.id).first {
                            $0.name.lowercased() == q || $0.name.lowercased().hasSuffix(": " + q)
                        }
                    let o = try one.flatMap { c.song.track($0.track) } ?? c.song.find(track: d, c.focus)
                    guard o.id != t.id else { throw AssistError("It already hears itself.") }
                    e.sidechain = o.id
                    e.sidechainPad = k.id == "vocoder" ? nil : one?.pad
                    did.append(k.id == "vocoder" ? "speaks through \(o.name)" : "ducks to \(one?.name ?? o.name)")
                }
            }
            if let n = c.text("save_settings") {
                let v = e.params
                Shelf.change { $0.settings[k.id, default: [:]][n] = v }
                did.append("settings saved as \(n)")
            }
            try c.edit(t.id) { x in
                if let i = x.effects.firstIndex(where: { $0.id == e.id }) {
                    x.effects[i] = e
                } else if x.kind == .master, let i = x.effects.firstIndex(where: { $0.type == "limiter" }), k.id != "limiter" {
                    x.effects.insert(e, at: i)
                } else {
                    x.effects.append(e)
                }
            }
            if let n = try c.number("position", 1...40) {
                try c.edit(t.id) { x in
                    guard let i = x.effects.firstIndex(where: { $0.id == e.id }) else { return }
                    let y = x.effects.remove(at: i)
                    x.effects.insert(y, at: min(Int(n) - 1, x.effects.count))
                }
                did.append("number \(Int(n)) in the chain")
            }
            c.said = "\(t.name): \(k.name) \(had == nil ? "added" : "changed")" + (did.isEmpty ? "" : " (\(did.joined(separator: ", ")))")
        },
        "automate": Op(keys: ["track", "pattern", "target", "control", "points", "hold"]) { c in
            if c.o["target"].isNull, let k = c.text("control") {
                var o = c.o.json.object ?? [:]
                o["target"] = .string(k)
                c.o.json = .object(o)
            }  // `show` calls it control
            var t = try c.track(any: true)
            let bar = c.bar
            let named =
                c.text("pattern").map { n in c.song.sections.contains { $0.track == nil && $0.name.lowercased() == n.lowercased() } }
                ?? false
            // In a song made of tracks a curve runs through the song, and its places are bars of the song.
            let whole = c.song.isTracked && !named
            if whole, let n = c.text("pattern") {
                // Counted from 1:1 of a part, the curve would have landed at the start of the song.
                throw AssistError(
                    "There's no pattern called \"\(n)\". On tracks a curve goes by bars of the song, so leave pattern out and write those.")
            }
            let at = whole ? Place("") : try c.place()
            // The one everybody asks for. It's added wide open, so nothing changes where the curve doesn't reach.
            if ["filter cutoff", "cutoff", "filter"].contains(c.text("target")?.lowercased() ?? ""),
                !t.effects.contains(where: { $0.type == "filter" })
            {
                try c.edit(t.id) { $0.effects.insert(EffectSlot("filter", ["cutoff": 20000]), at: 0) }
                t = c.song.track(t.id)!
                c.notes.append("a Filter was added to \(t.name) for this, open everywhere else")
            }
            let tg = try Controls.target(
                ["cutoff", "filter"].contains(c.text("target")?.lowercased() ?? "") ? "Filter Cutoff" : c.need("target"), t, c.song)
            let text = c.o["points"].list?.compactMap(\.text).joined(separator: ",") ?? ""
            let len = whole ? max(c.song.totalBeats, bar) : c.song.context(at)?.length ?? 0
            var pts: [AutomationPoint] = []
            for item in text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline }).map({
                $0.trimmingCharacters(in: .whitespaces)
            }) where !item.isEmpty {
                let w = item.split(maxSplits: 1, whereSeparator: \.isWhitespace).map(String.init)
                guard w.count == 2, let b = w[0].lowercased() == "end" ? len : Notation.beat(w[0], bar: bar), b <= len + 1e-6 else {
                    throw AssistError(
                        "Can't read the point \"\(item)\". Write position and value, like \"1:1 -20, 3:1 0, end 0\", inside the pattern.")
                }
                pts.append(AutomationPoint(b, try tg.read(.string(w[1])), hold: c.o["hold"].bool == true))
            }
            if whole {
                let p = pts.sorted { $0.beat < $1.beat }
                try c.edit(t.id) { x in
                    var l = x.automation ?? []
                    if let i = l.firstIndex(where: { $0.target == tg.id }) {
                        if let a = p.first?.beat, let b = p.last?.beat {
                            // Between its first and last point the new curve counts, elsewhere what was there.
                            l[i].points = (l[i].points.filter { $0.beat < a - 1e-6 || $0.beat > b + 1e-6 } + p).sorted { $0.beat < $1.beat }
                        } else {
                            l.remove(at: i)
                        }
                    } else if !p.isEmpty {
                        l.append(AutomationLane(target: tg.id, points: p))
                    }
                    x.automation = l.isEmpty ? nil : l
                }
                c.said =
                    "\(t.name) \(tg.name): "
                    + (pts.isEmpty
                        ? "no longer changes over time"
                        : "changes between \(Notation.position(p[0].beat, bar: bar)) and \(Notation.position(p[p.count - 1].beat, bar: bar))")
                return
            }
            c.song.editPart(t.id, at) { p, _ in
                p.automation.removeAll { $0.target == tg.id }
                if !pts.isEmpty { p.automation.append(AutomationLane(target: tg.id, points: pts.sorted { $0.beat < $1.beat })) }
            }
            c.said =
                "\(t.name) \(tg.name) in \(c.song.title(at)): "
                + (pts.isEmpty ? "no longer changes over time" : "moves through \(pts.count) point\(pts.count == 1 ? "" : "s")")
        },
        "balance": Op(keys: []) { c in
            guard let v = c.volumes, !v.isEmpty else { throw AssistError("Nothing plays yet, so there's nothing to balance.") }
            var did: [String] = []
            for t in c.song.parts {
                if let x = v[t.id] {
                    try c.edit(t.id) { $0.volume = x }
                    did.append("\(t.name) \(Notation.short(x, 1)) dB")
                }
            }
            c.said = "Balanced: " + did.joined(separator: ", ")
        },
    ]

    // MARK: Shared pieces

    /// Volume, pan, mute, sends and routing, for new and existing tracks alike.
    private static func mix(_ c: inout Call, _ id: ID) throws -> [String] {
        var did: [String] = []
        if let v = try c.number("volume", -60...12) {
            try c.edit(id) { $0.volume = v }
            did.append("\(Notation.short(v, 1)) dB")
        }
        if let v = try c.number("pan", -100...100) {
            try c.edit(id) { $0.pan = v / 100 }
            did.append(v == 0 ? "centered" : "panned \(Int(abs(v))) \(v < 0 ? "left" : "right")")
        }
        if let b = c.o["pan_both_sides"].bool {
            try c.edit(id) { $0.panWhole = b ? true : nil }
            did.append(b ? "panning moves both sides over" : "panning turns the far side down")
        }
        if let b = c.o["mute"].bool {
            try c.edit(id) { $0.mute = b }
            did.append(b ? "muted" : "unmuted")
        }
        if let b = c.o["solo"].bool {
            try c.edit(id) {
                $0.solo = b
                $0.soloPads = nil
            }
            did.append(b ? "soloed" : "not soloed")
        }
        if let v = try c.number("color", 0...9) { try c.edit(id) { $0.color = Int(v) } }
        var sends = c.o["sends"].object ?? [:]
        for k in ["reverb", "echo"] where !c.o[k].isNull { sends[k] = c.o[k] }
        for (k, j) in sends.sorted(by: { $0.key < $1.key }) {
            guard let b = match(k, c.song.buses, { $0.name }).first, b.id != id else {
                throw AssistError("There's no bus called \(k). Buses: \(c.song.buses.map(\.name).joined(separator: ", ")).")
            }
            guard let v = j.number, (0...100).contains(v) else { throw AssistError("\(b.name) goes from 0 (off) to 100.") }
            guard v < 1.5 || c.song.canSend(id, to: b.id) else {
                throw AssistError("\(b.name) already goes into this one, and two buses into each other would go round forever.")
            }
            try c.edit(id) { $0.sends[b.id] = v < 1.5 ? nil : Send.db(v) }
            did.append("\(b.name) \(Int(v))%")
        }
        if let d = c.text("midi_out") {
            let all = MIDIOutput.devices
            if d.lowercased() == "none" || d.isEmpty {
                try c.edit(id) { $0.midiOut = nil }
                did.append("plays its own sound again")
            } else {
                guard let n = all.first(where: { $0.lowercased() == d.lowercased() }) else {
                    throw AssistError(
                        "There's no MIDI device \(d). \(all.isEmpty ? "None is connected." : "Connected: \(all.joined(separator: ", ")).")")
                }
                try c.edit(id) { $0.midiOut = MIDIOut(device: n, channel: $0.midiOut?.channel ?? 1) }
                did.append("its notes go to \(n)")
            }
        }
        if let v = try c.number("midi_channel", 1...16) {
            guard c.song.track(id)?.midiOut != nil else { throw AssistError("Set midi_out first.") }
            try c.edit(id) { $0.midiOut?.channel = Int(v) }
            did.append("MIDI channel \(Int(v))")
        }
        if let b = c.o["locked"].bool {
            try c.edit(id) { $0.locked = b ? true : nil }
            did.append(b ? "locked" : "unlocked")
        }
        if let b = c.o["hidden"].bool {
            try c.edit(id) { $0.hidden = b ? true : nil }
            did.append(b ? "hidden, and still playing" : "shown again")
        }
        if let n = c.o["notes"].list?.compactMap(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty
        {
            try c.edit(id) { $0.notes = n.isEmpty ? nil : n }
            did.append("notes written")
        }
        if let g = c.text("group") {
            let n = g.trimmingCharacters(in: .whitespaces)
            // A name that's there already is that group, however it's written.
            let old = c.song.groups.first { $0.lowercased() == n.lowercased() }
            let off = n.isEmpty || n.lowercased() == "none"
            try c.edit(id) { $0.group = off ? nil : old ?? n }
            did.append(off ? "in no group" : "in the group \(old ?? n)")
        }
        if let b = c.o["folded"].bool {
            guard let g = c.song.track(id)?.group else { throw AssistError("Only a group can be folded, and this track isn't in one.") }
            c.song.fold(g, b)
            did.append(b ? "\(g) shown as one row" : "all tracks of \(g) shown")
        }
        if let l = c.o["sends_before_fader"].list {
            let b = try l.map { j -> ID in
                guard let q = j.text, let b = match(q, c.song.buses, { $0.name }).first else {
                    throw AssistError("sends_before_fader is a list of buses. Buses: \(c.song.buses.map(\.name).joined(separator: ", ")).")
                }
                return b.id
            }
            try c.edit(id) { $0.preSends = b.isEmpty ? nil : Set(b) }
            did.append(b.isEmpty ? "all sends after the fader" : "\(b.count) send\(b.count == 1 ? "" : "s") before the fader")
        }
        if let o = c.text("output") {
            if o.lowercased() == "master" {
                try c.edit(id) { $0.output = nil }
                did.append("goes to the master")
            } else {
                let b = try c.song.find(track: o, c.focus, any: true)
                guard b.kind == .bus, b.id != id else { throw AssistError("\(b.name) isn't a bus.") }
                guard c.song.canSend(id, to: b.id) else {
                    throw AssistError("\(b.name) already goes into this one, and two buses into each other would go round forever.")
                }
                try c.edit(id) { $0.output = b.id }
                did.append("goes to \(b.name)")
            }
        }
        return did
    }
    static func sound(_ q: String) throws -> Preset {
        if let p = Library.presets.first(where: { $0.name.lowercased() == q.lowercased() }) { return p }
        let hit = SoundNotes.named(q)
        if hit.count == 1 { return hit[0] }
        throw AssistError(
            hit.isEmpty
                ? "There's no sound called \"\(q)\". Search with the find tool."
                : "\"\(q)\" could be: \(hit.prefix(12).map(\.name).joined(separator: ", ")). Use the exact name.")
    }
    static func effect(_ q: String) throws -> EffectKind {
        let h = EffectKind.all.first { $0.id == q.lowercased() }.map { [$0] } ?? match(q, EffectKind.all) { $0.name }
        guard let k = h.first, h.count == 1 else {
            throw AssistError("There's no effect called \"\(q)\". Effects: \(EffectKind.all.map(\.name).joined(separator: ", ")).")
        }
        return k
    }
    static func spec(_ q: String, _ k: EffectKind) throws -> ParamSpec {
        if let s = k.specs.first(where: { $0.id.lowercased() == q.lowercased() }) { return s }
        let h = match(q, k.specs) { $0.name }
        guard h.count == 1 else {
            throw AssistError(
                "\(k.name) has no control called \"\(q)\". It has: \(k.specs.map { "\($0.name) (\(Value.range($0)))" }.joined(separator: "; "))."
            )
        }
        return h[0]
    }
    static func feel(_ q: String, _ s: Song) throws -> Feel {
        let h = s.feels.first { $0.id == q }.map { [$0] } ?? match(q, s.feels) { $0.name }
        guard let f = h.first else {
            throw AssistError("There's no groove called \"\(q)\". Grooves: \(s.feels.map(\.name).joined(separator: ", ")).")
        }
        return f
    }
    static func length(_ q: String?) throws -> Articulation.Style? {
        guard let q else { return nil }
        guard let s = ["connected": Articulation.Style.legato, "short": .short, "ring": .ring, "mono": .cut][q.lowercased()] else {
            throw AssistError("\"length\" is connected, short, ring or mono.")
        }
        return s
    }
    /// Drums in the order they're listed everywhere else.
    private static func order(_ n: String, _ p: Part) -> Int {
        (try? Notation.drum(n, in: p).pitch).flatMap { d in DrumKit.slots.firstIndex { $0.0 == d } } ?? 99
    }
    /// Work nobody would hear is worth mentioning.
    private static func quiet(_ s: Song, _ t: Track, _ at: Place) -> [String] {
        if s.track(t.id)?.mute == true { return ["the track is muted"] }
        if s.part(t.id, at)?.muted == true { return ["this part is muted here"] }
        if s.tracks.contains(where: \.solo), s.track(t.id)?.solo != true { return ["another track is soloed, so this one is silent"] }
        return at.use == nil && !s.arrangement.contains { $0.section == at.section } ? [unplaced] : []
    }
    private static let unplaced = "this pattern isn't in the playlist yet"
}

extension Track {
    /// Switches sound. Effects that belonged to the old one go, ones added since stay.
    public mutating func take(_ p: Preset) {
        var kept = effects
        for o in sound.map({ Library.preset($0.preset).effects.map(\.type) }) ?? [] {
            if let i = kept.firstIndex(where: { $0.type == o && $0.sidechain == nil }) { kept.remove(at: i) }
        }
        if let s = sound, name == s.preset { name = p.name }
        // The musician's own drum samples stay on their pads when the kit around them changes.
        sound = Sound(preset: p.name, pads: p.isDrums ? sound?.pads : nil)
        effects =
            p.effects.map { EffectSlot($0.type, $0.params, bypass: $0.bypass, sidechain: $0.sidechain, sidechainPad: $0.sidechainPad) }
            + kept
    }
}

/// Knobs, by the names shown in the app.
public enum Controls {
    /// Where a control's curve is kept.
    public static func id(_ q: String, _ t: Track, _ s: Song) throws -> String { try target(q, t, s).id }
    enum Hit { case macro(Int, String, ParamSpec?), param(ParamSpec) }
    static func find(_ q: String, in p: Preset) throws -> Hit {
        let n = q.lowercased()
        let specs = p.specs
        if let i = p.macros.firstIndex(where: { $0.name.lowercased() == n }) {
            return .macro(i, p.macros[i].name, specs.first { $0.id == p.macros[i].targets[0].param })
        }
        if let s = specs.first(where: { $0.id.lowercased() == n || "\($0.group) \($0.name)".lowercased() == n }) { return .param(s) }
        let h = specs.filter { $0.name.lowercased() == n }
        if h.count == 1 { return .param(h[0]) }
        if h.count > 1 {
            throw AssistError(
                "\"\(q)\" is in several places: \(h.map { "\($0.group) \($0.name)" }.joined(separator: ", ")). Use the full name.")
        }
        throw AssistError(
            "\(p.name) has no control called \"\(q)\". Main ones: \(p.macros.map(\.name).joined(separator: ", ")). All of them: the find tool with kind controls."
        )
    }
    /// Reads and shows values in the units people see; automation itself is stored from 0 to 1.
    struct Target { var id: String, name: String, read: (JSON) throws -> Double, show: (Double) -> String }
    static func target(_ q: String, _ t: Track, _ s: Song) throws -> Target {
        let n = q.lowercased()
        let vol = ParamSpec("volume", "Volume", -60, 12, 0, .linear, "dB")
        if n == "volume" {
            return Target(
                id: "volume", name: "volume", read: { Double(vol.normalized(Float(try Value.parse($0, vol)))) },
                show: { vol.text(vol.value(Float($0))) })
        }
        if n == "pan" {
            return Target(
                id: "pan", name: "pan",
                read: {
                    guard let v = $0.number, (-100...100).contains(v) else { throw AssistError("Pan goes from -100 to 100.") }
                    return (v / 100 + 1) / 2
                }, show: { Notation.short($0 * 200 - 100, 0) })
        }
        if let b = s.buses.first(where: { $0.name.lowercased() == n || "\($0.name) send".lowercased() == n }), b.id != t.id {
            return Target(
                id: "send.\(b.id)", name: "\(b.name) send",
                read: {
                    guard let v = $0.number, (0...100).contains(v) else { throw AssistError("Sends go from 0 to 100.") }
                    return (Send.db(v) + 60) / 66
                }, show: { Send.text($0 * 66 - 60) })
        }
        if let x = t.sound, t.kind == .instrument || t.kind == .drums {
            let p = Library.preset(x.preset)
            if let i = p.macros.firstIndex(where: { $0.name.lowercased() == n }) {
                return Target(
                    id: "macro.\(i)", name: p.macros[i].name,
                    read: {
                        guard let v = $0.number ?? $0.text.flatMap({ Double($0.replacingOccurrences(of: "%", with: "")) }),
                            (0...100).contains(v)
                        else { throw AssistError("\(p.macros[i].name) goes from 0 to 100.") }
                        return v / 100
                    }, show: { "\(Int(($0 * 100).rounded()))%" })
            }
        }
        for e in t.effects {
            if let k = EffectKind.find(e.type) {
                let called = k.name(of: e, on: t)
                for sp in k.specs where sp.kind == .linear || sp.kind == .log {
                    if "\(called) \(sp.name)".lowercased() == n {
                        return Target(
                            id: "fx.\(e.id).\(sp.id)", name: "\(called) \(sp.name)",
                            read: { Double(sp.normalized(Float(try Value.parse($0, sp)))) }, show: { sp.text(sp.value(Float($0))) })
                    }
                }
            }
        }
        let sound = t.sound.map { Library.preset($0.preset).macros.map(\.name) } ?? []
        let fx = t.effects.compactMap { e in EffectKind.find(e.type).map { ($0.name(of: e, on: t), $0) } }.flatMap { called, k in
            k.specs.filter { $0.kind == .linear || $0.kind == .log }.map { "\(called) \($0.name)" }
        }
        throw AssistError(
            "\(t.name) has nothing called \"\(q)\" that can change over time. It has: \((["volume", "pan"] + s.buses.filter { $0.id != t.id }.map { "\($0.name) send" } + sound + fx).joined(separator: ", ")). Add an effect first to automate it."
        )
    }
    static func title(_ id: String, _ t: Track, _ s: Song) -> Target? {
        let p = id.split(separator: ".", maxSplits: 2).map(String.init)
        switch p.first ?? "" {
        case "volume", "pan": return try? target(p[0], t, s)
        case "send" where p.count > 1: return s.track(p[1]).flatMap { try? target("\($0.name) send", t, s) }
        case "macro" where p.count > 1:
            return Int(p[1]).flatMap { i in
                t.sound.map { Library.preset($0.preset).macros }.flatMap { $0.indices.contains(i) ? try? target($0[i].name, t, s) : nil }
            }
        case "fx" where p.count > 2:
            guard let e = t.effects.first(where: { $0.id == p[1] }), let k = EffectKind.find(e.type),
                let sp = k.specs.first(where: { $0.id == p[2] })
            else { return nil }
            return Target(
                id: id, name: "\(k.name(of: e, on: t)) \(sp.name)", read: { Double(sp.normalized(Float(try Value.parse($0, sp)))) },
                show: { sp.text(sp.value(Float($0))) })
        default: return nil
        }
    }
}

extension Song {
    /// Nothing was written or recorded on it anywhere.
    public func isEmpty(_ t: ID) -> Bool {
        sections.allSatisfy { x in
            guard let p = x.parts[t] else { return true }
            return p.clips.isEmpty
                && p.lanes.allSatisfy { $0.source == .written && ($0.steps.isEmpty || rhythm($0.rhythm)?.hits.isEmpty != false) }
        }
    }
}
