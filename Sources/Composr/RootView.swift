import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var name = ""
    var body: some View {
        @Bindable var app = app
        let _ = app.settled
        Group {
            if app.isOpen, !app.showStart {
                NavigationSplitView(
                    columnVisibility: Binding(
                        get: { app.browsing ? .all : .detailOnly },
                        set: { v in
                            let on = v != .detailOnly
                            if on != app.browsing { app.toggleBrowser() }
                        })
                ) {
                    BrowserView().onGeometryChange(for: CGFloat.self) {
                        $0.size.width
                    } action: {
                        if app.browsing, (190...320).contains($0) { app.browserWidth = $0 }
                    }.navigationSplitViewColumnWidth(min: 190, ideal: 216, max: 320)  // last, or macOS doesn't hear of it
                } detail: {
                    HStack(spacing: 0) {
                        Steady(width: 420) {
                            VStack(spacing: 0) {
                                if let e = app.saveError {
                                    SaveWarning(why: e)
                                    Divider()
                                }
                                if let o = app.assistant.offer, !app.assistant.open {
                                    OfferBar(offer: o)
                                    Divider()
                                }
                                Group { if app.screen == .mix { MixView() } else { WorkView() } }.notices()
                                if app.keysOpen, app.screen == .song, app.isPlayable {
                                    Divider()
                                    KeyStrip().transition(Look.still ? .opacity : .move(edge: .bottom))
                                }
                            }
                        }.animation(.default, value: app.keysOpen).animation(.default, value: app.assistant.offer?.id)
                        SideColumn(
                            name: "Lyrics", open: app.lyricsOpen, width: app.columns.lyrics, pull: { app.pull(claude: false, to: $0) }
                        ) { LyricsPanel() }
                        SideColumn(
                            name: "Claude", open: app.claudeOpen, width: app.columns.claude, pull: { app.pull(claude: true, to: $0) }
                        ) { AssistantPanel() }
                    }.background(Look.desk)
                }.inspector(isPresented: Binding(get: { app.panelOpen }, set: { app.inspector($0) })) {
                    Steady(width: 280) { TrackPanel() }.onGeometryChange(for: CGFloat.self) {
                        $0.size.width
                    } action: {
                        if app.panelOpen, (280...440).contains($0) { app.inspectorWidth = $0 }
                    }.inspectorColumnWidth(min: 280, ideal: 320, max: 440)
                }
                .toolbar { MainToolbar() }.navigationTitle(Binding(get: { app.head.name }, set: { app.rename($0) })).navigationSubtitle(
                    app.history.head == "main" ? "" : app.history.head
                )
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.width
                } action: {
                    // While a sidebar slides, this is narrower than the window for a moment. Panels went by it once, and closed and opened each other in the middle of it until the app quit.
                    let w = WindowHold.window?.contentView?.bounds.width ?? $0
                    if w > 0, w != app.room { app.room = w }
                }
            } else {
                Steady { StartView().notices() }
            }
        }
        .alert(
            app.naming?.title ?? "", isPresented: Binding(get: { app.naming != nil }, set: { if !$0 { app.naming = nil } }),
            presenting: app.naming
        ) { n in
            TextField("Name", text: $app.named)
            Button("Save") {
                let t = app.named.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty {
                    if n.taken?(t) == true { DispatchQueue.main.async { app.replacing = (t, { n.keep(t) }) } } else { n.keep(t) }
                }
                app.named = ""
            }
            Button("Cancel", role: .cancel) {
                n.drop?()
                app.named = ""
            }
        } message: { n in
            Text(n.ask)
        }
        .alert(
            "\u{201C}\(app.replacing?.name ?? "")\u{201D} already exists. Replace it?",
            isPresented: Binding(get: { app.replacing != nil }, set: { if !$0 { app.replacing = nil } }), presenting: app.replacing
        ) { r in
            Button("Replace", role: .destructive) { r.go() }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("What was saved under this name is lost.")
        }
        .alert("Rename Song", isPresented: $app.renaming) {
            TextField("Name", text: $name)
            Button("Rename") { app.rename(name) }
            Button("Cancel", role: .cancel) {}
        }.onChange(of: app.renaming) { if app.renaming { name = app.song.name } }
        .alert(
            "Move \u{201C}\(app.trashing?.deletingPathExtension().lastPathComponent ?? "")\u{201D} to the Trash?",
            isPresented: Binding(get: { app.trashing != nil }, set: { if !$0 { app.trashing = nil } })
        ) {
            Button("Move to Trash", role: .destructive) { if let u = app.trashing { app.trash(u) } }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $app.repeating) { RepeatSheet().environment(app) }
        .sheet(isPresented: $app.checking) { CheckView().environment(app) }
        .sheet(isPresented: $app.bringing) { BringTracksView().environment(app) }
        .confirmationDialog(
            "Move \(AppModel.size(app.cleaning ?? 0)) of unused recordings to the Trash?",
            isPresented: Binding(get: { app.cleaning != nil }, set: { if !$0 { app.cleaning = nil } })
        ) {
            Button("Move to Trash", role: .destructive) { app.cleanUp() }
        } message: {
            Text("Neither the song nor any of its versions uses them. Undo steps from before stay whole too.")
        }
        .onChange(of: app.watching) { if app.watching { openWindow(id: "movie") } else { dismissWindow(id: "movie") } }
        .onChange(of: app.scoring) { if app.scoring { openWindow(id: "score") } else { dismissWindow(id: "score") } }
        .sheet(isPresented: $app.listingAudio) { SongAudioView().environment(app) }
        .sheet(isPresented: $app.jotting) { SongNotes().environment(app) }
        .sheet(isPresented: $app.exporting) { ExportView().environment(app) }
        .sheet(isPresented: $app.referencing) { ReferenceView(app.referenced).environment(app) }
        .sheet(isPresented: $app.versions) { VersionsView().environment(app).frame(width: 900, height: 520) }
        .alert(
            "Move a knob or press a button on your controller",
            isPresented: Binding(get: { app.learn != nil }, set: { if !$0 { app.learn = nil } })
        ) {
            Button("Cancel", role: .cancel) { app.learn = nil }
        } message: {
            Text("Composr will use it for this control from now on.")
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { items in
            for i in items {
                _ = i.loadObject(ofClass: URL.self) { u, _ in
                    if let u {
                        Task { @MainActor in
                            if Folders.isSong(u) {
                                app.open(u)
                            } else if app.isOpen, !app.showStart {
                                app.importAudio(u)
                            } else {
                                app.newSong(named: u.deletingPathExtension().lastPathComponent) { app.importAudio(u) }
                            }
                        }
                    }
                }
            }
            return true
        }
    }
}
extension View {
    /// Messages lie over the lower edge of what's worked on, like the status bar of the Finder. At the top they covered the bar numbers and Add Track, for as long as a long task took.
    /// They lie over it instead of taking room of their own, so nothing moves away under the pointer. Only the message itself is animated: when one came along with a song that was just being opened, an animation around everything made AppKit measure the window in circles until it gave up.
    func notices() -> some View { overlay(alignment: .bottom) { Notices() } }
}
private struct Notices: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(spacing: 0) {
            if let w = app.finishing { Underway(text: w).transition(.opacity) }
            if let n = app.notice { Notice(text: n).transition(.opacity) }
        }.animation(.default, value: app.notice).animation(.default, value: app.finishing == nil)
    }
}
/// Something slow that goes on in the background: what it is, how far it got, and a way to stop it.
private struct Underway: View {
    @Environment(AppModel.self) private var app
    var text: String
    var body: some View {
        HStack(spacing: 10) {
            if app.finished == nil { ProgressView().controlSize(.small) }
            Text(text).font(.callout).lineLimit(1)
            if let v = app.finished {
                ProgressView(value: v).progressViewStyle(.linear).frame(maxWidth: 260)
                Text("\(Int(v * 100))%").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let stop = app.stopFinishing { Button("Stop", action: stop) }
        }.controlSize(.small).padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: .infinity).background(
            Color(nsColor: .windowBackgroundColor)
        ).overlay(alignment: .top) { VStack(spacing: 0) { Divider() } }.accessibilityElement(children: .contain)
            .accessibilityAddTraits(.updatesFrequently)
    }
}
/// A brief message that doesn't interrupt.
struct Notice: View {
    @Environment(AppModel.self) private var app
    var text: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle").foregroundStyle(.secondary)
            Text(curled(text)).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !app.trashed.isEmpty, text.hasSuffix("in the Trash.") {
                Button("Undo") { app.putBack() }
            }
            Button("Dismiss", systemImage: "xmark") { app.notice = nil }.labelStyle(.iconOnly).buttonStyle(.borderless)
        }.controlSize(.small).padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: .infinity).background(
            Color(nsColor: .windowBackgroundColor)
        ).overlay(
            alignment: .top
        ) {
            VStack(spacing: 0) { Divider() }
        }.task(id: text) {
            try? await Task.sleep(for: .seconds(7))
            if app.notice == text { app.notice = nil }
        }.accessibilityElement(children: .contain).onChange(of: text, initial: true) {
            AccessibilityNotification.Announcement(text).post()
        }
    }
}

