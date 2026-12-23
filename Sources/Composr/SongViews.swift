import SwiftUI
import UniformTypeIdentifiers
import ComposrCore
import ComposrEngine
import ComposrAssist

/// One channel strip per track, the full height of the window.
struct MixView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let list = app.song.tracks.filter { $0.kind != .master }
        GeometryReader { g in
            HStack(spacing: 0) {
                ScrollView(.horizontal) { HStack(spacing: 0) { ForEach(list) { t in ChannelStrip(track: t); Divider() } }.frame(height: g.size.height) }
                if let m = app.song.master { Divider(); ChannelStrip(track: m) }
            }
        }.background(Look.desk)
    }
}
struct ChannelStrip: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        let on = app.trackID == track.id, tint = track.kind == .master ? Color.secondary : Look.hue(track.color)
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                ForEach(track.effects.prefix(5)) { e in Button { open() } label: { Text(EffectKind.find(e.type)?.name ?? "").font(.caption).lineLimit(1).frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.small).opacity(e.bypass ? 0.45 : 1).contextMenu { Button(e.bypass ? "Turn On" : "Turn Off") { app.editTrack(track.id) { t in if let i = t.effects.firstIndex(where: { $0.id == e.id }) { t.effects[i].bypass.toggle() } } } } }
                if track.effects.count < 5 { Button { open() } label: { Image(systemName: "plus").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 18).contentShape(Rectangle()) }.buttonStyle(.borderless).controlSize(.small).help("Add an effect").accessibilityLabel("Add Effect") }
            }.frame(height: 136, alignment: .top)
            VStack(spacing: 2) { Text("Pan").font(.caption2).foregroundStyle(.secondary); Slider(value: Binding(get: { track.pan }, set: { v in app.editTrack(track.id, "pan") { $0.pan = abs(v) < 0.04 ? 0 : v } }), in: -1...1).controlSize(.mini).labelsHidden().accessibilityLabel("Pan").contextMenu { Button("Center") { app.editTrack(track.id) { $0.pan = 0 } }; Button("Change Over Time…") { app.automate("pan", track.id) } } }
            HStack(spacing: 10) { Fader(db: track.volume, tint: tint) { v in app.editTrack(track.id, "vol") { $0.volume = v } }.frame(width: 34).contextMenu { Button("Set to 0 dB") { app.editTrack(track.id) { $0.volume = 0 } }; Button("Change Over Time…") { app.automate("volume", track.id) } }; Meter(strip: app.engine.currentPlan()?.strip(track.id)).frame(width: 12) }.frame(minHeight: 120, maxHeight: .infinity)
            Text(track.volume <= -59.5 ? "−∞ dB" : dB(track.volume)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            if track.kind != .master {
                HStack(spacing: 6) {
                    Toggle("Mute", systemImage: "speaker.slash.fill", isOn: Binding(get: { track.mute }, set: { v in app.editTrack(track.id) { $0.mute = v } })).tint(track.mute ? .red : .secondary); Toggle("Solo", systemImage: "headphones", isOn: Binding(get: { track.solo }, set: { v in app.editTrack(track.id) { $0.solo = v } })).tint(track.solo ? .yellow : .secondary)
                }.toggleStyle(.button).labelStyle(.iconOnly).controlSize(.small)
            } else { HStack(spacing: 5) { Loud(); Button("Balance All Levels", systemImage: "wand.and.rays") { app.balance() }.labelStyle(.iconOnly).buttonStyle(.bordered).controlSize(.small).disabled(app.balancing).help("Balance all levels: sets every track's volume from how loud it really is") } }
            HStack(spacing: 5) { Circle().fill(tint).frame(width: 8, height: 8); Text(track.name).font(.callout.weight(.medium)).lineLimit(1) }.frame(maxWidth: .infinity)
        }.padding(.horizontal, 12).padding(.vertical, 14).frame(width: 118).background(on ? AnyShapeStyle(.selection.opacity(0.22)) : AnyShapeStyle(.clear)).contentShape(Rectangle()).onTapGesture { app.trackID = track.id }
            .contextMenu { if track.kind != .master { if !app.song.buses.isEmpty { Picker("Output", selection: Binding(get: { track.output ?? "" }, set: { v in app.editTrack(track.id) { $0.output = v.isEmpty ? nil : v } })) { Text("Master").tag(""); ForEach(app.song.buses.filter { $0.id != track.id }) { Text($0.name).tag($0.id) } } }; Button("Duplicate") { app.duplicateTrack(track.id) }; Button("Delete", role: .destructive) { app.deleteTrack(track.id) } }; Divider(); Button("New Effects Bus") { app.addTrack(.bus) } }
            .accessibilityElement(children: .contain).accessibilityLabel(track.name)
    }
    private func open() { app.trackID = track.id; app.side = .effects; app.inspecting = true }
}
struct Fader: View {
    var db: Double, tint: Color, set: (Double) -> Void
    @State private var from: Double?
    /// More travel around unity, where it matters.
    static func pos(_ d: Double) -> Double { pow(max(0, (d + 60) / 72), 1.9) }
    static func db(_ p: Double) -> Double { pow(min(1, max(0, p)), 1 / 1.9) * 72 - 60 }
    var body: some View {
        GeometryReader { g in
            let H = g.size.height - 24, y = (1 - Fader.pos(db)) * H
            ZStack(alignment: .top) {
                Capsule().fill(.quaternary).frame(width: 4).padding(.vertical, 12); Capsule().fill(Color.accentColor).frame(width: 4, height: max(0, H - y)).offset(y: y + 12)
                Rectangle().fill(.tertiary).frame(width: 22, height: 1).offset(y: (1 - Fader.pos(0)) * H + 12)
                RoundedRectangle(cornerRadius: 6).fill(.white).shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5).overlay { Rectangle().fill(.black.opacity(0.35)).frame(width: 16, height: 1.5) }.frame(width: 30, height: 24).offset(y: y)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1).onChanged { d in if from == nil { from = Fader.pos(db) }; set(Fader.db(from! - d.translation.height / H * (NSEvent.modifierFlags.contains(.shift) ? 0.2 : 1))) }.onEnded { _ in from = nil }).simultaneousGesture(TapGesture(count: 2).onEnded { set(0) })
        }.accessibilityElement().accessibilityLabel("Volume").accessibilityValue(String(format: "%.1f decibels", db)).accessibilityAdjustableAction { set(min(12, max(-60, db + ($0 == .increment ? 1 : -1)))) }
    }
}
/// Measures the loudness of the open section with the export's own meter.
struct Loud: View {
    @Environment(AppModel.self) private var app
    @State private var value: Double?
    @State private var busy = false
    var body: some View {
        Button { busy = true; let s = app.song, st = app.engine.store, sc = PlayScope.section(app.sectionID ?? "", use: app.useID); Task { value = await Task.detached { Exporter.measure(Exporter.render(s, store: st, scope: sc, tail: 0)).integrated }.value; busy = false } } label: { Text(busy ? "Measuring…" : value.map { String(format: "%.1f LUFS", $0) } ?? "Loudness").font(.caption).lineLimit(1).minimumScaleFactor(0.8) }.buttonStyle(.bordered).controlSize(.small).disabled(busy).help("Measure how loud this section is. Streaming services play at about −14 LUFS.")
    }
}

