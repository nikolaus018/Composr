import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI

/// Sounds for the selected track. Arrow keys move through them while the music plays.
struct SoundList: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var open: Set<String> = []
    private var found: [Preset] { query.isEmpty ? [] : SoundNotes.named(query).filter { $0.isDrums == app.isDrums } }
    /// The arrows go through what was found without leaving the search field.
    private func step(_ d: Int) {
        let l = found
        guard !l.isEmpty else { return }
        let now = l.firstIndex { $0.name == app.track?.sound?.preset }
        app.choose(l[now.map { min(l.count - 1, max(0, $0 + d)) } ?? 0])
    }
    var body: some View {
        let drums = app.isDrums
        let now = app.track?.sound?.sampler == nil ? app.track?.sound?.preset : nil
        let found = self.found
        List(
            selection: Binding(
                get: { now }, set: { x in DispatchQueue.main.async { if let n = x, n != now { app.choose(Library.preset(n)) } } })
        ) {
            if app.isPlayable {
                if !query.isEmpty {
                    ForEach(found) { Text($0.name).tag($0.name) }
                } else if drums {
                    ForEach(Library.presets.filter(\.isDrums)) { Text($0.name).tag($0.name) }
                } else {
                    ForEach(Library.categories.filter { $0 != "Drums" }, id: \.self) { g in
                        DisclosureGroup(
                            isExpanded: Binding(get: { open.contains(g) }, set: { if $0 { open.insert(g) } else { open.remove(g) } })
                        ) {
                            ForEach(Library.presets.filter { $0.category == g }) { Text($0.name).tag($0.name) }
                        } label: {
                            Label(g, systemImage: Self.icon(g))
                        }
                    }
                }
            }
        }.listStyle(.inset).safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                SearchBox(text: $query, prompt: "Search Sounds", first: true) {
                    guard let p = found.first(where: { $0.name == app.track?.sound?.preset }) ?? found.first else {
                        beep()
                        return
                    }
                    if p.name != app.track?.sound?.preset { app.choose(p) }
                    app.choosing = false
                }.controlSize(.large).padding(10)
                Divider()
            }.background(.bar)
        }.onAppear {
            reveal()
            app.stepFound = step
        }.onDisappear { app.stepFound = nil }.onChange(of: app.trackID, reveal)
            .overlay {
                if !app.isPlayable {
                    ContentUnavailableView(
                        "No Sounds", systemImage: "music.note",
                        description: Text("Select an instrument or drum track to choose its sound."))
                } else if !query.isEmpty, found.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
    }
    private func reveal() { if let p = app.track?.sound?.preset, !app.isDrums { open = [Library.preset(p).category] } }
    static func icon(_ c: String) -> String {
        [
            "Drums": "circle.grid.2x2", "Keys": "pianokeys", "Organs": "pianokeys.inverse", "Mallets": "bell", "Guitars": "guitars",
            "Bass": "waveform.path", "Strings": "music.quarternote.3", "Brass": "horn", "Winds": "wind", "Voices": "music.mic",
            "Pads": "cloud", "Leads": "bolt", "Plucks": "sparkles", "World": "globe", "Textures": "water.waves",
        ][c] ?? "music.note"
    }
}

enum Side: String, CaseIterable {
    case part = "Part"
    case sound = "Sound"
    case effects = "Effects"
}