/// Fills the space it's given and never asks for more. Without this, text squeezed for a moment while a panel slides could push the whole window apart.
struct Steady<C: View>: View {
    var width: CGFloat = 0
    @ViewBuilder var content: C
    var body: some View {
        GeometryReader { g in
            content.frame(width: max(width, g.size.width), height: g.size.height, alignment: .top).frame(
                width: g.size.width, height: g.size.height, alignment: .topLeading
            ).clipped()
        }
    }
}
/// By itself SwiftUI makes a small window wider when a sidebar opens. Here the sidebar takes its room from the song, and the window stays as you left it.
@MainActor final class WindowHold {
    static let shared = WindowHold()
    static var window: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true } }
    private var limit: NSLayoutConstraint?, job: Task<Void, Never>?
    func hold() {
        guard let c = Self.window?.contentView, c.bounds.width > 0 else { return }
        if limit == nil {
            let l = c.widthAnchor.constraint(lessThanOrEqualToConstant: c.bounds.width)
            l.isActive = true
            limit = l
        }
        job?.cancel()
        job = Task {
            try? await Task.sleep(for: .seconds(0.7))
            // Not before a panel that still has to make room has gone, or the window would grow by just as much.
            for _ in 0..<40 where !Task.isCancelled && AppModel.shared?.makingRoom == true { try? await Task.sleep(for: .seconds(0.1)) }
            if !Task.isCancelled {
                limit?.isActive = false
                limit = nil
            }
        }
    }
}
/// The chosen track's settings. SwiftUI keeps what's in a closed inspector up to date as well, and that made every edit slower for nothing. So it's only there while it can be seen, and until it has slid away.
struct TrackPanel: View {
    @Environment(AppModel.self) private var app
    @State private var leaving = false
    var body: some View {
        Group { if app.panelOpen || leaving { Inspector().padding(.top, 1) } else { Color.clear } }.task(id: app.panelOpen) {
            if app.panelOpen {
                leaving = true
            } else {
                try? await Task.sleep(for: .seconds(0.6))
                if !Task.isCancelled { leaving = false }
            }
        }
    }
}

