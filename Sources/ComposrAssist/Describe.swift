import ComposrCore
import ComposrEngine
import Foundation

/// Describes a song in words, the way you'd tell another musician about it.
public enum Describe {
    static func time(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
    static func feel(_ f: Feel) -> String {
        var d: [String] = []
        if f.swing > 50.2 { d.append("swing \(Notation.short(f.swing, 1))%") }
        if abs(f.push) >= 1 { d.append("\(Notation.short(abs(f.push), 0)) ms \(f.push < 0 ? "early" : "late")") }
        if f.human >= 1 { d.append("humanized ±\(Notation.short(f.human, 0)) ms") }
        if f.tighten < 0.99 { d.append("\(Int(f.tighten * 100))% quantized") }
        return f.name + (d.isEmpty ? "" : " (\(d.joined(separator: ", ")))")
    }

    /// The chords of a long pattern without writing out every round of them.
    public static func brief(_ t: String) -> String {
        let b = t.components(separatedBy: " | ")
        guard b.count > 12 else { return t }
        if let n = [1, 2, 4, 8, 16].first(where: { n in n * 2 <= b.count && b.indices.allSatisfy { b[$0] == b[$0 % n] } }) {
            return b.prefix(n).joined(separator: " | ") + " (repeats)"
        }
        return b.prefix(8).joined(separator: " | ") + " … (\(b.count) bars; look at a part or bars for the rest)"
    }
    public static func overview(_ s: Song, _ f: Focus) -> String {
        if s.isTracked { return tracks(s, f) }
        var o: [String] = []
        let bar = s.barLength
        let order = s.placed.sorted { ($0.start, $0.use.row ?? 0) < ($1.start, $1.use.row ?? 0) }.map { p in
            "\(s.effective(p.use)?.name ?? "") \(Int(p.start / bar) + 1)–\(Int((p.end / bar).rounded(.up))) row \((p.use.row ?? 0) + 1)"
                + (p.skip > 0 ? " (starts \(Notation.short(p.skip / bar)) bars into the pattern)" : "")
                + (p.use.muted == true ? " muted" : "")
                + (p.use.variation.parts.isEmpty && p.use.variation.chords == nil ? "" : " (differs from the pattern here)")
                + (p.use.variation.transpose == 0
                    ? "" : " \(p.use.variation.transpose > 0 ? "+" : "")\(p.use.variation.transpose) semitones")
        }
        o.append(
            "Song \"\(s.name)\": \(Notation.short(s.tempo)) bpm, \(s.key.name), \(s.meterTop)/\(s.meterBottom), \(Notation.short(s.totalBeats / bar, 1)) bars, \(time(s.totalBeats * 60 / s.tempo))"
        )
        var see: [String] = []
        if let id = f.section, let p = s.section(id) { see.append("pattern \(p.name)") }
        if let t = f.track.flatMap({ s.track($0) }) { see.append("track \(t.name)") }
        if !f.picked.isEmpty { see.append("selected notes: \(Notation.text(f.picked, bar: s.barLength, flats: s.key.prefersFlats))") }
        see.append(f.playing ? f.looping ? "playing this pattern on repeat" : "playing the playlist" : "stopped")
        o.append("The musician has open: " + see.joined(separator: "; "))
        o.append("Playlist (bars): " + (order.isEmpty ? "empty" : order.joined(separator: ", ")))
        if let l = s.lyrics, !l.isEmpty { o.append("Lyrics: \(l.split(separator: "\n").count) lines, read them with the lyrics tool") }
        o.append("")
        o.append("Patterns:")
        for x in s.sections {
            let n = s.arrangement.filter { $0.section == x.id }.count
            let c =
                x.chords.isEmpty
                ? "no chords yet"
                : "chords "
                    + brief(Progression.format(x.chords, barLength: s.barLength, length: s.length(of: x), flats: s.key.prefersFlats))
            o.append(
                "- \(x.name): \(x.bars) bar\(x.bars == 1 ? "" : "s"), in the playlist \(n)×, \(c)"
                    + (x.tempo.map { ", \(Notation.short($0)) bpm" } ?? ""))
        }
        o.append("")
        o.append(s.parts.isEmpty ? "No instruments yet. Buses and master:" : "Tracks:")
        for t in s.tracks { o.append("- " + track(t, s)) }
        if !s.notes.isEmpty {
            o.append("")
            o.append("Notes: \(s.notes)")
        }
        return o.joined(separator: "\n")
    }
    static func track(_ t: Track, _ s: Song) -> String {
        var d: [String] = [
            t.kind == .bus
                ? "bus"
                : t.kind == .master
                    ? "everything"
                    : t.kind == .audio
                        ? "recordings" : t.sound?.sampler != nil ? "plays the musician's own audio" : t.sound?.preset ?? "no sound",
            "\(Notation.short(t.volume, 1)) dB",
        ]
        if let n = t.sound?.pads?.count, n > 0 { d.append("\(n) of its drums are real samples") }
        if abs(t.pan) > 0.01 { d.append("\(Int((abs(t.pan) * 100).rounded())) \(t.pan < 0 ? "left" : "right")") }
        if t.guide == true { d.append("guide melody to sing along to, not part of the mix or of exports") }
        if t.mute { d.append("MUTED") }
        if t.solo { d.append("SOLO") }
        if let g = t.group { d.append("group \(g)\(s.folded?.contains(g) == true ? " (folded into one row)" : "")") }
        if t.hidden == true { d.append("hidden from view") }
        if let m = t.midiOut { d.append("plays \(m.device) over MIDI, channel \(m.channel)") }
        if t.locked == true { d.append("LOCKED: its regions can't be changed") }
        if let l = t.alternatives {
            d.append("alternatives: " + l.map { $0.id == t.alternative ? "\($0.name) (playing)" : $0.name }.joined(separator: ", "))
        }
        if let n = t.notes, !n.isEmpty { d.append("notes: \(n.replacingOccurrences(of: "\n", with: " "))") }
        for (b, v) in t.sends.sorted(by: { $0.key < $1.key }) where v > -59 {
            if let n = s.track(b)?.name { d.append("\(n) \(Send.text(v))\(t.preSends?.contains(b) == true ? " before the fader" : "")") }
        }
        if let l = t.layers, !l.isEmpty {
            d.append(
                "layers: "
                    + l.map {
                        "\($0.sound.preset) \(Notation.short($0.volume, 1)) dB"
                            + ($0.low > 0 || $0.high < 127 ? " \(Pitch.name($0.low))–\(Pitch.name($0.high))" : "")
                            + ($0.mute ? " (off)" : "")
                    }.joined(separator: ", "))
        }
        if let n = t.noteEffects, !n.isEmpty {
            d.append("note effects: " + n.map { $0.kind.title + ($0.bypass ? " (off)" : "") }.joined(separator: ", "))
        }
        let fx = t.effects.compactMap { e in
            EffectKind.find(e.type).map {
                $0.name + (e.bypass ? " (off)" : "")
                    + (e.sidechain.flatMap { s.track($0) }.map {
                        (e.type == "vocoder" ? " speaking through " : " ducking to ") + $0.name
                            + (e.sidechainPad.map { p in
                                ": "
                                    + (s.drumsPlayed().first { $0.track == e.sidechain && $0.pad == p }?.name.components(separatedBy: ": ")
                                        .last ?? "one drum")
                            } ?? "")
                    }
                        ?? "")
            }
        }
        if !fx.isEmpty { d.append("effects: " + fx.joined(separator: " → ")) }
        if t.kind != .bus, t.kind != .master, !s.isTracked {
            let on = s.sections.filter { x in
                x.parts[t.id].map { p in
                    !p.clips.isEmpty
                        || p.lanes.contains {
                            $0.source != .written || t.kind != .drums && !$0.steps.isEmpty
                                || t.kind == .drums && s.rhythm($0.rhythm)?.hits.isEmpty == false
                        }
                } ?? false
            }.map(\.name)
            d.append(on.isEmpty ? "plays nothing yet" : "plays in \(on.joined(separator: ", "))")
        }
        return "\(t.name): " + d.joined(separator: ", ")
    }

    /// Exactly what one part plays.
    /// - Parameter seen: the stretch of it a region shows, in beats from its start. What's cut off at the edges isn't heard, and was once told like everything else, at bars before the song.
    public static func part(_ t: Track, _ at: Place, _ s: Song, notes full: Bool = true, seen: ClosedRange<Double>? = nil) -> String {
        let head = "\(t.name) in \(s.title(at))"
        guard let p = s.part(t.id, at), !p.isEmpty, let cx = s.context(at) else { return "\(head): nothing" }
        // How long a bar is where this lies. A region of four bars in 4/4 was once told as 5.33, because the song began in 3/4.
        let bar = Notation.lines == nil ? cx.bar : s.barLength(at: Notation.before)
        var o: [String] = []
        var info: [String] = []
        if p.muted { info.append("muted here") }
        if let f = s.feel(p.feel) { info.append("groove: \(feel(f))") }
        if abs(p.push) >= 1 { info.append("delayed \(Notation.short(p.push, 0)) ms") }
        o.append(head + (info.isEmpty ? ":" : " (\(info.joined(separator: ", "))):"))
        if t.kind == .drums {
            for l in p.lanes {
                guard var r = s.rhythm(l.rhythm) else { continue }
                let from = seen?.lowerBound ?? 0
                if let seen, r.length > 0.01 {
                    var hits: [Hit] = []
                    for k in stride(from: 0, to: min(cx.length, seen.upperBound) - 0.01, by: r.length) {
                        for var h in r.hits where h.time + k >= seen.lowerBound - 0.01 && h.time + k < seen.upperBound - 0.01 {
                            h.time += k - from
                            hits.append(h)
                        }
                    }
                    r.hits = hits
                    r.length = seen.upperBound - from
                }
                let n = r.name(8, l.name)
                o.append(
                    "  \(n)\(r.pattern)" + (abs(r.grid - 0.25) > 0.001 ? "  steps \(Notation.gridName(r.grid))" : "")
                        + (seen == nil && r.length < cx.length - 0.01
                            ? "  (\(Notation.short(r.length / bar)) bar\(r.length == bar ? "" : "s"), repeats)" : "")
                        + (l.muted ? "  MUTED" : "")
                        + (Notation.fits(r)
                            ? ""
                            : "  played freely: \(r.hits.map { Notation.position($0.time + from, bar: bar) }.joined(separator: " "))"))
            }
        } else if !p.lanes.isEmpty {
            for l in p.lanes where l.source != .written {
                if let r = s.rhythm(l.rhythm) {
                    let w: String =
                        switch l.source {
                        case .chords(let v): "plays the chords, \(v.rawValue) voicing"
                        case .arp(let a, let n): "arpeggiates the chords, \(a.rawValue), \(n) octave\(n > 1 ? "s" : "")"
                        default: "plays the root of each chord"
                        }
                    o.append(
                        "  \(w), rhythm \(r.pattern)" + (abs(r.grid - 0.25) > 0.001 ? " steps \(Notation.gridName(r.grid))" : "")
                            + ", \(["ring": "sustained", "short": "staccato", "cut": "mono"][l.articulation.style.rawValue] ?? l.articulation.style.rawValue)"
                    )
                }
            }
            let all = NoteEdit.solid(p, in: cx, rhythms: s.rhythms, feels: s.feels)
            let n = seen.map { r in all.filter { $0.time < r.upperBound - 0.01 && $0.time > r.lowerBound - 0.01 } } ?? all
            let text = Notation.text(n, bar: bar, flats: s.key.prefersFlats)
            o.append(
                "  \(n.count) notes\(full ? ": " + text : "")"
                    + (n.count < all.count ? " (\(all.count - n.count) more are cut off at its edges)" : ""))
        }
        for c in p.clips {
            var d = ["from \(Notation.position(c.start, bar: bar))", "\(Notation.short(c.length / bar, 2)) bars"]
            if abs(c.gain) > 0.05 { d.append("\(Notation.short(c.gain, 1)) dB") }
            if c.fadeIn > 0.02 { d.append("fades in over \(Int(c.fadeIn * 1000)) ms") }
            if c.fadeOut > 0.02 { d.append("fades out over \(Int(c.fadeOut * 1000)) ms") }
            if c.backwards == true { d.append("played backwards") }
            if c.useFeel { d.append("timing quantized") }
            if c.tuning.on, c.tuning.strength > 0.005 {
                d.append("pitch corrected \(Int((c.tuning.strength * 100).rounded()))% to the \(c.tuning.target.rawValue)")
            }
            let pins = c.tuning.edits.filter { $0.kind == nil }
            if !pins.isEmpty {
                d.append(
                    "notes tuned by hand: "
                        + pins.sorted { $0.time < $1.time }.map {
                            "\(Notation.position(c.start + $0.time * c.tempo / 60, bar: bar)) \(Pitch.name(Int($0.pitch.rounded()), flats: s.key.prefersFlats))"
                        }.joined(separator: ", ") + " (tune's notes replaces them all, so name the ones to keep)")
            }
            if c.takes.count > 1 {
                d.append(
                    "takes: \(c.takes.map(\.name).joined(separator: ", ")); heard: \(c.heard.map { r in "\(r.take.name) \(Notation.position(c.start + max(r.start, c.reach(of: r.take).lowerBound), bar: bar)) to \(Notation.position(c.start + min(r.end, c.reach(of: r.take).upperBound), bar: bar))" }.joined(separator: ", "))"
                )
                let not = c.takes.filter { c.heard($0.id) == .none }.map(\.name)
                if !not.isEmpty { d.append("not heard: \(not.joined(separator: ", "))") }
            }
            if let e = c.timing, !e.isEmpty { d.append("some notes moved or held by hand") }
            for e in (c.levels ?? []).prefix(12) {
                d.append(
                    "\(Notation.position(c.start + c.bend.heard(e.from) * c.tempo / 60, bar: bar)) to \(Notation.position(c.start + c.bend.heard(e.to) * c.tempo / 60, bar: bar)) \(e.mend == true ? "repaired" : e.soften != nil ? "softened" : e.gain <= LevelEdit.silent ? "silent" : Notation.short(e.gain, 1) + " dB")"
                )
            }
            if let n = c.denoise, n > 0 { d.append("noise reduced \(Int((n * 100).rounded()))%") }
            d += extras(c, s)
            o.append("  recording \"\(c.name)\": " + d.joined(separator: ", "))
        }
        for l in p.controls ?? [] where !l.points.isEmpty {
            let q = l.points.sorted { $0.beat < $1.beat }
            o.append(
                "  \(l.kind.title.lowercased()): "
                    + q.prefix(24).map {
                        "\(Notation.position($0.beat, bar: bar)) "
                            + (l.kind == .bend
                                ? Notation.short($0.value * 4 - 2, 2)
                                : l.kind == .mod ? Notation.short($0.value * 100, 0) : $0.value > 0.5 ? "down" : "up")
                    }.joined(separator: ", ") + (q.count > 24 ? " … (\(q.count) points)" : ""))
        }
        for a in p.automation where !a.points.isEmpty {
            if let g = Controls.title(a.target, t, s) {
                o.append(
                    "  \(g.name) changes: \(a.points.sorted { $0.beat < $1.beat }.map { "\(Notation.position($0.beat, bar: bar)) \(g.show($0.value))" }.joined(separator: ", "))"
                )
            }
        }
        return o.joined(separator: "\n")
    }
    /// Where harmonies sing, in bars as on the ruler.
    static func harmonyBars(_ h: Harmonies, _ c: AudioClip, _ s: Song) -> String {
        s.isTracked ? h.bars(start: Notation.before + c.start, number: s.bar) : h.bars(start: c.start, bar: s.barLength)
    }
    /// Repairs, harmonies and alignment, as far as there are any.
    static func extras(_ c: AudioClip, _ s: Song) -> [String] {
        func p(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
        var d: [String] = []
        if let r = c.repair {
            for (n, v) in [
                ("voice isolated", r.isolate), ("room removed", r.room), ("breaths turned down", r.breaths),
                ("pops and clicks smoothed", r.pops), ("sharp S sounds turned down", r.sibilance),
            ] where v > 0.005 { d.append("\(n) \(p(v))") }
        }
        if let h = c.harmonies, !h.voices.isEmpty {
            d.append(
                "harmonies in the \(h.chords ? "chords" : "scale")\(h.only == nil ? "" : ", only in bars \(harmonyBars(h, c, s))\(h.only!.contains { $0.from < c.length - 0.01 } ? "" : ", where this recording isn't, so they're never heard: give harmonies_bars again")"): "
                    + h.voices.map {
                        "steps \($0.steps) (\(HarmonyVoice.name($0.steps))) \(Notation.short($0.level, 1)) dB pan \(Int(($0.pan * 100).rounded()))"
                            + (abs($0.formant) > 0.05 ? " formant \(Notation.short($0.formant, 1))" : "")
                    }.joined(separator: "; "))
        }
        if let a = c.align, a.amount > 0.005, let t = s.track(a.to) { d.append("timing follows \(t.name) \(p(a.amount))") }
        return d
    }
    /// Current settings of a track's sound and effects.
    public static func zones(_ z: [SampleZone], _ s: Song) -> String {
        z.enumerated().map { i, q in
            let n = s.files.first { $0.id == q.file }?.name ?? "recording"
            return
                "\(i + 1) \(n): root \(Pitch.name(q.root)), keys \(Pitch.name(q.low))-\(Pitch.name(q.high)), velocity \(q.soft)-\(q.loud)\(q.gain.map { ", \(Notation.short($0)) dB" } ?? "")"
        }.joined(separator: "; ")
    }
    public static func controls(_ t: Track, _ s: Song) -> String {
        var o = [track(t, s)]
        if let x = t.sound {
            let p = x.sampler == nil ? Library.preset(x.preset) : .userAudio
            let v = p.resolve(x)
            if let z = x.sampler?.zones, !z.isEmpty { o.append("Recordings over the keys: " + zones(z, s)) }
            o.append(
                "Main controls (0–100): "
                    + p.macros.enumerated().map { i, m in
                        "\(m.name) \(Int((p.level(i, x) * 100).rounded()))"
                    }.joined(separator: ", "))
            let specs = p.shown(x)
            for g in specs.map(\.group).unique {
                let title = g.isEmpty ? "Other" : g
                o.append(
                    "\(title): "
                        + specs.filter { $0.group == g }.map { "\($0.name) = \($0.text(v[$0.id] ?? $0.def)) [\(Value.range($0))]" }
                        .joined(separator: "; "))
            }
        }
        for e in t.noteEffects ?? [] {
            o.append(
                "Note effect \(e.kind.title)\(e.bypass ? " (off)" : ""): "
                    + e.kind.specs.map { "\($0.name) = \($0.text(Float(e.params[$0.id] ?? Double($0.def)))) [\(Value.range($0))]" }.joined(
                        separator: "; "))
        }
        for e in t.effects {
            if let k = EffectKind.find(e.type) {
                o.append(
                    "Effect \(k.name)\(e.bypass ? " (off)" : ""): "
                        + k.specs.map { "\($0.name) = \($0.text(Float(e.params[$0.id] ?? Double($0.def)))) [\(Value.range($0))]" }.joined(
                            separator: "; "))
            }
        }
        return o.joined(separator: "\n")
    }
    /// Everything in a saved channel. To take one effect from it, an assistant once had to load it on a new track in the song first.
    static func channel(_ n: String, _ x: SavedChannel) -> String {
        var o = ["\(n) — channel preset (channel_preset op, use). \(whereSaved)"]
        var head = ["Level \(Notation.short(x.volume, 1)) dB"]
        head += x.sends.filter { $0.level > -59 }.map { "\($0.name) \(Send.text($0.level))" }
        o.append(head.joined(separator: ", "))
        for e in x.effects {
            guard let k = EffectKind.find(e.type) else { continue }
            // What stands where it always does says nothing.
            let set = k.specs.filter { s in e.params[s.id].map { abs($0 - Double(s.def)) > 1e-6 } == true }
            o.append(
                "Effect \(k.name)\(e.bypass ? " (off)" : ""): "
                    + (set.isEmpty ? "as it comes" : set.map { "\($0.name) = \($0.text(Float(e.params[$0.id]!)))" }.joined(separator: "; "))
            )
        }
        if let v = x.voice {
            var d: [String] = [
                "\(Notation.short(v.gain, 1)) dB",
                v.tuning.on && v.tuning.strength > 0.005
                    ? "pitch corrected \(Int((v.tuning.strength * 100).rounded()))%, retune \(Int(v.tuning.glide.rounded())) ms, to the \(v.tuning.target.rawValue)"
                    : "no pitch correction",
            ]
            if let q = v.denoise, q > 0.005 { d.append("noise reduced \(Int((q * 100).rounded()))%") }
            if let r = v.repair {
                for (w, q) in [
                    ("voice isolated", r.isolate), ("room removed", r.room), ("breaths down", r.breaths), ("pops smoothed", r.pops),
                    ("sharp S sounds down", r.sibilance),
                ] where q > 0.005 { d.append("\(w) \(Int((q * 100).rounded()))%") }
            }
            o.append("Recordings on it: " + d.joined(separator: ", "))
        }
        return o.joined(separator: "\n")
    }
    static let whereSaved = "The musician finds it in the inspector of a track, in the menu beside Channel Preset."
}
extension [String] { fileprivate var unique: [String] { reduce(into: []) { if !$0.contains($1) { $0.append($1) } } } }
extension Rhythm {
    fileprivate func name(_ w: Int, _ n: String) -> String { n.padding(toLength: max(w, n.count + 2, 14), withPad: " ", startingAt: 0) }
}

/// Everything there is to choose from.
public enum Catalog {
    public static let kinds = ["how", "craft", "sounds", "grooves", "effects", "controls", "ops"]
    /// How the ops of the change tool are written. Some assistants only get the beginning of a long description, and found out the rest by sending mistakes.
    static func ops(_ q: String?) -> String {
        let all = Changes.all.keys.sorted()
        let want = (q ?? "").lowercased().split { !$0.isLetter && $0 != "_" }.map(String.init).filter(all.contains)
        guard !want.isEmpty else {
            return "Ops of the change tool: \(all.joined(separator: ", ")). Search for one or more by name to read how they're written."
        }
        let lines = [Tools.guide, Tools.rest, Tools.voices].flatMap { $0.split(separator: "\n").map(String.init) }.filter {
            $0.hasPrefix("- ")
        }
        var o: [String] = []
        for w in want {
            let hit = lines.filter { l in
                l.hasPrefix("- \(w) ") || l.hasPrefix("- \(w),") || l.contains("· \(w) {") || l.contains(", \(w) {")
                    || l.contains(". \(w) {")
            }
            for l in hit where !o.contains(l) { o.append(l) }
            o.append("  \(w) takes: \((Changes.all[w]?.keys ?? []).joined(separator: ", "))")
        }
        return o.joined(separator: "\n")
    }
    /// Whole vocal chains, told with the effects they're made of.
    private static func presets(_ ok: (String...) -> Bool) -> String {
        let l = VocalPreset.all.filter { ok("vocal preset", $0.name, $0.about) }
        return l.isEmpty
            ? "" : "Vocal presets, for the vocal_preset op: " + l.map { "\($0.name) (\($0.about))" }.joined(separator: "; ") + "\n\n"
    }
    public static func find(_ kind: String, _ q: String?, track: Track?, _ s: Song?) throws -> String {
        let all = try find(kind, q, track: track, s, any: false)
        guard all.hasPrefix("No "), (q ?? "").split(separator: " ").count > 1 else { return all }
        // "EQ compressor width" asks for three things at once, and nothing is all three.
        let some = try find(kind, q, track: track, s, any: true)
        return some.hasPrefix("No ") ? all : "Nothing matches all of that. These match a part of it:\n" + some
    }
    private static func find(_ kind: String, _ q: String?, track: Track?, _ s: Song?, any: Bool) throws -> String {
        let words = (q ?? "").lowercased().split(separator: " ").map(String.init)
        func ok(_ t: String...) -> Bool {
            let all = t.joined(separator: " ").lowercased()
            return any ? words.contains { $0.count > 1 && all.contains($0) } : words.allSatisfy { all.contains($0) }
        }
        func list(_ x: [String], _ what: String) -> String {
            return x.isEmpty ? "No \(what) match \"\(q ?? "")\"." : x.joined(separator: "\n")
        }
        switch kind {
        case "how": return Tools.how
        case "ops": return ops(q)
        case "craft": return Craft.find(q)
        case "sounds":
            let own = Shelf.now.soundNames.filter { ok("my sounds", $0) }
            let kept = own.isEmpty ? "" : "SAVED BY THE MUSICIAN (sound op, use): \(own.joined(separator: ", "))\n"
            let hit = SoundNotes.search(q ?? "")
            if hit.isEmpty, !kept.isEmpty { return kept }
            if hit.isEmpty { return "No sounds match \"\(q ?? "")\". Categories: \(Library.categories.joined(separator: ", "))." }
            if words.isEmpty {
                return kept
                    + Library.categories.map { c in "\(c): " + hit.filter { $0.category == c }.map(\.name).joined(separator: ", ") }
                    .joined(separator: "\n") + "\nSearch with a word or two to read what they're like."
            }
            return kept + hit.prefix(24).map { "- \($0.name) (\($0.category)): \(SoundNotes.about($0))" }.joined(separator: "\n")
                + (hit.count > 24 ? "\nand \(hit.count - 24) more" : "")
        case "grooves": return list((s?.feels ?? FeelLibrary.all).filter { ok($0.name) }.map(Describe.feel), "grooves")
        case "effects":
            let mine = Shelf.now
            let start = mine.starts?[TrackKind.audio.rawValue]
            let whole: [String] = (mine.channels ?? [:]).keys.sorted().filter { ok("channel preset", $0) }.map { n in
                let fx = (mine.channels?[n]?.effects ?? []).compactMap { EffectKind.find($0.type)?.name }.joined(separator: " → ")
                return "\(n) — channel preset (channel_preset op): \(fx)"
                    + (n == start ? ", what the first voice of a new song starts with" : "")
            }
            let kept =
                whole
                + mine.chainNames.filter { ok("saved chain", $0) }.map {
                    "\($0) — saved chain: \((mine.chains[$0] ?? []).compactMap { EffectKind.find($0.type)?.name }.joined(separator: " → "))"
                }
                + mine.settings.keys.sorted().flatMap { k in
                    mine.names(k).filter { ok("saved settings", $0, EffectKind.find(k)?.name ?? "") }.map {
                        "\($0) — saved \(EffectKind.find(k)?.name ?? k) settings"
                    }
                }
            // Asked for by its name, it's told with all its settings.
            if let q = q?.trimmingCharacters(in: .whitespaces).lowercased(),
                let n = mine.channels?.keys.first(where: { $0.lowercased() == q }),
                let x = mine.channels?[n]
            {
                return Describe.channel(n, x)
            }
            let voice = presets(ok) + (kept.isEmpty ? "" : "SAVED BY THE MUSICIAN\n" + kept.joined(separator: "\n") + "\n")
            let kinds = EffectKind.all.filter { ok($0.name, $0.category, $0.about) }
            return kinds.isEmpty && !voice.isEmpty
                ? voice
                : voice
                    + list(
                        kinds.map {
                            "\($0.name) — \($0.about)"
                                + (words.isEmpty
                                    ? ""
                                    : ". Controls: "
                                        + $0.specs.map { "\($0.name) [\(Value.range($0)), normally \($0.text($0.def))]" }.joined(
                                            separator: "; ")
                                        + (ReadySettings.of($0.id).isEmpty
                                            ? "" : ". Ready settings: " + ReadySettings.of($0.id).map(\.name).joined(separator: ", ")))
                        }, "effects")
        case "controls":
            guard let track, let s else { throw AssistError("Say which track's controls you want.") }
            return Describe.controls(track, s)
        default: throw AssistError("\"kind\" is one of \(kinds.joined(separator: ", ")).")
        }
    }
}

/// The measurements of a real record, to hold a beat against. Loudness of the groups is against all instruments together.
public struct Target: Sendable, Equatable, Codable {
    public var name: String, loud: Double, bands: [Double], width: Double, drums: Double?, bass: Double?, tunes: Double?
    /// How what carries the tune sounds, and how fast the song is.
    public var tune: Timbre?, tempo: Double?
    public init(
        name: String, loud: Double, bands: [Double], width: Double, drums: Double?, bass: Double?, tunes: Double?, tune: Timbre? = nil,
        tempo: Double? = nil
    ) {
        self.name = name
        self.loud = loud
        self.bands = bands
        self.width = width
        self.drums = drums
        self.bass = bass
        self.tunes = tunes
        self.tune = tune
        self.tempo = tempo
    }
}
/// Renders music and says how it sounds, since a language model can't hear it.
public enum Ear {
    /// What a voice sang, for every recording of it that plays in these patterns.
    static func sung(_ s: Song, _ t: Track, _ secs: Set<ID>, _ store: AudioStore) -> [String] {
        // A whole song has six or eight recordings of a voice. A full report on each filled the chat, and nobody works on all of them at once.
        let many =
            s.sections.filter { secs.contains($0.id) }.reduce(0) { $0 + ($1.parts[t.id]?.clips.filter { $0.stretch == .voice }.count ?? 0) }
            > 2
        // In the order they're heard, not in the one they were recorded in.
        let first = Dictionary(s.placed.map { ($0.use.section, $0.start) }) { min($0, $1) }
        let told = s.sections.filter { secs.contains($0.id) }.sorted { first[$0.id] ?? 0 < first[$1.id] ?? 0 }.flatMap { x in
            (x.parts[t.id]?.clips ?? []).filter { $0.stretch == .voice }.map { c in
                let q = s.placed.first { $0.use.section == x.id }
                let at = q?.origin ?? 0
                var sung = Singing(c, at: at + c.start, song: s, tempo: x.tempo, store: store, within: q.map { $0.start...$0.end })
                sung.before = Notation.before
                if let l = Notation.lines { sung.lines = l }
                if many { return "- from \(Notation.position(q?.start ?? at + c.start, bar: s.barLength)): \(sung.brief)" }
                return
                    "\(t.name), \(c.compRegions.count == 1 ? c.compRegions[0].take.name : "\(c.takes.count) takes joined") in \(x.name). "
                    + sung.detail
            }
        }
        return many ? ["\(t.name), what was sung, recording by recording. `listen` with track and bars tells more about one:"] + told : told
    }
    /// Nothing but what every new voice starts with.
    static func untreated(_ t: Track) -> Bool {
        let on = t.effects.filter { !$0.bypass }.map(\.type)
        return on.count <= Song.vocalChain.count && Set(on).isSubset(of: Set(Song.vocalChain.map(\.type)))
    }
    static func sum(_ x: [Double]) -> Double { 10 * log10(max(1e-12, x.reduce(0) { $0 + pow(10, $1 / 10) })) }
    /// How a beat differs from the record it's modelled on, and which knob closes the gap.
    static func against(
        _ r: Target, _ loud: Double, _ width: Double, _ bands: [Double], _ parts: [(Track, Double)],
        tune: Timbre? = nil, tempo: Double? = nil
    ) -> [String] {
        var gaps: [String] = []
        func db(_ x: Double) -> String { "\(Int(abs(x).rounded())) dB" }
        let all = sum(parts.map(\.1))
        func share(_ f: (Track) -> Bool) -> Double? {
            let x = parts.filter { f($0.0) }.map(\.1)
            return x.isEmpty ? nil : sum(x) - all
        }
        func bass(_ t: Track) -> Bool { Library.preset(t.sound?.preset ?? "").category == "Bass" }
        for (n, mine, theirs) in [
            ("Drums", share { $0.kind == .drums }, r.drums), ("Bass", share(bass), r.bass),
            ("Everything that carries a tune", share { $0.kind != .drums && !bass($0) }, r.tunes),
        ] {
            if let mine, let theirs, abs(mine - theirs) >= 2.5 {
                gaps.append("\(n): \(db(mine - theirs)) \(mine > theirs ? "louder" : "quieter") in the mix than theirs.")
            }
        }
        // Lows and tops against the middle of the sound, so a louder master doesn't count as brighter.
        let a = zip(bands, r.bands).map { $0 - $1 }
        let mid = sum([bands[0], bands[1], bands[2]]) - sum([r.bands[0], r.bands[1], r.bands[2]])
        for (i, n, more) in [
            (2, "Mids (500 Hz to 2 kHz)", "Turn up or brighten the main part"),
            (3, "Highs (2 to 8 kHz)", "Brighten the main part, snare and hats, or lift High on the Master EQ"),
            (4, "Air (above 8 kHz)", "Raise the hats and shaker, or lift High on the Master EQ"),
        ] {
            let d = a[i] - mid
            if d <= -3 {
                gaps.append("\(n): \(db(d)) less than theirs. \(more).")
            } else if d >= 4 {
                gaps.append("\(n): \(db(d)) more than theirs.")
            }
        }
        if let a = tempo, let b = r.tempo, let d = [0.5, 1, 2].map({ abs(a * $0 / b - 1) }).min(), d > 0.08 {
            gaps.append("Tempo: \(Notation.short(a, 1)) bpm against \(Notation.short(b, 1)).")
        }
        if let tune, let real = r.tune { gaps += tune.gaps(to: real) }
        if width < r.width * 0.5, r.width > 0.04 {
            gaps.append(
                String(
                    format: "Width %.0f%% against %.0f%%: spread layers, percussion and echoes to the sides, not the bass.", width * 100,
                    r.width * 100))
        }
        if abs(loud - r.loud) >= 2.5 {
            gaps.append(
                "Loudness: \(db(loud - r.loud)) \(loud > r.loud ? "over" : "under") theirs. Use the limiter's Loudness on the Master, last."
            )
        }
        return gaps.isEmpty
            ? [
                "Against \"\(r.name)\": loudness and balance are close\(tune != nil && r.tune != nil ? ", and so are colour, width and density of the melodic parts" : ""). That says nothing about whether the tune, the groove or the character fit, so don't tell them it sounds like that song. They decide."
            ]
            : [
                "Against \"\(r.name)\", without its voice. These are differences, not faults. Close one only if it's in the way of what the musician asked for, and never by adding a part:"
            ]
                + gaps.map { "- " + $0 }
    }
    static let names = ["sub and kick (below 120 Hz)", "low mids (120–500)", "mids (500–2k)", "presence (2k–8k)", "air (above 8k)"]
    public static func listen(_ s: Song, store: AudioStore, scope: PlayScope, title: String, only: Track? = nil, like: Target? = nil)
        -> String
    {
        struct Heard {
            var name: String, loud: Loudness, bands: [Double], width: Double, full: Double, power: [Double], tone: [Double]?
            /// The sound itself, only of what carries the tune, to be measured together.
            var wave: [[Float]]?
        }
        func hear(_ n: String, _ x: [[Float]], _ sung: Bool, keep: Bool) -> Heard {
            // Bass belongs in the middle, so width is measured above it.
            var m = 0.0
            var d = 0.0
            var lm = 0.0
            var ld = 0.0
            var am = 0.0
            var ad = 0.0
            for i in x[0].indices {
                let a = Double(x[0][i] + x[1][i])
                let b = Double(x[0][i] - x[1][i])
                am += a * a
                ad += b * b
                lm += (a - lm) * 0.04
                ld += (b - ld) * 0.04
                m += (a - lm) * (a - lm)
                d += (b - ld) * (b - ld)
            }
            return Heard(
                name: n, loud: Exporter.measure(x), bands: VoiceAnalysis.bands(zip(x[0], x[1]).map { ($0 + $1) / 2 }),
                width: d / max(1e-12, m + d), full: ad / max(1e-12, am + ad),
                power: stride(from: 0, to: x[0].count, by: 9600).map { a in
                    (a..<min(x[0].count, a + 9600)).reduce(0.0) { $0 + Double(x[0][$1] * x[0][$1] + x[1][$1] * x[1][$1]) }
                }, tone: sung ? VoiceTone.spectrum(zip(x[0], x[1]).map { ($0 + $1) / 2 }) : nil, wave: keep ? x : nil)
        }
        /// Neither drums nor bass nor a voice.
        func carries(_ t: Track) -> Bool {
            t.kind != .drums && !s.isVoice(t) && Library.preset(t.sound?.preset ?? "").category != "Bass"
        }
        let secs: Set<ID> =
            switch scope {
            case .section(let i, _): [i]
            case .song: Set(s.arrangement.map(\.section))
            }
        let list =
            only.map { [$0] }
            ?? s.parts.filter { t in
                !t.mute && t.guide != true && s.sections.contains { secs.contains($0.id) && $0.parts[t.id]?.isEmpty == false }
            }
        guard !list.isEmpty else { return "\(title) is silent: nothing plays in it." }
        // The whole mix and every track at once.
        let jobs: [Track?] = only == nil ? [nil] + list : list
        let got = parallel(jobs) { t in
            hear(
                t?.name ?? "Mix", Exporter.render(s, store: store, scope: scope, stem: t?.id, tail: 0), t.map(s.isVoice) == true,
                keep: like?.tune != nil && only == nil && t.map { q in carries(q) } == true)
        }
        func shape(_ h: Heard) -> String {
            let top = h.bands.max() ?? 0
            return zip(["sub", "low", "mid", "high", "air"], h.bands).map {
                "\($0) \($1 - top < -40 ? "–" : String(format: "%.0f", $1 - top))"
            }.joined(separator: "  ")
        }
        var o = ["Heard \(title)."]
        let tracks = only == nil ? Array(got.dropFirst()) : got
        if only == nil, let m = got.first {
            o.append(String(format: "Mix: %.1f LUFS, peak %.1f dB, stereo width %.0f%%", m.loud.integrated, m.loud.peak, m.width * 100))
            o.append("Balance (dB below the strongest band): \(shape(m))")
        }
        o.append("Tracks, loudest first:")
        for h in tracks.sorted(by: { $0.loud.integrated > $1.loud.integrated }) {
            o.append(
                h.loud.integrated < -70
                    ? "- \(h.name): silent"
                    : String(
                        format: "- %@: %.1f LUFS, peak %.1f, width %.0f%%, %@", h.name, h.loud.integrated, h.loud.peak, h.width * 100,
                        shape(h)))
        }
        var tips: [String] = []
        if only == nil, let m = got.first {
            if m.loud.peak > -0.2 { tips.append("The mix touches the ceiling. Lower the loudest tracks or the limiter's Loudness.") }
            if m.loud.integrated < -22 {
                tips.append("The mix is quiet. Most beats sit around −14 to −9 LUFS.")
            } else if m.loud.integrated > -7 {
                tips.append("The mix is very loud and probably squashed.")
            }
            if m.width < 0.03, tracks.count > 2 {
                tips.append("Everything sits in the middle. Pan parts apart, widen one of them, or give it more echo.")
            }
            let low = m.bands[0]
            let mud = m.bands[1]
            let mid = m.bands[2]
            if mud > low + 4, mud > mid + 6 {
                tips.append("Low mids are heavy, which sounds muddy. Cut 200–400 Hz on pads or keys, or thin their voicing.")
            }
            if m.bands[3] < max(low, mud) - 26 { tips.append("There's little above 2 kHz, so it may sound dull.") }
            let subs = tracks.filter {
                $0.loud.integrated > -60 && $0.bands[0] > $0.bands.max()! - 3 && $0.bands[0] > (tracks.map { $0.bands[0] }.max() ?? 0) - 8
            }
            let low3 = list.filter { t in subs.contains { $0.name == t.name } }
            let ducked = low3.contains { t in t.effects.contains { e in !e.bypass && low3.contains { $0.id == e.sidechain } } }
            if subs.count > 1, !ducked {
                tips.append(
                    "\(subs.map(\.name).joined(separator: " and ")) share the lowest range. Keep their notes apart in time, or duck one to the other with a Compressor (duck_to)."
                )
            }
            if let a = tracks.max(by: { $0.loud.integrated < $1.loud.integrated }) {
                for h in tracks where h.loud.integrated > -70 && h.loud.integrated < a.loud.integrated - 20 {
                    tips.append("\(h.name) is \(Int(a.loud.integrated - h.loud.integrated)) dB under \(a.name) and may not be heard.")
                }
            }
        }
        // What happens over the whole song: 9600 samples are a fifth of a second.
        if only == nil, case .song = scope, s.isTracked {
            let step = 9600 / engineRate
            tips += list.compactMap { t in
                tracks.first { $0.name == t.name }.flatMap { Sameness.holes(s, t, power: $0.power, step: step) }
            }
            func power(_ f: (Track) -> Bool) -> [[Double]] {
                list.filter(f).compactMap { t in tracks.first { $0.name == t.name }?.power }
            }
            func bass(_ t: Track) -> Bool { Library.preset(t.sound?.preset ?? "").category == "Bass" }
            if let x = Sameness.bare(s, tunes: power { carries($0) || s.isVoice($0) }, ground: power { $0.kind == .drums || bass($0) }, step: step)
            {
                tips.append(x)
            }
            tips += Sameness.report(s)
        }
        // A voice is judged against everything else, and only while it sings.
        let voices = list.filter { t in
            t.kind == .audio
                && s.sections.contains { secs.contains($0.id) && $0.parts[t.id]?.clips.contains { $0.stretch == .voice } == true }
        }
        if only == nil {
            for v in voices {
                guard let h = tracks.first(where: { $0.name == v.name }), let top = h.power.max(), top > 0 else { continue }
                let rest = tracks.filter { q in !voices.contains { $0.name == q.name } }
                let at = h.power.indices.filter { h.power[$0] > top * 0.01 }
                let mine = at.reduce(0.0) { $0 + h.power[$1] }
                let theirs = at.reduce(0.0) { t, i in t + rest.reduce(0.0) { $0 + ($1.power.indices.contains(i) ? $1.power[i] : 0) } }
                guard mine > 0, theirs > 0 else { continue }
                // Singing along with a louder voice, it's a double or an ad-lib: that one is meant to sit behind the lead, not at its level.
                if let lead = tracks.first(where: { q in
                    q.name != v.name && voices.contains { $0.name == q.name }
                        && at.filter { q.power.indices.contains($0) && q.power[$0] > h.power[$0] }.count * 2 > at.count
                }) {
                    let d = 10 * log10(at.reduce(0.0) { $0 + (lead.power.indices.contains($1) ? lead.power[$1] : 0) } / mine)
                    o.append(
                        String(
                            format: "%@ sings along with %@, %.1f dB behind it. Doubles usually sit 4 to 10 dB behind the lead%@", v.name,
                            lead.name, d, d < 3 ? "; this close, the two compete." : "."))
                    continue
                }
                let r = 10 * log10(mine / theirs)
                o.append(
                    String(
                        format:
                            "%@ while singing: %+.1f dB against the whole beat. In released songs it's between about -7 and -2, rap lower and pop higher; %@",
                        v.name, r,
                        r < -8.5
                            ? "this one gets buried."
                            : r < -7.2 ? "this one is a little under that, so 1 or 2 dB up." : r > -1.2
                                ? "this one is louder than in nearly any song, which gets tiring and hurts when it's turned up."
                                : "this is right."))
            }
        }
        for v in voices {
            if let t = tracks.first(where: { $0.name == v.name })?.tone {
                o.append("Sound of \(v.name) as it's heard now, through its effects: \(VoiceTone.describe(VoiceTone.traits(t))).")
                // Claude saw the presets, turned one knob by hand and called the vocals fixed. They were as dry and plain as they came off the microphone.
                if Ear.untreated(v) {
                    o.append(
                        "Only the basic chain it was recorded with is on \(v.name), so its sound isn't made for this song yet. Asked to fix or mix the vocals, set the vocal_preset that suits the style first: it fits its EQ to this voice and brings width, grit and space. Then repair what's left. Asked about one thing, do just that."
                    )
                }
            }
            o += sung(s, v, secs, store)
            o += Stinging.report(v, Stinging.find(v, in: s, store: store), s)
            if let l = Hurts.stages(v.id, in: s, store: store).flatMap({ Stinging.level(v.name, $0) }) { o.append(l) }
        }
        // What the notes say, which no meter shows.
        if only == nil {
            // On tracks every region stands alone, so they're put together first the way they sound together.
            let whole = s.isTracked ? s.asPatterns(loose: false) : s
            for x in whole.sections where s.isTracked || secs.contains(x.id) {
                let at = s.isTracked ? whole.arrangement.first { $0.section == x.id }?.at ?? 0 : 0
                tips += Notation.$before.withValue(Notation.before + at) { Critic.clashes(whole, x) }.map {
                    (whole.sections.count > 1 ? x.name + ": " : "") + $0
                }
            }
            let bass = tracks.filter { h in list.contains { $0.name == h.name && Library.preset($0.sound?.preset ?? "").category == "Bass" }
            }
            let kit = tracks.filter { h in list.contains { $0.name == h.name && $0.kind == .drums } }
            if let b = bass.map(\.loud.integrated).max(), let k = kit.map(\.loud.integrated).max(), b > -70, k > -70 {
                if b < k - 7 {
                    tips.append(
                        "The bass is \(Int(k - b)) dB under the drums. In rap and dance music they're nearly equal: raise it, or lower the drums."
                    )
                } else if b > k + 5 {
                    tips.append("The bass is \(Int(b - k)) dB over the drums and will bury them.")
                }
            }
        }
        if only == nil, let like, let m = got.first, scope == .song || tracks.count > 2 {
            o += against(
                like, m.loud.integrated, m.full,
                voices.isEmpty
                    ? m.bands
                    : (0..<5).map { i in Ear.sum(tracks.filter { h in !voices.contains { $0.name == h.name } }.map { $0.bands[i] }) },
                tracks.filter { h in !voices.contains { $0.name == h.name } && h.loud.integrated > -70 }.compactMap { h in
                    list.first { $0.name == h.name }.map { ($0, h.loud.integrated) }
                },
                tune: tracks.compactMap(\.wave).reduce(into: [[Float]]?.none) { o, x in
                    o = o.map { a in zip(a, x).map { p, q in zip(p, q).map(+) } } ?? x
                }.flatMap { Timbre($0) }, tempo: s.tempo)
        }
        if !tips.isEmpty {
            o.append("Worth a look:")
            o += tips.map { "- " + $0 }
        }
        return o.joined(separator: "\n")
    }
}
