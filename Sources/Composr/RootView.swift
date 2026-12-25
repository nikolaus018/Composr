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
                NavigationSplitView(columnVisibility: Binding(get: { app.browsing ? .all : .detailOnly }, set: { v in let on = v != .detailOnly; if on != app.browsing { app.browsing = on } })) {
                    BrowserView().navigationSplitViewColumnWidth(min: 190, ideal: 216, max: 320)
                } detail: {
                    Steady(width: 420) { VStack(spacing: 0) {
                        if let e = app.saveError { SaveWarning(why: e); Divider() }
                        if let o = app.assistant.offer, !app.assistant.open { OfferBar(offer: o); Divider() }
                        if app.screen == .mix { MixView() } else { WorkView() }
                        if app.keysOpen, app.screen == .song, app.isPlayable { Divider(); KeyStrip().transition(.move(edge: .bottom)) }
                    } }.animation(.default, value: app.keysOpen).animation(.default, value: app.assistant.offer?.id).background(Look.desk)
                }.inspector(isPresented: $app.panelOpen) { SidePanel().inspectorColumnWidth(min: 280, ideal: 320, max: 440) }
                    .toolbar { MainToolbar() }.navigationTitle(Binding(get: { app.head.name }, set: { app.rename($0) })).navigationSubtitle(app.history.head == "main" ? "" : app.history.head)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { app.room = $0 }
            } else { StartView().navigationTitle("Composr") }
        }
        .overlay(alignment: .bottom) { if let n = app.notice { Notice(text: n).padding(.bottom, app.keysOpen ? 104 : 16) } }.animation(.default, value: app.notice)
        .alert("Rename Song", isPresented: $app.renaming) { TextField("Name", text: $name); Button("Rename") { app.rename(name) }; Button("Cancel", role: .cancel) {} }.onChange(of: app.renaming) { if app.renaming { name = app.song.name } }
        .alert("Move \u{201C}\(app.trashing?.deletingPathExtension().lastPathComponent ?? "")\u{201D} to the Trash?", isPresented: Binding(get: { app.trashing != nil }, set: { if !$0 { app.trashing = nil } })) { Button("Move to Trash", role: .destructive) { if let u = app.trashing { app.trash(u) } }; Button("Cancel", role: .cancel) {} }
        .sheet(isPresented: $app.exporting) { ExportView().environment(app) }
        .sheet(isPresented: $app.referencing) { ReferenceView().environment(app) }
        .sheet(isPresented: $app.versions) { VersionsView().environment(app).frame(width: 900, height: 520) }
        .alert("Move a knob or press a button on your controller", isPresented: Binding(get: { app.learn != nil }, set: { if !$0 { app.learn = nil } })) { Button("Cancel", role: .cancel) { app.learn = nil } } message: { Text("Composr will use it for this control from now on.") }
        .onDrop(of: [.fileURL], isTargeted: nil) { items in for i in items { _ = i.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in if Folders.isSong(u) { app.open(u) } else if app.isOpen, !app.showStart { app.importAudio(u) } else { app.newSong(named: u.deletingPathExtension().lastPathComponent) { app.importAudio(u) } } } } } }; return true }
    }
}
/// A brief message that doesn't interrupt, on the system's material.
struct Notice: View {
    @Environment(AppModel.self) private var app
    var text: String
    var body: some View {
        HStack(spacing: 10) { Text(text).font(.callout).fixedSize(horizontal: false, vertical: true); Button("Dismiss", systemImage: "xmark") { app.notice = nil }.labelStyle(.iconOnly).buttonStyle(.borderless) }.padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: 560).fixedSize(horizontal: true, vertical: false).background(.regularMaterial, in: Capsule()).overlay { Capsule().strokeBorder(Look.line) }.shadow(color: .black.opacity(0.14), radius: 8, y: 2).transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: text) { try? await Task.sleep(for: .seconds(7)); if app.notice == text { app.notice = nil } }.accessibilityAddTraits(.updatesFrequently)
    }
}