/// Lyrics or Claude beside the song, each for itself, as wide as you like.
/// It slides like the inspector, in the same time. What's in it is laid out at its full width from the start and only uncovered: text that wraps anew on every frame can't be looked at.
struct SideColumn<C: View>: View {
    @Environment(AppModel.self) private var app
    var name: String
    var open: Bool
    var width: Double, pull: (Double) -> Void
    var content: C
    @State private var from: Double?
    /// There until it has slid away.
    @State private var there: Bool
    /// It's put in its place first and slides after that: text and buttons that come along with an animation grow out of the middle of where they belong.
    @State private var placed: Bool
    init(name: String, open: Bool, width: Double, pull: @escaping (Double) -> Void, @ViewBuilder content: () -> C) {
        (self.name, self.open, self.width, self.pull, self.content) = (name, open, width, pull, content())
        (_there, _placed) = (State(initialValue: open), State(initialValue: open))
    }
    var body: some View {
        HStack(spacing: 0) {
            if open || there {
                Divider().overlay {
                    Color.clear.frame(width: 9).contentShape(Rectangle()).pointerStyle(.columnResize).gesture(
                        DragGesture(coordinateSpace: .global).onChanged { d in
                            if from == nil { from = width }
                            pull(from! - d.translation.width)
                        }.onEnded { _ in from = nil })
                }.zIndex(1).transition(.identity)
                Steady(width: 280) { content.padding(.top, 10) }.frame(width: width).transition(.identity)
            }
        }
        .transaction(value: app.beside) { $0.animation = nil }
        .modifier(Uncovered(width: open && placed ? width + 1 : 0))
        .animation(open && !placed ? nil : Look.slide, value: app.beside + [placed])
        .accessibilityElement(children: .contain).accessibilityLabel(name).accessibilityHidden(!open)
        .task(id: open) {
            if open { (there, placed) = (true, true) }
            try? await Task.sleep(for: .seconds(0.4))
            if !Task.isCancelled { (there, placed) = (open, open) }
        }
    }
}

