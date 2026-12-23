import SwiftUI
import UniformTypeIdentifiers
import ComposrCore
import ComposrEngine

struct RootView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("inspector") private var inspector = true
    @State private var columns = NavigationSplitViewVisibility.all
    var body: some View {
        @Bindable var app = app
        Group {
            if app.isOpen, !app.showStart {
                NavigationSplitView(columnVisibility: $columns) { LibrarySidebar().navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320) } detail: {
                    VStack(spacing: 0) {
                        if app.compare != nil { CompareBar(); Divider() }
                        if app.screen == .mix { MixView() } else { WorkView() }
                        if app.keysOpen, app.screen == .song, app.isPlayable { Divider(); KeyStrip() }
                    }.background(Look.desk).inspector(isPresented: $inspector) { Inspector().inspectorColumnWidth(min: 240, ideal: 270, max: 340) }.toolbar { MainToolbar(inspector: $inspector) }
                }.navigationTitle(app.song.name).navigationSubtitle(app.history.head == "main" ? "" : app.history.head)
            } else { StartView().navigationTitle("Composr") }
        }
        .overlay { if app.palette { Palette() } }
        .overlay(alignment: .bottom) { if let n = app.notice { Notice(text: n).padding(.bottom, app.keysOpen ? 104 : 16) } }.animation(.default, value: app.notice)
        .onChange(of: app.browser) { if app.browser { columns = .all; app.browser = false } }
        .sheet(isPresented: $app.exporting) { ExportView().environment(app) }
        .sheet(isPresented: $app.versions) { VersionsView().environment(app).frame(width: 900, height: 520) }
        .alert("Move a knob or press a button on your controller", isPresented: Binding(get: { app.learn != nil }, set: { if !$0 { app.learn = nil } })) { Button("Cancel", role: .cancel) { app.learn = nil } } message: { Text("Composr will use it for this control from now on.") }
        .onDrop(of: [.fileURL], isTargeted: nil) { items in for i in items { _ = i.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in u.pathExtension == "composr" ? app.open(u) : app.importAudio(u) } } } }; return true }
    }
}
/// A brief message that doesn't interrupt, on the system's glass material.
struct Notice: View {
    @Environment(AppModel.self) private var app
    var text: String
    var body: some View {
        HStack(spacing: 10) { Text(text).font(.callout).fixedSize(horizontal: false, vertical: true); Button("Dismiss", systemImage: "xmark") { app.notice = nil }.labelStyle(.iconOnly).buttonStyle(.borderless) }.padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: 560).fixedSize(horizontal: true, vertical: false).glassEffect(in: .capsule).transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: text) { try? await Task.sleep(for: .seconds(7)); if app.notice == text { app.notice = nil } }.accessibilityAddTraits(.updatesFrequently)
    }
}

