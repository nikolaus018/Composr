import SwiftUI
import ComposrCore
import ComposrEngine

/// Sounds for the selected track. Arrow keys move through them while the music plays.
struct SoundList: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var open: Set<String> = []
    var body: some View {
        let drums = app.isDrums, now = app.track?.sound?.sampler == nil ? app.track?.sound?.preset : nil, found = query.isEmpty ? [] : Library.search(query).filter { $0.isDrums == drums }
        List(selection: Binding(get: { now }, set: { if let n = $0, n != now { app.choose(Library.preset(n)) } })) {
            if app.isPlayable {
                if !query.isEmpty { ForEach(found) { Text($0.name).tag($0.name) } } else if drums { ForEach(Library.presets.filter(\.isDrums)) { Text($0.name).tag($0.name) } } else {
                    ForEach(Library.categories.filter { $0 != "Drums" }, id: \.self) { g in DisclosureGroup(isExpanded: Binding(get: { open.contains(g) }, set: { if $0 { open.insert(g) } else { open.remove(g) } })) { ForEach(Library.presets.filter { $0.category == g }) { Text($0.name).tag($0.name) } } label: { Label(g, systemImage: icon(g)) } }
                }
            }
        }.listStyle(.inset).safeAreaInset(edge: .top, spacing: 0) { VStack(spacing: 0) { TextField("Search Sounds", text: $query).textFieldStyle(.roundedBorder).controlSize(.large).padding(10); Divider() }.background(.bar) }.onAppear(perform: reveal).onChange(of: app.trackID, reveal)
            .overlay { if !app.isPlayable { ContentUnavailableView("No Sounds", systemImage: "music.note", description: Text("Select an instrument or drum track to choose its sound.")) } else if !query.isEmpty, found.isEmpty { ContentUnavailableView.search(text: query) } }
    }
    private func reveal() { if let p = app.track?.sound?.preset, !app.isDrums { open = [Library.preset(p).category] } }
    private func icon(_ c: String) -> String { ["Keys": "pianokeys", "Organs": "pianokeys.inverse", "Mallets": "bell", "Guitars": "guitars", "Bass": "waveform.path", "Strings": "music.quarternote.3", "Brass": "horn", "Winds": "wind", "Voices": "person.3", "Pads": "cloud", "Leads": "bolt", "Plucks": "sparkles", "World": "globe", "Textures": "water.waves"][c] ?? "music.note" }
}

enum Side: String, CaseIterable { case part = "Part", sound = "Sound", effects = "Effects" }

/// Settings for whatever is selected, in tabs like the format sidebars in Pages and Keynote.
struct Inspector: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var app = app
        if let t = app.track {
            let sides: [Side] = app.screen == .mix || t.kind == .bus || t.kind == .master ? [.sound, .effects] : Side.allCases, side = sides.contains(app.side) ? app.side : sides[0]
            VStack(spacing: 0) {
                Picker("Inspector", selection: Binding(get: { side }, set: { app.side = $0 })) { ForEach(sides, id: \.self) { Text($0 == .sound && !app.isPlayable ? "Track" : $0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 2)
                Form {
                    switch side {
                    case .part: if t.kind == .audio { ClipSettings() } else { PartSettings() }
                    case .sound: TrackSettings(track: t); if let s = t.sound, app.isPlayable { SoundSettings(track: t, sound: s) }
                    case .effects: EffectSettings(track: t)
                    }
                }.formStyle(.grouped)
            }
        } else { ContentUnavailableView("No Selection", systemImage: "slider.horizontal.3", description: Text("Select a track to see its settings.")) }
    }
}
/// One engine parameter as a standard form row.
struct ParamRow: View {
    var spec: ParamSpec, value: Float, def: Float? = nil, set: (Double) -> Void
    var body: some View {
        switch spec.kind {
        case .choice(let o): Picker(spec.name, selection: Binding(get: { Int(value.rounded()) }, set: { set(Double($0)) })) { ForEach(o.indices, id: \.self) { Text(o[$0]).tag($0) } }
        case .toggle: Toggle(spec.name, isOn: Binding(get: { value > 0.5 }, set: { set($0 ? 1 : 0) }))
        default: Slide(name: spec.name, value: Double(spec.normalized(value)), range: 0...1, reset: Double(spec.normalized(def ?? spec.def)), text: spec.text(value)) { set(Double(spec.value(Float($0)))) }
        }
    }
}

