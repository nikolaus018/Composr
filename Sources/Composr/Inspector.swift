import SwiftUI
import ComposrCore
import ComposrEngine

/// Sounds for the selected track. Arrow keys move through them while the music plays.
struct LibrarySidebar: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var open: Set<String> = []
    var body: some View {
        let drums = app.isDrums, groups = Library.categories.filter { ($0 == "Drums") == drums }, now = app.track?.sound?.sampler == nil ? app.track?.sound?.preset : nil
        List(selection: Binding(get: { now }, set: { if let n = $0, n != now { app.choose(Library.preset(n)) } })) {
            if !app.isPlayable { Text("Select an instrument or drum track to choose its sound.").foregroundStyle(.secondary).font(.callout) } else if !query.isEmpty {
                ForEach(Library.search(query).filter { $0.isDrums == drums }) { p in Text(p.name).tag(p.name) }
            } else if drums { ForEach(Library.presets.filter(\.isDrums)) { p in Text(p.name).tag(p.name) } } else {
                ForEach(groups, id: \.self) { g in DisclosureGroup(isExpanded: Binding(get: { open.contains(g) }, set: { if $0 { open.insert(g) } else { open.remove(g) } })) { ForEach(Library.presets.filter { $0.category == g }) { p in Text(p.name).tag(p.name) } } label: { Label(g, systemImage: icon(g)) } }
            }
        }.listStyle(.sidebar).searchable(text: $query, placement: .sidebar, prompt: "Search Sounds").onAppear(perform: reveal).onChange(of: app.trackID, reveal)
            .overlay { if !query.isEmpty, Library.search(query).filter({ $0.isDrums == drums }).isEmpty { ContentUnavailableView.search(text: query) } }
    }
    private func reveal() { if let p = app.track?.sound?.preset { open.insert(Library.preset(p).category) } }
    private func icon(_ c: String) -> String { ["Keys": "pianokeys", "Organs": "pianokeys.inverse", "Mallets": "bell", "Guitars": "guitars", "Bass": "waveform.path", "Strings": "music.quarternote.3", "Brass": "horn", "Winds": "wind", "Voices": "person.3", "Pads": "cloud", "Leads": "bolt", "Plucks": "sparkles", "World": "globe", "Textures": "water.waves"][c] ?? "music.note" }
}