/// Shows as much of a column as has slid in. Its width is a real one on every frame, so the song beside it keeps to the same edge all the way: with an ordinary animated frame the song jumped to its new width at once.
private struct Uncovered: ViewModifier, Animatable {
    var width: Double
    nonisolated var animatableData: Double {
        get { width }
        set { width = newValue }
    }
    func body(content: Content) -> some View { content.frame(width: max(0, width), alignment: .leading).clipped() }
}

struct MainToolbar: ToolbarContent {
    @Environment(AppModel.self) private var app
    @State private var settings = false
    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("Songs", systemImage: "music.note.list") { app.showLibrary() }.help(Shortcuts.help("All your songs", "Songs…", "⌘O"))
        }
        ToolbarItemGroup(placement: .principal) {
            Button("Go to Beginning", systemImage: "backward.end.fill") { app.rewind() }.help("Go to the beginning (Return)")
            Button(app.playing ? "Stop" : "Play", systemImage: app.playing ? "stop.fill" : "play.fill") { app.togglePlay() }.help(
                "Play or stop (Space)")
            Button(
                app.recording != nil ? "Finish Recording" : "Record",
                systemImage: app.recording != nil ? "record.circle.fill" : "record.circle"
            ) { app.record() }.foregroundStyle(.red).help(Shortcuts.help("Record on the selected track", "Record", "⌘R")).popover(
                isPresented: Bindable(app).tunerOpen, arrowEdge: .bottom
            ) { MicPopover().presentationBackground(Look.over) }
            Toggle("Loop", systemImage: "repeat", isOn: Binding(get: { app.loopRange != nil }, set: { _ in app.toggleCycle() })).help(
                Shortcuts.help("Loop part of the song. Drag across the bar numbers to choose it", "Loop", "⇧⌘L"))
        }
        ToolbarItem(placement: .principal) {
            Button {
                settings.toggle()
            } label: {
                HStack(spacing: 10) {
                    Position()
                    TempoNow()
                    if app.pace != 1 { Text("\(Int((app.pace * 100).rounded()))%").foregroundStyle(.tint).monospacedDigit() }
                    if !app.compact { KeyNow() }
                }.padding(.horizontal, 6)
            }.help("Tempo, metronome, key and time signature").popover(isPresented: $settings, arrowEdge: .bottom) {
                SongSettings { settings = false }.frame(width: 320).presentationBackground(Look.over)
            }
        }
        // In a small window these two are in the tempo popover only.
        if !app.compact {
            ToolbarItemGroup(placement: .principal) {
                Toggle("Metronome", systemImage: "metronome", isOn: Bindable(app).metronome).help(
                    Shortcuts.help("Metronome", "Metronome", "⇧⌘M"))
                Toggle(isOn: Bindable(app).countIn) { Text("1234").font(.caption.weight(.semibold).monospacedDigit()) }.help(
                    "Count-in: clicks before recording. How many bars is in the tempo settings"
                ).accessibilityLabel("Count-In")
                // Only there while it's on, so nobody writes automation without knowing.
                if app.autoWrite != .off {
                    Toggle(
                        "Record Automation", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                        isOn: Binding(get: { true }, set: { _ in app.autoWrite = .off })
                    ).tint(.red).help("Controls you move while the song plays write automation. Click to stop that")
                }
            }
        }
        // Everything that opens and closes a part of the window lights up while it's open, all in the same grey, as in Logic.
        // Blue is for what changes what you hear: loop, metronome and count-in.
        // A group of the toolbar's own, not a ControlGroup: that one draws lit buttons as high as the capsule around them.
        ToolbarItemGroup(placement: .primaryAction) {
            Group {
                Toggle(
                    "Mixer", systemImage: "slider.vertical.3",
                    isOn: Binding(get: { app.screen == .mix }, set: { app.screen = $0 ? .mix : .song })
                ).help(Shortcuts.help(app.screen == .mix ? "Go back to the song" : "Balance the tracks", "Mixer", "⌘3"))
                Toggle("Lyrics", systemImage: "quote.bubble", isOn: Bindable(app).writing).help(
                    Shortcuts.help(app.writing ? "Hide the lyrics" : "Write the lyrics, or sing along", "Lyrics", "⌘4"))
                if app.usesClaude {
                    Toggle("Claude", systemImage: "sparkles", isOn: Bindable(app).claudeOpen).symbolEffect(
                        .pulse, isActive: !app.claudeOpen && (app.assistant.working != nil || app.assistant.chat.busy)
                    ).help(
                        Shortcuts.help(app.claudeOpen ? "Hide Claude" : "Ask Claude about this song", "Ask Claude\u{2026}", "⌘J"))
                }
                Toggle("Inspector", systemImage: "sidebar.trailing", isOn: Bindable(app).panelOpen).help(
                    Shortcuts.help(app.panelOpen ? "Hide the settings of the track" : "Show the settings of the track", "Panel", "⌥⌘I"))
            }.tint(Look.lit)
        }
        // What takes the song out of Composr stands apart from what's opened and closed beside it.
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            // Beside an inspector macOS puts single items into the capsule before them, whatever space is between. A ControlGroup keeps its own.
            ControlGroup {
                Button("Export", systemImage: "square.and.arrow.up") { app.exporting = true }.help(
                    Shortcuts.help("Export your song", "Export…", "⌘E"))
            }
        }
    }
}
/// The tempo under the playhead. Without tempo changes there's nothing to follow.
struct TempoNow: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let _ = app.moves
        TimelineView(.animation(minimumInterval: 0.1, paused: !app.playing || app.head.tempos.isEmpty)) { _ in
            let v = app.head.tempos.isEmpty ? app.head.tempo : app.song.bpm(at: max(0, app.engine.beat()))
            Text("\(Notation.short(v, 1)) bpm").foregroundStyle(.secondary).monospacedDigit()
        }
    }
}
/// The key under the playhead, in the same way.
struct KeyNow: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let _ = app.moves
        TimelineView(.animation(minimumInterval: 0.2, paused: !app.playing || app.head.keys.isEmpty)) { _ in
            Text(printed((app.head.keys.isEmpty ? app.head.key : app.song.key(at: max(0, app.engine.beat()))).name)).foregroundStyle(
                .secondary)
        }
    }
}
struct Position: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let _ = app.moves
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !app.playing && app.recording == nil)) { _ in
            let b = app.engine.beat()
            let x = max(0, b + 0.003)
            let m = app.head.lines.run(at: x)
            let neg = b < -0.001
            let k = Int(app.head.lines.number(x))
            let unit = m.unit
            let q = Int(max(0, x - app.head.lines.beat(Double(k))) / unit)
            let time = app.showsTime && !neg
            Text(neg ? "\(Int((-b / unit).rounded(.up)))…" : time ? app.clock(at: x) : "\(k + 1).\(q + 1)").font(
                .headline.monospacedDigit()
            ).foregroundStyle(
                app.recording != nil || neg ? Color.red : .primary
            ).frame(width: app.showsTime ? 58 : 44).accessibilityLabel(
                neg ? "Counting in" : time ? app.clock(at: x) : "Bar \(k + 1), beat \(q + 1)")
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
            SwiftUI.Section {
                LabeledContent("Tempo") {
                    HStack {
                        Field(value: String(format: "%g", app.song.tempo), width: 64, first: true, done: close) { t in
                            guard let v = number(t), (20...300).contains(v) else { return false }
                            app.edit("tempo") { $0.tempo = v }
                            return true
                        }
                        Stepper(
                            "Tempo",
                            value: Binding(get: { app.song.tempo }, set: { v in app.edit("tempo") { $0.tempo = min(300, max(20, v)) } }),
                            step: 1
                        ).labelsHidden()
                        Button("Tap") {
                            let n = Date()
                            taps = taps.filter { n.timeIntervalSince($0) < 3 } + [n]
                            if taps.count >= 4 {
                                let v = 60 * Double(taps.count - 1) / n.timeIntervalSince(taps[0])
                                app.edit("tempo") { $0.tempo = min(300, max(20, v.rounded())) }
                            }
                        }.help("Tap at least four beats, and the tempo follows")
                    }
                }
                Picker(
                    "Time Signature",
                    selection: Binding(
                        get: { "\(app.song.meterTop)/\(app.song.meterBottom)" },
                        set: { v in
                            let p = v.split(separator: "/").compactMap { Int($0) }
                            app.edit(label: "Change Time Signature") { $0.setMeter(p[0], p[1], from: 0) }
                        })
                ) {
                    let usual = ["4/4", "3/4", "2/4", "5/4", "7/4", "6/8", "7/8", "9/8", "12/8"]
                    let now = "\(app.song.meterTop)/\(app.song.meterBottom)"
                    ForEach(usual + (usual.contains(now) ? [] : [now]), id: \.self) { Text($0).tag($0) }
                }
                LabeledContent("Playback Speed") {
                    HStack {
                        Slider(value: Binding(get: { app.pace }, set: { app.pace = ($0 * 20).rounded() / 20 }), in: 0.5...1.5).resets {
                            app.pace = 1
                        }
                        .accessibilityLabel("Playback Speed").disabled(app.recording != nil)
                        Text("\(Int((app.pace * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary).frame(
                            width: 42, alignment: .trailing)
                    }
                }.help(
                    "Play slower or faster, at the same pitch. What you record fits at full speed"
                )
                Picker("Position", selection: Bindable(app).showsTime) {
                    Text("Bars and Beats").tag(false)
                    Text("Minutes and Seconds").tag(true)
                }.help("What the toolbar shows for where the song is")
            }
            SwiftUI.Section {
                Toggle("Metronome", isOn: Bindable(app).metronome)
                Picker("Clicks", selection: Bindable(app).click.split) {
                    Text("Every Beat").tag(1)
                    Text("Twice a Beat").tag(2)
                    Text("Three Times a Beat").tag(3)
                    Text("Four Times a Beat").tag(4)
                }
                Picker("Click Sound", selection: Bindable(app).click.sound) {
                    Text("Click").tag(0)
                    Text("Wood Block").tag(1)
                    Text("Tone").tag(2)
                }
                LabeledContent("Click Volume") { Slider(value: Bindable(app).click.volume, in: 0.1...1).frame(width: 130) }
                Picker(
                    "Count-In",
                    selection: Binding(
                        get: { app.countIn ? app.countInBars : 0 },
                        set: {
                            app.countIn = $0 > 0
                            if $0 > 0 { app.countInBars = $0 }
                        })
                ) {
                    Text("Off").tag(0)
                    Text("1 Bar").tag(1)
                    Text("2 Bars").tag(2)
                    Text("4 Bars").tag(4)
                }
                BeatWhileRecording()
            }
            SwiftUI.Section {
                Picker("Key", selection: Binding(get: { app.song.key.tonic }, set: { t in app.edit { $0.key = Key(t, $0.key.scale) } })) {
                    ForEach(0..<12, id: \.self) { Text(printed(Pitch.className($0, flats: [1, 3, 8, 10].contains($0)))).tag($0) }
                }
                Picker("Scale", selection: Binding(get: { app.song.key.scale }, set: { s in app.edit { $0.key = Key($0.key.tonic, s) } })) {
                    ForEach(Scale.allCases, id: \.self) { Text($0.title.capitalized).tag($0) }
                }
                LabeledContent("Key from Your Notes") { Button("Detect") { app.findKey() } }
                Stepper("Transpose Song") {
                    app.transposeSong(1)
                } onDecrement: {
                    app.transposeSong(-1)
                }
            }
            SwiftUI.Section {
                LabeledContent("Tuning") {
                    HStack {
                        Field(value: String(format: "%g Hz", app.song.tuning.map(\.a4) ?? Double(440)), width: 76) { t in
                            guard let v = number(t.replacingOccurrences(of: "Hz", with: "")), (380...480).contains(v) else { return false }
                            app.tune { $0.a4 = v }
                            return true
                        }
                        Menu("Usual Tunings", systemImage: "chevron.down") {
                            ForEach([440.0, 432, 441, 442, 443, 415], id: \.self) { v in
                                Button(String(format: "%g Hz", v)) { app.tune { $0.a4 = v } }
                            }
                        }.labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).font(
                            .system(size: 9, weight: .bold)
                        ).fixedSize()
                    }
                }.help("How high the A above middle C is. 440 Hz is usual")
                Picker(
                    "Temperament",
                    selection: Binding(get: { app.song.tuning?.temperament ?? .equal }, set: { v in app.tune { $0.temperament = v } })
                ) { ForEach(SongTuning.Temperament.allCases, id: \.self) { Text($0.title).tag($0) } }.help(
                    "Equal is usual. The others are purer in the song\u{2019}s key and rougher in distant ones"
                )
            }
        }.formStyle(.grouped)
    }
}

