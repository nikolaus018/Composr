import ComposrAssist
import ComposrCore
import ComposrEngine
import ComposrReference
import SwiftUI

typealias ClipChange = (String?, @escaping (inout AudioClip) -> Void) -> Void

/// What can be mended in a recording, in the order it's done.
struct RepairSection: View {
    @Environment(AppModel.self) private var app
    var clip: AudioClip, change: ClipChange
    var body: some View {
        let r = clip.repair ?? VoiceRepair()
        SwiftUI.Section {
            if clip.stretch == .voice {
                row(
                    "Voice Isolation", "iso", r.isolate, \.isolate,
                    "Keeps your voice and takes out everything else: a TV, traffic, people, or the beat from your speakers.")
            }
            Slide(
                name: "Noise Reduction", value: clip.denoise ?? 0, range: 0...1, reset: 0, text: percent(clip.denoise ?? 0),
                help:
                    "Takes out steady noise like hiss, hum or a fan, also under the words. It learns the noise from the quiet moments of the recording."
            ) { v in change("dn") { $0.denoise = v < 0.01 ? nil : v } }
            row("Room Removal", "room", r.room, \.room, "Takes out the echo of the room you recorded in.")
            if clip.stretch == .voice { row("Breath Control", "br", r.breaths, \.breaths, "Turns down breaths between the words.") }
            row("Pops and Clicks", "pop", r.pops, \.pops, "Softens thumps on P and B, and clicks of the mouth.")
            if clip.stretch == .voice {
                row(
                    "Sibilance", "ess", r.sibilance, \.sibilance,
                    "Evens out S sounds that stand out, all through the recording. Those that are fine stay as you sang them.")
            }
            let soft = clip.levels?.contains { $0.soften != nil } == true
            LabeledContent("Sharp Spots") {
                HStack {
                    if soft {
                        Button("Reset") {
                            change(nil) { c in
                                let left = c.levels?.filter { $0.soften == nil } ?? []
                                c.levels = left.isEmpty ? nil : left
                            }
                        }
                    }
                    Button("Soften") {
                        app.sharpSpots(of: clip.id) { found in
                            app.rework(clip: clip.id, label: "Soften Sharp Spots") { x in
                                Stinging.soften(found, in: &x)
                                return [x]
                            }
                        }
                    }
                }
            }.help("Turn down S sounds, breaths and shrill moments that hurt, and nothing else")
        } header: {
            HStack {
                Text("Repair")
                Spacer()
                Mending()
            }
        }
    }
    private func percent(_ v: Double) -> String { v < 0.01 ? "Off" : "\(Int((v * 100).rounded()))%" }
    private func row(_ n: String, _ k: String, _ v: Double, _ path: WritableKeyPath<VoiceRepair, Double>, _ help: String) -> some View {
        Slide(name: n, value: v, range: 0...1, reset: 0, text: percent(v), help: help) { x in
            change(k) { c in
                var r = c.repair ?? VoiceRepair()
                r[keyPath: path] = x < 0.01 ? 0 : x
                c.repair = r.isOff ? nil : r
            }
        }
    }
}
/// Shown while a recording is still being worked out. Until then the last version plays.
private struct Mending: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.4)) { _ in
            if app.engine.store.working {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Working on it…").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// More voices out of the same take.
struct HarmonySection: View {
    @Environment(AppModel.self) private var app
    var clip: AudioClip, change: ClipChange
    var body: some View {
        let h = clip.harmonies ?? Harmonies()
        // In bars as on the ruler, also when the region lies later in the song.
        let here = (app.useID.flatMap { app.song.origin(of: $0) } ?? 0) + clip.start
        SwiftUI.Section("Harmonies") {
            ForEach(h.voices) { v in
                DisclosureGroup {
                    Picker("Interval", selection: Binding(get: { v.steps }, set: { s in edit(v, nil) { $0.steps = s } })) {
                        ForEach(Array(Set(HarmonyVoice.common + [v.steps])).sorted(by: >), id: \.self) {
                            Text(HarmonyVoice.name($0)).tag($0)
                        }
                    }
                    Slide(name: "Level", value: v.level, range: -30...6, reset: -7, text: dB(v.level), help: "Against your own voice.") {
                        x in edit(v, "l") { $0.level = x }
                    }
                    Slide(
                        name: "Pan", value: v.pan, range: -1...1, reset: 0,
                        text: abs(v.pan) < 0.02 ? "Center" : "\(Int((abs(v.pan) * 100).rounded())) \(v.pan < 0 ? "Left" : "Right")",
                        neutral: 0
                    ) { x in edit(v, "p") { $0.pan = abs(x) < 0.03 ? 0 : x } }
                    Slide(
                        name: "Formant", value: v.formant, range: -6...6, reset: 0,
                        text: abs(v.formant) < 0.05 ? "0" : String(format: "%+.1f", v.formant), neutral: 0,
                        help: "Makes this voice deeper or brighter, so it sounds like another person."
                    ) { x in edit(v, "f") { $0.formant = x } }
                    Button("Remove Harmony", role: .destructive) {
                        change(nil) { c in
                            c.harmonies?.voices.removeAll { $0.id == v.id }
                            if c.harmonies?.voices.isEmpty == true { c.harmonies = nil }
                        }
                    }
                } label: {
                    Text(HarmonyVoice.name(v.steps))
                }
            }
            if !h.voices.isEmpty {
                Picker("Notes From", selection: Binding(get: { h.chords }, set: { x in change(nil) { $0.harmonies?.chords = x } })) {
                    Text("Scale").tag(false)
                    Text("Chords").tag(true)
                }.help("Scale keeps the same distance to your voice. Chords follows the chord that’s playing")
                LabeledContent("Bars") {
                    Field(prompt: "All", value: h.bars(start: here, number: app.song.bar), width: 120) { t in
                        guard let s = Harmonies.bars(t, start: here, beat: { app.song.beat(bar: $0) }) else { return false }
                        // Bars where this recording isn't would silence them without a word.
                        guard s.isEmpty == t.allSatisfy(\.isWhitespace), s.allSatisfy({ $0.from < clip.length - 0.01 }) else {
                            return false
                        }
                        change(nil) { $0.harmonies?.only = s.isEmpty ? nil : s }
                        return true
                    }
                }.help("Where the harmonies sing, like 9–16, 33–40. Leave it empty for everywhere")
            }
            Menu("Add Harmony", systemImage: "plus") {
                ForEach(HarmonyVoice.common, id: \.self) { s in Button(HarmonyVoice.name(s)) { add(s) } }
            }.fixedSize().disabled(h.voices.count >= 6)
        }
    }
    private func edit(_ v: HarmonyVoice, _ key: String?, _ f: @escaping (inout HarmonyVoice) -> Void) {
        change(key.map { "har" + v.id + $0 }) { c in
            if let i = c.harmonies?.voices.firstIndex(where: { $0.id == v.id }) { f(&c.harmonies!.voices[i]) }
        }
    }
    /// Each new one goes to the emptier side.
    private func add(_ s: Int) {
        change(nil) { c in
            var h = c.harmonies ?? Harmonies()
            h.voices.append(HarmonyVoice(steps: s, pan: h.voices.reduce(0) { $0 + $1.pan } > 0.01 ? -0.5 : 0.5))
            c.harmonies = h
        }
    }
}

/// A double or an ad-lib that follows the lead, word by word.
struct TimingSection: View {
    @Environment(AppModel.self) private var app
    var clip: AudioClip, change: ClipChange
    var body: some View {
        // On tracks the other voice lies in regions of its own, beside this one.
        let here = (app.useID.flatMap { app.song.origin(of: $0) } ?? 0) + clip.start
        let others = app.song.parts.filter { t in
            guard t.kind == .audio, t.id != app.trackID, !app.song.isGuide(t.id) else { return false }
            return app.song.isTracked
                ? app.song.regions(on: t.id).contains { $0.use.muted != true && $0.start < here + clip.length && $0.end > here }
                : app.section?.parts[t.id]?.clips.contains {
                    $0.start < clip.start + clip.length && $0.start + $0.length > clip.start
                } == true
        }
        let to = others.contains { $0.id == clip.align?.to } ? clip.align?.to : nil
        if !others.isEmpty {
            SwiftUI.Section("Vocal Alignment") {
                Picker(
                    "Align To",
                    selection: Binding(
                        get: { to ?? "" },
                        set: { v in change(nil) { c in c.align = v.isEmpty ? nil : Alignment(to: v, amount: c.align?.amount ?? 1) } })
                ) {
                    Text("None").tag("")
                    ForEach(others) { Text($0.name).tag($0.id) }
                }.help("Moves every word to where the other voice sings it. For doubles and harmonies")
                if to != nil, let a = clip.align {
                    Slide(
                        name: "Tightness", value: a.amount, range: 0...1, reset: 1, text: "\(Int((a.amount * 100).rounded()))%",
                        help: "A little less than all of it sounds like two people."
                    ) { v in change("al") { $0.align?.amount = v } }
                }
            }
        }
    }
}

struct MatchCurve: View {
    var slot: EffectSlot
    var body: some View {
        Canvas { c, s in
            let W = s.width
            let H = s.height
            let n = Int(W / 3)
            let r = matchResponse(slot.params, at: (0...n).map { 20 * powf(1000, Float($0) * 3 / Float(W)) })
            func y(_ d: Float) -> CGFloat { min(H, max(0, H / 2 - CGFloat(d) / 14 * H / 2)) }
            for f in [100.0, 1000, 10000] {
                c.fill(Path(CGRect(x: log(f / 20) / log(1000) * W, y: 0, width: 1, height: H)), with: .color(Look.line))
            }
            c.fill(Path(CGRect(x: 0, y: H / 2, width: W, height: 1)), with: .color(.primary.opacity(0.2)))
            var p = Path()
            for (i, d) in r.enumerated() {
                let q = CGPoint(x: CGFloat(i) * 3, y: y(d))
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
            var fill = p
            fill.addLine(to: CGPoint(x: W, y: H / 2))
            fill.addLine(to: CGPoint(x: 0, y: H / 2))
            c.fill(fill, with: .color(.accentColor.opacity(0.15)))
            c.stroke(p, with: .color(.accentColor), lineWidth: 2)
        }.background(Look.well, in: RoundedRectangle(cornerRadius: 6)).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(
            RoundedRectangle(cornerRadius: 6).strokeBorder(Look.line)
        )
        .accessibilityLabel("Match EQ curve")
    }
}
/// Whose tone to take on. Measuring renders the channel, so it takes a moment.
struct MatchMenu: View {
    @Environment(AppModel.self) private var app
    var track: Track
    @State private var doing: String?
    @State private var problem: String?
    @State private var songs: [String] = []
    var body: some View {
        LabeledContent("Match To") {
            if let d = doing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(d).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                Menu("Choose…") {
                    Button("Balanced Voice") { go("balanced") }
                    let v = app.song.parts.filter { $0.id != track.id && app.song.isVoice($0) && sings($0.id) }
                    if !v.isEmpty { SwiftUI.Section("Voices in This Song") { ForEach(v) { t in Button(t.name) { go(t.name) } } } }
                    if !songs.isEmpty {
                        SwiftUI.Section("Songs You Listened To") { ForEach(songs, id: \.self) { s in Button(s) { go(s) } } }
                    }
                    Divider()
                    Button("Listen to a Song…") { app.referencing = true }
                }.fixedSize()
            }
        }.task(id: app.referencing) { songs = await Task.detached { References.recent().filter(\.sung).prefix(12).map(\.name) }.value }
        if let p = problem { Text(p).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    }
    private func sings(_ t: ID) -> Bool { app.song.sections.contains { $0.parts[t]?.isEmpty == false } }
    private func go(_ to: String) {
        problem = nil
        doing = "Listening…"
        let id = track.id
        Task {
            do {
                let r = try await app.tone(of: id, like: to) { doing = $0 + "…" }
                app.editTrack(id, label: "Match EQ") { t in
                    if let i = t.effects.firstIndex(where: { $0.type == "match" }) {
                        let mix = t.effects[i].params["mix"]
                        t.effects[i].params = r.settings
                        t.effects[i].params["mix"] = mix
                        t.effects[i].bypass = false
                    }
                }
            } catch { problem = (error as? AssistError)?.message ?? error.localizedDescription }
            doing = nil
        }
    }
}
extension AppModel {
    /// For what takes a while to work out: changes a recording wherever it is by now. Another region may be open since, or the recording gone.
    /// It once went into whatever was open at that moment, and a drum region ended up with a voice in it.
    func spreadVoice(_ clip: ID, on t: ID) {
        var n = 0
        edit(label: "Apply to All Recordings") { n = $0.spread(voiceOf: clip, on: t) }
        notice =
            n == 0
            ? "There’s no other recording of a voice on this track."
            : "\(n) other recording\(n == 1 ? " sounds" : "s sound") like this one now."
    }
    func rework(clip id: ID, label: String, _ f: (inout AudioClip) -> [AudioClip]) {
        guard recording == nil else { return }
        edit(label: label) { s in
            for i in s.sections.indices {
                for t in s.sections[i].parts.keys.sorted() {
                    guard let k = s.sections[i].parts[t]?.clips.firstIndex(where: { $0.id == id }) else { continue }
                    var c = s.sections[i].parts[t]!.clips[k]
                    let new = f(&c)
                    s.sections[i].parts[t]!.clips.replaceSubrange(k...k, with: new)
                    return
                }
            }
        }
    }
    /// Finds the moments of a recording that sting and hands them over, or says that none stand out.
    func sharpSpots(of clip: ID, then use: @escaping @MainActor ([Stinging]) -> Void) {
        let s = song
        let st = engine.store
        guard let t = s.tracks.first(where: { t in s.sections.contains { $0.parts[t.id]?.clips.contains { $0.id == clip } == true } })
        else { return }
        notice = "Listening for sharp spots…"
        Task {
            let found = await Task.detached { Stinging.find(t, in: s, store: st) }.value.filter { $0.clip == clip }
            // Taken back or deleted while it was listened to.
            guard song.sections.contains(where: { $0.parts.values.contains { $0.clips.contains { $0.id == clip } } }) else {
                notice = nil
                return
            }
            guard !found.isEmpty else {
                notice = "No single moment stands out as sharp."
                return
            }
            notice = "Softened \(found.count) sharp spot\(found.count == 1 ? "" : "s")."
            use(found)
        }
    }
    /// The settings that bring a channel's tone to that of a balanced voice, another voice in the song, or the voice in a real song.
    func tone(of t: ID, like to: String, say: @escaping @MainActor (String) -> Void = { _ in }) async throws -> (
        name: String, settings: [String: Double]
    ) {
        let s = song
        let st = engine.store
        let eq = s.track(t)?.effects.first { $0.type == "match" }?.id
        let q = to.lowercased().trimmingCharacters(in: .whitespaces)
        guard let mine = await Task.detached(operation: { VoiceTone.of(t, in: s, store: st, before: eq) }).value else {
            throw AssistError("There isn’t enough on \(s.track(t)?.name ?? "this track") to measure yet. Record something first.")
        }
        if ["balanced", "balanced voice"].contains(q) { return ("a balanced voice", VoiceTone.match(mine, to: VoiceTone.balanced)) }
        if let o = s.tracks.first(where: { $0.name.lowercased() == q || $0.id == to }) {
            guard o.id != t else { throw AssistError("That’s the same track.") }
            guard let theirs = await Task.detached(operation: { VoiceTone.of(o.id, in: s, store: st) }).value else {
                throw AssistError("There isn’t enough on \(o.name) to measure.")
            }
            return (o.name, VoiceTone.match(mine, to: theirs))
        }
        let r = try await References.shared.voice(of: to) { w, p in Task { @MainActor in say(w + (p > 0 ? " \(Int(p * 100))%" : "")) } }
        return (r.name, VoiceTone.match(mine, to: r.tone))
    }
}