/// Settings for whatever is selected: the notes, the part and its track.
struct Inspector: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if let t = app.track {
            Form {
                if !app.picked.isEmpty, app.screen == .song, t.kind == .instrument { SelectedNotes() }
                if app.isPlayable, app.screen == .song, app.part?.lanes.isEmpty == false { PartSettings() }
                if t.kind == .audio, app.screen == .song { ClipSettings() }
                SwiftUI.Section("Track") {
                    TextField("Name", text: Binding(get: { t.name }, set: { n in app.editTrack(nil, "name") { $0.name = n } }))
                    Slide(name: "Volume", value: Fader.pos(t.volume), range: 0...1, reset: Fader.pos(0), text: t.volume <= -59.5 ? "−∞" : String(format: "%+.1f dB", t.volume)) { v in app.editTrack(nil, "vol") { $0.volume = Fader.db(v) } }
                    Slide(name: "Pan", value: t.pan, range: -1...1, reset: 0, text: abs(t.pan) < 0.02 ? "Center" : "\(Int(abs(t.pan) * 100)) \(t.pan < 0 ? "L" : "R")") { v in app.editTrack(nil, "pan") { $0.pan = abs(v) < 0.03 ? 0 : v } }
                    if t.kind != .master { ForEach(app.song.buses.filter { $0.id != t.id }) { b in let db = t.sends[b.id] ?? -60; Slide(name: b.name, value: (db + 60) / 66, range: 0...1, reset: 0, text: db <= -59 ? "Off" : String(format: "%.0f dB", db)) { n in app.editTrack(nil, "send" + b.id) { $0.sends[b.id] = n < 0.01 ? nil : n * 66 - 60 } } } }
                }
                if let s = t.sound, app.isPlayable { SmartControls(track: t, sound: s) }
                SwiftUI.Section("Effects") {
                    ForEach(t.effects) { e in Toggle(EffectKind.find(e.type)?.name ?? e.type, isOn: Binding(get: { !e.bypass }, set: { v in app.editTrack { t in if let i = t.effects.firstIndex(where: { $0.id == e.id }) { t.effects[i].bypass = !v } } })).toggleStyle(.switch).controlSize(.mini) }
                    HStack { AddEffect(track: t); Spacer(); if !t.effects.isEmpty, app.screen == .song { Button("Edit") { app.tab = .effects } } }
                }
            }.formStyle(.grouped)
        } else { ContentUnavailableView("No Selection", systemImage: "slider.horizontal.3") }
    }
}
struct SelectedNotes: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let n = app.pickedNotes, v = n.map(\.velocity).max() ?? 0.8
        SwiftUI.Section(n.count == 1 ? "Note \(Pitch.name(n[0].pitch, flats: app.song.key.prefersFlats))" : "\(n.count) Notes") {
            Slide(name: "Strength", value: v, range: 0.05...1, reset: 0.8, text: "\(Int(v * 100))%") { x in let k = x / max(0.02, v); app.changePicked("strength") { $0.velocity = min(1, max(0.05, $0.velocity * k)) } }
            LabeledContent("Length") { ControlGroup { Button("Shorter") { app.stretchPicked(0.5) }; Button("Longer") { app.stretchPicked(2) } }.fixedSize() }
            if n.contains(where: { $0.length != nil }) { Button("Use the Part's Length") { app.changePicked { $0.length = nil } } }
            LabeledContent("Octave") { ControlGroup { Button("Down", systemImage: "minus") { app.changePicked { $0.pitch -= 12 } }; Button("Up", systemImage: "plus") { app.changePicked { $0.pitch += 12 } } }.labelStyle(.iconOnly).fixedSize() }
            HStack { Button("Repeat") { app.duplicatePicked() }; Button("Delete", role: .destructive) { app.deletePicked() } }
        }
    }
}
/// Length and feel for the whole part.
struct PartSettings: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if let p = app.part, let l = app.lane {
            if !app.isDrums {
                SwiftUI.Section("Note Lengths") {
                    Picker("Length", selection: Binding(get: { l.articulation.style == .cut ? .legato : l.articulation.style }, set: { app.setLength($0) })) { Text("Connected").tag(Articulation.Style.legato); Text("Short").tag(Articulation.Style.short); Text("Ring On").tag(Articulation.Style.ring); Text("As Played").tag(Articulation.Style.played) }
                    if l.articulation.style == .short { Slide(name: "Amount", value: l.articulation.amount, range: 0.05...0.95, reset: 0.4, text: "\(Int(l.articulation.amount * 100))%") { app.setShort($0) } }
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
        }
    }
}
struct SmartControls: View {
    @Environment(AppModel.self) private var app
    var track: Track, sound: Sound
    var body: some View {
        let p = sound.sampler != nil ? Preset.userAudio : Library.preset(sound.preset)
        SwiftUI.Section("Sound") {
            ForEach(Array(p.macros.enumerated()), id: \.1.id) { i, m in
                let d = Double(p.macroDefault(i, sound)), x = sound.macros[i] ?? d, sp = p.specs.first { $0.id == m.targets[0].param }
                Slide(name: m.name, value: min(1, max(0, x)), range: 0...1, reset: d, text: sp.map { $0.text($0.value(Float(x))) } ?? "") { app.setMacro(i, $0) }.contextMenu { Button("Assign MIDI Controller…") { app.learn = "macro.\(i)" } }
            }
            HStack { Button("All Controls") { app.screen = .song; app.tab = .sound }; if !sound.macros.isEmpty || !sound.params.isEmpty { Button("Reset") { app.editTrack { $0.sound?.params = [:]; $0.sound?.macros = [:] } } } }
        }
    }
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
