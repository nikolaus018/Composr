import SwiftUI
import UniformTypeIdentifiers
import ComposrCore
import ComposrEngine

struct RootView: View {
    @Environment(AppModel.self) private var app
    @State private var name = ""
    var body: some View {
        @Bindable var app = app
        Group {
            if app.isOpen, !app.showStart {
                VStack(spacing: 0) {
                    if let e = app.saveError { SaveWarning(why: e); Divider() }
                    if let o = app.assistant.offer { OfferBar(offer: o); Divider() }
                    if app.screen == .mix { MixView() } else { WorkView() }
                    if app.keysOpen, app.screen == .song, app.isPlayable { Divider(); KeyStrip().transition(.move(edge: .bottom)) }
                }.animation(.default, value: app.keysOpen).animation(.default, value: app.assistant.offer?.id).background(Look.desk).inspector(isPresented: Binding(get: { app.inspecting || app.assistant.open }, set: { if !$0 { app.inspecting = false; app.assistant.open = false } })) { Group { if app.assistant.open { AssistantPanel() } else { Inspector() } }.inspectorColumnWidth(min: 270, ideal: 310, max: 420) }.toolbar { MainToolbar() }
                    .navigationTitle(app.song.name).navigationSubtitle(app.history.head == "main" ? "" : app.history.head)
            } else { StartView().navigationTitle("Composr") }
        }
        .overlay { if app.palette { Palette() } }
        .overlay(alignment: .bottom) { if let n = app.notice { Notice(text: n).padding(.bottom, app.keysOpen ? 104 : 16) } }.animation(.default, value: app.notice)
        .alert("Rename Song", isPresented: $app.renaming) { TextField("Name", text: $name); Button("Rename") { app.rename(name) }; Button("Cancel", role: .cancel) {} }.onChange(of: app.renaming) { if app.renaming { name = app.song.name } }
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
    @State private var settings = false
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .principal) {
            Button("Go to Beginning", systemImage: "backward.end.fill") { app.rewind() }.help("Go to the beginning (Return)")
            Button(app.playing ? "Stop" : "Play", systemImage: app.playing ? "stop.fill" : "play.fill") { app.togglePlay() }.help("Play or stop (Space)")
            Button(app.recording != nil ? "Finish Recording" : "Record", systemImage: app.recording != nil ? "record.circle.fill" : "record.circle") { app.record() }.foregroundStyle(.red).help("Record on the selected part (⌘R)")
            if app.song.arrangement.count > 1 { Toggle("Repeat This Section", systemImage: "repeat", isOn: Binding(get: { app.loopSection }, set: { _ in app.toggleLoop() })).help(app.loopSection ? "Repeating this section. Click to play the whole song." : "Playing the whole song. Click to repeat one section.") }
        }
        ToolbarItem(placement: .principal) {
            Button { settings.toggle() } label: { HStack(spacing: 10) { Position(); Text("\(String(format: "%g", app.song.tempo)) bpm").foregroundStyle(.secondary).monospacedDigit(); Text(app.song.key.name).foregroundStyle(.secondary) }.padding(.horizontal, 6) }.help("Tempo, key and time signature").popover(isPresented: $settings, arrowEdge: .bottom) { SongSettings().frame(width: 320) }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle("Claude", systemImage: "sparkles", isOn: Bindable(app.assistant).open).symbolEffect(.pulse, isActive: app.assistant.working != nil || app.assistant.chat.busy).help("Ask Claude for help, and see what it did (⌘J)")
            Toggle("Mixer", systemImage: "slider.vertical.3", isOn: Binding(get: { app.screen == .mix }, set: { app.screen = $0 ? .mix : .song })).help(app.screen == .mix ? "Back to the song (⌘1)" : "Mixer (⌘2)")
            Toggle("Settings", systemImage: "sidebar.trailing", isOn: Binding(get: { app.inspecting && !app.assistant.open }, set: { app.inspecting = $0; app.assistant.open = false })).help("Fine-tune the selected part (⌥⌘I)")
            Button("Export", systemImage: "square.and.arrow.up") { app.exporting = true }.help("Export your song (⌘E)")
        }
    }
}
struct Position: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let _ = app.moves
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !app.playing && app.recording == nil)) { _ in
            let b = app.engine.beat(), bar = app.song.barLength, neg = b < -0.001, x = max(0, b + 0.003), k = Int(x / bar), q = Int(x.truncatingRemainder(dividingBy: bar))
            Text(neg ? "\(Int((-b).rounded(.up)))…" : "\(k + 1).\(q + 1)").font(.headline.monospacedDigit()).foregroundStyle(app.recording != nil || neg ? Color.red : .primary).frame(width: 44).accessibilityLabel(neg ? "Counting in" : "Bar \(k + 1), beat \(q + 1)")
        }
    }
}
struct SongSettings: View {
    @Environment(AppModel.self) private var app
    @State private var taps: [Date] = []
    var body: some View {
        Form {
            LabeledContent("Tempo") { HStack { Field(value: String(format: "%g", app.song.tempo), width: 64) { t in guard let v = Double(t.replacingOccurrences(of: ",", with: ".")), (20...300).contains(v) else { return false }; app.edit("tempo") { $0.tempo = v }; return true }; Stepper("Tempo", value: Binding(get: { app.song.tempo }, set: { v in app.edit("tempo") { $0.tempo = min(300, max(20, v)) } }), step: 1).labelsHidden() } }
            Toggle("Metronome", isOn: Bindable(app).metronome); Toggle("Count In Before Recording", isOn: Bindable(app).countIn)
            LabeledContent("Tap Tempo") { Button("Tap") { let n = Date(); taps = taps.filter { n.timeIntervalSince($0) < 3 } + [n]; if taps.count >= 4 { let v = 60 * Double(taps.count - 1) / n.timeIntervalSince(taps[0]); app.edit("tempo") { $0.tempo = min(300, max(20, v.rounded())) } } } }
            Picker("Key", selection: Binding(get: { app.song.key.tonic }, set: { t in app.edit { $0.key = Key(t, $0.key.scale) } })) { ForEach(0..<12, id: \.self) { Text(Pitch.className($0, flats: [1, 3, 8, 10].contains($0))).tag($0) } }
            Picker("Scale", selection: Binding(get: { app.song.key.scale }, set: { s in app.edit { $0.key = Key($0.key.tonic, s) } })) { ForEach(Scale.allCases, id: \.self) { Text($0.title.capitalized).tag($0) } }
            LabeledContent("Not Sure?") { Button("Find the Key") { app.findKey() } }.help("Works out the key from the notes in your song")
            LabeledContent("Transpose Song") { HStack { Button("Down", systemImage: "minus") { app.transposeSong(-1) }.labelStyle(.iconOnly); Button("Up", systemImage: "plus") { app.transposeSong(1) }.labelStyle(.iconOnly) } }
            Picker("Time Signature", selection: Binding(get: { "\(app.song.meterTop)/\(app.song.meterBottom)" }, set: { v in let p = v.split(separator: "/").compactMap { Int($0) }; app.edit { $0.meterTop = p[0]; $0.meterBottom = p[1] } })) { ForEach(["4/4", "3/4", "2/4", "5/4", "7/4", "6/8", "7/8", "9/8", "12/8"], id: \.self) { Text($0).tag($0) } }
        }.formStyle(.grouped)
    }
}