/// Every version you've saved, what changed, and separate tries that don't touch the main one.
struct VersionsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var picked: String?
    @State private var naming: Naming?
    @State private var name = ""
    enum Naming { case version, alternate }
    var body: some View {
        let h = app.history, clean = h.isClean(app.song), names = h.branches.keys.sorted { $0 == "main" || ($1 != "main" && $0 < $1) }
        HStack(spacing: 0) {
            List(selection: $picked) {
                SwiftUI.Section("Versions") { ForEach(h.log) { c in VStack(alignment: .leading, spacing: 2) { Text(c.message).lineLimit(1); Text(c.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary) }.tag(c.id).padding(.vertical, 2) } }
            }.listStyle(.sidebar).frame(width: 250)
            Divider()
            VStack(spacing: 0) {
                if let c = picked.flatMap({ h.commits[$0] }), let other = app.compare?.song {
                    let ch = SongDiff.changes(from: app.song, to: other)
                    VStack(alignment: .leading, spacing: 4) { Text(c.message).font(.title2.weight(.semibold)).lineLimit(2); Text(ch.isEmpty ? "The same as your song now." : "\(ch.count) difference\(ch.count == 1 ? "" : "s") from your song now").foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                    List(ch) { c in HStack { VStack(alignment: .leading, spacing: 1) { Text(c.what); Text(c.kind == .added ? "Only in that version" : c.kind == .removed ? "Not in that version" : c.detail).font(.callout).foregroundStyle(.secondary).lineLimit(1) }; Spacer(); Button("Bring Over") { app.bring(c) }.help("Take just this into your song") }.padding(.vertical, 2) }
                    Divider()
                    HStack { Picker("Listen To", selection: Binding(get: { app.hearingOther }, set: { if $0 != app.hearingOther { app.flip() } })) { Text("Now").tag(false); Text("That Version").tag(true) }.pickerStyle(.segmented).fixedSize(); Button(app.playing ? "Stop" : "Play", systemImage: app.playing ? "stop.fill" : "play.fill") { app.togglePlay() }.labelStyle(.iconOnly); Spacer(); Button("Go Back to This Version") { app.adoptCompared(); dismiss() }.disabled(ch.isEmpty) }.padding(14)
                } else { ContentUnavailableView("Select a Version", systemImage: "clock.arrow.circlepath", description: Text("Hear it, bring parts of it over, or go back to it.")) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) { Divider(); HStack {
                Button("Save Version…") { name = ""; naming = .version }.disabled(clean)
                Menu(h.head == "main" ? "Main Song" : h.head) { ForEach(names, id: \.self) { b in Button { if b != h.head { app.switchTo(branch: b); picked = nil; app.endCompare() } } label: { if b == h.head { Label(b == "main" ? "Main Song" : b, systemImage: "checkmark") } else { Text(b == "main" ? "Main Song" : b) } } }; Divider(); Button("Try Something Different…") { name = ""; naming = .alternate } }.fixedSize().help("Keep separate tries of the same song")
                Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding(14) }.background(.bar)
        }
        .onChange(of: picked) { if let c = picked.flatMap({ h.commits[$0] }) { app.startCompare(c); app.flip() } else { app.endCompare() } }.onDisappear { if app.compare != nil { app.endCompare() } }
        .alert(naming == .alternate ? "Try Something Different" : "Save Version", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField(naming == .alternate ? "Name" : app.defaultVersionName(), text: $name); Button(naming == .alternate ? "Start" : "Save") { if naming == .alternate { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty { app.branch(n) } } else { app.saveVersion(name) } }; Button("Cancel", role: .cancel) {}
        } message: { Text(naming == .alternate ? "Your main song stays exactly as it is. You can switch between them at any time." : "Your song is always saved. A version is a point you can come back to.") }
    }
}

/// Type to find any command, sound, rhythm, feel or section, or set the tempo, key or chords directly.
struct Palette: View {
    @Environment(AppModel.self) private var app
    @State private var q = ""
    @State private var at = 0
    @FocusState private var focus: Bool
    var body: some View {
        let list = results()
        ZStack(alignment: .top) {
            Color.black.opacity(0.12).ignoresSafeArea().onTapGesture { app.palette = false }
            VStack(spacing: 0) {
                TextField("Find anything, or type tempo 96, key F minor, Am | F | C | G", text: $q).textFieldStyle(.plain).font(.system(size: 16)).padding(.horizontal, 16).frame(height: 50).focused($focus)
                    .onSubmit { run(list) }.onChange(of: q) { at = 0 }.onKeyPress(.downArrow) { at = min(at + 1, list.count - 1); return .handled }.onKeyPress(.upArrow) { at = max(at - 1, 0); return .handled }.onExitCommand { app.palette = false }
                Look.line.frame(height: 1)
                ScrollViewReader { sv in ScrollView { LazyVStack(spacing: 1) { ForEach(Array(list.enumerated()), id: \.0) { i, a in
                    Button { at = i; run(list) } label: { HStack(spacing: 10) { Image(systemName: a.icon).frame(width: 18).foregroundStyle(i == at ? Color.white : Look.dim); Text(a.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1); Spacer(); Text(a.group).font(.system(size: 11)).opacity(0.6); if !a.keys.isEmpty { Text(a.keys).font(.system(size: 11, weight: .medium)).padding(.horizontal, 6).padding(.vertical, 2).background(.quaternary, in: RoundedRectangle(cornerRadius: 4)) } }.padding(.horizontal, 12).frame(height: 32).foregroundStyle(i == at ? Color.white : Look.text).background(i == at ? Look.now : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle()) }.buttonStyle(Plain()).id(i)
                } }.padding(6) }.frame(maxHeight: 380).onChange(of: at) { sv.scrollTo(at) } }
            }.frame(width: 620).glassEffect(in: .rect(cornerRadius: 18)).padding(.top, 110)
        }.onAppear { focus = true }.onDisappear { Keys.letGo() }
    }
    private func run(_ l: [Action]) { guard l.indices.contains(at) else { return }; app.palette = false; l[at].run(app) }
    private func results() -> [Action] {
        let t = q.trimmingCharacters(in: .whitespaces), low = t.lowercased()
        if t.isEmpty { return Action.all(app) }
        var o: [Action] = []
        let words = low.split(separator: " ").map(String.init)
        if words[0] == "tempo" || words[0] == "bpm", words.count > 1, let v = Double(words[1]), (20...300).contains(v) { o.append(Action(title: "Set the Tempo to \(words[1])", group: "Song", icon: "metronome") { $0.edit { $0.tempo = v } }) } else if words.count == 1, let v = Double(low), (40...300).contains(v) { o.append(Action(title: "Set the Tempo to \(low)", group: "Song", icon: "metronome") { $0.edit { $0.tempo = v } }) }
        if words[0] == "key", let k = Key.parse(String(t.dropFirst(3))) { o.append(Action(title: "Set the Key to \(k.name)", group: "Song", icon: "music.note") { $0.edit { $0.key = k } }) }
        if t.contains("|") || t.split(separator: " ").count > 1, let c = Progression.parse(t, barLength: app.song.barLength), !c.isEmpty { o.append(Action(title: "Use the Chords \(t)", group: "Chords", icon: "pianokeys") { $0.setChords(c) }) }
        var all = Action.all(app)
        all += app.song.tracks.map { t in Action(title: t.name, group: "Go to track", icon: "slider.vertical.3") { $0.trackID = t.id } }
        all += app.song.arrangement.compactMap { u in app.song.effective(u).map { s in Action(title: s.name, group: "Go to block", icon: "rectangle") { $0.select(use: u.id); $0.screen = .song } } }
        all += Library.presets.map { p in Action(title: p.name, group: p.category, icon: p.isDrums ? "circle.grid.2x2" : "pianokeys") { $0.choose(p) } }
        all += PartIdea.all.filter { app.ideaKinds.contains($0.kind) }.map { i in Action(title: i.name, group: "Pattern", icon: "square.grid.4x3.fill") { $0.use(i) } }
        all += app.song.feels.map { f in Action(title: f.name, group: "Feel", icon: "waveform.path") { $0.editPart { p, _ in p.feel = f.id } } }
        all += EffectKind.all.map { k in Action(title: "Add \(k.name)", group: "Effect", icon: "wand.and.rays") { a in a.editTrack { $0.effects.append(EffectSlot(k.id)) }; a.side = .effects } }
        all += ProgressionLibrary.all.map { p in Action(title: p.name, group: "Progression", icon: "text.badge.plus") { a in a.setChords(ProgressionLibrary.chords(p, in: a.song.key, barLength: a.song.barLength).filter { $0.beat < a.sectionLength }) } }
        func score(_ a: Action) -> Int? {
            let n = a.title.lowercased(), g = a.group.lowercased(); guard words.allSatisfy({ n.contains($0) || g.contains($0) }) else { return nil }
            return n == low ? 0 : n.hasPrefix(low) ? 1 : n.split(separator: " ").contains { $0.hasPrefix(words[0]) } ? 2 : n.contains(low) ? 3 : 4
        }
        return o + all.enumerated().compactMap { i, a in score(a).map { ($0, i, a) } }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.prefix(60).map(\.2)
    }
}

struct ExportView: View {
    @Environment(AppModel.self) private var app
    enum What: Hashable { case song, section, stems, midi }
    @State private var what = What.song
    @State private var o = ExportOptions()
    @State private var loud = Loudest.streaming
    @State private var progress = 0.0
    @State private var busy = false
    @State private var done: (String, URL)?
    @State private var failed: String?
    @State private var cancel = Flag()
    enum Loudest: String, CaseIterable { case asMixed = "As mixed", streaming = "Streaming, −14 LUFS", loud = "Loud, −9 LUFS", quiet = "Quiet, −18 LUFS"; var target: Double? { switch self { case .asMixed: nil; case .streaming: -14; case .loud: -9; case .quiet: -18 } } }
    final class Flag: @unchecked Sendable { var on = false }
    var body: some View {
        VStack(spacing: 0) {
            Form {
                SwiftUI.Section {
                    Picker("Export", selection: $what) { Text("Whole Song").tag(What.song); Text("This Section").tag(What.section); Text("Separate Tracks").tag(What.stems); Text("MIDI File").tag(What.midi) }.onChange(of: what) { done = nil }
                    if what != .midi { Picker("Format", selection: $o.format) { ForEach(AudioFiles.Format.allCases, id: \.self) { Text($0.title).tag($0) } } }
                    if what == .song || what == .section { Picker("Loudness", selection: $loud) { ForEach(Loudest.allCases, id: \.self) { Text($0.rawValue).tag($0) } } }
                } footer: { if what == .stems { Text("One file per track, all starting together, without the master effects.") } else if what == .midi { Text("Every part exactly as it plays.") } }
                if busy || done != nil || failed != nil { SwiftUI.Section { if busy { ProgressView(value: progress) }; if let d = done { LabeledContent { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([d.1]) } } label: { Label(d.0, systemImage: "checkmark.circle.fill").foregroundStyle(.green, .primary) } }; if let f = failed { Label(f, systemImage: "exclamationmark.triangle.fill") } } }
            }.formStyle(.grouped).scrollDisabled(true)
            HStack { Spacer(); Button(done == nil ? "Cancel" : "Done") { if busy { cancel.on = true } else { app.exporting = false } }.keyboardShortcut(.cancelAction); Button("Export…") { go() }.disabled(busy).keyboardShortcut(.defaultAction) }.padding(16)
        }.frame(width: 440).fixedSize(horizontal: false, vertical: true)
    }
    private func go() {
        failed = nil; done = nil
        let p = NSSavePanel(); p.canCreateDirectories = true; let base = what == .section ? "\(app.song.name) \(app.section?.name ?? "")" : app.song.name
        p.nameFieldStringValue = what == .midi ? base + ".mid" : what == .stems ? base + " tracks" : base + "." + o.format.ext
        guard p.runModal() == .OK, let u = p.url else { return }
        let song = app.song, st = app.engine.store, w = what, flag = Flag(); cancel = flag; var x = o; x.loudness = loud.target; x.scope = w == .section ? .section(app.sectionID ?? "", use: app.useID) : .song
        busy = true; progress = 0
        let tick: @Sendable (Double) -> Bool = { v in Task { @MainActor in progress = v }; return !flag.on }
        Task {
            let r: Result<(String, URL), Error> = await Task.detached { [x] in Result {
                switch w {
                case .midi: try MIDIFile.data(song).write(to: u, options: .atomic); return ("Saved.", u)
                case .stems: let f = try Exporter.stems(song, store: st, to: u, x, progress: tick); return ("Saved \(f.count) tracks.", u)
                default:
                    // Written next to the song's place and moved in when complete, so an older file survives a cancelled export.
                    let dir = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: u, create: true); defer { try? FileManager.default.removeItem(at: dir) }
                    let t = dir.appendingPathComponent(u.lastPathComponent), m = try Exporter.export(song, store: st, to: t, x, progress: tick)
                    if flag.on { return ("", u) }
                    if FileManager.default.fileExists(atPath: u.path) { _ = try FileManager.default.replaceItemAt(u, withItemAt: t) } else { try FileManager.default.moveItem(at: t, to: u) }
                    return (String(format: "Saved. %.1f LUFS, peak %.1f dB.", m.integrated, m.peak), u)
                }
            } }.value
            busy = false
            if flag.on { return }
            switch r { case .success(let d): done = d; case .failure(let e): failed = "Export failed: \(e.localizedDescription)" }
        }
    }
}