/// Looks at the song for a part of the form and hands on what changed.
private struct Watch<T: Equatable>: View {
    @Environment(AppModel.self) private var app
    @Binding var to: T?
    var now: @MainActor (AppModel) -> T?
    var body: some View {
        let n = now(app)
        Color.clear.onChange(of: n, initial: true) { if to != n { to = n } }
    }
}
/// Everything about the selected channel on one page: its level, its sound, its timing and its effects.
struct Inspector: View {
    @Environment(AppModel.self) private var app
    @State private var part: PartRows.Shown?
    @State private var notes: SelectedRows.Shown?
    var body: some View {
        if let t = app.track {
            ScrollViewReader { sv in
                Form {
                    TrackSettings(track: t)
                    if t.kind == .audio { VocalPresets(track: t) }
                    // In the mixer it's the effects you came for, beside a pattern it's the sound.
                    if app.screen == .mix { EffectSettings(track: t) }
                    if t.kind == .instrument { NoteEffectSettings(track: t) }
                    if let s = t.sound, app.isPlayable { SoundSettings(track: t, sound: s) }
                    if t.kind == .instrument { LayerSettings(track: t) }
                    if app.screen == .song { if t.kind == .audio { ClipSettings() } else if let part { PartRows(shown: part) } }
                    if app.screen == .song, app.pane == .roll, t.kind == .instrument, let notes { SelectedRows(shown: notes) }
                    if app.screen != .mix { EffectSettings(track: t) }
                }.formStyle(.grouped).background {
                    Watch(to: $part, now: PartRows.now)
                    Watch(to: $notes, now: SelectedRows.now)
                }.onChange(of: app.sideWanted, initial: true) {
                    guard let s = app.sideWanted else { return }
                    app.sideWanted = nil
                    if app.screen == .mix { return }
                    DispatchQueue.main.async { withAnimation(Look.still ? nil : .default) { sv.scrollTo(s, anchor: .top) } }
                }
            }
        } else {
            ContentUnavailableView(
                "No Track Selected", systemImage: "slider.horizontal.3", description: Text("Click a track to see its settings."))
        }
    }
}
/// One engine parameter as a standard form row.
/// The name goes into the song once it's written, and an empty one brings the old one back.
private struct NameField: View {
    @Environment(AppModel.self) private var app
    var track: Track
    @State private var draft = ""
    @FocusState private var focus: Bool
    var body: some View {
        TextField("Name", text: $draft).focused($focus).onAppear { draft = track.name }.onChange(of: track.name) {
            if !focus { draft = track.name }
        }.onSubmit {
            keep()
            letGoOfText()
        }.onChange(of: focus) { if !focus { keep() } }.onDisappear(perform: keep).onExitCommand {
            draft = track.name
            letGoOfText()
        }
    }
    private func keep() {
        let n = draft.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, app.song.track(track.id) != nil else {
            draft = track.name
            return
        }
        if n != app.song.track(track.id)?.name { app.editTrack(track.id, label: "Rename Track") { $0.name = n } }
        draft = n
    }
}
/// Free words about a track. Kept once they're written, and Claude can read them.
private struct NotesField: View {
    @Environment(AppModel.self) private var app
    var track: Track
    @State private var draft = ""
    @FocusState private var focus: Bool
    var body: some View {
        TextField("Notes", text: $draft, prompt: Text("Microphone, ideas, things to do"), axis: .vertical).lineLimit(1...6).focused($focus)
            .onAppear { draft = track.notes ?? "" }.onChange(of: track.notes) { if !focus { draft = track.notes ?? "" } }.onChange(
                of: focus
            ) {
                if !focus { keep() }
            }.onDisappear(perform: keep)
    }
    private func keep() {
        guard let t = app.song.track(track.id), draft != (t.notes ?? "") else { return }
        app.editTrack(track.id, label: "Track Notes") { $0.notes = draft.isEmpty ? nil : draft }
    }
}
struct ParamRow: View {
    var spec: ParamSpec, value: Float, def: Float? = nil, over: (track: ID, target: String)? = nil, set: (Double) -> Void
    /// A cut as far out as it goes does nothing, so it's off.
    private func text(_ v: Float) -> String {
        let n = spec.name.lowercased()
        if n.hasSuffix("low cut"), v <= spec.min * 1.01 || n.hasSuffix("high cut"), v >= spec.max * 0.99 { return "Off" }
        return spec.text(v)
    }
    var body: some View {
        switch spec.kind {
        case .choice(let o):
            Picker(titled(spec.name), selection: Binding(get: { Int(value.rounded()) }, set: { set(Double($0)) })) {
                ForEach(o.indices, id: \.self) { Text(o[$0]).tag($0) }
            }
        case .toggle: Toggle(titled(spec.name), isOn: Binding(get: { value > 0.5 }, set: { set($0 ? 1 : 0) }))
        default:
            Slide(
                name: titled(spec.name), value: Double(spec.normalized(value)), range: 0...1,
                reset: Double(spec.normalized(def ?? spec.def)),
                text: text(value), neutral: spec.middle, over: over, say: { text(spec.value(Float($0))) }
            ) { set(Double(spec.value(Float($0)))) }
        }
    }
}