struct PartSettings: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if app.recording == nil, !app.picked.isEmpty, app.track?.kind == .instrument { SelectedNotes() }
        if let p = app.part, let l = app.lane {
            if !app.isDrums {
                SwiftUI.Section("Note Lengths") {
                    Picker("Length", selection: Binding(get: { l.articulation.style == .cut ? .legato : l.articulation.style }, set: { app.setLength($0) })) { Text("Connected").tag(Articulation.Style.legato); Text("Short").tag(Articulation.Style.short); Text("Ring On").tag(Articulation.Style.ring); Text("As Played").tag(Articulation.Style.played) }
                    if l.articulation.style == .short { Slide(name: "How Short", value: 1 - l.articulation.amount, range: 0.05...0.95, reset: 0.6, text: "\(Int(100 - l.articulation.amount * 100))%") { app.setShort(1 - $0) } }
                }
            }
            if let f = app.song.feel(p.feel) ?? app.song.feels.first {
                SwiftUI.Section("Feel") {
                    Picker("Style", selection: Binding(get: { f.id }, set: { v in app.editPart { p, _ in p.feel = v; p.push = 0 } })) { ForEach(app.song.feels.filter { $0.id != "straight12" || $0.id == f.id }) { Text($0.name).tag($0.id) } }
                    Slide(name: "Tightness", value: f.tighten, range: 0...1, reset: 1, text: f.tighten == 0 ? "As played" : f.tighten == 1 ? "On the grid" : "\(Int(f.tighten * 100))%") { v in app.changeFeel("tight") { $0.tighten = v } }
                    Slide(name: "Swing", value: f.swing, range: 50...75, reset: 50, text: f.swing <= 50.2 ? "Straight" : String(format: "%.0f%%", f.swing)) { v in app.changeFeel("swing") { $0.swing = v < 50.4 ? 50 : v } }
                    Slide(name: "Timing", value: p.push + f.push, range: -40...40, reset: 0, text: abs(p.push + f.push) < 0.5 ? "On the beat" : String(format: "%.0f ms %@", abs(p.push + f.push), p.push + f.push < 0 ? "early" : "late")) { v in app.editPart(nil, "push") { p, _ in p.push = abs(v) < 1 ? -f.push : v - f.push } }
                    Slide(name: "Looseness", value: f.human, range: 0...25, reset: 0, text: f.human < 0.5 ? "None" : String(format: "±%.0f ms", f.human)) { v in app.changeFeel("human") { $0.human = v; $0.humanVelocity = v / 120 } }
                    Button("Apply to All Parts in Section") { app.shareFeel() }
                }
            }
        } else { SwiftUI.Section { Text("This part is empty.").foregroundStyle(.secondary) } }
    }
}
struct SelectedNotes: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let n = app.pickedNotes, v = n.map(\.velocity).max() ?? 0.8
        if !n.isEmpty {
            SwiftUI.Section(n.count == 1 ? "Note \(Pitch.name(n[0].pitch, flats: app.song.key.prefersFlats))" : "\(n.count) Notes") {
                Slide(name: "Strength", value: v, range: 0.05...1, reset: 0.8, text: "\(Int(v * 100))%") { x in let k = x / max(0.02, v); app.changePicked("strength") { $0.velocity = min(1, max(0.05, $0.velocity * k)) } }
                LabeledContent("Length") { ControlGroup { Button("Shorter") { app.stretchPicked(0.5) }; Button("Longer") { app.stretchPicked(2) } }.fixedSize() }
                if n.contains(where: { $0.length != nil }) { Button("Use the Part's Length") { app.changePicked { $0.length = nil } } }
                LabeledContent("Octave") { ControlGroup { Button("Down", systemImage: "minus") { app.changePicked { $0.pitch -= 12 } }; Button("Up", systemImage: "plus") { app.changePicked { $0.pitch += 12 } } }.labelStyle(.iconOnly).fixedSize() }
                HStack { Button("Repeat") { app.duplicatePicked() }; Button("Delete", role: .destructive) { app.deletePicked() } }
            }
        }
    }
}
struct TrackSettings: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        SwiftUI.Section("Track") {
            if track.kind != .master { TextField("Name", text: Binding(get: { track.name }, set: { n in app.editTrack(track.id, "name") { $0.name = n } })) }
            Slide(name: "Volume", value: Fader.pos(track.volume), range: 0...1, reset: Fader.pos(0), text: track.volume <= -59.5 ? "−∞" : String(format: "%+.1f dB", track.volume)) { v in app.editTrack(track.id, "vol") { $0.volume = Fader.db(v) } }
            Slide(name: "Pan", value: track.pan, range: -1...1, reset: 0, text: abs(track.pan) < 0.02 ? "Center" : "\(Int(abs(track.pan) * 100)) \(track.pan < 0 ? "Left" : "Right")") { v in app.editTrack(track.id, "pan") { $0.pan = abs(v) < 0.03 ? 0 : v } }
        }
    }
}
struct SoundSettings: View {
    @Environment(AppModel.self) private var app
    var track: Track, sound: Sound
    @State private var pad = 36
    @State private var open: Set<String> = []
    var body: some View {
        let p = sound.sampler != nil ? Preset.userAudio : Library.preset(sound.preset), v = p.resolve(sound)
        SwiftUI.Section(sound.sampler != nil ? "Your Audio" : sound.preset) {
            if let s = sound.sampler { SamplerRows(source: s) }
            ForEach(Array(p.macros.enumerated()), id: \.1.id) { i, m in
                let d = Double(p.macroDefault(i, sound)), x = sound.macros[i] ?? d, sp = p.specs.first { $0.id == m.targets[0].param }
                Slide(name: m.name, value: min(1, max(0, x)), range: 0...1, reset: d, text: sp.map { $0.text($0.value(Float(x))) } ?? "") { app.setMacro(i, $0) }
                    .contextMenu { Button("Assign MIDI Controller…") { app.learn = "macro.\(i)" }; if app.controllers.values.contains("macro.\(i)") { Button("Remove MIDI Assignment") { app.controllers = app.controllers.filter { $0.value != "macro.\(i)" } } } }
            }
            if !sound.macros.isEmpty || !sound.params.isEmpty { Button("Reset Sound") { app.editTrack { $0.sound?.params = [:]; $0.sound?.macros = [:] } } }
        }
        if p.isDrums {
            SwiftUI.Section("One Drum") {
                Picker("Drum", selection: $pad) { ForEach(DrumKit.slots, id: \.0) { Text($0.1).tag($0.0) } }.onChange(of: pad) { app.engine.audition(track.id, pad, 0.9) }
                ForEach(p.specs.filter { $0.id.hasPrefix("p\(pad).") }) { sp in ParamRow(spec: sp, value: v[sp.id] ?? sp.def, def: p.params[sp.id]) { app.setParam(sp.id, $0) } }
            }
        } else {
            SwiftUI.Section("All Controls") {
                ForEach(p.specs.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }, id: \.self) { g in
                    DisclosureGroup(g, isExpanded: Binding(get: { open.contains(g) }, set: { if $0 { open.insert(g) } else { open.remove(g) } })) { ForEach(p.specs.filter { $0.group == g }) { sp in ParamRow(spec: sp, value: v[sp.id] ?? sp.def, def: p.params[sp.id]) { app.setParam(sp.id, $0) } } }
                }
            }
        }
    }
}
struct SamplerRows: View {
    @Environment(AppModel.self) private var app
    var source: SamplerSource
    var body: some View {
        let secs = app.song.files.first { $0.id == source.file }?.seconds ?? 1
        Picker("Play As", selection: Binding(get: { !source.slices.isEmpty }, set: { sl in app.editTrack { $0.sound?.sampler?.slices = sl ? VoiceAnalysis.slices(app.engine.store.channels(source.file)?[0] ?? [], from: 0, length: secs) : [] } })) { Text("Whole Recording").tag(false); Text("Slices").tag(true) }
        if source.slices.isEmpty {
            Stepper("Original Note: \(Pitch.name(source.root))", value: Binding(get: { source.root }, set: { v in app.editTrack(nil, "root") { $0.sound?.sampler?.root = v } }), in: 12...108)
            Button("Detect Note") { let t = VoiceAnalysis.track(app.engine.store.channels(source.file)?[0] ?? []).midi.filter { $0 > 0 }.sorted(); if t.count > 10 { let m = Int(t[t.count / 2].rounded()); app.editTrack { $0.sound?.sampler?.root = m } } else { app.notice = "No clear note found in this recording." } }
        } else { Text("\(source.slices.count) slices, on the keys from C2 up").foregroundStyle(.secondary) }
    }
}
struct EffectSettings: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        let sends = track.kind == .master ? [] : app.song.buses.filter { $0.id != track.id }
        if !sends.isEmpty {
            SwiftUI.Section("Space") { ForEach(sends) { b in let db = track.sends[b.id] ?? -60; Slide(name: b.name, value: (db + 60) / 66, range: 0...1, reset: 0, text: db <= -59 ? "Off" : "\(Int(((db + 60) / 66 * 100).rounded()))%") { n in app.editTrack(track.id, "send" + b.id) { $0.sends[b.id] = n < 0.01 ? nil : n * 66 - 60 } } } }
        }
        ForEach(Array(track.effects.enumerated()), id: \.1.id) { i, e in EffectSection(track: track, slot: e, index: i) }
        SwiftUI.Section { AddEffect(track: track) }
    }
}
struct EffectSection: View {
    @Environment(AppModel.self) private var app
    var track: Track, slot: EffectSlot, index: Int
    @State private var open = true
    var body: some View {
        if let k = EffectKind.find(slot.type) {
            SwiftUI.Section {
                if open, !slot.bypass {
                    if k.id == "eq" { EQCurve(slot: slot, tint: .accentColor) { id, v in change("eq") { $0.params[id] = v } }.frame(height: 110) }
                    if k.id == "comp" || k.id == "gate" { Picker("Listens To", selection: Binding(get: { slot.sidechain ?? "" }, set: { v in change { $0.sidechain = v.isEmpty ? nil : v } })) { Text("This Track").tag(""); ForEach(app.song.tracks.filter { $0.id != track.id && $0.kind != .master && $0.kind != .bus }) { Text($0.name).tag($0.id) } } }
                    ForEach(k.specs) { sp in ParamRow(spec: sp, value: Float(slot.params[sp.id] ?? Double(sp.def))) { v in change(sp.id) { $0.params[sp.id] = v } } }
                }
            } header: {
                HStack {
                    Button { open.toggle() } label: { Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 12) }.buttonStyle(.borderless).accessibilityLabel(open ? "Collapse" : "Expand")
                    Text(k.name); Spacer()
                    Menu("Options", systemImage: "ellipsis.circle") { Button("Move Up") { move(-1) }.disabled(index == 0); Button("Move Down") { move(1) }.disabled(index == track.effects.count - 1); Button("Reset") { change { $0.params = [:] } }; Divider(); Button("Remove", role: .destructive) { app.editTrack(track.id) { $0.effects.removeAll { $0.id == slot.id } } } }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    Toggle(k.name, isOn: Binding(get: { !slot.bypass }, set: { v in change { $0.bypass = !v } })).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }
            } footer: { if open, slot.bypass { Text(k.about + ".") } }
        }
    }
    private func change(_ key: String? = nil, _ f: @escaping (inout EffectSlot) -> Void) { app.editTrack(track.id, key.map { slot.id + $0 }) { t in if let i = t.effects.firstIndex(where: { $0.id == slot.id }) { f(&t.effects[i]) } } }
    private func move(_ d: Int) { app.editTrack(track.id) { t in if let i = t.effects.firstIndex(where: { $0.id == slot.id }), t.effects.indices.contains(i + d) { t.effects.swapAt(i, i + d) } } }
}
struct AddEffect: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View { Menu("Add Effect", systemImage: "plus") { ForEach(["Tone", "Dynamics", "Space", "Colour", "Movement"], id: \.self) { c in Menu(c == "Colour" ? "Color" : c) { ForEach(EffectKind.all.filter { $0.category == c }) { k in Button(k.name) { app.editTrack(track.id) { $0.effects.append(EffectSlot(k.id)) } } } } } }.fixedSize() }
}
extension AppModel {
    /// Library feels stay as they are; changing one gives this part its own copy.
    func changeFeel(_ k: String, _ f: @escaping (inout Feel) -> Void) {
        editPart(nil, "feel" + k) { p, s in
            guard var x = s.feel(p.feel) ?? s.feels.first else { return }
            let uses = s.sections.reduce(0) { $0 + $1.parts.values.filter { $0.feel == x.id }.count } + s.arrangement.reduce(0) { $0 + $1.variation.parts.values.filter { $0.feel == x.id }.count }
            if let i = s.feels.firstIndex(where: { $0.id == x.id }), !FeelLibrary.all.contains(where: { $0.id == x.id }), uses <= 1 { f(&s.feels[i]) } else { x.id = newID(); x.name = "\(track?.name ?? "Own") feel"; f(&x); s.feels.append(x); p.feel = x.id }
        }
    }
    func shareFeel() { let id = part?.feel, push = part?.push ?? 0; guard let t = section?.parts.keys else { return }; edit { s in if let i = s.sections.firstIndex(where: { $0.id == self.sectionID }) { for k in t { s.sections[i].parts[k]?.feel = id; s.sections[i].parts[k]?.push = push } } } }
    /// Moves chords, written notes and the key together.
    func transposeSong(_ n: Int) {
        edit { s in
            func lanes(_ l: inout [Lane]) { for i in l.indices { l[i].center += l[i].source == .written ? 0 : n; for k in l[i].steps.indices { l[i].steps[k].over = l[i].steps[k].over?.transposed(n); for q in l[i].steps[k].notes.indices { l[i].steps[k].notes[q].pitch += n } } } }
            func fixed(_ t: ID) -> Bool { s.track(t)?.kind == .drums || s.track(t)?.sound?.sampler?.slices.isEmpty == false }
            s.key = Key(s.key.tonic + n, s.key.scale)
            for i in s.sections.indices { s.sections[i].chords = s.sections[i].chords.map { ChordEvent(beat: $0.beat, chord: $0.chord.transposed(n)) }; for (t, var p) in s.sections[i].parts where !fixed(t) { lanes(&p.lanes); s.sections[i].parts[t] = p } }
            for i in s.arrangement.indices { s.arrangement[i].variation.chords = s.arrangement[i].variation.chords?.map { ChordEvent(beat: $0.beat, chord: $0.chord.transposed(n)) }; for (t, var p) in s.arrangement[i].variation.parts where !fixed(t) { lanes(&p.added); for (l, var q) in p.lanes { if var st = q.steps { for k in st.indices { st[k].over = st[k].over?.transposed(n); for z in st[k].notes.indices { st[k].notes[z].pitch += n } }; q.steps = st }; p.lanes[l] = q }; s.arrangement[i].variation.parts[t] = p } }
        }
    }
}