struct SettingsView: View {
    var body: some View { TabView { Tab("Audio", systemImage: "speaker.wave.2") { AudioSettingsView() }; Tab("AI", systemImage: "sparkles") { AssistantSettings() } }.frame(width: 540, height: 620) }
}
struct AudioSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var devices: [AudioDevice] = []
    @State private var result = ""
    @State private var tested = 0
    var body: some View {
        Form {
            SwiftUI.Section {
                Picker("Output", selection: bind(\.output)) { Text("System Default").tag(String?.none); ForEach(devices.filter { $0.outputs > 0 }) { Text($0.name).tag(String?.some($0.uid)) } }
                Picker("Input", selection: bind(\.input)) { Text("System Default").tag(String?.none); ForEach(devices.filter { $0.inputs > 0 }) { Text("\($0.name) (\($0.inputs) channel\($0.inputs == 1 ? "" : "s"))").tag(String?.some($0.uid)) } }
                Picker("Response", selection: bind(\.buffer)) { ForEach([32, 64, 128, 256, 512, 1024], id: \.self) { n in Text(String(format: "%d samples, %.1f ms", n, Double(n) / 48)).tag(n) } }
                LabeledContent("Processor Load") { TimelineView(.periodic(from: .now, by: 0.5)) { _ in Text(String(format: "%.0f%%", app.engine.renderer.load.value * 100)).monospacedDigit() } }
            } header: { Text("Audio") } footer: { Text("A smaller response feels more immediate when you play. Go larger if you hear crackles.") }
            SwiftUI.Section {
                LabeledContent("Timing Correction") { HStack { Slider(value: Binding(get: { app.trim }, set: { app.setTrim($0.rounded()) }), in: -100...100).labelsHidden().frame(width: 170); Text(String(format: "%.1f ms", app.trim)).monospacedDigit().frame(width: 62, alignment: .trailing) } }
                LabeledContent("Measure It for Me") { Button(app.measuring ? "Listening…" : "Measure Delay") { Task { result = await app.measureDelay().map { String(format: "Done. Recordings are now corrected by %.1f ms.", $0) } ?? "Couldn't hear the clicks clearly. Turn up the speakers and try again somewhere quiet." } }.disabled(app.measuring || app.recording != nil) }
                LabeledContent("Input Level") { if app.engine.inputReady { TimelineView(.periodic(from: .now, by: 0.1)) { _ in ProgressView(value: Double(min(1, app.engine.inputLevel))).frame(width: 170) } } else { Button("Test") { AudioEngine.requestMicrophone { ok in Task { @MainActor in if ok { app.engine.openInput(); tested += 1 } else { result = "Microphone access is off. Turn it on in System Settings, under Privacy & Security." } } } } } }.id(tested)
            } header: { Text("Recording") } footer: { VStack(alignment: .leading, spacing: 4) { if !result.isEmpty { Text(result).foregroundStyle(.primary) }; Text("Measuring plays a few clicks through your speakers and listens for them. Do it once for each microphone or interface, without headphones.") } }
            SwiftUI.Section("MIDI") {
                if app.midiDevices.isEmpty { Text("No controllers connected. Plug one in and it works straight away.").foregroundStyle(.secondary) } else { ForEach(app.midiDevices, id: \.self) { Label($0, systemImage: "pianokeys") } }
                if !app.controllers.isEmpty { ForEach(app.controllers.sorted { $0.key < $1.key }, id: \.key) { c in LabeledContent("Knob or Button \(c.key)", value: c.value.hasPrefix("macro.") ? "Control \((Int(c.value.dropFirst(6)) ?? 0) + 1)" : c.value.capitalized) }; Button("Forget These") { app.controllers = [:]; UserDefaults.standard.removeObject(forKey: "controllers") } }
                Button("Use a Pad or Button for Play…") { app.learn = "play" }; Button("Use a Pad or Button for Record…") { app.learn = "record" }
            }
        }.formStyle(.grouped).onAppear { devices = Devices.all(); app.engine.onDevicesChanged = { Task { @MainActor in devices = Devices.all() } } }
    }
    private func bind<T>(_ k: WritableKeyPath<AudioSettings, T>) -> Binding<T> { Binding(get: { app.audio[keyPath: k] }, set: { var a = app.audio; a[keyPath: k] = $0; save(a) }) }
    private func save(_ a: AudioSettings) { let reopen = a.output != app.audio.output || a.input != app.audio.input || a.buffer != app.audio.buffer; app.audio = a; UserDefaults.standard.set(try? JSONEncoder().encode(a), forKey: "audio"); if reopen { app.engine.apply(a) } }
}