/// The groove of a recording that follows the song's.
struct PartSettings: View {
    @Environment(AppModel.self) private var app
    var body: some View { if let s = PartRows.now(app) { PartRows(shown: s) } }
}
/// The timing of the open region: what the form shows of it, worked out beside the form.
/// Inside it, a row that looks at the song has the whole form laid out again with every note that's moved.
struct PartRows: View {
    struct Groove: Equatable, Identifiable { var id: ID, name: String }
    struct Shown: Equatable { var feel: Feel, feels: [Groove], push: Double, notes: Bool, length: Articulation.Style, gate: Double? }
    @Environment(AppModel.self) private var app
    var shown: Shown
    @MainActor static func now(_ app: AppModel) -> Shown? {
        guard app.screen == .song, let p = app.part, let l = app.lane, let f = app.song.feel(p.feel) ?? app.song.feels.first else {
            return nil
        }
        return Shown(
            feel: f, feels: app.song.feels.filter { $0.id != "straight12" || $0.id == f.id }.map { Groove(id: $0.id, name: $0.name) },
            push: p.push, notes: !app.isDrums, length: app.lengthStyle,
            gate: l.articulation.style == .short ? l.articulation.amount : nil)
    }
    var body: some View {
        let (f, push, notes, length, gate, feels) = (shown.feel, shown.push, shown.notes, shown.length, shown.gate, shown.feels)
        if notes {
            SwiftUI.Section("Notes") {
                Picker("Length", selection: Binding(get: { length }, set: { app.setLength($0) })) {
                    ForEach(AppModel.lengths, id: \.0) { Text($0.1).tag($0.0) }
                }
                if let gate {
                    Slide(
                        name: "Gate", value: gate, range: 0.05...0.95, reset: 0.4,
                        text: "\(Int((gate * 100).rounded()))%"
                    ) { app.setShort($0) }
                }
            }
        }
        SwiftUI.Section("Groove") {
            Picker(
                "Preset",
                selection: Binding(
                    get: { f.id },
                    set: { v in
                        app.editPart { p, _ in
                            p.feel = v
                            p.push = 0
                        }
                    })
            ) { ForEach(feels) { Text($0.name).tag($0.id) } }
            Slide(
                name: "Quantize", value: f.tighten, range: 0...1, reset: 1,
                text: f.tighten == 0 ? "Off" : "\(Int((f.tighten * 100).rounded()))%",
                help: "How far your playing is pulled to the grid. What you played is kept"
            ) { v in app.changeFeel("tight") { $0.tighten = v } }
            Slide(
                name: "Swing", value: f.swing, range: 50...75, reset: 50,
                text: f.swing <= 50.2 ? "Off" : String(format: "%.0f%%", f.swing)
            ) { v in app.changeFeel("swing") { $0.swing = v < 50.4 ? 50 : v } }
            Slide(
                name: "Delay", value: push + f.push, range: -40...40, reset: 0,
                text: abs(push + f.push) < 0.5 ? "0 ms" : String(format: "%+.0f ms", push + f.push), neutral: 0,
                help: "Play the whole track a little early or late"
            ) { v in app.editPart(nil, "push") { p, _ in p.push = abs(v) < 1 ? -f.push : v - f.push } }
            Slide(
                name: "Humanize", value: f.human, range: 0...25, reset: 0,
                text: f.human < 0.5 ? "Off" : String(format: "±%.0f ms", f.human),
                help: "Small differences in timing and velocity, like a person playing"
            ) { v in
                app.changeFeel("human") {
                    $0.human = v
                    $0.humanVelocity = v / 120
                }
            }
            Button("Apply to All Tracks") { app.shareFeel() }
        }.id(Side.part)
    }
}
/// What can be done to the selected notes, worked out beside the form as well.
struct SelectedRows: View {
    struct Shown: Equatable { var title: String, velocity: Double, long: Bool, off: Bool }
    @Environment(AppModel.self) private var app
    var shown: Shown
    @MainActor static func now(_ app: AppModel) -> Shown? {
        guard app.screen == .song, app.pane == .roll, app.track?.kind == .instrument else { return nil }
        let n = app.pickedNotes
        return Shown(
            title: n.isEmpty
                ? "No Notes Selected" : n.count == 1 ? "Note \(noteName(n[0].pitch, flats: app.keyHere.prefersFlats))" : "\(n.count) Notes",
            velocity: n.map(\.velocity).max() ?? 0.8, long: n.contains { $0.length != nil }, off: n.isEmpty || app.recording != nil)
    }
    var body: some View {
        let (title, v, long, off) = (shown.title, shown.velocity, shown.long, shown.off)
        // Always here, so selecting a note doesn't rearrange the page.
        Group {
            SwiftUI.Section(title) {
                Slide(name: "Velocity", value: v, range: 0.05...1, reset: 0.8, text: "\(Int((v * 127).rounded()))") { x in
                    let k = x / max(0.02, v)
                    app.changePicked("velocity", solid: false) { $0.velocity = min(1, max(0.05, $0.velocity * k)) }
                }
                LabeledContent("Length") {
                    ControlGroup {
                        Button("Shorter") { app.stretchPicked(0.5) }
                        Button("Longer") { app.stretchPicked(2) }
                    }.fixedSize()
                }
                Button("Reset Length") { app.changePicked { $0.length = nil } }.disabled(!long)
                LabeledContent("Octave") {
                    ControlGroup {
                        Button("Down", systemImage: "minus") { app.changePicked { $0.pitch -= 12 } }
                        Button("Up", systemImage: "plus") { app.changePicked { $0.pitch += 12 } }
                    }.labelStyle(.iconOnly).fixedSize()
                }
                HStack {
                    Button("Quantize") { app.quantize() }
                    Button("Duplicate") { app.duplicatePicked() }
                    Button("Delete", role: .destructive) { app.deletePicked() }
                }
            }
        }.disabled(off)
    }
}
struct TrackSettings: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        SwiftUI.Section {
            if track.kind != .master { NameField(track: track).id(track.id) }
            Slide(
                name: "Volume", value: Fader.pos(track.volume), range: 0...1, reset: Fader.pos(0),
                text: track.volume <= -59.5 ? "−∞" : dB(track.volume), over: (track.id, "volume")
            ) { v in app.editTrack(track.id, "vol") { $0.volume = Fader.db(v) } }
            Slide(
                name: "Pan", value: track.pan, range: -1...1, reset: 0,
                text: abs(track.pan) < 0.02 ? "Center" : "\(Int((abs(track.pan) * 100).rounded())) \(track.pan < 0 ? "Left" : "Right")",
                neutral: 0, over: (track.id, "pan")
            ) { v in app.editTrack(track.id, "pan") { $0.pan = abs(v) < 0.03 ? 0 : v } }
            Picker(
                "Pan Mode",
                selection: Binding(
                    get: { track.panWhole == true },
                    set: { v in app.editTrack(track.id, label: "Pan Mode") { $0.panWhole = v ? true : nil } })
            ) {
                Text("Balance").tag(false)
                Text("Stereo Pan").tag(true)
            }.help("Balance turns the far side down. Stereo Pan moves both sides over")
            if track.kind == .instrument || track.kind == .drums { MIDIOutRows(track: track) }
            NotesField(track: track).id("notes" + track.id)
        }
    }
}
struct SoundSettings: View {
    @Environment(AppModel.self) private var app
    var track: Track, sound: Sound
    @State private var pad = 36
    @State private var open: Set<String> = []
    var body: some View {
        let p = sound.sampler != nil ? Preset.userAudio : Library.preset(sound.preset)
        let v = p.resolve(sound)
        SwiftUI.Section(sound.sampler != nil ? "Sound: Your Audio" : "Sound: \(sound.preset)") {
            if let s = sound.sampler {
                if s.zones?.isEmpty != false { SamplerRows(source: s) }
                if track.kind == .instrument { ZoneRows(source: s, track: track.id) }
            }
            ForEach(Array(p.macros.enumerated()), id: \.1.id) { i, m in
                let d = Double(p.macroDefault(i, sound))
                let x = sound.macros[i] ?? d
                let sp = p.specs.first { $0.id == m.targets[0].param }
                Slide(
                    name: titled(m.name), value: min(1, max(0, x)), range: 0...1, reset: d,
                    text: sp.map { $0.text($0.value(Float(x))) } ?? "",
                    neutral: sp?.middle, over: (track.id, "macro.\(i)"), learn: "macro.\(i)",
                    say: { n in sp.map { $0.text($0.value(Float(n))) } ?? "" }
                ) { app.setMacro(i, $0) }
            }
            MySoundsMenu(track: track)
            if !sound.macros.isEmpty || !sound.params.isEmpty {
                Button("Reset Sound") {
                    app.editTrack {
                        $0.sound?.params = [:]
                        $0.sound?.macros = [:]
                    }
                }
            }
        }.id(Side.sound)
        if p.isDrums {
            SwiftUI.Section("Drum Pad") {
                Picker("Pad", selection: $pad) { ForEach(DrumKit.slots, id: \.0) { Text($0.1).tag($0.0) } }.onChange(of: pad) {
                    if app.lanePad != pad { app.engine.audition(track.id, pad, 0.9) }
                }.onChange(of: app.lanePad, initial: true) { if let p = app.lanePad { pad = p } }
                ForEach(p.specs.filter { $0.id.hasPrefix("p\(pad).") }) { sp in
                    ParamRow(spec: sp, value: v[sp.id] ?? sp.def, def: p.params[sp.id]) { app.setParam(sp.id, $0) }
                }
            }
        } else {
            SwiftUI.Section("All Controls") {
                ForEach(groups(p), id: \.self) { g in
                    DisclosureGroup(
                        g, isExpanded: Binding(get: { open.contains(g) }, set: { if $0 { open.insert(g) } else { open.remove(g) } })
                    ) {
                        ForEach(p.specs.filter { $0.group == g }) { sp in
                            ParamRow(spec: sp, value: v[sp.id] ?? sp.def, def: p.params[sp.id]) { app.setParam(sp.id, $0) }
                        }
                    }
                }
            }
        }
    }
    /// What belongs together stands together, how it's played last.
    private func groups(_ p: Preset) -> [String] {
        let all = p.specs.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        return all.filter { $0 != "Playing" } + all.filter { $0 == "Playing" }
    }
}
struct SamplerRows: View {
    @Environment(AppModel.self) private var app
    var source: SamplerSource
    var body: some View {
        let secs = app.song.files.first { $0.id == source.file }?.seconds ?? 1
        Picker(
            "Play As",
            selection: Binding(
                get: { !source.slices.isEmpty },
                set: { sl in
                    app.editTrack {
                        $0.sound?.sampler?.slices =
                            sl ? VoiceAnalysis.slices(app.engine.store.channels(source.file)?[0] ?? [], from: 0, length: secs) : []
                    }
                })
        ) {
            Text("Whole Recording").tag(false)
            Text("Slices").tag(true)
        }
        if source.slices.isEmpty {
            Stepper(
                "Root Note: \(noteName(source.root))",
                value: Binding(get: { source.root }, set: { v in app.editTrack(nil, "root") { $0.sound?.sampler?.root = v } }), in: 12...108
            )
            Button("Detect Root Note") {
                let t = VoiceAnalysis.track(app.engine.store.channels(source.file)?[0] ?? []).midi.filter { $0 > 0 }.sorted()
                if t.count > 10 {
                    let m = Int(t[t.count / 2].rounded())
                    app.editTrack { $0.sound?.sampler?.root = m }
                } else {
                    app.notice = "No clear note found in this recording."
                }
            }
        } else {
            Text("\(source.slices.count) slices, on the keys from C2 up").foregroundStyle(.secondary)
        }
    }
}
/// What happens to the notes before the instrument plays them, for what's written and for keys played live.
struct NoteEffectSettings: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        let on = track.noteEffects ?? []
        SwiftUI.Section {
            LabeledContent("Add Note Effect") {
                Menu("Choose") {
                    ForEach(NoteEffect.Kind.allCases, id: \.self) { k in
                        Button {
                            app.addNoteEffect(k, to: track.id)
                        } label: {
                            Text(k.title)
                            Text(k.about)
                        }.disabled(on.contains { $0.kind == k })
                    }
                }.fixedSize()
            }
            if !on.isEmpty {
                LabeledContent("Turn into Notes") {
                    Button("Convert") { app.writeNoteEffects(track.id) }.help(
                        "Write what these effects play into the regions as notes, and remove the effects")
                }
            }
        } header: {
            // A folded effect right above has no rows that keep the two apart.
            Text("Note Effects").padding(.top, app.screen == .mix && !track.effects.isEmpty ? 10 : 0)
        }
        ForEach(NoteEffect.Kind.allCases.compactMap { k in on.first { $0.kind == k } }) { e in
            SwiftUI.Section {
                if !e.bypass {
                    ForEach(e.kind.specs) { sp in
                        ParamRow(spec: sp, value: Float(e.params[sp.id] ?? Double(sp.def))) { v in
                            change(e.kind, sp.id) { $0.params[sp.id] = v }
                        }
                    }
                }
            } header: {
                HStack {
                    Text(e.kind.title).font(.callout.weight(.semibold)).foregroundStyle(
                        Color(nsColor: e.bypass ? .tertiaryLabelColor : .labelColor))
                    Spacer()
                    Menu("Options", systemImage: "ellipsis.circle") {
                        Button("Reset") { change(e.kind) { $0.params = [:] } }
                        Divider()
                        Button("Remove", role: .destructive) {
                            app.editTrack(track.id, label: "Remove \(e.kind.title)") { $0.setNoteEffect(e.kind, nil) }
                        }
                    }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    Toggle(e.kind.title, isOn: Binding(get: { !e.bypass }, set: { v in change(e.kind) { $0.bypass = !v } })).toggleStyle(
                        .switch
                    )
                    .controlSize(.mini).labelsHidden()
                }
            } footer: {
                if e.bypass { Text(e.kind.about + ".") }
            }
        }
    }
    private func change(_ k: NoteEffect.Kind, _ key: String? = nil, _ f: @escaping (inout NoteEffect) -> Void) {
        app.editTrack(track.id, key.map { "note." + k.rawValue + $0 }) { t in
            guard var e = t.noteEffects?.first(where: { $0.kind == k }) else { return }
            f(&e)
            t.setNoteEffect(k, e)
        }
    }
}
extension AppModel {
    func addNoteEffect(_ k: NoteEffect.Kind, to t: ID? = nil) {
        guard let t = t ?? trackID, song.track(t)?.kind == .instrument else { return }
        editTrack(t, label: "Add \(k.title)") { $0.setNoteEffect(k, NoteEffect(k)) }
    }
    func writeNoteEffects(_ t: ID? = nil) {
        guard let t = t ?? trackID, song.track(t)?.noteEffects != nil else { return }
        picked = []
        edit(label: "Turn into Notes") { $0.writeNoteEffects(t) }
    }
}
struct EffectSettings: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        let sends = app.reach.buses
        if !sends.isEmpty {
            SwiftUI.Section("Sends") {
                ForEach(sends) { b in
                    let db = track.sends[b.id] ?? -60
                    Slide(
                        name: b.name, value: Send.percent(db) / 100, range: 0...1, reset: 0, text: Send.text(db),
                        over: (track.id, "send.\(b.id)")
                    ) { n in app.editTrack(track.id, "send" + b.id) { $0.sends[b.id] = n < 0.015 ? nil : Send.db(n * 100) } }.contextMenu {
                        Toggle(
                            "Before the Fader",
                            isOn: Binding(get: { track.preSends?.contains(b.id) == true }, set: { app.preFader(track.id, b.id, $0) }))
                    }.disabled(
                        track.sends[b.id] == nil && !b.open
                    ).help(
                        track.sends[b.id] != nil || b.open ? "" : "\(b.name) already goes into \(track.name)")
                }
            }
        }
        SwiftUI.Section("Effects") {
            AddEffect(track: track, voice: app.reach.voice) { app.effectOpen = $0 }.labelStyle(.titleOnly)
            LabeledContent("Effect Chain") { ChainMenu(track: track) }
        }.id(Side.effects)
        ForEach(Array(track.effects.enumerated()), id: \.1.id) { i, e in EffectSection(track: track, slot: e, index: i) }
    }
}
/// A finished chain for singing or rapping, up where a singer looks first.
struct VocalPresets: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        SwiftUI.Section {
            LabeledContent("Vocal Preset") {
                Menu("Choose") {
                    ForEach(VocalPreset.all) { p in
                        Button {
                            let tone = VoiceTone.sung(track.id, in: app.song, store: app.engine.store)
                            app.edit(label: "Vocal Preset \(p.name)") { $0.apply(p, to: track.id, tone: tone) }
                            app.effectOpen = nil
                        } label: {
                            Text(p.name)
                            Text(p.about)
                        }
                    }
                }.fixedSize()
            }.help("A chain of effects to start from. Replaces the effects on this track")
        }
    }
}
struct EffectSection: View {
    @Environment(AppModel.self) private var app
    var track: Track, slot: EffectSlot, index: Int
    /// Folded or unfolded by hand. Otherwise only the effect that was clicked or just added is open, so a long chain still fits on a page.
    @State private var byHand: Bool?
    var body: some View {
        let open = byHand ?? (app.effectOpen == slot.id || track.effects.count == 1)
        if let k = EffectKind.find(slot.type) {
            SwiftUI.Section {
                if open, !slot.bypass {
                    if Reduction.kinds.contains(k.id) { Reduction(track: track.id, slot: slot.id) }
                    if k.id == "eq" {
                        EQCurve(slot: slot, tint: .accentColor, track: track.id) { id, v in change("eq") { $0.params[id] = v } }.frame(
                            height: 110)
                    }
                    if k.id == "multipressor" {
                        BandDisplay(slot: slot, track: track.id) { id, v in change("bands" + id) { $0.params[id] = v } }.frame(height: 110)
                    }
                    if k.id == "match" {
                        MatchCurve(slot: slot).frame(height: 90)
                        MatchMenu(track: track)
                    }
                    if ["comp", "gate", "expander", "vocoder"].contains(k.id) {
                        Picker(
                            k.id == "vocoder" ? "Carrier" : "Sidechain",
                            selection: Binding(
                                get: { (slot.sidechain ?? "") + (slot.sidechainPad.map { "|\($0)" } ?? "") },
                                set: { v in
                                    let p = v.split(separator: "|").map(String.init)
                                    change {
                                        $0.sidechain = p.first
                                        $0.sidechainPad = p.count > 1 ? Int(p[1]) : nil
                                    }
                                })
                        ) {
                            Text(k.id == "vocoder" ? "Song\u{2019}s Chords" : "This Track").tag("")
                            ForEach(app.song.tracks.filter { $0.id != track.id && $0.kind != .master }) {
                                Text($0.name).tag($0.id)
                            }
                            // One drum alone: the kick makes room for itself, and the hats don't pump.
                            if k.id != "vocoder" {
                                ForEach(app.song.drumsPlayed(besides: track.id), id: \.tag) { Text($0.name).tag($0.tag) }
                            }
                        }
                    }
                    if k.id == "steps" { StepBars(slot: slot) { id, v in change("steps") { $0.params[id] = v } }.frame(height: 70) }
                    ForEach(k.specs.filter { k.id != "steps" || !$0.id.hasPrefix("s") || $0.id == "smooth" }) { sp in
                        ParamRow(spec: sp, value: Float(slot.params[sp.id] ?? Double(sp.def)), over: (track.id, "fx.\(slot.id).\(sp.id)")) {
                            v in change(sp.id) { $0.params[sp.id] = v }
                        }
                    }
                }
            } header: {
                HStack {
                    Button {
                        byHand = !open
                    } label: {
                        Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 12)
                    }.buttonStyle(.borderless).accessibilityLabel(open ? "Collapse" : "Expand")
                    // Said outright: left to itself, every folded header comes out fainter than the one above, as if it were off.
                    Text(k.name).font(.callout.weight(.semibold)).foregroundStyle(
                        Color(nsColor: slot.bypass ? .tertiaryLabelColor : .labelColor))
                    Spacer()
                    if !slot.bypass {
                        let on = app.comparing == slot.id
                        Button(on ? "Hear It Again" : "Hear Without It", systemImage: on ? "ear.fill" : "ear") {
                            app.hearWithout(on ? nil : slot.id, on: track.id)
                        }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(
                            on ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)
                        ).help(
                            on
                                ? "Hear the track with \(k.name) again"
                                : "Hear the track without \(k.name), equally loud")
                    }
                    Menu("Options", systemImage: "ellipsis.circle") {
                        Button("Move Up") { move(-1) }.disabled(index == 0)
                        Button("Move Down") { move(1) }.disabled(index == track.effects.count - 1)
                        Button("Reset") { change { $0.params = [:] } }
                        Divider()
                        SettingsMenu(kind: k, now: slot.params) { v in change { $0.params = v } }
                        Button("Copy Effect") { app.effectsCopied = [slot] }
                        Button("Paste Effect") { app.pasteEffects(on: track.id, after: slot.id) }.disabled(app.effectsCopied.isEmpty)
                        Divider()
                        Button("Remove", role: .destructive) { app.editTrack(track.id) { $0.effects.removeAll { $0.id == slot.id } } }
                    }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    Toggle(k.name, isOn: Binding(get: { !slot.bypass }, set: { v in change { $0.bypass = !v } })).toggleStyle(.switch)
                        .controlSize(.mini).labelsHidden()
                }
            } footer: {
                if open, slot.bypass { Text(k.about + ".") }
            }.onChange(of: app.effectOpen) { byHand = nil }
        }
    }
    private func change(_ key: String? = nil, _ f: @escaping (inout EffectSlot) -> Void) {
        app.editTrack(track.id, key.map { slot.id + $0 }) { t in
            if let i = t.effects.firstIndex(where: { $0.id == slot.id }) { f(&t.effects[i]) }
        }
    }
    private func move(_ d: Int) {
        app.editTrack(track.id) { t in
            if let i = t.effects.firstIndex(where: { $0.id == slot.id }), t.effects.indices.contains(i + d) { t.effects.swapAt(i, i + d) }
        }
    }
}
struct AddEffect: View {
    @Environment(AppModel.self) private var app
    var track: Track, voice: Bool, compact = false, added: (ID) -> Void = { _ in }
    var body: some View {
        if compact {
            menu("Add Effect").labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).font(.caption).foregroundStyle(
                .secondary
            ).frame(
                maxWidth: .infinity, minHeight: 18
            ).help("Add an effect")
        } else {
            LabeledContent("Add Effect") { menu("Choose").fixedSize() }
        }
    }
    private func menu(_ title: String) -> some View {
        Menu(title, systemImage: "plus") {
            ForEach(
                (voice ? ["Voice"] : []) + ["Tone", "Dynamics", "Space", "Colour", "Movement"]
                    + (voice ? [] : ["Voice"]), id: \.self
            ) { c in
                Menu(c == "Colour" ? "Color" : c) {
                    ForEach(EffectKind.all.filter { $0.category == c }) { k in
                        Button(k.name) {
                            let e = EffectSlot.fresh(k.id)
                            app.editTrack(track.id, label: "Add \(k.name)") { t in
                                if t.kind == .master, k.id != "limiter", let i = t.effects.firstIndex(where: { $0.type == "limiter" }) {
                                    t.effects.insert(e, at: i)
                                } else {
                                    t.effects.append(e)
                                }
                            }
                            added(e.id)
                        }
                    }
                }
            }
        }
    }
}
extension AppModel {
    /// Lets one effect be heard as if it weren't there, at the same loudness. Nothing about the song changes.
    func hearWithout(_ slot: ID?, on t: ID) {
        let p = engine.currentPlan()
        for x in song.tracks { for e in p?.effects(x.id) ?? [] { e.without.value = 0 } }
        comparing = slot
        if let slot { p?.effect(t, slot)?.without.value = 1 }
    }
    /// The drum whose row was clicked last.
    var lanePad: Int? { isDrums && laneID != nil ? lane?.steps.first?.notes.first?.pitch : nil }
    /// Library feels stay as they are; changing one gives this part its own copy.
    func changeFeel(_ k: String, _ f: @escaping (inout Feel) -> Void) {
        editPart(nil, "feel" + k) { p, s in
            guard var x = s.feel(p.feel) ?? s.feels.first else { return }
            let uses =
                s.sections.reduce(0) { $0 + $1.parts.values.filter { $0.feel == x.id }.count }
                + s.arrangement.reduce(0) { $0 + $1.variation.parts.values.filter { $0.feel == x.id }.count }
            if let i = s.feels.firstIndex(where: { $0.id == x.id }), !FeelLibrary.all.contains(where: { $0.id == x.id }), uses <= 1 {
                f(&s.feels[i])
            } else {
                x.id = newID()
                x.name = "\(track?.name ?? "Own") feel"
                f(&x)
                s.feels.append(x)
                p.feel = x.id
            }
        }
    }
    /// Gives the groove of the open region to the rest of its track, or to every track with notes or drums.
    func shareFeel(all: Bool = true) {
        guard let id = part?.feel, let mine = trackID else { return }
        let push = part?.push ?? 0
        edit(label: "Apply Groove") { s in
            for i in s.sections.indices {
                for k in s.sections[i].parts.keys where all || k == mine {
                    guard s.sections[i].parts[k]?.lanes.isEmpty == false else { continue }
                    s.sections[i].parts[k]?.feel = id
                    s.sections[i].parts[k]?.push = push
                }
            }
        }
        notice = all ? "Every track has this groove now." : "All of \(track?.name ?? "the track") has this groove now."
    }
    func tune(_ f: @escaping (inout SongTuning) -> Void) {
        edit("tuning", label: "Change Tuning") { s in
            var t = s.tuning ?? SongTuning()
            f(&t)
            s.tuning = t.isStandard ? nil : t
        }
    }
    func transposeSong(_ n: Int) { edit(label: "Transpose") { $0.transpose(n) } }
}