struct MainToolbar: ToolbarContent {
    @Environment(AppModel.self) private var app
    @Binding var inspector: Bool
    var body: some ToolbarContent {
        @Bindable var app = app
        ToolbarItemGroup(placement: .principal) {
            Button("Go to Beginning", systemImage: "backward.end.fill") { app.rewind() }.help("Go to the beginning (Return)")
            Button(app.playing ? "Stop" : "Play", systemImage: app.playing ? "stop.fill" : "play.fill") { app.togglePlay() }.help("Play or stop (Space)")
            Button(app.recording != nil ? "Finish Recording" : "Record", systemImage: app.recording != nil ? "record.circle.fill" : "record.circle") { app.record() }.tint(.red).foregroundStyle(.red).help("Record on the selected track (⌘R)")
            Toggle("Cycle Section", systemImage: "repeat", isOn: Binding(get: { app.loopSection }, set: { _ in app.toggleLoop() })).help(app.loopSection ? "Repeating the selected section" : "Playing the whole song")
        }
        ToolbarItem(placement: .principal) { Display() }
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle("Metronome", systemImage: "metronome", isOn: $app.metronome).help("Metronome")
            Toggle("Keyboard", systemImage: "pianokeys", isOn: $app.keysOpen).help("Show the keyboard")
            Toggle("Mixer", systemImage: "slider.vertical.3", isOn: Binding(get: { app.screen == .mix }, set: { app.screen = $0 ? .mix : .song })).help("Mixer (⌘2)")
            Button("Export", systemImage: "square.and.arrow.up") { app.exporting = true }.help("Export (⌘E)")
        }
        ToolbarItem(placement: .primaryAction) { Button("Inspector", systemImage: "sidebar.trailing") { inspector.toggle() }.help("Show or hide the inspector") }
    }
}
/// Position, tempo, key and time signature, in one display.
struct Display: View {
    @Environment(AppModel.self) private var app
    @State private var editing = false
    var body: some View {
        HStack(spacing: 14) {
            TimelineView(.periodic(from: .now, by: 1.0 / 20)) { _ in
                let b = app.engine.beat(), bar = app.song.barLength, neg = b < -0.001, x = max(0, b + 0.003), k = Int(x / bar), q = Int(x.truncatingRemainder(dividingBy: bar))
                VStack(spacing: 0) { Text(neg ? "\(Int((-b).rounded(.up)))" : "\(k + 1).\(q + 1)").font(.title3.weight(.medium).monospacedDigit()).foregroundStyle(app.recording != nil || neg ? Color.red : .primary); Text(neg ? "Count-in" : "Position").font(.caption2).foregroundStyle(.secondary) }.frame(width: 58).accessibilityElement(children: .combine)
            }
            Divider().frame(height: 24)
            Button { editing.toggle() } label: { HStack(spacing: 14) { item(String(format: app.song.tempo == app.song.tempo.rounded() ? "%.0f" : "%.1f", app.song.tempo), "Tempo"); item(app.song.key.name.replacingOccurrences(of: " major", with: " maj").replacingOccurrences(of: " minor", with: " min"), "Key"); item("\(app.song.meterTop)/\(app.song.meterBottom)", "Time") }.contentShape(Rectangle()) }.buttonStyle(.plain).help("Tempo, key and time signature").popover(isPresented: $editing, arrowEdge: .bottom) { SongSettings().frame(width: 300) }
        }.padding(.horizontal, 12).frame(height: 36)
    }
    private func item(_ v: String, _ n: String) -> some View { VStack(spacing: 0) { Text(v).font(.title3.weight(.medium).monospacedDigit()).lineLimit(1).fixedSize(); Text(n).font(.caption2).foregroundStyle(.secondary) } }
}
struct SongSettings: View {
    @Environment(AppModel.self) private var app
    @State private var taps: [Date] = []
    var body: some View {
        Form {
            LabeledContent("Tempo") { HStack { Field(value: String(format: "%g", app.song.tempo), width: 64) { t in guard let v = Double(t.replacingOccurrences(of: ",", with: ".")), (20...300).contains(v) else { return false }; app.edit("tempo") { $0.tempo = v }; return true }; Stepper("Tempo", value: Binding(get: { app.song.tempo }, set: { v in app.edit("tempo") { $0.tempo = min(300, max(20, v)) } }), step: 1).labelsHidden() } }
            LabeledContent("Tap Tempo") { Button("Tap") { let n = Date(); taps = taps.filter { n.timeIntervalSince($0) < 3 } + [n]; if taps.count >= 4 { let v = 60 * Double(taps.count - 1) / n.timeIntervalSince(taps[0]); app.edit("tempo") { $0.tempo = min(300, max(20, v.rounded())) } } } }
            Picker("Key", selection: Binding(get: { app.song.key.tonic }, set: { t in app.edit { $0.key = Key(t, $0.key.scale) } })) { ForEach(0..<12, id: \.self) { Text(Pitch.className($0, flats: [1, 3, 8, 10].contains($0))).tag($0) } }
            Picker("Scale", selection: Binding(get: { app.song.key.scale }, set: { s in app.edit { $0.key = Key($0.key.tonic, s) } })) { ForEach(Scale.allCases, id: \.self) { Text($0.title.capitalized).tag($0) } }
            LabeledContent("Transpose Song") { HStack { Button("Down", systemImage: "minus") { app.transposeSong(-1) }.labelStyle(.iconOnly); Button("Up", systemImage: "plus") { app.transposeSong(1) }.labelStyle(.iconOnly) } }
            Picker("Time Signature", selection: Binding(get: { "\(app.song.meterTop)/\(app.song.meterBottom)" }, set: { v in let p = v.split(separator: "/").compactMap { Int($0) }; app.edit { $0.meterTop = p[0]; $0.meterBottom = p[1] } })) { ForEach(["4/4", "3/4", "2/4", "5/4", "7/4", "6/8", "7/8", "9/8", "12/8"], id: \.self) { Text($0).tag($0) } }
        }.formStyle(.grouped)
    }
}