/// The song on top, the selected part below.
struct WorkView: View {
    @Environment(AppModel.self) private var app
    @State private var dragged: CGFloat?
    @State private var from: CGFloat?
    var body: some View {
        if app.song.tracks.allSatisfy({ $0.kind == .bus || $0.kind == .master }) { FirstPart() } else {
            GeometryReader { g in
                // The song takes the room it needs and the part gets the rest, until you drag the divider.
                let n = CGFloat(app.song.tracks.filter { $0.kind != .bus && $0.kind != .master }.count), chords: CGFloat = app.showChords || app.song.sections.contains { !$0.chords.isEmpty } ? 30 : 0
                let fit = min(52 + chords + n * 50 + 44, g.size.height * 0.52), top = min(max(110, dragged ?? fit), max(110, g.size.height - 200))
                VStack(spacing: 0) {
                    SongCanvas().frame(height: top)
                    Divider().overlay { Color.clear.frame(height: 9).contentShape(Rectangle()).pointerStyle(.rowResize).gesture(DragGesture(coordinateSpace: .global).onChanged { d in if from == nil { from = top }; dragged = from! + d.translation.height }.onEnded { _ in from = nil }) }
                    Editor().frame(maxHeight: .infinity)
                }
            }
        }
    }
}
struct FirstPart: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(spacing: 22) {
            Text("What should play first?").font(.title2.weight(.semibold))
            HStack(spacing: 14) { ForEach([Add.drums, .bass, .chords, .melody, .voice], id: \.self) { a in Button { app.add(a) } label: { VStack(spacing: 8) { Image(systemName: a.icon).font(.title2).frame(height: 24); Text(a == .voice ? "Voice" : a.rawValue) }.frame(width: 84, height: 64) }.buttonStyle(.bordered) } }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
extension Add { var icon: String { switch self { case .drums: "circle.grid.2x2.fill"; case .bass: "guitars.fill"; case .chords: "pianokeys"; case .melody: "music.note"; case .arp: "chart.bar.fill"; case .pad: "cloud.fill"; case .voice: "mic.fill" } } }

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

/// New songs on the left, yours on the right.
struct StartView: View {
    @Environment(AppModel.self) private var app
    @State private var about: [URL: String] = [:]
    @State private var picked: URL?
    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("New Song").font(.title2.weight(.semibold))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 14)], spacing: 14) {
                            tile("Make a Beat", "circle.grid.2x2.fill", .purple) { app.create(Starter.all[0]) { app.add(.drums) } }
                            tile("Play Piano", "pianokeys", .orange) { app.create(Starter.all[0]) { app.addTrack(.instrument, preset: "Grand Piano") } }
                            tile("Record Voice", "mic.fill", .pink) { app.create(Starter.all[0]) { app.add(.voice) } }
                            tile("Empty Song", "plus", .secondary) { app.create(Starter.all[0]) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) { Text("Start from a Style").font(.title2.weight(.semibold)); Text("A finished loop to make your own. It plays as soon as you click.").foregroundStyle(.secondary) }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 10)], spacing: 10) { ForEach(Starter.all.dropFirst().map { $0 }) { s in
                            Button { app.create(s); app.play(from: 0) } label: { VStack(alignment: .leading, spacing: 2) { Text(s.name).fontWeight(.medium).lineLimit(1); Text("\(Int(s.tempo)) bpm, \(s.key)").font(.caption).foregroundStyle(.secondary).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 9).background(.quinary, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle()) }.buttonStyle(Plain())
                        } }
                    }
                }.padding(28).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
            }
            Divider()
            VStack(spacing: 0) {
                HStack { Text("Your Songs").font(.headline); Spacer(); Button("Open…") { app.openPanel() } }.padding(.horizontal, 16).frame(height: 48)
                Divider()
                if app.recents.isEmpty { ContentUnavailableView("No Songs Yet", systemImage: "music.note.list", description: Text("Songs are saved by themselves in Music, in the Composr folder.")).frame(maxHeight: .infinity) } else {
                    List(app.recents, id: \.self, selection: $picked) { u in
                        VStack(alignment: .leading, spacing: 2) { Text(u.deletingPathExtension().lastPathComponent).lineLimit(1); Text(about[u] ?? " ").font(.caption).foregroundStyle(.secondary).lineLimit(1) }.padding(.vertical, 3).tag(u)
                    }.listStyle(.inset).contextMenu(forSelectionType: URL.self) { s in
                        if let u = s.first { Button("Open") { app.open(u) }; Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }; Divider(); Button("Move to Trash", role: .destructive) { app.trash(u) } }
                    } primaryAction: { s in if let u = s.first { app.open(u) } }
                    Text("Double-click to open").font(.caption).foregroundStyle(.secondary).padding(8)
                }
            }.frame(width: 280).background(Look.panel)
        }.background(Look.desk).toolbar { if app.isOpen { ToolbarItem(placement: .navigation) { Button("Back to Song", systemImage: "chevron.backward") { app.showStart = false } } } }
            .task(id: app.recents) { let l = app.recents; about = await Task.detached { SongNote.read(l) }.value }
    }
    private func tile(_ t: String, _ icon: String, _ c: Color, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { VStack(spacing: 10) { Image(systemName: icon).font(.system(size: 28)).foregroundStyle(c).frame(height: 34); Text(t).fontWeight(.medium) }.frame(maxWidth: .infinity).frame(height: 104).background(.quinary, in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle()) }.buttonStyle(Plain())
    }
}
/// The line under a song's name: when it was last worked on, tempo and key.
enum SongNote {
    private struct Brief: Decodable { var tempo: Double, key: Key }
    static func read(_ l: [URL]) -> [URL: String] {
        var o: [URL: String] = [:]
        for u in l.prefix(200) {
            let f = u.appendingPathComponent("song.json"), d = ((try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date).map { $0.formatted(.relative(presentation: .named)) } ?? ""
            let b = (try? Data(contentsOf: f)).flatMap { try? JSONDecoder().decode(Brief.self, from: $0) }; o[u] = [b.map { "\(String(format: "%g", $0.tempo)) bpm, \($0.key.name)" }, d].compactMap { $0 }.joined(separator: " · ")
        }
        return o
    }
}