/// How far an effect is turning the sound down right now.
struct Reduction: View {
    static let kinds: Set<String> = ["comp", "limiter", "deess", "multiband", "multipressor", "resonance", "clip", "expander"]
    @Environment(AppModel.self) private var app
    var track: ID, slot: ID
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !app.playing)) { _ in
            let db = app.playing ? min(0, Double(app.engine.currentPlan()?.effect(track, slot)?.meter.value ?? 0)) : 0
            LabeledContent("Gain Reduction") {
                HStack(spacing: 8) {
                    ProgressView(value: min(1, -db / 20)).progressViewStyle(.linear).tint(.orange).frame(width: 90)
                    Text(signed(String(format: "%.1f dB", db))).monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
                }
            }
        }.help("How much quieter the loud parts are made at this moment")
    }
}
/// Settings of one kind of effect, kept for every song.
struct SettingsMenu: View {
    @Environment(AppModel.self) private var app
    var kind: EffectKind, now: [String: Double], use: ([String: Double]) -> Void
    var body: some View {
        let names = Shelf.now.names(kind.id)
        Menu("Settings") {
            let ready = ReadySettings.of(kind.id)
            ForEach(ready, id: \.name) { r in Button(r.name) { use(r.params) } }
            if !ready.isEmpty { Divider() }
            ForEach(names, id: \.self) { n in Button(n) { use(Shelf.now.settings[kind.id]?[n] ?? [:]) } }
            if !names.isEmpty { Divider() }
            Button("Save These Settings\u{2026}") {
                app.naming = AppModel.Naming(title: "Save Settings", ask: "A name for these \(kind.name) settings") { n in
                    Shelf.change { $0.settings[kind.id, default: [:]][n] = now }
                }
            }
            if !names.isEmpty {
                Menu("Delete") {
                    ForEach(names, id: \.self) { n in Button(n) { Shelf.change { $0.settings[kind.id]?[n] = nil } } }
                }
            }
        }
    }
}
/// All the effects of a channel at once: copied to another one, or kept for every song.
struct ChainMenu: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        Menu("Choose") {
            Button("Copy All Effects") { app.effectsCopied = track.effects }.disabled(track.effects.isEmpty)
            Button("Paste Effects") { app.pasteEffects(on: track.id) }.disabled(app.effectsCopied.isEmpty)
            Divider()
            let names = Shelf.now.chainNames
            ForEach(names, id: \.self) { n in
                Button(n) { app.editTrack(track.id, label: "Use Chain \(n)") { $0.take(Shelf.now.chains[n] ?? []) } }
            }
            if !names.isEmpty { Divider() }
            Button("Save Chain\u{2026}") {
                app.naming = AppModel.Naming(title: "Save Chain", ask: "A name for these effects") { n in
                    Shelf.change { $0.chains[n] = track.effects }
                }
            }.disabled(track.effects.isEmpty)
            if !names.isEmpty { Menu("Delete") { ForEach(names, id: \.self) { n in Button(n) { Shelf.change { $0.chains[n] = nil } } } } }
        }.fixedSize().help("Copy these effects to another track, or keep them for other songs")
    }
}