/// The song on top, the selected part below.
struct WorkView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if app.song.tracks.allSatisfy({ $0.kind == .bus || $0.kind == .master }) { FirstPart() } else {
            VSplitView { SongCanvas().frame(minHeight: 150, idealHeight: 280, maxHeight: .infinity); Editor().frame(minHeight: 240, idealHeight: 400, maxHeight: .infinity) }
        }
    }
}
struct FirstPart: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        ContentUnavailableView {
            Label("Start Your Song", systemImage: "music.note")
        } description: { Text("Choose a first part. It starts playing straight away, and you can change the sound, change the pattern or record your own.") } actions: {
            VStack(spacing: 16) {
                HStack { ForEach(Add.allCases.filter { $0 != .voice }, id: \.self) { a in Button { app.add(a) } label: { Label(a.rawValue, systemImage: a.icon) } } }.controlSize(.large).buttonStyle(.bordered)
                HStack { Button { app.addTrack(.instrument); app.record() } label: { Label("Record My Piano Playing", systemImage: "pianokeys") }.buttonStyle(.borderedProminent); Button { app.add(.voice) } label: { Label("Record Voice or Instrument", systemImage: "mic.fill") }.buttonStyle(.bordered) }.controlSize(.large)
            }.padding(.top, 8)
        }
    }
}
extension Add { var icon: String { switch self { case .drums: "circle.grid.2x2.fill"; case .bass: "waveform.path"; case .chords: "pianokeys"; case .melody: "music.note"; case .arp: "chart.bar.fill"; case .pad: "cloud.fill"; case .voice: "mic.fill" } } }

/// Keys on screen, lettered to match the computer keyboard. Turns into pads for drums.
struct KeyStrip: View {
    @Environment(AppModel.self) private var app
    @State private var pressed: Int?
    var body: some View {
        HStack(spacing: 12) {
            if app.isDrums { pads } else {
                VStack(spacing: 4) { Text(Pitch.name(app.octave, flats: app.song.key.prefersFlats)).font(.caption.monospacedDigit()).foregroundStyle(.secondary); ControlGroup { Button("Octave Down", systemImage: "chevron.left") { app.octave = max(24, app.octave - 12) }; Button("Octave Up", systemImage: "chevron.right") { app.octave = min(84, app.octave + 12) } }.labelStyle(.iconOnly).controlSize(.small).fixedSize().help("Change octave (Z and X)") }.frame(width: 70)
                piano
            }
        }.padding(.horizontal, 12).padding(.vertical, 8).frame(height: 90).background(.bar)
    }
    private var pads: some View {
        HStack(spacing: 5) { ForEach(DrumKit.slots.prefix(18), id: \.0) { s in
            let on = app.sounding[s.0] != nil
            VStack(spacing: 3) { Text(Keys.padLabel(s.0)).font(.headline); Text(s.1).font(.caption2).lineLimit(1).minimumScaleFactor(0.7) }
                .frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(on ? Color.white : .primary).background(on ? AnyShapeStyle(Look.hue(app.track?.color ?? 0)) : AnyShapeStyle(.quaternary), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if pressed == nil { pressed = s.0; app.down(s.0, 0.85) } }.onEnded { _ in if let p = pressed { app.up(p) }; pressed = nil }).accessibilityLabel(s.1).accessibilityAddTraits(.isButton)
        } }
    }
    private var piano: some View {
        GeometryReader { g in
            let lo = 24, hi = 107, white = (lo...hi).filter { ![1, 3, 6, 8, 10].contains($0 % 12) }, w = g.size.width / CGFloat(white.count), h = g.size.height
            Canvas { c, _ in
                let tint = Look.hue(app.track?.color ?? 0)
                for (i, p) in white.enumerated() {
                    let r = CGRect(x: CGFloat(i) * w + 0.5, y: 0, width: w - 1, height: h), n = p - app.octave, path = Path(roundedRect: r, cornerRadii: .init(bottomLeading: 3, bottomTrailing: 3))
                    c.fill(path, with: .color(app.sounding[p] != nil ? tint : .white)); c.stroke(path, with: .color(.black.opacity(0.25)), lineWidth: 0.5)
                    if n >= 0, n < 18 { c.draw(Text(Keys.labels[n]).font(.system(size: 11, weight: .semibold)).foregroundColor(.black.opacity(0.65)), at: CGPoint(x: r.midX, y: h - 10)) } else if p % 12 == 0 { c.draw(Text(Pitch.name(p)).font(.system(size: 9)).foregroundColor(.black.opacity(0.4)), at: CGPoint(x: r.midX, y: h - 9)) }
                }
                for p in lo...hi where [1, 3, 6, 8, 10].contains(p % 12) {
                    let i = white.firstIndex { $0 > p }!, r = CGRect(x: CGFloat(i) * w - w * 0.32, y: 0, width: w * 0.64, height: h * 0.6), n = p - app.octave
                    c.fill(Path(roundedRect: r, cornerRadii: .init(bottomLeading: 2.5, bottomTrailing: 2.5)), with: .color(app.sounding[p] != nil ? tint : Color(white: 0.13)))
                    if n >= 0, n < 18 { c.draw(Text(Keys.labels[n]).font(.system(size: 10, weight: .semibold)).foregroundColor(.white.opacity(0.85)), at: CGPoint(x: r.midX, y: h * 0.6 - 9)) }
                }
            }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { d in
                let i = min(white.count - 1, max(0, Int(d.location.x / w))); var p = white[i]
                if d.location.y < h * 0.6 { let f = d.location.x / w - CGFloat(i); if f < 0.32, [1, 3, 6, 8, 10].contains((p - 1) % 12) { p -= 1 } else if f > 0.68, [1, 3, 6, 8, 10].contains((p + 1) % 12) { p += 1 } }
                if p != pressed { if let q = pressed { app.up(q) }; pressed = p; app.down(p, min(1, 0.45 + 0.55 * d.location.y / h)) }
            }.onEnded { _ in if let q = pressed { app.up(q) }; pressed = nil }).accessibilityLabel("Piano keyboard")
        }
    }
}