/// Fills the space it's given and never asks for more. Without this, text squeezed for a moment while a panel slides could push the whole window apart.
struct Steady<C: View>: View {
    var width: CGFloat = 0; @ViewBuilder var content: C
    var body: some View { GeometryReader { g in content.frame(width: max(width, g.size.width), height: g.size.height, alignment: .top).frame(width: g.size.width, height: g.size.height, alignment: .topLeading).clipped() } }
}
/// By itself SwiftUI makes a small window wider when a sidebar opens. Here the sidebar takes its room from the song, and the window stays as you left it.
@MainActor final class WindowHold {
    static let shared = WindowHold(); private var limit: NSLayoutConstraint?, job: Task<Void, Never>?
    func hold() {
        guard let c = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true })?.contentView, c.bounds.width > 0 else { return }
        if limit == nil { let l = c.widthAnchor.constraint(lessThanOrEqualToConstant: c.bounds.width); l.isActive = true; limit = l }
        job?.cancel(); job = Task { try? await Task.sleep(for: .seconds(0.7)); if !Task.isCancelled { limit?.isActive = false; limit = nil } }
    }
}
/// Claude, the lyrics and the channel's settings, in the place where Mac apps keep what belongs to the document.
struct SidePanel: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var app = app
        Steady(width: 280) {
            VStack(spacing: 0) {
                Picker("Panel", selection: $app.panel) { ForEach(AppModel.Panel.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 14).padding(.vertical, 10)
                Group { switch app.panel { case .claude: AssistantPanel(); case .lyrics: LyricsPanel(); case .channel: Inspector() } }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct MainToolbar: ToolbarContent {
    @Environment(AppModel.self) private var app
    @State private var settings = false
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .principal) {
            Button("Go to Beginning", systemImage: "backward.end.fill") { app.rewind() }.help("Go to the beginning (Return)")
            Button(app.playing ? "Stop" : "Play", systemImage: app.playing ? "stop.fill" : "play.fill") { app.togglePlay() }.help("Play or stop (Space)")
            Button(app.recording != nil ? "Finish Recording" : "Record", systemImage: app.recording != nil ? "record.circle.fill" : "record.circle") { app.record() }.foregroundStyle(.red).help("Record on the selected channel (⌘R)")
            Toggle("Loop", systemImage: "repeat", isOn: Binding(get: { app.loopRange != nil }, set: { _ in app.toggleCycle() })).help("Loop part of the song (⇧⌘L). Drag across the bar numbers to choose which.")
        }
        ToolbarItemGroup(placement: .principal) {
            Toggle("Pattern", isOn: Binding(get: { app.loopSection }, set: { if $0, !app.loopSection { app.toggleLoop() } })).help("Play the open pattern on repeat (⌘L)")
            Toggle("Song", isOn: Binding(get: { !app.loopSection }, set: { if $0, app.loopSection { app.toggleLoop() } })).help("Play the whole playlist (⌘L)")
        }
        ToolbarItem(placement: .principal) {
            Button { settings.toggle() } label: { HStack(spacing: 10) { Position(); Text("\(String(format: "%g", app.head.tempo)) bpm").foregroundStyle(.secondary).monospacedDigit(); if !app.compact { Text(app.head.key.name).foregroundStyle(.secondary) } }.padding(.horizontal, 6) }.help("Tempo, metronome, key and time signature").popover(isPresented: $settings, arrowEdge: .bottom) { SongSettings { settings = false }.frame(width: 320) }
        }
        // In a small window these two are in the tempo popover only.
        if !app.compact { ToolbarItemGroup(placement: .principal) {
            Toggle("Metronome", systemImage: "metronome", isOn: Bindable(app).metronome).help("Metronome (⇧⌘M)")
            Toggle(isOn: Bindable(app).countIn) { Text("1234").font(.caption.weight(.semibold).monospacedDigit()) }.help("Count-in: one bar of clicks before recording").accessibilityLabel("Count-In")
        } }
        ToolbarItem(placement: .primaryAction) { Toggle("Mixer", systemImage: "slider.vertical.3", isOn: Binding(get: { app.screen == .mix }, set: { app.screen = $0 ? .mix : .song })).help(app.screen == .mix ? "Back to the song (⌘3)" : "Mixer (⌘3)") }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) { Button("Export", systemImage: "square.and.arrow.up") { app.exporting = true }.help("Export your song (⌘E)") }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) { Button(app.panelOpen ? "Hide Panel" : "Show Panel", systemImage: "sidebar.trailing") { app.panelOpen.toggle() }.symbolEffect(.pulse, isActive: !app.panelOpen && (app.assistant.working != nil || app.assistant.chat.busy)).help(app.panelOpen ? "Hide Claude, lyrics and channel settings (⌥⌘I)" : "Show Claude, lyrics and channel settings (⌥⌘I)") }
    }
}
struct Position: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let _ = app.moves
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !app.playing && app.recording == nil)) { _ in
            let b = app.engine.beat(), bar = app.head.bar, neg = b < -0.001, x = max(0, b + 0.003), k = Int(x / bar), q = Int(x.truncatingRemainder(dividingBy: bar))
            Text(neg ? "\(Int((-b).rounded(.up)))…" : "\(k + 1).\(q + 1)").font(.headline.monospacedDigit()).foregroundStyle(app.recording != nil || neg ? Color.red : .primary).frame(width: 44).accessibilityLabel(neg ? "Counting in" : "Bar \(k + 1), beat \(q + 1)")
        }
    }
}
struct SongSettings: View {
    @Environment(AppModel.self) private var app
    /// Return after typing the tempo is all it takes, so that closes the popover.
    var close: (() -> Void)? = nil
    @State private var taps: [Date] = []
    var body: some View {
        Form {
            LabeledContent("Tempo") { HStack { Field(value: String(format: "%g", app.song.tempo), width: 64, first: true, done: close) { t in guard let v = number(t), (20...300).contains(v) else { return false }; app.edit("tempo") { $0.tempo = v }; return true }; Stepper("Tempo", value: Binding(get: { app.song.tempo }, set: { v in app.edit("tempo") { $0.tempo = min(300, max(20, v)) } }), step: 1).labelsHidden() } }
            Toggle("Metronome", isOn: Bindable(app).metronome); Toggle("Count-In Before Recording", isOn: Bindable(app).countIn)
            LabeledContent("Tap Tempo") { Button("Tap") { let n = Date(); taps = taps.filter { n.timeIntervalSince($0) < 3 } + [n]; if taps.count >= 4 { let v = 60 * Double(taps.count - 1) / n.timeIntervalSince(taps[0]); app.edit("tempo") { $0.tempo = min(300, max(20, v.rounded())) } } } }
            Picker("Key", selection: Binding(get: { app.song.key.tonic }, set: { t in app.edit { $0.key = Key(t, $0.key.scale) } })) { ForEach(0..<12, id: \.self) { Text(Pitch.className($0, flats: [1, 3, 8, 10].contains($0))).tag($0) } }
            Picker("Scale", selection: Binding(get: { app.song.key.scale }, set: { s in app.edit { $0.key = Key($0.key.tonic, s) } })) { ForEach(Scale.allCases, id: \.self) { Text($0.title.capitalized).tag($0) } }
            LabeledContent("From Your Notes") { Button("Detect Key") { app.findKey() } }.help("Works out the key from the notes in your song")
            LabeledContent("Transpose Song") { HStack { ForEach([("Down", "minus", -1), ("Up", "plus", 1)], id: \.0) { n, i, d in Button { app.transposeSong(d) } label: { Image(systemName: i).frame(width: 12, height: 12) }.accessibilityLabel("Transpose \(n)") } } }
            Picker("Time Signature", selection: Binding(get: { "\(app.song.meterTop)/\(app.song.meterBottom)" }, set: { v in let p = v.split(separator: "/").compactMap { Int($0) }; app.edit(label: "Change Time Signature") { $0.setMeter(p[0], p[1]) } })) { ForEach(["4/4", "3/4", "2/4", "5/4", "7/4", "6/8", "7/8", "9/8", "12/8"], id: \.self) { Text($0).tag($0) } }
        }.formStyle(.grouped)
    }
}

