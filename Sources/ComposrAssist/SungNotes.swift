import ComposrCore
import ComposrEngine
import Foundation

/// Taking hold of single sung notes, the way the pitch editor does it by hand.
extension Changes {
    static let sungHelp =
        "\"sung_notes\" is a list like [{\"at\": \"3:2.5\", \"length\": 2}, {\"at\": \"5:1\", \"to\": \"4:4.75\"}]. Each takes at, to, ms, length, level, split (a place inside it), join (true: with the note after it), formant, reset and take."
    /// Whether single sung notes have to be found first. That means listening to the recording, which takes a moment.
    public static func needsSinging(_ list: [JSON]) -> Bool {
        list.contains {
            $0["op"].text == "recording" && (!$0["sung_notes"].isNull || !$0["quantize_notes"].isNull || !$0["tune"]["notes"].isNull)
        }
    }
    /// The recordings such a request is about.
    public static func sungClips(_ list: [JSON], _ s: Song, _ f: Focus) -> [AudioClip] {
        list.filter { needsSinging([$0]) }.flatMap { j -> [AudioClip] in
            guard let t = try? s.find(track: j["track"].text, f) else { return [] }
            return s.sections.flatMap { $0.parts[t.id]?.clips ?? [] }
        }
    }

    static func sungNotes(_ c: Call, _ x: inout AudioClip, bar L: Double) throws -> [String] {
        var did: [String] = []
        if c.text("quantize_notes")?.lowercased() == "off" {
            x.timing = nil
            did.append("every note at the time it was sung")
            if c.o["sung_notes"].isNull { return did }
        }
        guard !c.o["sung_notes"].isNull || !c.o["quantize_notes"].isNull else { return [] }
        guard let store = c.store else { throw AssistError("The recording can't be read right now.") }
        let clip = x
        let voices = clip.voices.indices.map { (clip.voices[$0], store.sung(clip, voice: $0).notes) }.filter { !$0.1.isEmpty }
        guard !voices.isEmpty else { throw AssistError("There are no clear sung notes in \(x.name).") }
        func beat(_ s: Double) -> Double { x.start + s * x.tempo / 60 }
        func seconds(_ b: Double) -> Double { (b - x.start) * 60 / x.tempo }
        func whose(_ n: SungNote, _ v: [AudioClip.Region]) -> ID? {
            let b = n.start * x.tempo / 60
            return (v.last { $0.start <= b + 0.02 } ?? v.first)?.take.id
        }
        func place(_ j: JSON, _ k: String) throws -> Double? {
            if j[k].isNull { return nil }
            guard let t = j[k].text, let b = Notation.beat(t, bar: L) else {
                throw AssistError("A sung note's \"\(k)\" is a position like \"3:2.5\".")
            }
            return b
        }
        for j in c.o["sung_notes"].list ?? (c.o["sung_notes"].isNull ? [] : [c.o["sung_notes"]]) {
            guard let o = j.object else { throw AssistError(sungHelp) }
            if let e = o.keys.first(where: {
                !["at", "to", "ms", "length", "level", "split", "join", "formant", "reset", "take"].contains($0)
            }) {
                throw AssistError("A sung note doesn't take \"\(e)\". \(sungHelp)")
            }
            guard let at = try place(j, "at") else { throw AssistError("Say which note with \"at\". \(sungHelp)") }
            let near = voices.filter { v in
                j["take"].text.map { n in v.0.contains { $0.take.name.lowercased() == n.lowercased() } } ?? true
            }.flatMap { v in v.1.map { (v.0, v.1, $0, beat(x.bend(in: v.0).heard($0.start)), beat(x.bend(in: v.0).heard($0.end))) } }
            guard let (v, all, n, from, to) = near.min(by: { abs($0.3 - at) < abs($1.3 - at) }),
                abs(from - at) < 0.75 || (from <= at && to > at)
            else {
                let some = near.sorted { abs($0.3 - at) < abs($1.3 - at) }.prefix(4).map { Notation.position($0.3, bar: L) }
                throw AssistError(
                    "Nothing is sung at \(j["at"].text ?? ""). The closest notes begin at \(some.joined(separator: ", ")).")
            }
            let spans = all.map(\.span)
            let id = whose(n, v)
            let name = "the \(Pitch.name(Int(n.pitch.rounded()), flats: c.song.key.prefersFlats)) at \(Notation.position(from, bar: L))"
            if j["reset"].bool == true {
                x.unplace(n.span, among: spans, take: id, voice: v)
                x.level(nil, from: n.entry, to: n.end, take: id)
                for k in [nil, .formant, .split, .join] as [PitchEdit.Kind?] { x.forget(k, at: n.start, take: id) }
                did.append("\(name) as it was sung")
            }
            var start = try place(j, "to").map(seconds)
            if let ms = j["ms"].number {
                guard (-2000...2000).contains(ms) else { throw AssistError("\"ms\" goes from -2000 to 2000. Minus is earlier.") }
                start = seconds(from) + ms / 1000
            }
            var end: Double?
            if !j["length"].isNull {
                guard let l = j["length"].number, l > 0.02, l <= 64 else {
                    throw AssistError("\"length\" is how long the note lasts, in beats, up to 64.")
                }
                end = (start ?? seconds(from)) + l * 60 / x.tempo
                start = start ?? seconds(from)
            }
            if start != nil || end != nil {
                let r = x.place(n.span, start: start, end: end, among: spans, take: id, voice: v)
                let short = abs((start ?? r.start) - r.start) > 0.02 || end.map { abs($0 - r.end) > 0.02 } == true
                did.append(
                    "\(name) goes from \(Notation.position(beat(r.start), bar: L)) for \(Notation.short((r.end - r.start) * x.tempo / 60, 2)) beats"
                        + (short ? ", because the notes beside it need the rest" : ""))
            }
            if let b = try place(j, "split") {
                let t = x.bend(in: v).sung(seconds(b))
                guard t > n.start + 0.05, t < n.end - 0.05 else {
                    throw AssistError(
                        "\"split\" is a place inside the note, which goes from \(Notation.position(from, bar: L)) to \(Notation.position(to, bar: L))."
                    )
                }
                x.tuning.edits.append(PitchEdit(time: t, pitch: 0, take: id, kind: .split))
                did.append("\(name) split at \(Notation.position(b, bar: L))")
            }
            if j["join"].bool == true {
                guard let k = all.firstIndex(where: { $0.start == n.start }), k + 1 < all.count else {
                    throw AssistError("No note comes after \(name), so there's nothing to join it with.")
                }
                let t = all[k + 1].start
                x.tuning.edits.removeAll { abs($0.time - t) < 0.05 && ($0.take == nil || $0.take == id) }
                x.tuning.edits.append(PitchEdit(time: t, pitch: 0, take: id, kind: .join))
                did.append("\(name) joined with the next")
            }
            if !j["formant"].isNull {
                guard let g = j["formant"].number, (-6...6).contains(g) else {
                    throw AssistError("\"formant\" goes from -6, deeper, to 6, brighter.")
                }
                x.forget(.formant, at: n.start, take: id)
                if g != 0 { x.tuning.edits.append(PitchEdit(time: n.start, pitch: g, take: id, kind: .formant, until: n.end)) }
                did.append("\(name) formant \(Notation.short(g, 1))")
            }
            x.tuning.edits.sort { $0.time < $1.time }
            if x.tuning.edits.contains(where: { $0.kind != nil }), x.stretch == .off { x.stretch = .voice }
            if !j["level"].isNull {
                let g = j["level"].text?.lowercased() == "silent" ? LevelEdit.silent : j["level"].number
                guard let g, (-60...24).contains(g) else { throw AssistError("\"level\" is decibels from -60 to 24, or \"silent\".") }
                x.level(g, from: n.entry, to: n.end, take: id)
                did.append(g <= LevelEdit.silent ? "\(name) silent" : "\(name) \(Notation.short(g, 1)) dB")
            }
        }
        if !c.o["quantize_notes"].isNull, c.text("quantize_notes")?.lowercased() != "off" {
            guard let t = c.text("quantize_notes"), let g = try? Notation.grid(t) else {
                throw AssistError("\"quantize_notes\" is a grid like \"1/8\", \"1/16\" or \"1/8T\".")
            }
            let much = (try c.number("quantize_strength", 1...100) ?? 100) / 100
            var count = 0
            for (v, all) in voices {
                for n in all {
                    let b = beat(x.bend(in: v).heard(n.start))
                    // The grid is the song's. A take begins where somebody breathed in, and from there on every line would be off the beat.
                    let o = Notation.before
                    let to = b + (((b + o) / g).rounded() * g - o - b) * much
                    guard abs(to - b) > 0.01 else { continue }
                    x.place(n.span, start: seconds(to), among: all.map(\.span), take: whose(n, v), voice: v)
                    count += 1
                }
            }
            did.append("\(count) sung notes put on the grid\(much < 1 ? ", \(Int(much * 100))% of the way" : "")")
        }
        return did
    }
    /// Stretches of a recording made louder, quieter or silent.
    static func stretches(_ c: Call, _ x: inout AudioClip, bar L: Double) throws -> [String] {
        guard !c.o["level_at"].isNull else { return [] }
        let help =
            "\"level_at\" is a list like [{\"from\": \"57:1\", \"to\": \"61:1\", \"level\": \"silent\"}]. Level is decibels, silent, repair (takes a bump, click or cough down to what's around it), soften (turns down only the upper part, for a sharp S, a breath or a shrill moment; cut -8 and above 4200 Hz unless said), or reset."
        guard let l = c.o["level_at"].list ?? (c.o["level_at"].object != nil ? [c.o["level_at"]] : nil) else { throw AssistError(help) }
        return try l.map { j in
            guard let a = j["from"].text.flatMap({ Notation.beat($0, bar: L) }),
                let b = j["to"].text.flatMap({ Notation.beat($0, bar: L) }),
                b > a
            else { throw AssistError(help) }
            let lo = max(0, a - x.start)
            let hi = min(x.length, b - x.start)
            guard hi > lo else {
                throw AssistError(
                    "\(x.name) goes from \(Notation.position(x.start, bar: L)) to \(Notation.position(x.start + x.length, bar: L)), so there's nothing of it there."
                )
            }
            let w = j["level"].text?.lowercased()
            let g: Double? = w == "silent" ? LevelEdit.silent : j["level"].number
            if w == "repair" {
                guard (hi - lo) * 60 / x.tempo <= 2 else {
                    throw AssistError(
                        "A repair is for a short spot, up to two seconds. For noise all through, use noise_reduction or isolate.")
                }
                x.mend(true, from: x.bend.sung(lo * 60 / x.tempo), to: x.bend.sung(hi * 60 / x.tempo), take: nil)
                return "\(j["from"].text!) to \(j["to"].text!) repaired"
            }
            if w == "soften" {
                let cut = j["cut"].number.map { -abs($0) } ?? -8
                let hz = j["above"].number ?? Hurts.Kind.hiss.above
                guard (hi - lo) * 60 / x.tempo <= 2, (-18 ... -1).contains(cut), (1000...9000).contains(hz) else {
                    throw AssistError(
                        "soften is for a short moment, up to two seconds, with \"cut\" from -1 to -18 and \"above\" from 1000 to 9000 Hz. For S sounds all through, use a De-esser."
                    )
                }
                let bend = x.bend
                x.soften(cut, above: hz, from: bend.sung(lo * 60 / x.tempo), to: bend.sung(hi * 60 / x.tempo), take: nil)
                return "\(j["from"].text!) to \(j["to"].text!) softened"
            }
            guard w == "reset" || g.map({ (-60...24).contains($0) }) == true else { throw AssistError(help) }
            let bend = x.bend
            if w == "reset" {
                x.mend(false, from: bend.sung(lo * 60 / x.tempo), to: bend.sung(hi * 60 / x.tempo), take: nil)
                x.soften(nil, above: 0, from: bend.sung(lo * 60 / x.tempo), to: bend.sung(hi * 60 / x.tempo), take: nil)
            }
            x.level(w == "reset" ? nil : g, from: bend.sung(lo * 60 / x.tempo), to: bend.sung(hi * 60 / x.tempo), take: nil)
            return
                "\(j["from"].text!) to \(j["to"].text!) \(w == "reset" ? "at its own level" : g! <= LevelEdit.silent ? "silent" : "\(Notation.short(g!, 1)) dB")"
        }
    }
}