/// The tracks on top, and the open region below them.
struct WorkView: View {
    @Environment(AppModel.self) private var app
    @State private var dragged: CGFloat?
    @State private var from: CGFloat?
    var body: some View {
        GeometryReader { g in
            let top = min(
                max(130, dragged ?? g.size.height * 0.52), max(130, g.size.height - 210))
            VStack(spacing: 0) {
                Group { if app.scenes { ScenesView() } else { TracksView() } }.frame(height: top)
                Divider().overlay {
                    Color.clear.frame(height: 9).contentShape(Rectangle()).pointerStyle(.rowResize).gesture(
                        DragGesture(coordinateSpace: .global).onChanged { d in
                            if from == nil { from = top }
                            dragged = from! + d.translation.height
                        }.onEnded { _ in from = nil })
                }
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
        @Bindable var app = app
        HStack(spacing: 12) {
            VStack(spacing: 4) {
                Text("Repeat").font(.caption).foregroundStyle(.secondary)
                Picker("Note Repeat", selection: $app.noteRepeat) {
                    Text("Off").tag(0.0)
                    Divider()
                    ForEach(AppModel.repeats, id: \.beats) { Text($0.name).tag($0.beats) }
                }.labelsHidden().controlSize(.small).fixedSize()
            }.help("Hold a key and it repeats in time with the song")
            if app.isDrums {
                pads
            } else {
                VStack(spacing: 4) {
                    Text(noteName(app.octave, flats: app.song.key.prefersFlats)).font(.caption.monospacedDigit()).foregroundStyle(
                        .secondary)
                    ControlGroup {
                        Button("Octave Down", systemImage: "chevron.left") { app.octave = max(24, app.octave - 12) }
                        Button("Octave Up", systemImage: "chevron.right") { app.octave = min(84, app.octave + 12) }
                    }.labelStyle(.iconOnly).controlSize(.small).fixedSize().help(
                        "Change octave (\(Keys.octaveKeys.down) and \(Keys.octaveKeys.up))")
                }.frame(width: 70)
                piano
            }
        }.padding(.horizontal, 12).padding(.vertical, 8).frame(height: 90).background(.bar)
    }
    private var pads: some View {
        HStack(spacing: 5) {
            ForEach(DrumKit.slots.prefix(18), id: \.0) { s in
                let on = app.sounding[s.0] != nil
                // Every name in the same size, on two lines where it has two words.
                VStack(spacing: 3) {
                    Text(Keys.padLabel(s.0)).font(.headline)
                    Text(s.1 == "Tambourine" ? "Tamb." : s.1).font(.caption2.weight(.regular)).lineLimit(2).multilineTextAlignment(.center)
                        .allowsTightening(true).frame(height: 26, alignment: .top)
                }.padding(.horizontal, 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(on ? Color.white : .primary).background(
                        on ? AnyShapeStyle(Look.hue(app.track?.color ?? 0)) : AnyShapeStyle(.quaternary),
                        in: RoundedRectangle(cornerRadius: 8)
                    ).contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged { _ in
                            if pressed == nil {
                                pressed = s.0
                                app.down(s.0, 0.85)
                            }
                        }.onEnded { _ in
                            if let p = pressed { app.up(p) }
                            pressed = nil
                        }
                    ).accessibilityLabel(s.1).accessibilityAddTraits(.isButton)
            }
        }
    }
    private var piano: some View {
        GeometryReader { g in
            let lo = 24
            let hi = 107
            let white = (lo...hi).filter { ![1, 3, 6, 8, 10].contains($0 % 12) }
            let w = g.size.width / CGFloat(white.count)
            let h = g.size.height
            Canvas { c, _ in
                let tint = Look.hue(app.track?.color ?? 0)
                for (i, p) in white.enumerated() {
                    let r = CGRect(x: CGFloat(i) * w + 0.5, y: 0, width: w - 1, height: h)
                    let n = p - app.octave
                    let path = Path(roundedRect: r, cornerRadii: .init(bottomLeading: 3, bottomTrailing: 3))
                    c.fill(path, with: .color(app.sounding[p] != nil ? tint : .white))
                    c.stroke(path, with: .color(.black.opacity(0.25)), lineWidth: 0.5)
                    if n >= 0, n < 18 {
                        c.draw(
                            Text(Keys.labels[n]).font(.system(size: 11, weight: .semibold)).foregroundColor(.black.opacity(0.65)),
                            at: CGPoint(x: r.midX, y: h - 10))
                    } else if p % 12 == 0 {
                        c.draw(
                            Text(noteName(p)).font(.caption2.weight(.regular)).foregroundColor(.black.opacity(0.4)),
                            at: CGPoint(x: r.midX, y: h - 9))
                    }
                }
                for p in lo...hi where [1, 3, 6, 8, 10].contains(p % 12) {
                    let i = white.firstIndex { $0 > p }!
                    let r = CGRect(x: CGFloat(i) * w - w * 0.32, y: 0, width: w * 0.64, height: h * 0.6)
                    let n = p - app.octave
                    c.fill(
                        Path(roundedRect: r, cornerRadii: .init(bottomLeading: 2.5, bottomTrailing: 2.5)),
                        with: .color(app.sounding[p] != nil ? tint : Color(white: 0.13)))
                    if n >= 0, n < 18 {
                        c.draw(
                            // Never wider than its key, also in a narrow window.
                            Text(Keys.labels[n]).font(.system(size: min(10, w * 0.46), weight: .semibold)).foregroundColor(
                                .white.opacity(0.85)),
                            at: CGPoint(x: r.midX, y: h * 0.6 - 9))
                    }
                }
            }.contentShape(Rectangle()).gesture(
                DragGesture(minimumDistance: 0).onChanged { d in
                    let i = min(white.count - 1, max(0, Int(d.location.x / w)))
                    var p = white[i]
                    if d.location.y < h * 0.6 {
                        let f = d.location.x / w - CGFloat(i)
                        if f < 0.32, [1, 3, 6, 8, 10].contains((p - 1) % 12) {
                            p -= 1
                        } else if f > 0.68, [1, 3, 6, 8, 10].contains((p + 1) % 12) {
                            p += 1
                        }
                    }
                    if p != pressed {
                        if let q = pressed { app.up(q) }
                        pressed = p
                        app.down(p, min(1, 0.45 + 0.55 * d.location.y / h))
                    }
                }.onEnded { _ in
                    if let q = pressed { app.up(q) }
                    pressed = nil
                }
            ).accessibilityLabel("Piano keyboard")
        }
    }
}
