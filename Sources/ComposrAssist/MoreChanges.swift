import ComposrCore
import ComposrEngine
import Foundation

/// The rest of what a person can do by hand: single steps, single blocks, recordings, samples and words.
extension Changes {
    static func ms(_ j: JSON, _ what: String, _ r: ClosedRange<Double>) throws -> Double? {
        if j.isNull { return nil }
        guard let t = j.text?.lowercased() else { throw AssistError("\"\(what)\" is a time like \"200 ms\" or \"1.5 s\".") }
        let n = t.prefix { $0.isNumber || $0 == "." }
        guard let v = Double(n) else { throw AssistError("\"\(what)\" is a time like \"200 ms\" or \"1.5 s\".") }
        let s = t.hasSuffix("ms") ? v / 1000 : v
        guard r.contains(s) else {
            throw AssistError("\"\(what)\" goes from \(Notation.short(r.lowerBound)) to \(Notation.short(r.upperBound)) seconds.")
        }
        return s
    }
    static let more: [String: Op] = [
        "hits": Op(keys: ["track", "pattern", "drum", "hits", "mode"]) { c in
            let t = try c.track()
            let at = try c.place()
            guard t.kind == .drums else { throw AssistError("\(t.name) has no steps.") }
            let bar = c.bar
            let len = c.song.context(at)?.length ?? bar
            let d = try c.row(t, at, c.need("drum"))
            let mode = c.text("mode") ?? "replace"
            guard ["replace", "add", "remove"].contains(mode) else { throw AssistError("\"mode\" is replace, add or remove.") }
            var new: [Hit] = []
            for item in (c.o["hits"].list?.compactMap(\.text).joined(separator: ",") ?? "").split(whereSeparator: {
                $0 == "," || $0 == ";" || $0.isNewline
            }).map({ $0.trimmingCharacters(in: .whitespaces) }) where !item.isEmpty {
                let w = item.split(whereSeparator: \.isWhitespace).map(String.init)
                func bad(_ y: String) -> AssistError {
                    AssistError(
                        "Can't read the hit \"\(item)\": \(y). Write bar:beat, then v strength, r roll and c chance if you need them, like \"1:2.5 v76 r3 c50\"."
                    )
                }
                guard let b = Notation.beat(w[0], bar: bar), b < len - 1e-6 else { throw bad("the position isn't inside the pattern") }
                var h = Hit(b, velocity: 0.8, exact: true)
                for x in w.dropFirst() {
                    guard let n = Double(x.dropFirst()) else { throw bad("\"\(x)\" isn't clear") }
                    switch x.first?.lowercased() {
                    case "v" where (1...127).contains(n): h.velocity = n / 127
                    case "r" where (1...9).contains(n): h.roll = Int(n)
                    case "c" where (1...100).contains(n): h.chance = n / 100
                    default: throw bad("\"\(x)\" isn't clear")
                    }
                }
                new.append(h)
            }
            c.song.editPart(t.id, at) { p, s in
                let i = p.lanes.firstIndex { $0.steps.first?.notes.first?.pitch == d.pitch }
                var r =
                    i.flatMap { s.rhythm(p.lanes[$0].rhythm) }.map { NoteEdit.repeated($0, to: len) }
                    ?? Rhythm(name: d.name, length: len, grid: 0.25)
                r.id = newID()
                switch mode {
                case "remove": r.hits.removeAll { h in new.contains { abs($0.time - h.time) < 0.07 } }
                case "add":
                    r.hits.removeAll { h in new.contains { abs($0.time - h.time) < 0.02 } }
                    r.hits += new
                default: r.hits = new
                }
                r.hits.sort { $0.time < $1.time }
                s.rhythms.append(r)
                if let i {
                    p.lanes[i].rhythm = r.id
                } else {
                    p.lanes.append(
                        Lane(name: d.name, steps: [NoteStep([d.pitch])], rhythm: r.id, articulation: Articulation(.ring), follow: .off))
                }
            }
            c.said =
                "\(d.name) in \(c.song.title(at)): \(new.count) hit\(new.count == 1 ? "" : "s") \(mode == "remove" ? "taken out" : "written")"
        },
        "drum_row": Op(keys: ["track", "pattern", "drum", "name", "change_to", "muted", "solo", "remove", "repeat_steps"]) { c in
            let t = try c.track()
            let at = try c.place()
            let d = try c.row(t, at, c.need("drum"))
            guard t.kind == .drums, c.song.part(t.id, at)?.lanes.contains(where: { $0.steps.first?.notes.first?.pitch == d.pitch }) == true
            else { throw AssistError("There's no \(d.name) row in \(c.song.title(at)).") }
            let to = try c.text("change_to").map { try Notation.drum($0, in: nil) }
            let n = c.text("name")
            let m = c.o["muted"].bool
            let out = c.o["remove"].bool == true
            var did: [String] = []
            if let k = try c.number("repeat_steps", 1...256) {
                let len = c.song.context(at)?.length ?? c.bar
                c.song.editPart(t.id, at) { p, s in
                    guard let i = p.lanes.firstIndex(where: { $0.steps.first?.notes.first?.pitch == d.pitch }),
                        var r = s.rhythm(p.lanes[i].rhythm).map({ NoteEdit.repeated($0, to: len) })
                    else { return }
                    let long = k * r.grid
                    let first = r.hits.filter { $0.time < long - 0.01 }
                    r.id = newID()
                    r.hits = stride(from: 0.0, to: len - 0.01, by: long).flatMap { b in
                        first.map { h in
                            var h = h
                            h.time += b
                            return h
                        }
                    }.filter { $0.time < len - 0.01 }
                    s.rhythms.append(r)
                    p.lanes[i].rhythm = r.id
                }
                did.append("its first \(Int(k)) steps go round until the end")
            }
            c.song.editPart(t.id, at) { p, _ in
                guard let i = p.lanes.firstIndex(where: { $0.steps.first?.notes.first?.pitch == d.pitch }) else { return }
                if out {
                    p.lanes.remove(at: i)
                    did.append("removed")
                    return
                }
                if let to {
                    p.lanes[i].steps = [NoteStep([to.pitch])]
                    p.lanes[i].name = to.name
                    did.append("plays \(to.name)")
                }
                if let n {
                    p.lanes[i].name = n
                    did.append("called \(n)")
                }
                if let m {
                    p.lanes[i].muted = m
                    did.append(m ? "muted" : "unmuted")
                }
            }
            if let b = c.o["solo"].bool {
                try c.edit(t.id) { x in
                    var p = x.solo ? x.soloPads ?? [] : []
                    if b { p.insert(d.pitch) } else { p.remove(d.pitch) }
                    x.soloPads = p.isEmpty ? nil : p
                    x.solo = !p.isEmpty
                }
                did.append(b ? "soloed" : "not soloed")
            }
            guard !did.isEmpty else { throw AssistError("Say what to change: name, change_to, muted, solo or remove.") }
            c.said = "\(d.name): " + did.joined(separator: ", ")
        },
        "layer": Op(keys: ["track", "sound", "which", "volume", "low", "high", "transpose", "softest", "remove", "main_low", "main_high"]) {
            c in
            let t = try c.track()
            guard t.kind == .instrument else { throw AssistError("Only instruments can have layers, and \(t.name) isn't one.") }
            var l = t.layers ?? []
            func key(_ k: String) throws -> Int? {
                try c.text(k).map { q in
                    guard let p = Notation.pitch(q) else { throw AssistError("\"\(k)\" is a key like C3.") }
                    return p
                }
            }
            var did: [String] = []
            let a = try key("main_low")
            let b = try key("main_high")
            if a != nil || b != nil {
                try c.edit(t.id) {
                    if let a { $0.low = a <= 0 ? nil : a }
                    if let b { $0.high = b >= 127 ? nil : b }
                }
                did.append("its own sound plays \(a.map { "from \(Pitch.name($0))" } ?? "")\(b.map { " up to \(Pitch.name($0))" } ?? "")")
            }
            let w = try c.number("which", 1...16).map { Int($0) - 1 }
            let name = c.text("sound")
            if let w { guard l.indices.contains(w) else { throw AssistError("\(t.name) has \(l.count) layer\(l.count == 1 ? "" : "s").") } }
            if name != nil || w != nil {
                let p = try name.map { try sound($0) }
                if let p, p.isDrums { throw AssistError("\(p.name) is a drum kit. Drums belong on a track of their own.") }
                var i = w ?? l.firstIndex { $0.sound.preset == p?.name } ?? -1
                if c.o["remove"].bool == true {
                    guard i >= 0 else { throw AssistError("There's no such layer on \(t.name).") }
                    let gone = l.remove(at: i)
                    try c.edit(t.id) {
                        $0.layers = l.isEmpty ? nil : l
                        if l.isEmpty {
                            $0.low = nil
                            $0.high = nil
                        }
                    }
                    c.said = "\(t.name): the layer \(gone.sound.preset) is gone"
                    return
                }
                if i < 0 {
                    l.append(Layer(Sound(preset: p!.name)))
                    i = l.count - 1
                } else if let p, l[i].sound.preset != p.name {
                    l[i].sound = Sound(preset: p.name)
                }
                if let v = try c.number("volume", -60...12) { l[i].volume = v }
                if let v = try key("low") { l[i].low = v }
                if let v = try key("high") { l[i].high = v }
                if let v = try c.number("transpose", -36...36) { l[i].transpose = Int(v) }
                if let v = try c.number("softest", 0...100) { l[i].softest = v / 100 }
                did.append("\(l[i].sound.preset) plays along at \(Notation.short(l[i].volume, 1)) dB")
                try c.edit(t.id) { $0.layers = l }
            }
            guard !did.isEmpty else { throw AssistError("Say which sound to add, or which layer to change.") }
            c.said = "\(t.name): " + did.joined(separator: ", ")
        },
        "note_effect": Op(keys: ["track", "effect", "set", "on", "remove", "write_notes"]) { c in
            let t = try c.track()
            guard t.kind == .instrument else { throw AssistError("Note effects are for instruments, and \(t.name) isn't one.") }
            if c.o["write_notes"].bool == true {
                guard t.noteEffects?.isEmpty == false else { throw AssistError("\(t.name) has no note effects.") }
                c.song.writeNoteEffects(t.id)
                c.said = "\(t.name): what its note effects played is written into notes now"
                return
            }
            let q = try c.need("effect")
            let hit = match(q, NoteEffect.Kind.allCases) { $0.title }
            guard let k = NoteEffect.Kind(rawValue: q.lowercased()) ?? hit.first else {
                throw AssistError(
                    "There's no note effect \"\(q)\". There are: \(NoteEffect.Kind.allCases.map(\.title).joined(separator: ", ")).")
            }
            if c.o["remove"].bool == true {
                try c.edit(t.id) { $0.setNoteEffect(k, nil) }
                c.said = "\(t.name): \(k.title) removed"
                return
            }
            var e = t.noteEffects?.first { $0.kind == k } ?? NoteEffect(k)
            var did: [String] = []
            for (n, v) in (c.o["set"].object ?? [:]).sorted(by: { $0.key < $1.key }) {
                let h = k.specs.filter { $0.id == n.lowercased() }
                let all = h.isEmpty ? match(n, k.specs) { $0.name } : h
                guard let sp = all.first, all.count == 1 else {
                    throw AssistError(
                        "\(k.title) has no control called \"\(n)\". It has: \(k.specs.map { "\($0.name) (\(Value.range($0)))" }.joined(separator: "; "))."
                    )
                }
                let x = try Value.parse(v, sp)
                e.params[sp.id] = sp.kind == .integer ? x.rounded() : x
                did.append("\(sp.name) \(sp.text(Float(x)))")
            }
            if let b = c.o["on"].bool {
                e.bypass = !b
                did.append(b ? "on" : "off")
            }
            try c.edit(t.id) { $0.setNoteEffect(k, e) }
            c.said = "\(t.name): \(k.title)" + (did.isEmpty ? "" : " " + did.joined(separator: ", "))
        },
        "edit_notes": Op(keys: ["track", "pattern", "do", "from", "to"]) { c in
            let t = try c.track()
            let at = try c.place()
            let w = try c.need("do").lowercased()
            guard let tool = NoteTool.allCases.first(where: { $0.word == w }) else {
                throw AssistError("\"do\" is \(NoteTool.allCases.map(\.word).joined(separator: ", ")).")
            }
            guard let cx = c.song.context(at), c.song.part(t.id, at)?.lanes.isEmpty == false else {
                throw AssistError("\(t.name) has no notes in \(c.song.title(at)).")
            }
            let bar = c.bar
            func spot(_ k: String) throws -> Double? {
                try c.text(k).map { v in
                    guard let b = Notation.beat(v, bar: bar) else { throw AssistError("\"\(k)\" is a position like \"3:1\".") }
                    return b
                }
            }
            let lo = try spot("from") ?? 0
            let hi = try spot("to") ?? cx.length
            if t.kind == .drums {
                guard tool.forDrums else {
                    throw AssistError(
                        "On drums that isn't possible. reverse, half_speed, double_speed, humanize, vary_velocity and thin_out are.")
                }
                guard lo <= 0.001, hi >= cx.length - 0.001 else {
                    throw AssistError("On drums it's always the whole region. Leave from and to out.")
                }
                c.song.editPart(t.id, at) { p, s in
                    for i in p.lanes.indices {
                        guard let r = s.rhythm(p.lanes[i].rhythm) else { continue }
                        let q = tool.apply(NoteEdit.repeated(r, to: cx.length))
                        s.rhythms.append(q)
                        p.lanes[i].rhythm = q.id
                    }
                }
                c.said = "\(t.name) in \(c.song.title(at)): \(tool.title.lowercased())"
                return
            }
            guard t.kind == .instrument else { throw AssistError("\(t.name) doesn't play notes.") }
            var n = 0
            var lost = 0
            try c.song.editPart(t.id, at) { p, s in
                let all = NoteEdit.solid(p, in: cx, rhythms: s.rhythms, feels: s.feels)
                let mine = all.filter { $0.time >= lo - 0.02 && $0.time < hi - 0.02 }
                guard !mine.isEmpty else { throw AssistError("\(t.name) has no notes there.") }
                let new = tool.apply(mine, key: s.key(at: Notation.before + mine[0].time), tempo: cx.tempo, length: cx.length)
                n = mine.count
                lost = tool == .half ? mine.count - new.count : 0
                let g = s.feel(p.feel)?.grid ?? 0.25
                let rest = all.filter { $0.time < lo - 0.02 || $0.time >= hi - 0.02 }
                for i in p.lanes.indices {
                    let (l, r) = NoteEdit.write(rest + new, to: p.lanes[i], in: cx, grid: g)
                    p.lanes[i] = l
                    s.rhythms.append(r)
                }
            }
            if lost > 0 {
                c.notes.append("\(lost) note\(lost == 1 ? "" : "s") went past the end and disappeared; make the region longer first")
            }
            c.said = "\(t.name) in \(c.song.title(at)): \(tool.title.lowercased()), \(n) note\(n == 1 ? "" : "s")"
        },
        "controllers": Op(keys: ["track", "pattern", "pitch_bend", "mod_wheel", "sustain"]) { c in
            let t = try c.track()
            guard t.kind == .instrument else { throw AssistError("\(t.name) isn't an instrument, so it has no wheels and no pedal.") }
            let at = try c.place()
            let bar = c.bar
            let len = c.song.context(at)?.length ?? bar
            var did: [String] = []
            for (key, kind) in [("pitch_bend", ControlLane.Kind.bend), ("mod_wheel", .mod), ("sustain", .sustain)] {
                guard let text = c.o[key].text ?? c.o[key].list?.compactMap(\.text).joined(separator: ",") else {
                    if !c.o[key].isNull { throw AssistError("\"\(key)\" is a line like \"9:1 0, 9:3 1\".") }
                    continue
                }
                var pts: [AutomationPoint] = []
                for item in text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline }).map({
                    $0.trimmingCharacters(in: .whitespaces)
                })
                where !item.isEmpty {
                    let w = item.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
                    guard w.count == 2, let b = w[0] == "end" ? len : Notation.beat(w[0], bar: bar), b >= -1e-6, b <= len + 1e-6 else {
                        throw AssistError(
                            "Can't read \"\(item)\" in \(key). Write position and value, like \"9:1 0, 9:3 1\", inside the region.")
                    }
                    let v: Double
                    switch kind {
                    case .bend:
                        guard let n = Double(w[1]), abs(n) <= 2 else {
                            throw AssistError("pitch_bend goes from -2 to 2 semitones, 0 is at rest.")
                        }
                        v = (n + 2) / 4
                    case .mod:
                        guard let n = Double(w[1]), (0...100).contains(n) else { throw AssistError("mod_wheel goes from 0 to 100.") }
                        v = n / 100
                    case .sustain:
                        guard ["down", "up"].contains(w[1]) else {
                            throw AssistError("sustain is down or up, like \"9:1 down, 9:4.5 up\".")
                        }
                        v = w[1] == "down" ? 1 : 0
                    }
                    pts.append(AutomationPoint(max(0, b), v, hold: kind == .sustain))
                }
                c.song.editPart(t.id, at) { p, _ in p.setControl(ControlLane(kind, pts.sorted { $0.beat < $1.beat })) }
                did.append(pts.isEmpty ? "no \(kind.title.lowercased())" : "\(kind.title.lowercased()) written")
            }
            guard !did.isEmpty else { throw AssistError("Say pitch_bend, mod_wheel or sustain.") }
            c.said = "\(t.name) in \(c.song.title(at)): " + did.joined(separator: ", ")
        },
        "note_length": Op(keys: ["track", "pattern", "length", "amount"]) { c in
            let t = try c.track()
            let at = try c.place()
            let s = c.need
            let w = try s("length").lowercased()
            guard let st = ["legato": Articulation.Style.legato, "staccato": .short, "sustain": .ring, "played": .played][w] else {
                throw AssistError("\"length\" is legato, staccato, sustain or played.")
            }
            let a = try c.number("amount", 5...95)
            guard c.song.part(t.id, at)?.lanes.isEmpty == false else { throw AssistError("\(t.name) has no notes in \(c.song.title(at)).") }
            c.song.editPart(t.id, at) { p, _ in
                for i in p.lanes.indices {
                    p.lanes[i].articulation = Articulation(st, amount: a.map { $0 / 100 } ?? p.lanes[i].articulation.amount)
                    for k in p.lanes[i].steps.indices {
                        p.lanes[i].steps[k].articulation = nil
                        for q in p.lanes[i].steps[k].notes.indices { p.lanes[i].steps[k].notes[q].length = nil }
                    }
                }
            }
            c.said = "Every note of \(t.name) in \(c.song.title(at)) is \(w)"
        },
        "edit_block": Op(keys: [
            "pattern", "bar", "row", "to_bar", "to_row", "bars", "front", "split_at", "transpose", "muted", "copy", "unique", "remove",
        ]) { c in
            let p = try c.song.find(section: c.need("pattern"), c.focus)
            let L = c.bar
            let bar = try c.number("bar", 1...2000)
            let row = try c.number("row", 1...200).map { Int($0) }
            let hits = c.song.placed.filter {
                $0.use.section == p.section && (bar == nil || abs($0.start - (bar! - 1) * L) < 0.01)
                    && (row == nil || ($0.use.row ?? 0) + 1 == row)
            }
            guard let b = hits.first else {
                throw AssistError(
                    "\(c.song.title(p)) isn't in the playlist there. It starts at bar \(c.song.placed.filter { $0.use.section == p.section }.map { Notation.short($0.start / L + 1) }.joined(separator: ", ").ifEmpty("none"))."
                )
            }
            guard hits.count == 1 else {
                throw AssistError(
                    "\(c.song.title(p)) is in the playlist \(hits.count) times. Say which with \"bar\", and \"row\" if two start together.")
            }
            c.song.pin()
            guard var i = c.song.arrangement.firstIndex(where: { $0.id == b.use.id }) else { return }
            var did: [String] = []
            if c.o["remove"].bool == true {
                c.song.arrangement.remove(at: i)
                c.said = "Took \(c.song.section(p.section)?.name ?? "") out at bar \(Notation.short(b.start / L + 1))"
                return
            }
            if c.o["copy"].bool == true {
                var u = c.song.arrangement[i]
                u.id = newID()
                if c.o["to_bar"].isNull { u.at = b.end }
                c.song.arrangement.append(u)
                i = c.song.arrangement.count - 1
                did.append("copied")
            }
            if let v = try c.number("to_bar", 1...2000) {
                c.song.arrangement[i].at = (v - 1) * L
                did.append("at bar \(Notation.short(v))")
            }
            if let v = try c.number("to_row", 1...200) {
                c.song.arrangement[i].row = Int(v) - 1
                did.append("on row \(Int(v))")
            }
            if let v = try c.number("bars", 0.25...500) {
                c.song.arrangement[i].span = abs(v * L - (b.natural - b.skip)) < 0.01 ? nil : v * L
                did.append("\(Notation.short(v)) bars long")
            }
            if let v = try c.number("transpose", -24...24) {
                c.song.arrangement[i].variation.transpose = Int(v)
                did.append("\(Int(v)) semitones")
            }
            if let m = c.o["muted"].bool {
                c.song.arrangement[i].muted = m ? true : nil
                did.append(m ? "muted" : "unmuted")
            }
            if let v = try c.number("front", 1...2000) {
                let q = c.song.arrangement[i].id
                guard let e = c.song.placed.first(where: { $0.use.id == q })?.end, (v - 1) * L < e - 0.25 else {
                    throw AssistError("\"front\" is the bar the block should start at, before its end. The music stays in place.")
                }
                c.song.pullFront(of: q, to: (v - 1) * L)
                did.append("its front cut to bar \(Notation.short(v))")
            }
            if let v = try c.number("split_at", 1...2000) {
                guard c.song.split(block: c.song.arrangement[i].id, at: (v - 1) * L) != nil else {
                    throw AssistError("\"split_at\" has to be a bar inside the block.")
                }
                did.append("split at bar \(Notation.short(v))")
            }
            if c.o["unique"].bool == true, var s = c.song.effective(c.song.arrangement[i]) {
                s.id = newID()
                var k = c.song.sections.count + 1
                while c.song.sections.contains(where: { $0.name == "Pattern \(k)" }) { k += 1 }
                s.name = "Pattern \(k)"
                s.color = c.song.sections.count
                c.song.sections.append(s)
                c.song.arrangement[i].section = s.id
                var v = Variation()
                v.transpose = c.song.arrangement[i].variation.transpose
                c.song.arrangement[i].variation = v
                did.append("now its own pattern, \(s.name)")
            }
            guard !did.isEmpty else { throw AssistError("Say what to change about the block.") }
            c.said = "\(c.song.section(p.section)?.name ?? "") at bar \(Notation.short(b.start / L + 1)): " + did.joined(separator: ", ")
        },
        "recording": Op(keys: [
            "track", "pattern", "recording", "level", "fade_in", "fade_out", "start", "bars", "stretch", "tempo", "line_up", "quantize",
            "use_takes", "best_lines",
            "hear", "silence", "drop_silent_takes", "name_takes", "nudge", "noise_reduction", "isolate", "room", "breaths", "pops",
            "s_sounds", "harmonies",
            "harmonies_follow",
            "harmonies_bars", "align_to", "align_amount", "layer", "into", "tune", "sung_notes", "quantize_notes", "quantize_strength",
            "level_at", "fade_shape",
            "reverse", "normalize", "phrases", "remove",
        ]) { c in
            let t = try c.track()
            let at = try c.place()
            let L = c.bar
            guard let clips = c.song.part(t.id, at)?.clips, !clips.isEmpty else {
                throw AssistError("\(t.name) has no recording in \(c.song.title(at)).")
            }
            let q = c.text("recording")
            let hit =
                q.map { q in clips.filter { $0.name.lowercased() == q.lowercased() || $0.id == q } } ?? (clips.count == 1 ? clips : [])
            guard var x = hit.first, hit.count == 1 else {
                throw AssistError(
                    "Say which recording: \(clips.map { "\($0.name) at \(Notation.position($0.start, bar: L)) (id \($0.id))" }.joined(separator: ", "))."
                )
            }
            var did: [String] = []
            var faster = 1.0
            if c.o["remove"].bool == true {
                c.song.editPart(t.id, at) { p, _ in p.clips.removeAll { $0.id == x.id } }
                c.said = "Removed the recording \(x.name)"
                return
            }
            if let n = c.text("into") {
                guard let w = c.song.tracks.first(where: { $0.name.lowercased() == n.lowercased() || $0.id == n }), w.kind == .audio,
                    w.id != t.id
                else { throw AssistError("\"into\" is another recording channel.") }
                guard c.song.join(clip: x.id, of: t.id, into: w.id, in: at.section) else {
                    throw AssistError("\(x.name) can't move there.")
                }
                c.said =
                    "\(x.name) from \(t.name) is a take on \(w.name) now, heard where it was. What \(w.name) already played there goes on with it"
                return
            }
            if let n = c.text("layer") {
                guard x.takes.count > 1,
                    let k = x.takes.first(where: { $0.name.lowercased() == n.lowercased() || $0.name.lowercased() == "take \(n)" })
                else {
                    throw AssistError(
                        x.takes.count > 1
                            ? "Takes: \(x.takes.map(\.name).joined(separator: ", ")). Say which one should play together with the others."
                            : "There's only one take here, so nothing to layer.")
                }
                guard let v = c.song.layer(take: k.id, of: x.id, on: t.id, in: at.section), let w = c.song.track(v) else {
                    throw AssistError("\(k.name) has nothing to separate.")
                }
                c.said = "\(k.name) plays together with the other takes now, on its own channel \(w.name)"
                return
            }
            if let v = try c.number("level", -24...18) {
                x.gain = v
                did.append("\(Notation.short(v, 1)) dB")
            }
            if let v = try ms(c.o["fade_in"], "fade_in", 0...30) {
                x.fadeIn = v
                did.append("fades in")
            }
            if let v = try ms(c.o["fade_out"], "fade_out", 0...30) {
                x.fadeOut = v
                did.append("fades out")
            }
            if let v = c.text("start") {
                guard let b = Notation.beat(v, bar: L) else { throw AssistError("\"start\" is a position like \"2:1\".") }
                x.start = b
                did.append("starts at \(v)")
            }
            if let v = try c.number("bars", 0.05...500) {
                x.length = v * L
                did.append("\(Notation.short(v)) bars long")
            }
            if let v = c.text("stretch") {
                guard let s = ["voice": AudioClip.Stretch.voice, "instrument": .instrument, "tape": .tape, "off": .off][v.lowercased()]
                else {
                    throw AssistError("\"stretch\" is voice, instrument, tape or off.")
                }
                x.stretch = s
                did.append("follows the tempo as \(v)")
            }
            if let v = try c.number("tempo", 20...300) {
                faster = v / x.tempo
                x.madeAt(v)
                did.append("made at \(Notation.short(v, 2)) bpm")
                if abs(faster - 1) > 0.001, x.timing?.isEmpty == false, c.o["quantize_notes"].isNull {
                    c.notes.append(
                        "notes in it were moved by hand at the old tempo and still are; quantize_notes \"off\" puts them back as sung")
                }
            }
            if let v = c.o["quantize"].bool {
                x.useFeel = v
                if v, x.stretch == .off { x.stretch = .instrument }
                did.append(v ? "timing quantized" : "timing as sung")
            }
            for j in c.o["use_takes"].list ?? [] {
                guard let n = j["take"].text,
                    let k = x.takes.first(where: { $0.name.lowercased() == n.lowercased() || $0.name.lowercased() == "take \(n)" })
                else {
                    throw AssistError(
                        "Takes: \(x.takes.map(\.name).joined(separator: ", ")). Write [{\"take\": \"Take 2\", \"from\": \"1:1\", \"to\": \"3:1\"}]."
                    )
                }
                // Bars of the pattern, as on screen, and not counted from where the recording begins.
                func inside(_ b: Double) -> Double { b - x.start }
                let a =
                    try j["from"].text.map {
                        try Notation.beat($0, bar: L) ?? { throw AssistError("\"from\" is a position like \"1:1\".") }()
                    }.map(inside).map { max(0, $0) } ?? 0
                let b =
                    try j["to"].text.map { try Notation.beat($0, bar: L) ?? { throw AssistError("\"to\" is a position like \"3:1\".") }() }
                    .map(inside).map { min(x.length, $0) } ?? x.length
                guard b > a + 0.01 else {
                    throw AssistError(
                        "\(x.name) goes from \(Notation.position(x.start, bar: L)) to \(Notation.position(x.start + x.length, bar: L)) in \(c.song.title(at)). \"from\" and \"to\" are places in there, counted in bars of the pattern."
                    )
                }
                x.choose(take: k.id, from: a, to: b)
                did.append("\(k.name) from \(Notation.position(x.start + a, bar: L))")
            }
            if c.o["best_lines"].bool == true {
                guard x.takes.count > 1 else { throw AssistError("\(x.name) has one take, so there's nothing to choose from. Have them sing the part two or three times more.") }
                guard let st = c.store, let b = BestLines(x, at: Notation.before + x.start, song: c.song, store: st) else {
                    throw AssistError("There are no two takes of the same part in \(x.name) to choose from.")
                }
                b.apply(to: &x)
                did.append(
                    b.said + " " + b.lines.map { "\(Notation.position(x.start + $0.start, bar: L)) \($0.name), \(Int($0.pitch * 100))% close to the note, was \(Int($0.was * 100))%" }.joined(separator: "; "))
            }
            func take(_ n: String) throws -> Take {
                guard
                    let k = x.takes.first(where: {
                        $0.name.lowercased() == n.lowercased() || $0.name.lowercased() == "take \(n)" || $0.id == n
                    })
                else { throw AssistError("Takes: \(x.takes.map(\.name).joined(separator: ", ")).") }
                return k
            }
            func names(_ k: String) throws -> [Take] {
                let j = c.o[k]
                if j.isNull { return [] }
                if j.text?.lowercased() == "all" { return x.takes }
                return try
                    (j.list?.compactMap(\.text) ?? j.text.map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
                    ?? []).map(take)
            }
            let on = try names("hear")
            let off = try names("silence")
            for (old, new) in c.o["name_takes"].object ?? [:] {
                guard let i = x.takes.firstIndex(where: { $0.name.lowercased() == old.lowercased() }) else {
                    throw AssistError(
                        "There's no take called \"\(old)\" in \(x.name). Takes: \(x.takes.map(\.name).joined(separator: ", ")).")
                }
                guard let n = new.text?.trimmingCharacters(in: .whitespaces), !n.isEmpty else {
                    throw AssistError("\"name_takes\" gives each take a new name.")
                }
                did.append("\(x.takes[i].name) is called \(n)")
                x.takes[i].name = String(n.prefix(60))
            }
            for k in on { x.hear(k.id, true) }
            for k in off { x.hear(k.id, false) }
            if !on.isEmpty { did.append("all of \(on.map(\.name).joined(separator: ", ")) is heard") }
            if !off.isEmpty { did.append("\(off.map(\.name).joined(separator: ", ")) silent") }
            if c.o["drop_silent_takes"].bool == true {
                let n = x.silentTakes.count
                guard n > 0 else { throw AssistError("Every take in \(x.name) is heard, so there's none to delete.") }
                x.dropSilentTakes()
                did.append(n == 1 ? "the silent take deleted" : "\(n) silent takes deleted")
            }
            if let q = c.o["nudge"].object {
                guard let n = q["take"]?.text ?? (x.takes.count == 1 ? x.takes[0].name : nil), let ms = q["ms"]?.number,
                    (-2000...2000).contains(ms), ms != 0
                else { throw AssistError("\"nudge\" is like {\"take\": \"Take 2\", \"ms\": -40}. Minus is earlier, up to 2000 ms.") }
                let k = try take(n)
                x.nudge(k.id, by: ms / 1000)
                did.append("\(k.name) \(Notation.short(abs(ms), 0)) ms \(ms < 0 ? "earlier" : "later")")
            }
            if let v = try c.number("noise_reduction", 0...100) {
                x.denoise = v < 1 ? nil : v / 100
                did.append(v < 1 ? "noise as recorded" : "noise reduced by \(Int(v))%")
            }
            var r = x.repair ?? VoiceRepair()
            for (k, path, off, on) in [
                ("isolate", \VoiceRepair.isolate, "everything around the voice kept", "voice isolated"),
                ("room", \.room, "room as recorded", "room removed"), ("breaths", \.breaths, "breaths as sung", "breaths turned down"),
                ("pops", \.pops, "pops as recorded", "pops and clicks smoothed"),
                ("s_sounds", \.sibilance, "S sounds as sung", "S sounds that stick out as sung evened out, not what effects add,"),
            ] as [(String, WritableKeyPath<VoiceRepair, Double>, String, String)] {
                if let v = try c.number(k, 0...100) {
                    r[keyPath: path] = v < 1 ? 0 : v / 100
                    did.append(v < 1 ? off : "\(on) \(Int(v))%")
                }
            }
            x.repair = r.isOff ? nil : r
            if !c.o["harmonies"].isNull {
                guard let l = c.o["harmonies"].list, l.count <= 6 else {
                    throw AssistError(
                        "\"harmonies\" is a list of up to 6, like [{\"steps\": 2, \"level\": -7, \"pan\": -40}]. Steps count notes of the scale: 2 is a third above, -3 a fourth below, 7 an octave. An empty list takes them away."
                    )
                }
                let v = try l.map { j -> HarmonyVoice in
                    guard let n = j["steps"].number ?? j.number, n == n.rounded(), (-14...14).contains(n), n != 0 else {
                        throw AssistError(
                            "A harmony's \"steps\" is a whole number from -14 to 14, but not 0: 2 is a third above, 4 a fifth, -3 a fourth below, 7 an octave."
                        )
                    }
                    if let e = j.object?.keys.first(where: { !["steps", "level", "pan", "formant"].contains($0) }) {
                        throw AssistError("A harmony doesn't take \"\(e)\". It takes steps, level, pan and formant.")
                    }
                    func n2(_ k: String, _ r: ClosedRange<Double>, _ d: Double) throws -> Double {
                        if j[k].isNull { return d }
                        guard let v = j[k].number, r.contains(v) else {
                            throw AssistError(
                                "A harmony's \"\(k)\" goes from \(Notation.short(r.lowerBound)) to \(Notation.short(r.upperBound)).")
                        }
                        return v
                    }
                    return HarmonyVoice(
                        steps: Int(n), level: try n2("level", -40...6, -7), pan: try n2("pan", -100...100, 0) / 100,
                        formant: try n2("formant", -6...6, 0))
                }
                var h = Harmonies(v, chords: x.harmonies?.chords ?? false)
                h.only = x.harmonies?.only
                x.harmonies = v.isEmpty ? nil : h
                if !v.isEmpty, x.stretch != .voice { x.stretch = .voice }
                did.append(v.isEmpty ? "no harmonies" : "harmonies: \(v.map { HarmonyVoice.name($0.steps) }.joined(separator: ", "))")
            }
            if let f = c.text("harmonies_follow") {
                guard x.harmonies != nil else { throw AssistError("There are no harmonies on it yet.") }
                guard ["scale", "chords"].contains(f.lowercased()) else { throw AssistError("\"harmonies_follow\" is scale or chords.") }
                x.harmonies?.chords = f.lowercased() == "chords"
                did.append("harmonies follow the \(f.lowercased())")
            }
            if let b = c.o["harmonies_bars"].text {
                guard x.harmonies != nil else { throw AssistError("There are no harmonies on it yet.") }
                let all = b.lowercased() == "all"
                guard let s = all ? [] : harmonyBars(b, x, c.song), all || !b.allSatisfy({ $0.isWhitespace || $0 == "," }) else {
                    throw AssistError(
                        "\"harmonies_bars\" is like \"9-16, 33-40\", bars \(c.song.isTracked ? "of the song" : "of the pattern"), or \"all\"."
                    )
                }
                guard all || !s.isEmpty else {
                    let a = Notation.before + x.start
                    let n = c.song.isTracked ? (c.song.bar(a), c.song.bar(a + x.length)) : (x.start / L + 1, (x.start + x.length) / L + 1)
                    throw AssistError(
                        "\(x.name) lies at bars \(Notation.short(n.0, 2)) to \(Notation.short(n.1, 2)), so harmonies in bars \(b) would never be heard."
                    )
                }
                x.harmonies?.only = all ? nil : s
                did.append(all ? "harmonies all through" : "harmonies in bars \(Describe.harmonyBars(x.harmonies!, x, c.song))")
            }
            if let n = c.text("align_to") {
                if n.lowercased() == "none" {
                    x.align = nil
                    did.append("timing of its own")
                } else {
                    let w = try c.song.find(track: n, c.focus)
                    guard w.kind == .audio, w.id != t.id else { throw AssistError("\"align_to\" is another voice.") }
                    // On tracks the other voice lies in regions of its own, beside this one.
                    let here = Notation.before + x.start
                    let along =
                        c.song.isTracked
                        ? c.song.regions(on: w.id).contains { $0.use.muted != true && $0.start < here + x.length && $0.end > here }
                        : c.song.part(w.id, at)?.clips.contains { $0.start < x.start + x.length && $0.start + $0.length > x.start } == true
                    guard along else {
                        throw AssistError("\(w.name) sings nothing at that place in \(c.song.title(at)), so there's nothing to follow.")
                    }
                    x.align = Alignment(to: w.id, amount: x.align?.amount ?? 1)
                    if x.stretch != .voice { x.stretch = .voice }
                    did.append("timing follows \(w.name)")
                }
            }
            if let v = try c.number("align_amount", 0...100) {
                guard x.align != nil else { throw AssistError("Say whose timing it follows with \"align_to\".") }
                x.align?.amount = v / 100
                did.append("by \(Int(v))%")
            }
            if let u = c.o["tune"].object {
                if let e = u.keys.first(where: {
                    !["on", "to", "amount", "retune", "vibrato", "transpose", "formant", "notes"].contains($0)
                }) {
                    throw AssistError("Tuning doesn't take \"\(e)\". It takes on, to, amount, retune, vibrato, transpose, formant, notes.")
                }
                var g = x.tuning
                if u["on"] == nil, u["notes"] != nil, u["amount"] == nil {
                    g.byHand()
                } else if let on = u["on"]?.bool {
                    g.turn(on)
                } else if ["to", "amount", "retune", "vibrato"].contains(where: { u[$0] != nil }) {
                    g.turn(true)
                }  // Moved as a whole or given another size, nobody asked for its pitch to be corrected. It bent the chords of a piano.
                if let v = u["to"]?.text {
                    guard let k = ["scale": PitchCorrection.Target.key, "chords": .chords, "chromatic": .chromatic][v.lowercased()] else {
                        throw AssistError("Tune \"to\" scale, chords or chromatic.")
                    }
                    g.target = k
                }
                func n(_ k: String, _ r: ClosedRange<Double>) throws -> Double? {
                    guard let j = u[k] else { return nil }
                    guard let v = j.number, r.contains(v) else {
                        throw AssistError("Tuning's \"\(k)\" goes from \(Notation.short(r.lowerBound)) to \(Notation.short(r.upperBound)).")
                    }
                    return v
                }
                if let v = try n("amount", 0...100) { g.strength = v / 100 }
                if let v = try n("retune", 0...300) { g.glide = v }
                if let v = try n("vibrato", 0...200) { g.vibrato = v / 100 }
                if let v = try n("transpose", -24...24) { g.transpose = v }
                if let v = try n("formant", -6...6) { g.formant = v }
                if let v = u["notes"]?.text {
                    let kept = g.edits.filter { $0.kind != nil }
                    g.edits =
                        try kept
                        + v.split(separator: ",").map { i in
                            let w = i.split(whereSeparator: \.isWhitespace).map(String.init)
                            guard w.count == 2, let b = Notation.beat(w[0], bar: L).map({ $0 - x.start }), let p = Notation.pitch(w[1])
                            else {
                                throw AssistError("Tuned notes look like \"1:2.5 C4, 2:1 Eb4\".")
                            }
                            guard b > -0.05, b < x.length else {
                                throw AssistError(
                                    "\(w[0]) isn't in \(x.name), which goes from \(Notation.position(x.start, bar: L)) to \(Notation.position(x.start + x.length, bar: L))."
                                )
                            }
                            return PitchEdit(
                                time: b * 60 / x.tempo, pitch: Double(p),
                                take: (x.compRegions.last { $0.start <= b + 0.02 } ?? x.compRegions.first)?.take.id)
                        }
                }
                x.tuning = g
                if u["notes"]?.text != nil, let st = c.store {
                    // A place told in half beats lies beside the note it means. It has to take hold of that note, or nothing would happen and nobody would know.
                    // Where it ends is kept too, so a cut through it keeps its pitch on both sides.
                    let all = x.voices.indices.flatMap { v in
                        st.sung(x, voice: v).notes.map { ($0, x.bend(in: x.voices[v]).heard($0.start)) }
                    }
                    for i in x.tuning.edits.indices where x.tuning.edits[i].kind == nil && !all.isEmpty {
                        let e = x.tuning.edits[i]
                        guard
                            let (n, _) = all.min(by: { abs($0.1 - e.time) < abs($1.1 - e.time) }).flatMap({
                                abs($0.1 - e.time) < 0.3 ? $0 : nil
                            })
                        else {
                            throw AssistError(
                                "Nothing is sung at \(Notation.position(x.start + e.time * x.tempo / 60, bar: L)). Take the places from the held notes that listen lists."
                            )
                        }
                        x.tuning.edits[i].time = n.start
                        x.tuning.edits[i].until = n.end
                    }
                }
                if g.on, x.stretch == .off { x.stretch = .voice }
                if u["transpose"] != nil || u["formant"] != nil {
                    let m = [
                        u["transpose"].map { _ in
                            g.transpose == 0 ? "at its own pitch" : "\(Notation.short(abs(g.transpose), 2)) semitones \(g.transpose > 0 ? "up" : "down")"
                        },
                        u["formant"].map { _ in "formant \(Notation.short(g.formant, 1))" },
                    ].compactMap { $0 }
                    did.append(m.joined(separator: ", "))
                }
                if g.on {
                    did.append("pitch corrected \(Int((g.strength * 100).rounded()))%, retune \(Int(g.glide.rounded())) ms")
                } else if u["on"] != nil || (u["transpose"] == nil && u["formant"] == nil) {
                    did.append("pitch as sung")
                }
            }
            if let f = c.text("fade_shape") {
                let k = ["straight": nil, "slow": .slow, "fast": .fast, "smooth": .smooth] as [String: FadeCurve?]
                guard let k = k[f.lowercased()] else { throw AssistError("\"fade_shape\" is straight, slow, fast or smooth.") }
                x.fadeInCurve = k
                x.fadeOutCurve = k
                did.append("fades \(f.lowercased())")
            }
            if let v = c.o["reverse"].bool, v != (x.backwards == true) {
                x.reverse()
                did.append(v ? "played backwards" : "played forwards")
            }
            if c.o["normalize"].bool == true {
                guard let g = c.store?.peak(x) else { throw AssistError("\(x.name) is silent, so there's nothing to normalize.") }
                x.gain = ((-1 - g) * 10).rounded() / 10
                did.append("normalized, \(Notation.short(x.gain, 1)) dB")
            }
            did += try Changes.stretches(c, &x, bar: L)
            did += try Changes.sungNotes(c, &x, bar: L)
            if c.o["phrases"].bool == true {
                let n = c.store?.phrases(x).count ?? 0
                guard n > 1 else { throw AssistError("There's no silence in \(x.name) to cut at.") }
                did.append("cut into \(n) phrases, silence gone")
            }
            guard !did.isEmpty else { throw AssistError("Say what to change about the recording.") }
            let y = x
            let parts = c.o["phrases"].bool == true ? c.store?.phrases(y) ?? [] : []
            c.song.editPart(t.id, at) { p, _ in
                guard let i = p.clips.firstIndex(where: { $0.id == y.id }) else { return }
                let placed = p.clips[i].start != y.start || p.clips[i].length != y.length
                if parts.count > 1 { p.clips.replaceSubrange(i...i, with: y.split(into: parts)) } else { p.clips[i] = y }
                if placed { p.clips = p.clips.crossed(y.id) }
            }
            if faster != 1 { c.song.refit(at.section, by: faster) }
            if !c.o["line_up"].isNull {
                // Which region it is, when linked ones share the recording: the one it was called by.
                let here = Notation.before
                guard let n = c.o["line_up"]["at"].number, let every = c.o["line_up"]["every"].number else {
                    throw AssistError("\"line_up\" is bar or beat.")
                }
                guard c.song.isTracked,
                    let u = c.song.placed.filter({ $0.use.section == at.section }).min(by: {
                        abs($0.origin - here) < abs($1.origin - here)
                    }), let d = c.song.lineUp(u.use.id, at: n, every: every), let p = c.song.region(u.use.id)
                else { throw AssistError("\(x.name) can't be moved there.") }
                did.append(
                    "its \(every > 1 ? "bars fall" : "beats fall") on the song's now"
                        + (abs(d) > 0.005 ? ", so it moved and goes from bar \(Notation.short(c.song.bar(p.start), 2))" : ", where it was")
                        + " to \(Notation.short(c.song.bar(p.end), 2))")
            }
            c.said = "\(x.name): " + did.joined(separator: ", ")
        },
        // What these two take was measured before, because it means listening to the whole song.
        "match_takes": Op(keys: ["track", "like", "off", "settings"]) { c in
            let t = try c.track()
            guard t.kind == .audio else { throw AssistError("\(t.name) isn't a voice or a recording.") }
            if c.o["off"].bool == true {
                var all: [ID: TakeMatch.Setting] = [:]
                for x in c.song.clips(of: t.id) { for k in x.takes { all[k.id] = TakeMatch.Setting(gain: 0, tone: nil) } }
                c.song.set(takes: all, on: t.id)
                c.said = "\(t.name): every take as it was recorded"
                return
            }
            guard let v = c.o["settings"].object, !v.isEmpty else {
                throw AssistError("\(t.name) needs at least two takes of a second or more to compare.")
            }
            var all: [ID: TakeMatch.Setting] = [:]
            for (id, j) in v { all[id] = TakeMatch.Setting(gain: j["gain"].number ?? 0, tone: j["tone"].list?.compactMap(\.number)) }
            c.song.set(takes: all, on: t.id)
            let names = c.song.clips(of: t.id).flatMap(\.takes).reduce(into: [String]()) { l, k in
                guard let s = all[k.id] else { return }
                let w = "\(k.name) \(s.gain > 0 ? "+" : "")\(Notation.short(s.gain, 1)) dB\(s.tone == nil ? "" : " and its tone")"
                if !l.contains(w) { l.append(w) }
            }
            c.said = "\(t.name): \(all.count) takes sound alike now (\(names.joined(separator: ", ")))"
        },
        "master": Op(keys: ["loudness", "like", "amount", "settings"]) { c in
            // These were used when the song was measured, before it came here. Unread, they were reported as doing nothing.
            for k in ["loudness", "like", "amount"] { _ = c.o[k] }
            guard let v = c.o["settings"].object, let l = v["effects"]?.list, let m = c.song.master else {
                throw AssistError("Nothing plays yet, so there's nothing to master.")
            }
            let fx = l.compactMap { j -> EffectSlot? in
                guard let k = j["type"].text else { return nil }
                return EffectSlot(k, (j["params"].object ?? [:]).compactMapValues(\.number))
            }
            try c.edit(m.id) {
                $0.effects = fx
                $0.volume = v["volume"]?.number ?? 0
            }
            c.said = "Mastered: \(v["said"]?.text ?? "")"
        },
        "vocal_layer": Op(keys: ["track", "layer", "part"]) { c in
            let t = try c.track()
            guard let lead = c.song.lead(of: t.id) else { throw AssistError("\(t.name) isn't a voice.") }
            let names = ["double_left": VoiceLayer.Kind.doubleLeft, "double_right": .doubleRight, "high_harmony": .harmonyAbove, "low_harmony": .harmonyBelow, "ad_libs": .adLibs]
            guard let k = names[try c.need("layer").lowercased().replacingOccurrences(of: " ", with: "_")] else {
                throw AssistError("\"layer\" is \(names.keys.sorted().joined(separator: ", ")).")
            }
            let parts = c.song.sungParts(of: lead.id)
            guard !parts.isEmpty else { throw AssistError("\(lead.name) has nothing sung on it yet. The lead comes first.") }
            let q = c.text("part")
            guard let p = q.map({ q in parts.first { $0.name.lowercased() == q.lowercased() } }) ?? parts.first(where: { ProducerMix.isHook($0.name) }) ?? parts.first else {
                throw AssistError("\(lead.name) doesn't sing in \(q ?? ""). It sings in \(parts.map(\.name).joined(separator: ", ")).")
            }
            guard let id = c.song.addLayer(k, of: lead.id) else { throw AssistError("\(lead.name) isn't a voice.") }
            var said = "\(c.song.track(id)!.name) is ready behind \(lead.name) for \(p.name)"
            if k.steps != 0 {
                guard let st = c.store, case let n = c.song.guideHarmony(k, of: lead.id, from: p.from, to: p.to, store: st), n > 0 else {
                    throw AssistError("\(lead.name) has no clear notes in \(p.name) to build a harmony on.")
                }
                said += ", with a guide melody of \(n) notes to sing along to"
            }
            c.said = said + ". Nothing is sung on it yet: they press Record beside \"\(k.title)\" under Vocal Layers in the inspector. \(k.advice) It goes into every part that has a copy of the same lead take by itself"
        },
        "producer_mix": Op(keys: ["style", "settings"]) { c in
            let q = try c.need("style")
            guard let p = VocalPreset.find(q) else {
                throw AssistError("There's no style called \"\(q)\". There are: \(VocalPreset.all.map(\.name).joined(separator: ", ")).")
            }
            // Usually worked out beforehand, since it listens to the whole song several times.
            let ready = c.o["settings"].text.flatMap(ProducerMix.kept)
            guard let r = ready ?? c.store.flatMap({ [s = c.song] in ProducerMix.run(s, style: p, store: $0) }) else {
                throw AssistError("There's no voice in this song yet.")
            }
            ProducerMix.bring(r.song, into: &c.song)
            c.said = "Vocals mixed. " + r.said.joined(separator: ". ")
            c.notes += r.missing
        },
        "vocal_preset": Op(keys: ["track", "preset"]) { c in
            let t = try c.track()
            guard t.kind == .audio else { throw AssistError("\(t.name) isn't a voice. Vocal presets are for recorded voices.") }
            let q = try c.need("preset")
            guard let p = VocalPreset.find(q) else {
                throw AssistError(
                    "There's no vocal preset called \"\(q)\". There are: \(VocalPreset.all.map(\.name).joined(separator: ", ")).")
            }
            c.song.apply(p, to: t.id, tone: c.store.flatMap { VoiceTone.sung(t.id, in: c.song, store: $0) })
            c.said =
                "\(t.name): \(p.name). "
                + (c.song.track(t.id)?.effects.compactMap { EffectKind.find($0.type)?.name }.joined(separator: " → ") ?? "")
        },
        // What it takes was measured before: that needs a render, and maybe a song from the internet.
        "match_tone": Op(keys: ["track", "to", "amount", "settings", "name"]) { c in
            let t = try c.track(any: true)
            guard let v = c.o["settings"].object, !v.isEmpty else {
                throw AssistError("\(t.name) couldn't be measured. It needs something recorded on it first.")
            }
            var e = t.effects.first { $0.type == "match" } ?? EffectSlot("match")
            let mix = e.params["mix"]
            e.params = v.compactMapValues(\.number)
            e.params["mix"] = try c.number("amount", 0...100).map { $0 / 100 } ?? mix
            e.bypass = false
            try c.edit(t.id) { x in
                if let i = x.effects.firstIndex(where: { $0.id == e.id }) {
                    x.effects[i] = e
                } else {
                    x.effects.insert(
                        e, at: x.effects.firstIndex { ["doubler", "chorus", "delay", "reverb"].contains($0.type) } ?? x.effects.count)
                }
            }
            c.said = "\(t.name): Match EQ set to the tone of \(c.text("name") ?? c.text("to") ?? "it")"
        },
        "sampler": Op(keys: ["track", "root_note", "slices", "on_keys", "zones"]) { c in
            let t = try c.track()
            guard let m = t.sound?.sampler else { throw AssistError("\(t.name) doesn't play a sample.") }
            var did: [String] = []
            if let v = c.text("root_note") {
                guard let p = Notation.pitch(v) else { throw AssistError("\"root_note\" is a pitch like C4.") }
                try c.edit(t.id) { $0.sound?.sampler?.root = p }
                did.append("root note \(v)")
            }
            if let v = c.o["slices"].bool {
                let x = v ? c.store?.channels(m.file)?[0] : [Float]()
                guard let x else { throw AssistError("The sample can't be read right now.") }
                let s = v ? VoiceAnalysis.slices(x, from: 0, length: Double(x.count) / engineRate) : []
                try c.edit(t.id) { $0.sound?.sampler?.slices = s }
                did.append(v ? "\(s.count) slices, on the keys from C2 up" : "plays the whole sample")
            }
            if let l = c.o["zones"].list {
                var z = m.zones ?? []
                guard !z.isEmpty else {
                    throw AssistError("\(t.name) plays one recording. samples use with as: instrument and paths makes one of several.")
                }
                func pair(_ j: JSON, _ f: (String) -> Int?) throws -> (Int, Int)? {
                    guard let s = j.text else { return nil }
                    // C-1 has a dash of its own, so it's divided at one that follows a number.
                    let cut = s.indices.dropFirst().first { s[$0] == "-" && s[s.index(before: $0)].isNumber }
                    let p = cut.map { [String(s[..<$0]), String(s[s.index(after: $0)...])] } ?? [s, s]
                    guard let a = f(p[0].trimmingCharacters(in: .whitespaces)), let b = f(p[1].trimmingCharacters(in: .whitespaces)), a <= b
                    else {
                        throw AssistError("\(s) isn't a range like C2-B3 or 1-64.")
                    }
                    return (a, b)
                }
                var gone = Set<Int>()
                for e in l {
                    guard let k = e["which"].number.map({ Int($0) - 1 }), z.indices.contains(k) else {
                        throw AssistError("which is the number of a recording, 1 to \(z.count): \(Describe.zones(z, c.song)).")
                    }
                    if e["remove"].bool == true { gone.insert(k) }
                    if let r = e["root_note"].text {
                        guard let p = Notation.pitch(r) else { throw AssistError("\"root_note\" is a pitch like C4.") }
                        z[k].root = p
                    }
                    if let r = try pair(e["keys"], Notation.pitch) { (z[k].low, z[k].high) = r }
                    if let r = try pair(e["velocity"], { Int($0).flatMap { (1...127).contains($0) ? $0 : nil } }) {
                        (z[k].soft, z[k].loud) = r
                    }
                    if let g = e["gain"].number { z[k].gain = min(12, max(-24, g)) }
                }
                guard gone.count < z.count else { throw AssistError("One recording has to stay.") }
                z = z.indices.filter { !gone.contains($0) }.map { z[$0] }
                try c.edit(t.id) { $0.sound?.sampler?.zones = z }
                did.append("recordings: \(Describe.zones(z, c.song))")
            }
            if c.o["on_keys"].bool == true, t.kind == .drums {
                try c.edit(t.id) {
                    $0.kind = .instrument
                    $0.sound?.params["oneShot"] = nil
                }
                for k in c.song.sections.indices {
                    if var p = c.song.sections[k].parts[t.id] {
                        for l in p.lanes.indices { p.lanes[l].articulation = Articulation(.legato) }
                        c.song.sections[k].parts[t.id] = p
                    }
                }
                did.append("now plays notes")
            }
            guard !did.isEmpty else { throw AssistError("Say what to change: root_note, slices or on_keys.") }
            c.said = "\(t.name): " + did.joined(separator: ", ")
        },
        "lyrics": Op(keys: ["line", "text", "mode", "cues"]) { c in
            // By line number, or as a list of lines with their places.
            let listed = c.o["cues"].list.map { l in
                Dictionary(
                    l.compactMap { e -> (String, JSON)? in
                        guard let n = e["line"].number else { return nil }
                        return ("\(Int(n))", ["at", "place", "bar", "beat"].map { e[$0] }.first { !$0.isNull } ?? .null)
                    }
                ) { a, _ in a }
            }
            if c.text("mode") == "cues", c.o["cues"].object == nil, listed?.isEmpty != false {
                throw AssistError(
                    "\"cues\" says where lines are sung, by line number, like {\"2\": \"9:1\", \"3\": \"11:1\"}. A null takes a line's place away."
                )
            }
            if let q = c.o["cues"].object ?? listed.flatMap({ $0.isEmpty ? nil : $0 }) {
                let l = (c.song.lyrics ?? "").components(separatedBy: "\n")
                let bar = c.bar
                var new: [Int: Double?] = [:]
                for (k, v) in q {
                    guard let i = Int(k), l.indices.contains(i - 1), !Lyrics.isHeading(l[i - 1]),
                        !Lyrics.words(l[i - 1]).trimmingCharacters(in: .whitespaces).isEmpty
                    else { throw AssistError("Line \(k) has no words to sing. Read the lyrics for their numbers.") }
                    if v.isNull {
                        new[i - 1] = Double?.none
                    } else {
                        guard let t = v.text, let b = Notation.beat(t, bar: bar) else {
                            throw AssistError("Line \(k): places look like \"17:3\", bar 17, beat 3.")
                        }
                        new[i - 1] = b
                    }
                }
                c.song.lyrics = Lyrics.setting(new, in: c.song.lyrics ?? "", c.song.barLines)
                let n = Lyrics.cues(c.song.lyrics ?? "", c.song.barLines).count
                c.said = "\(n) line\(n == 1 ? "" : "s") now know when they're sung. The Sing view follows them while the song plays"
                return
            }
            var l = (c.song.lyrics ?? "").components(separatedBy: "\n")
            let m = c.text("mode") ?? "insert"
            let t = c.o["text"].text ?? ""
            if l == [""] { l = [] }
            let n = try c.number("line", 1...Double(max(1, l.count + 1))).map { Int($0) - 1 }
            switch m {
            case "insert":
                l.insert(contentsOf: t.components(separatedBy: "\n"), at: min(n.map { $0 + 1 } ?? l.count, l.count))
                c.said = "Wrote under line \((n ?? max(0, l.count - 1)) + 1)"
            case "replace":
                guard let n, l.indices.contains(n) else { throw AssistError("Say which line to replace.") }
                // The line is still sung where it was, unless the new words say otherwise.
                let place = l[n].dropLast(Lyrics.words(l[n]).count)
                var new = t.components(separatedBy: "\n")
                if Lyrics.words(new[0]) == new[0], Lyrics.isSung(new[0]) { new[0] = place + new[0] }
                l.replaceSubrange(n...n, with: new)
                c.said = "Changed line \(n + 1)"
            case "remove":
                guard let n, l.indices.contains(n) else { throw AssistError("Say which line to remove.") }
                l.remove(at: n)
                c.said = "Removed line \(n + 1)"
            case "all":
                l = t.components(separatedBy: "\n")
                c.said = "Replaced the lyrics"
            default: throw AssistError("\"mode\" is insert (after the line, or at the end), replace, remove, all or cues.")
            }
            let all = l.joined(separator: "\n")
            c.song.lyrics = all.isEmpty ? nil : all
        },
    ]
}
extension String { func ifEmpty(_ o: String) -> String { isEmpty ? o : self } }