/// Sends the track's notes to a synthesizer or drum machine. Only there when one is connected, or was chosen before.
struct MIDIOutRows: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        // Asked again whenever a device comes or goes.
        let _ = app.midiDevices
        let l = MIDIOutput.devices
        let o = track.midiOut
        if !l.isEmpty || o != nil {
            Picker(
                "MIDI Out",
                selection: Binding(
                    get: { o?.device ?? "" },
                    set: { d in
                        app.editTrack(track.id, label: "MIDI Out") {
                            $0.midiOut = d.isEmpty ? nil : MIDIOut(device: d, channel: o?.channel ?? 1, along: o?.along)
                        }
                    })
            ) {
                Text("None").tag("")
                ForEach(l + (o.map { l.contains($0.device) ? [] : [$0.device] } ?? []), id: \.self) {
                    Text(l.contains($0) ? $0 : "\($0) (not connected)").tag($0)
                }
            }.help("Play an instrument outside of this Mac with this track\u{2019}s notes")
            if let o {
                Picker(
                    "MIDI Channel",
                    selection: Binding(
                        get: { o.channel }, set: { c in app.editTrack(track.id, label: "MIDI Channel") { $0.midiOut?.channel = c } })
                ) { ForEach(1...16, id: \.self) { Text("\($0)").tag($0) } }
                Toggle(
                    "Also Play This Sound",
                    isOn: Binding(
                        get: { o.along == true },
                        set: { v in app.editTrack(track.id, label: "MIDI Out") { $0.midiOut?.along = v ? true : nil } })
                ).help("Hear this sound along with the instrument outside. Exports always use this sound")
            }
        }
    }
}