/// The playlist on top, and the open pattern below it.
struct WorkView: View {
    @Environment(AppModel.self) private var app
    @State private var dragged: CGFloat?
    @State private var from: CGFloat?
    var body: some View {
        GeometryReader { g in
            let top = min(max(130, dragged ?? g.size.height * 0.42), max(130, g.size.height - 210))
            VStack(spacing: 0) {
                PlaylistView().frame(height: top)
                Divider().overlay { Color.clear.frame(height: 9).contentShape(Rectangle()).pointerStyle(.rowResize).gesture(DragGesture(coordinateSpace: .global).onChanged { d in if from == nil { from = top }; dragged = from! + d.translation.height }.onEnded { _ in from = nil }) }
                Editor().frame(maxHeight: .infinity)
            }
        }
    }
}

/// Keys on screen, lettered to match the computer keyboard. Turns into pads for drums.
struct KeyStrip: View {
    @Environment(AppModel.self) private var app
    @State private var pressed: Int?
    var body: some View {
        HStack(spacing: 12) {
            if app.isDrums { pads } else {
                VStack(spacing: 4) { Text(Pitch.name(app.octave, flats: app.song.key.prefersFlats)).font(.caption.monospacedDigit()).foregroundStyle(.secondary); ControlGroup { Button("Octave Down", systemImage: "chevron.left") { app.octave = max(24, app.octave - 12) }; Button("Octave Up", systemImage: "chevron.right") { app.octave = min(84, app.octave + 12) } }.labelStyle(.iconOnly).controlSize(.small).fixedSize().help("Change octave (\(Keys.octaveKeys.down) and \(Keys.octaveKeys.up))") }.frame(width: 70)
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

/// Start with nothing, or go on with something of yours.
struct StartView: View {
    @Environment(AppModel.self) private var app
    @State private var about: [URL: String] = [:]
    @State private var picked: URL?
    @State private var renaming: URL?
    @State private var name = ""
    @State private var query = ""
    var body: some View {
        let songs = query.isEmpty ? app.recents : app.recents.filter { $0.deletingPathExtension().lastPathComponent.localizedCaseInsensitiveContains(query) }
        HStack(spacing: 0) {
            VStack(spacing: 26) {
                VStack(spacing: 6) { Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84); Text("Composr").font(.largeTitle.weight(.semibold)) }
                VStack(spacing: 10) {
                    Button { app.newSong() } label: { Label("New Beat", systemImage: "circle.grid.2x2.fill").frame(width: 220) }.buttonStyle(.borderedProminent).keyboardShortcut(picked == nil ? .defaultAction : nil)
                    Button { app.newSong { app.addTrack(.instrument, preset: "Grand Piano"); app.pane = .roll } } label: { Label("Play an Instrument", systemImage: "pianokeys").frame(width: 220) }
                    Button { app.newSong { app.addVoice(); app.pane = .roll } } label: { Label("Record Your Voice", systemImage: "mic.fill").frame(width: 220) }
                    Button { app.openPanel() } label: { Label("Open…", systemImage: "folder").frame(width: 220) }
                }.controlSize(.extraLarge)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            VStack(spacing: 0) {
                HStack { Text("Your Songs").font(.headline).fixedSize(); if app.recents.count > 6 { TextField("Search", text: $query).textFieldStyle(.roundedBorder).onExitCommand { query = "" } } else { Spacer() } }.padding(.horizontal, 16).frame(height: 44); Divider()
                if !app.recentsRead { ProgressView().controlSize(.small).frame(maxHeight: .infinity) } else if app.recents.isEmpty { ContentUnavailableView("No Songs Yet", systemImage: "music.note.list", description: Text("Your songs are saved automatically, in the Composr folder in Music.")).frame(maxHeight: .infinity) } else {
                    List(songs, id: \.self, selection: $picked) { u in
                        VStack(alignment: .leading, spacing: 2) { Text(u.deletingPathExtension().lastPathComponent).lineLimit(1); Text(about[u] ?? " ").font(.caption).foregroundStyle(.secondary).lineLimit(1) }.padding(.vertical, 3).tag(u)
                    }.listStyle(.inset).scrollContentBackground(.hidden).contextMenu(forSelectionType: URL.self) { s in
                        if let u = s.first { Button("Open") { app.open(u) }; Button("Rename…") { name = u.deletingPathExtension().lastPathComponent; renaming = u }; Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }; Divider(); Button("Move to Trash", role: .destructive) { app.trash(u) } }
                    } primaryAction: { s in if let u = s.first { app.open(u) } }
                }
            }.frame(width: 300).background(Look.panel)
        }.background(Look.desk).toolbar { if app.isOpen { ToolbarItem(placement: .navigation) { Button("Back to Song", systemImage: "chevron.backward") { app.showStart = false } } } }
            .alert("Rename Song", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) { TextField("Name", text: $name); Button("Rename") { if let u = renaming { app.rename(file: u, to: name) } }; Button("Cancel", role: .cancel) {} }
            .task(id: app.recents) { let l = app.recents; about = await Task.detached { SongNote.read(l) }.value }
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