struct StartView: View {
    @Environment(AppModel.self) private var app
    @State private var picked: URL?
    var body: some View {
        let recent = app.recents()
        NavigationSplitView {
            List(selection: $picked) { SwiftUI.Section("Recent Songs") { ForEach(recent, id: \.self) { u in Label(u.deletingPathExtension().lastPathComponent, systemImage: "music.note.list").tag(u).contextMenu { Button("Open") { app.open(u) }; Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) } } } } }
                .overlay { if recent.isEmpty { ContentUnavailableView("No Songs Yet", systemImage: "music.note", description: Text("Songs you make appear here.")) } }.onChange(of: picked) { if let u = picked { app.open(u); picked = nil } }.navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("New Song").font(.largeTitle.bold())
                    HStack(spacing: 12) {
                        tile("Empty Song", "Start from nothing", "doc", .accentColor) { app.create(Starter.all[0]) }
                        tile("Record Piano or Keys", "Just play. It finds the key and chords", "pianokeys", .orange) { app.create(Starter.all[0]); app.addTrack(.instrument, preset: "Grand Piano"); app.record() }
                        tile("Make a Beat", "Drums playing right away", "circle.grid.2x2.fill", .purple) { app.create(Starter.all[0]); app.add(.drums) }
                        tile("Record Voice", "Sing or play into a microphone", "mic.fill", .pink) { app.create(Starter.all[0]); app.add(.voice) }
                    }
                    Text("Start from a Style").font(.title2.bold()).padding(.top, 4)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) { ForEach(Starter.all.dropFirst()) { s in Button { app.create(s); app.play(from: 0) } label: { VStack(alignment: .leading, spacing: 3) { Text(s.name).font(.headline); Text("\(Int(s.tempo)) bpm, \(s.key)").font(.callout).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(.quinary, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle()) }.buttonStyle(.plain) } }
                }.padding(28)
            }
        }.toolbar { ToolbarItemGroup { if app.isOpen { Button("Back to Song", systemImage: "chevron.backward") { app.showStart = false } }; Button("Open…", systemImage: "folder") { app.openPanel() } } }
    }
    private func tile(_ t: String, _ d: String, _ icon: String, _ c: Color, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { VStack(alignment: .leading, spacing: 8) { Image(systemName: icon).font(.title).foregroundStyle(c).frame(height: 30); Text(t).font(.headline); Text(d).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading); Spacer(minLength: 0) }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 118).padding(14).background(.quinary, in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle()) }.buttonStyle(.plain)
    }
}
