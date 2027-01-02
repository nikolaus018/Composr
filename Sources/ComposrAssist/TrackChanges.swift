import ComposrCore
import ComposrEngine
import Foundation

/// Working in songs made of tracks. Every place is counted in bars of the song, as on the ruler.
extension Changes {
    /// Ops about what a region holds. In a song made of tracks they say which with bar or part.
    static let inRegions: Set<String> = [
        "drums", "notes", "hits", "drum_row", "note_length", "groove", "quantize", "velocity", "move_notes", "clear", "recording",
        "controllers", "edit_notes",
    ]
    private static let making: Set<String> = ["drums", "notes", "hits", "drum_row"]
    static let addressing = ["bar", "bars", "part"]

    /// The part of the song with this name. "Hook@2" is the second one.
    static func part(_ q: String, _ s: Song) throws -> Marker {
        let b = q.split(separator: "@", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let all = (s.markers ?? []).filter { $0.name.lowercased() == (b.first ?? q).lowercased() }
        let n = b.count == 2 ? Int(b[1]) ?? 1 : 1
        guard all.indices.contains(n - 1) else {
            let names = (s.markers ?? []).map { "\($0.name) (bar \(Int(s.bar($0.at) + 0.001)))" }
            throw AssistError(
                names.isEmpty
                    ? "The parts of this song have no names yet. Say bar instead, or name them with the parts op."
                    : "There's no part called \"\(q)\". Parts: \(names.joined(separator: ", ")). Write Hook@2 for the second Hook.")
        }
        return all[n - 1]
    }
    static func span(_ p: Song.Placed, _ s: Song) -> String {
        "\(Notation.short(s.bar(p.start), 2))–\(Notation.short(s.bar(p.end), 2))"
    }
    static func list(_ t: Track, _ s: Song) -> String {
        let r = s.regions(on: t.id)
        return r.isEmpty
            ? "\(t.name) has nothing on it yet." : "\(t.name) has regions at bars \(r.map { span($0, s) }.joined(separator: ", "))."
    }
    /// Finds the region an op is about, or makes one where there's none and the op writes something.
    /// - Returns: nil when it's about a pattern written in this request.
    /// What makes sense on every region of a track at once. A feel set on the first region only left the rest of the song stiff.
    static let throughout: Set<String> = ["groove", "quantize", "velocity", "note_length", "edit_notes"]
    static func eachRegion(_ c: inout Call, _ op: String, _ f: Op) throws {
        let every = op == "groove" && c.text("track")?.lowercased() == "all"
        let tracks = every ? c.song.parts.filter { $0.guide != true } : [try c.track()]
        var n = 0
        var last = ""
        var done: Set<ID> = []
        for t in tracks {
            for p in c.song.regions(on: t.id) where !done.contains(p.use.section) {
                guard let x = c.song.section(p.use.section)?.parts[t.id], !x.lanes.isEmpty || (op == "groove" && !x.isEmpty) else { continue }
                var one = c
                var o = c.o.json.object ?? [:]
                o["track"] = .string(t.name)
                o["bar"] = nil
                one.o = Fields(.object(o))
                // Where a region differs from its linked copies, only it is meant. Everything else belongs to the region itself.
                one.at = Place(p.use.section, use: p.use.variation.parts.isEmpty ? nil : p.use.id)
                one.notes = []
                try Notation.$before.withValue(p.origin) { try f.run(&one) }
                c.song = one.song
                for k in one.o.seen.keys { _ = c.o[k] }
                // Linked regions share their music, so it's done once for all of them.
                done.insert(p.use.section)
                n += 1
                last = one.said
            }
        }
        guard n > 0 else { throw AssistError("\(every ? "The song" : tracks[0].name) has no notes yet.") }
        c.said = "\(every ? "Every track" : tracks[0].name), all \(n) region\(n == 1 ? "" : "s"): " + (last.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? last)
    }
    static func region(_ c: inout Call, _ op: String) throws -> (place: Place, from: Double)? {
        if let n = c.text("pattern"), c.song.sections.contains(where: { $0.track == nil && $0.name.lowercased() == n.lowercased() }) {
            return nil
        }
        if c.text("pattern") == nil, c.text("part") == nil, c.o["bar"].isNull, c.focus.section == nil,
            c.song.sections.contains(where: { $0.track == nil })
        {
            return nil
        }
        let t = try c.track()
        var a: Double?
        var long: Double?
        if let n = c.text("part") ?? c.text("pattern") {
            let m = try part(n, c.song)
            a = m.at
            long = m.length
        }
        if let b = try c.beat("bar") { a = c.song.beat(bar: c.song.bar(a ?? 0) + c.song.bar(b) - 1) }
        if let n = try c.number("bars", 0.25...512) {
            long =
                c.song.beat(bar: c.song.bar(a ?? c.focus.use.flatMap { c.song.region($0) }?.start ?? 0) + n)
                - (a ?? c.focus.use.flatMap { c.song.region($0) }?.start ?? 0)
        }
        let all = c.song.regions(on: t.id)
        var hit: Song.Placed?
        if let a {
            // A recording can come in partway through the bar it's called by.
            hit =
                all.first { $0.start <= a + 0.01 && $0.end > a + 0.01 }
                ?? (making.contains(op) ? nil : all.first { $0.start < a + c.song.barLength(at: a) - 0.01 && $0.end > a + 0.01 })
        } else if let u = c.focus.use, let p = c.song.region(u), c.song.track(of: p.use) == t.id {
            hit = p
        } else if all.count == 1 {
            hit = all[0]
        }
        if let p = hit {
            if let long, let a, making.contains(op), a + long > p.end + 0.01, p.length <= p.natural + 0.001 {
                let next = all.first { $0.start >= p.end - 0.01 }?.start ?? .infinity
                c.song.trim(p.use.id, end: min(a + long, next))
            }
            // What's changed here stays here, unless they're linked on purpose.
            guard let q = c.song.region(p.use.id) else { return nil }
            return (Place(q.use.section, use: q.use.variation.parts.isEmpty ? nil : q.use.id), q.origin)
        }
        guard making.contains(op) else {
            throw AssistError((a == nil ? "Say which region, with bar or part. " : "Nothing is there. ") + list(t, c.song))
        }
        guard let a else { throw AssistError("Say where: bar and bars, like 9 and 8, or part, like \"Hook\". " + list(t, c.song)) }
        let next = all.first { $0.start > a + 0.01 }?.start ?? .infinity
        guard let u = c.song.newRegion(on: t.id, at: a, length: min(next - a, long ?? 4 * c.song.barLength(at: a))),
            let q = c.song.region(u)
        else {
            throw AssistError("\(t.name) can't hold notes. Recordings come from the microphone or from a file.")
        }
        return (Place(q.use.section), q.origin)
    }

    /// What belongs to a voice and not to one place in it: repairs, tuning, harmonies.
    static let ofTheVoice: Set<String> = [
        "op", "track", "bar", "level", "noise_reduction", "isolate", "room", "breaths", "pops", "s_sounds", "harmonies", "harmonies_follow",
        "harmonies_bars", "tune",
        "stretch", "quantize",
    ]
    /// The same for every recording on a track. A take cut into phrases once needed one change for each piece, and some were forgotten.
    static func everywhere(_ c: inout Call, _ f: Op) throws {
        let t = try c.track()
        let o = c.o.json.object ?? [:]
        // With a single recording there's nothing to mix up: "all" and that one are the same.
        let only = Set(c.song.regions(on: t.id).map(\.use.section))
        let one = only.count == 1 && c.song.section(only.first!)?.parts[t.id]?.clips.count == 1
        if !one,
            let k = o.keys.sorted().first(where: { !ofTheVoice.contains($0) && !Fields.empty(o[$0]!) })
                ?? (o["tune"]?["notes"].isNull == false ? "tune's notes" : nil)
        {
            throw AssistError("With bar \"all\" it's about every recording on \(t.name), so it can't take \(k). Say which bar for that.")
        }
        var done: Set<ID> = []
        var said = ""
        var did = 0
        for p in c.song.regions(on: t.id) where done.insert(p.use.section).inserted {
            for clip in c.song.section(p.use.section)?.parts[t.id]?.clips ?? [] {
                // Harmonies for the hooks only: recordings somewhere else stay as they are.
                if let b = o["harmonies_bars"]?.text, b.lowercased() != "all",
                    Notation.$before.withValue(p.origin, operation: { harmonyBars(b, clip, c.song) })?.isEmpty == true
                {
                    continue
                }
                var d = c
                var one = o
                one["bar"] = nil
                if one["recording"].map(Fields.empty) != false { one["recording"] = .string(clip.id) }
                d.o.json = .object(one)
                d.at = Place(p.use.section, use: p.use.variation.parts.isEmpty ? nil : p.use.id)
                try Notation.$before.withValue(p.origin) { try f.run(&d) }
                c.song = d.song
                c.notes += d.notes.filter { !c.notes.contains($0) }
                said = d.said
                did += 1
            }
        }
        guard !done.isEmpty, !said.isEmpty else {
            throw AssistError((o["harmonies_bars"] == nil ? "" : "No recording lies in those bars. ") + list(t, c.song))
        }
        if let b = o["harmonies_bars"]?.text, b.lowercased() != "all" {
            // Each recording has its own part of these bars, and only the last one's was told.
            c.said =
                said.replacingOccurrences(
                    of: #"harmonies in bars [0-9–, ]*[0-9]"#, with: "harmonies in bars \(b)", options: .regularExpression)
                + ", on the \(did) recording\(did == 1 ? "" : "s") there"
            return
        }
        c.said = said + (done.count > 1 ? ", on all \(done.count) recordings" : "")
    }
    /// The stretches of a recording that lie in some bars of the song, or of the pattern it's in. Empty when none does.
    static func harmonyBars(_ t: String, _ x: AudioClip, _ s: Song) -> [Harmonies.Stretch]? {
        let all =
            s.isTracked
            ? Harmonies.bars(t, start: Notation.before + x.start) { s.beat(bar: $0) } : Harmonies.bars(t, start: x.start, bar: s.barLength)
        return all?.filter { $0.from < x.length - 0.01 }
    }

    /// A stretch named by the part of the song, or by its bars, like "9-16", both ends included.
    public static func stretch(part q: String?, bars: String?, _ s: Song) throws -> (from: Double, to: Double, title: String)? {
        if let q, !q.isEmpty, q.lowercased() != "song" {
            let m = try part(q, s)
            return (m.at, m.end, "\(m.name), bars \(Int(s.bar(m.at) + 0.001)) to \(Int((s.bar(m.end) - 1.001).rounded(.up)))")
        }
        guard let bars, !bars.isEmpty else { return nil }
        let n = bars.split(whereSeparator: { "-–— ".contains($0) }).compactMap { Double($0) }
        // No song has so many bars, and a number too big to be counted once took the whole app down.
        guard (1...2).contains(n.count), n[0] >= 1, n.last! >= n[0], n.last! < 100_000 else {
            throw AssistError("\"bars\" is like \"9-16\" or \"9\".")
        }
        return (
            s.beat(bar: n[0]), s.beat(bar: n.last! + 1),
            n.count == 1 ? "bar \(Notation.short(n[0]))" : "bars \(Notation.short(n[0])) to \(Notation.short(n[1]))"
        )
    }
    private static func regions(_ c: Call, _ t: Track) throws -> [ID] {
        let all = c.song.regions(on: t.id)
        guard !all.isEmpty else { throw AssistError(list(t, c.song)) }
        if c.o["bar"].text?.lowercased() == "all" { return all.map(\.use.id) }
        if let n = c.text("part") {
            let m = try part(n, c.song)
            let r = all.filter { $0.start < m.end - 0.01 && $0.end > m.at + 0.01 }.map(\.use.id)
            guard !r.isEmpty else { throw AssistError("Nothing is there. " + list(t, c.song)) }
            return r
        }
        if let at = try c.beat("bar") {
            guard
                let p = all.first(where: { $0.start <= at + 0.01 && $0.end > at + 0.01 })
                    ?? all.first(where: { $0.start < at + c.song.barLength(at: at) - 0.01 && $0.end > at + 0.01 })
            else {
                throw AssistError("Nothing is there. " + list(t, c.song))
            }
            return [p.use.id]
        }
        if let u = c.focus.use, all.contains(where: { $0.use.id == u }) { return [u] }
        if all.count == 1 { return [all[0].use.id] }
        throw AssistError("Say which region, with bar or part. " + list(t, c.song))
    }
    private static func tracks(_ c: Call) throws -> Set<ID> {
        guard let l = c.o["tracks"].list ?? c.o["tracks"].text.map({ [.string($0)] }), l.first?.text?.lowercased() != "all" else {
            return c.song.everything
        }
        return Set(try l.map { try c.song.find(track: $0.text, c.focus, any: true).id })
    }

    static let onTracks: [String: Op] = [
        "region": Op(keys: [
            "track", "bar", "part", "to_bar", "land_on", "to_track", "copy", "linked", "repeat", "start_bar", "end_bar", "loop_to",
            "unloop", "automation", "split_at", "join",
            "mute", "unlink", "transpose", "name", "color", "remove",
        ]) { c in
            guard c.song.isTracked else { throw AssistError("This song is made of patterns. Use edit_block.") }
            let t = try c.track()
            var ids = try regions(c, t)
            func beat(_ k: String) throws -> Double? { try c.beat(k) }
            var did: [String] = []
            if c.o["remove"].bool == true {
                c.song.delete(regions: ids)
                c.said = "\(t.name): removed \(ids.count == 1 ? "a region" : "\(ids.count) regions")"
                return
            }
            if c.o["unlink"].bool == true {
                for u in ids { c.song.unlink(u) }
                did.append("free of its copies")
            }
            if let b = try beat("split_at") {
                var n = 0
                for u in ids {
                    if let x = c.song.split(u, at: b) {
                        ids.append(x)
                        n += 1
                    }
                }
                guard n > 0 else {
                    throw AssistError("Bar \(Notation.short(c.song.bar(b))) isn't inside it. " + list(t, c.song))
                }
                // Changing one half once emptied the other as well.
                let tied = ids.contains { u in c.song.clip(in: u) == nil && c.song.region(u).map { c.song.isLinked($0.use.section) } == true
                }
                did.append(
                    "split at bar \(Notation.short(c.song.bar(b)))"
                        + (tied ? ", both halves still linked: unlink one before you change only that" : ""))
            }
            if let b = try beat("start_bar") {
                for u in ids { c.song.trim(u, start: b) }
                did.append("starts at bar \(Notation.short(c.song.bar(b))), the music stays in place")
            }
            if let b = try beat("end_bar") {
                let secs = Dictionary(c.song.files.map { ($0.id, $0.seconds) }) { a, _ in a }
                for u in ids { c.song.trim(u, end: b, seconds: secs) }
                did.append("ends at bar \(Notation.short(c.song.bar(b)))")
            }
            if let b = try beat("loop_to") {
                for u in ids { c.song.loop(u, until: b) }
                did.append("goes round until bar \(Notation.short(c.song.bar(b)))")
            }
            if c.o["unloop"].bool == true {
                let n = ids.count
                ids = ids.flatMap { c.song.unloop($0) }
                guard ids.count > n else { throw AssistError("It plays only once there, so there are no rounds to take apart.") }
                did.append("every round is a region of its own, \(ids.count) in all")
            }
            if ["start_bar", "end_bar", "loop_to"].contains(where: { !c.o[$0].isNull }) { c.song.makeRoom(for: ids) }
            if c.o["join"].bool == true {
                guard ids.count > 1, let j = c.song.join(ids) else {
                    throw AssistError(
                        "Those can't be joined: it takes two or more regions with notes, or pieces of one recording. Name them with part, or bar \"all\". Pieces of different recordings become one with samples bounce."
                    )
                }
                ids = [j]
                did.append("joined")
            }
            var to = try beat("to_bar")
            // Something that leads up to a moment is placed by where it ends.
            if let z = try beat("land_on") {
                let p = c.song.placed.filter { ids.contains($0.use.id) }
                guard to == nil, let a = p.map(\.start).min(), let b = p.map(\.end).max() else {
                    throw AssistError("Say either to_bar, where it starts, or land_on, where it ends.")
                }
                guard z - (b - a) > -1e-6 else { throw AssistError("It's longer than the song is up to there. Trim its front first.") }
                to = z - (b - a)
                did.append("ends at bar \(Notation.short(c.song.bar(z)))")
            }
            // Automation drawn over them goes along, unless it was asked to stay.
            let curves = c.o["automation"].bool != false
            var down = 0
            if let n = c.text("to_track") {
                let w = try c.song.find(track: n, c.focus)
                down = c.song.trackIndex(w.id)! - c.song.trackIndex(t.id)!
            }
            if to != nil || down != 0 {
                let first = c.song.placed.filter { ids.contains($0.use.id) }.map(\.start).min() ?? 0
                let by = (to ?? first) - first
                let copy = c.o["copy"].bool == true || c.o["linked"].bool == true
                if copy {
                    ids = c.song.copy(ids, by: by, tracks: down, linked: c.o["linked"].bool == true, curves: curves)
                    guard !ids.isEmpty else {
                        throw AssistError("It doesn't fit there: recordings go on audio tracks, notes on instruments and drums.")
                    }
                } else if !c.song.move(ids, by: by, tracks: down, curves: curves) {
                    throw AssistError("It doesn't fit there: recordings go on audio tracks, notes on instruments and drums.")
                }
                did.append(
                    "\(copy ? "copied" : "moved")\(to.map { " to bar \(Notation.short(c.song.bar($0)))" } ?? "")\(down != 0 ? " onto \(c.text("to_track")!)" : "")"
                )
            }
            if let n = try c.number("repeat", 1...256) {
                ids += c.song.repeated(ids, times: Int(n), linked: c.o["linked"].bool == true, curves: curves)
                did.append("\(Int(n)) more after it")
            }
            if let v = c.o["mute"].bool {
                for i in c.song.arrangement.indices where ids.contains(c.song.arrangement[i].id) {
                    c.song.arrangement[i].muted = v ? true : nil
                }
                did.append(v ? "muted" : "heard again")
            }
            if let v = try c.number("transpose", -36...36) {
                for u in ids {
                    if c.song.clip(in: u) != nil {
                        c.song.change(clipIn: u) { $0.tuning.transpose = v }
                    } else if let i = c.song.arrangement.firstIndex(where: { $0.id == u }) {
                        c.song.arrangement[i].variation.transpose = Int(v)
                    }
                }
                did.append("\(Notation.short(v)) semitones")
            }
            for u in ids {
                guard let k = c.song.region(u).flatMap({ c.song.sectionIndex($0.use.section) }) else { continue }
                if let n = c.text("name") { c.song.sections[k].name = n }
                if let n = try c.number("color", 0...9) { c.song.sections[k].color = Int(n) }
            }
            if let n = c.text("name") { did.append("called \(n)") }
            if !c.o["color"].isNull { did.append("new color") }
            guard !did.isEmpty else { throw AssistError("Say what to do with the region.") }
            c.said = "\(t.name): " + did.joined(separator: ", ")
        },
        "time": Op(keys: ["from", "to", "part", "tracks", "do", "at", "times", "linked", "bars"]) { c in
            guard c.song.isTracked else { throw AssistError("This song is made of patterns. Use playlist and edit_block.") }
            func beat(_ k: String) throws -> Double? { try c.beat(k) }
            var a = try beat("from")
            var b = try beat("to")
            if let n = c.text("part") {
                let m = try part(n, c.song)
                a = m.at
                b = m.end
            }
            let what = try c.need("do").lowercased()
            if what == "insert" {
                guard let at = try a ?? beat("at"), let n = try c.number("bars", 0.25...512) else {
                    throw AssistError("Insert needs from and bars.")
                }
                c.song.insertTime(at: at, n * c.song.barLength(at: at))
                c.said = "\(Notation.short(n)) empty bars from bar \(Notation.short(c.song.bar(at))) on. Everything after moved along"
                return
            }
            guard let a, let b, b > a else {
                throw AssistError("Say the stretch with from and to, where to is the bar it ends before, or with part.")
            }
            let ts = try tracks(c)
            let linked = c.o["linked"].bool == true
            let n = Int(try c.number("times", 1...128) ?? 1)
            let name = "Bars \(Notation.short(c.song.bar(a))) to \(Notation.short(c.song.bar(b) - 1))"
            switch what {
            case "repeat":
                let all = c.song.parts.allSatisfy { ts.contains($0.id) }
                c.song.repeatTime(a, b, tracks: ts, times: n, moving: all, linked: linked)
                c.said =
                    "\(name) \(n) more time\(n == 1 ? "" : "s") right after"
                    + (all ? ", and what followed moved along" : ", over what was there")
            case "copy", "move":
                let spots = try (c.o["at"].list ?? [c.o["at"]]).map { j -> Double in
                    if let t = j.text, t.contains(":"), let b = Notation.beat(t, c.song.barLines), b < c.song.beat(bar: 4000) { return b }
                    guard let v = j.number, (1...4000).contains(v) else {
                        throw AssistError("Say where to with at: a bar, a beat in it like \"9:3\", or a list of them.")
                    }
                    return c.song.beat(bar: v)
                }
                let e = c.song.excerpt(a, b, tracks: ts)
                let whole = c.song.parts.allSatisfy { ts.contains($0.id) }
                if what == "move" { c.song.clear(a, b, tracks: ts) }
                for s in spots { c.song.paste(e, at: s, linked: linked, whole: whole) }
                c.said =
                    "\(name) \(what == "move" ? "moved" : "copied") to bar \(spots.map { Notation.short(c.song.bar($0)) }.joined(separator: ", "))"
            case "clear":
                c.song.clear(a, b, tracks: ts)
                c.said = "\(name) empty" + (ts.count < c.song.tracks.count ? " on \(ts.count) track\(ts.count == 1 ? "" : "s")" : "")
            case "delete":
                c.song.deleteTime(a, b)
                c.said = "\(name) taken out of the song. What came after moved up"
            case "split":
                c.song.split(tracks: ts, at: a)
                c.song.split(tracks: ts, at: b)
                c.said = "Split at bars \(Notation.short(c.song.bar(a))) and \(Notation.short(c.song.bar(b)))"
            default: throw AssistError("\"do\" is repeat, copy, move, clear, delete, insert or split.")
            }
        },
        "parts": Op(keys: ["set", "add", "remove", "rename", "move", "copy", "to_bar", "to"]) { c in
            guard c.song.isTracked else { throw AssistError("This song is made of patterns, and they name its parts.") }
            var did: [String] = []
            if let l = c.o["set"].list ?? c.o["add"].list {
                let m = try l.enumerated().map { i, j -> Marker in
                    guard let n = j["name"].text, let b = j["bar"].number, let k = j["bars"].number, b >= 1, k > 0 else {
                        throw AssistError("Parts look like [{\"name\": \"Intro\", \"bar\": 1, \"bars\": 8}].")
                    }
                    return Marker(name: n, at: c.song.beat(bar: b), length: c.song.beat(bar: b + k) - c.song.beat(bar: b), color: i)
                }
                if !c.o["set"].isNull { c.song.markers = nil }
                c.song.place(m)
                did.append("parts named: \((c.song.markers ?? []).map(\.name).joined(separator: ", "))")
            }
            if let n = c.text("rename") {
                let m = try part(n, c.song)
                let to = try c.need("to")
                if let i = c.song.markers?.firstIndex(where: { $0.id == m.id }) { c.song.markers![i].name = to }
                did.append("\(n) is called \(to)")
            }
            for k in ["move", "copy"] {
                guard let n = c.text(k) else { continue }
                let m = try part(n, c.song)
                guard let b = try c.beat("to_bar") else { throw AssistError("Say where to with to_bar.") }
                let said = Notation.short(c.song.bar(b))
                if k == "move" { c.song.move(part: m.id, to: b) } else { c.song.copy(part: m.id, to: b) }
                did.append("\(m.name) \(k == "move" ? "moved" : "copied") to bar \(said) with everything in it")
            }
            if let n = c.text("remove") {
                let m = try part(n, c.song)
                c.song.markers = c.song.markers?.filter { $0.id != m.id }
                did.append("\(m.name) has no name any more, its music stays")
            }
            guard !did.isEmpty else { throw AssistError("Say what to do with the parts: set, add, rename, move, copy or remove.") }
            c.said = did.joined(separator: ", ")
        },
        "key_track": Op(keys: ["changes"]) { c in
            guard c.song.isTracked else { throw AssistError("Only songs made of tracks can change key.") }
            let t = try (c.o["changes"].list ?? []).map { j -> KeyChange in
                guard let b = j["bar"].number, b >= 1, let k = j["key"].text.flatMap(Key.parse) else {
                    throw AssistError(
                        "Key changes look like [{\"bar\": 33, \"key\": \"B minor\"}]. The key at the beginning is set with the song op.")
                }
                return KeyChange(beat: c.song.beat(bar: b), key: k)
            }
            c.song.keyTrack = nil
            for k in t { c.song.setKey(k.key, from: k.beat) }
            let l = c.song.keyTrack ?? []
            c.said =
                l.isEmpty
                ? "One key all through, \(c.song.key.name)"
                : "Key: \(c.song.key.name), then "
                    + l.map { "\($0.key.name) from bar \(Notation.short(c.song.bar($0.beat)))" }.joined(separator: ", ")
        },
        "drum_track": Op(keys: ["track", "drum", "name"]) { c in
            let t = try c.track()
            guard c.song.isTracked, t.kind == .drums else { throw AssistError("\(t.name) has no drums to move.") }
            let d = try Notation.drum(c.need("drum"), in: nil)
            guard let id = c.song.ownTrack(forDrum: d.pitch, of: t.id, name: c.text("name") ?? d.name), let n = c.song.track(id)?.name
            else {
                throw AssistError("Nothing on \(t.name) plays the \(d.name) in a row of its own.")
            }
            c.said =
                "\(d.name) has a track of its own now, \(n), with the same sound, level and effects. Effects there change only this drum"
        },
        "alternative": Op(keys: ["track", "do", "which", "name"]) { c in
            let t = try c.track()
            guard c.song.isTracked, t.kind != .bus, t.kind != .master else {
                throw AssistError("Only tracks with regions have alternatives.")
            }
            let l = c.song.alternatives(of: t.id)
            func which() throws -> TrackAlternative {
                let n = try c.need("which")
                guard let a = l.first(where: { $0.name.lowercased() == n.lowercased() }) else {
                    throw AssistError(
                        l.isEmpty
                            ? "\(t.name) has no alternatives yet. do: \"copy\" or \"new\" makes one."
                            : "\(t.name) has no alternative \(n). It has \(l.map(\.name).joined(separator: ", ")).")
                }
                return a
            }
            let name = c.text("name")
            if let name, l.contains(where: { $0.name.lowercased() == name.lowercased() }) {
                throw AssistError("\(t.name) already has an alternative \(name).")
            }
            switch try c.need("do") {
            case "new", "copy":
                let same = c.text("do") == "copy"
                c.song.addAlternative(to: t.id, copy: same, name: name)
                let now = c.song.track(t.id)
                let a = now?.alternatives?.first { $0.id == now?.alternative }?.name ?? ""
                c.said = "\(t.name) now plays its alternative \(a), \(same ? "a copy to change" : "empty so far"). The one before is kept"
            case "switch":
                let a = try which()
                c.song.switchAlternative(of: t.id, to: a.id)
                c.said = "\(t.name) plays its alternative \(a.name)"
            case "rename":
                guard let name else { throw AssistError("Give the new name in name.") }
                let a = try which()
                c.song.renameAlternative(of: t.id, a.id, to: name)
                c.said = "\(t.name): alternative \(a.name) is called \(name)"
            case "delete":
                let a = try which()
                c.song.deleteAlternative(of: t.id, a.id)
                c.said = "\(t.name): alternative \(a.name) is gone"
            default: throw AssistError("do is new, copy, switch, rename or delete.")
            }
        },
        "meter_track": Op(keys: ["changes"]) { c in
            guard c.song.isTracked else { throw AssistError("Only songs made of tracks can change time signature.") }
            let l = try (c.o["changes"].list ?? []).map { j -> (bar: Double, top: Int, bottom: Int) in
                let m = j["meter"].text?.split(separator: "/").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? []
                guard let b = j["bar"].number, b >= 1, m.count == 2, (1...32).contains(m[0]), [1, 2, 4, 8, 16, 32].contains(m[1]) else {
                    throw AssistError(
                        "Time signatures look like [{\"bar\": 17, \"meter\": \"6/8\"}]. The one at the beginning is set with the song op.")
                }
                return (b, m[0], m[1])
            }.sorted { $0.bar < $1.bar }
            c.song.meterTrack = nil
            // Bars are counted with the changes before them already in.
            for x in l { c.song.setMeter(x.top, x.bottom, from: c.song.beat(bar: x.bar.rounded(.down))) }
            let r = c.song.barLines.runs
            c.said =
                r.count == 1
                ? "\(r[0].name) all through"
                : "Time signature: \(r[0].name), then "
                    + r.dropFirst().map { "\($0.name) from bar \($0.first + 1)" }.joined(separator: ", ")
                    + ". Nothing moved, only the bar lines"
        },
        "tempo_track": Op(keys: ["changes"]) { c in
            guard c.song.isTracked else {
                throw AssistError("This song is made of patterns. Give a pattern its own tempo with edit_pattern.")
            }
            let l = c.o["changes"].list ?? []
            let t = try l.map { j -> TempoChange in
                guard let b = j["bar"].number, let v = j["tempo"].number, b >= 1, (20...300).contains(v) else {
                    throw AssistError(
                        "Tempo changes look like [{\"bar\": 1, \"tempo\": 120}, {\"bar\": 33, \"tempo\": 126, \"glide\": true}]. glide changes evenly until the next one."
                    )
                }
                return TempoChange(beat: c.song.beat(bar: b), bpm: v, glide: j["glide"].bool == true)
            }.sorted { $0.beat < $1.beat }
            c.song.tempoTrack = t.isEmpty ? nil : t
            c.said =
                t.isEmpty
                ? "One tempo all through, \(Notation.short(c.song.tempo)) bpm"
                : "Tempo: "
                    + t.map {
                        "\(Notation.short($0.bpm)) from bar \(Notation.short(c.song.bar($0.beat)))\($0.glide == true ? ", gliding" : "")"
                    }.joined(separator: ", ")
        },
    ]
    /// Chords and automation run through the whole song there.
    static func overSong(_ op: String, _ c: inout Call) throws -> Bool {
        guard c.song.isTracked else { return false }
        if let n = c.text("pattern"), c.song.sections.contains(where: { $0.track == nil && $0.name.lowercased() == n.lowercased() }) {
            return false
        }
        switch op {
        case "chords":
            var a = 0.0
            if let n = c.text("part") ?? c.text("pattern") { a = try part(n, c.song).at }
            if let b = try c.beat("bar") { a = b }
            // Written in the bars of the place they begin at.
            let L = c.song.barLength(at: a)
            if let q = c.text("read_from") {
                let t = try c.song.find(track: q, c.focus)
                var all: [ChordEvent] = []
                for p in c.song.regions(on: t.id) where p.use.muted != true {
                    guard let x = c.song.section(p.use.section), let y = x.parts[t.id], let cx = c.song.regionContext(p.use.id) else {
                        continue
                    }
                    let n = NoteEdit.solid(y, in: cx, rhythms: c.song.rhythms, feels: c.song.feels).map {
                        PlayedNote(
                            pitch: $0.pitch + p.use.variation.transpose, start: $0.time, length: $0.length ?? 0.5, velocity: $0.velocity)
                    }
                    let h = Listen.chords(n, length: p.natural, bar: L, key: c.song.key)
                    for k in stride(from: p.origin, to: p.end - 0.01, by: max(0.25, p.natural)) {
                        all += h.map { ChordEvent(beat: $0.beat + k, chord: $0.chord) }.filter {
                            $0.beat >= p.start - 0.01 && $0.beat < p.end - 0.01
                        }
                    }
                }
                guard !all.isEmpty else { throw AssistError("No clear chords on \(t.name).") }
                all.sort { $0.beat < $1.beat }
                c.song.harmony = all.reduce(into: []) { if $0.last?.chord != $1.chord { $0.append($1) } }
                c.said = "Chords read from \(t.name)"
                return true
            }
            let text = try c.need("chords")
            guard let one = Progression.parse(text, barLength: L), !one.isEmpty else {
                throw AssistError("Can't read the chords \"\(text)\". Write one per bar like \"Am7 | F C/E | G\", with | between bars.")
            }
            let bars = Double(Progression.bars(text))
            let long = (try c.number("bars", 0.25...512) ?? bars) * L
            var e: [ChordEvent] = []
            for k in stride(from: 0, to: long - 0.01, by: bars * L) { e += one.map { ChordEvent(beat: $0.beat + k, chord: $0.chord) } }
            c.song.setHarmony(e, from: a, to: a + long)
            c.said = "Chords from bar \(Notation.short(c.song.bar(a))) for \(Notation.short(long / L)) bars: \(text)"
            return true
        default: return false
        }
    }
}
