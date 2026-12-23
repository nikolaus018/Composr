import SwiftUI
import AppKit
import ComposrCore
import ComposrEngine
import ComposrAssist

@main struct ComposrApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @State private var app = AppModel()
    var body: some Scene {
        Window("Composr", id: "main") {
            RootView().environment(app).frame(minWidth: 860, minHeight: 560).onAppear { Keys.install(app); MediaKeys.install(app); if ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] != nil { Task { ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] == "mic" ? await SelfTest.microphone(app) : ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] == "shots" ? await SelfTest.shots(app) : ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] == "hands" ? await SelfTest.hands(app) : ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] == "assist" ? await SelfTest.assist(app) : ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] == "chat" ? await SelfTest.chat(app) : ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] == "serve" ? await SelfTest.serve(app) : ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] == "speed" ? await SelfTest.speed(app) : await SelfTest.run(app) } } }.onOpenURL { app.open($0) }
        }.defaultSize(width: 1180, height: 760).windowToolbarStyle(.unified).commands { Menus(app: app) }
        Window("Composr Help", id: "help") { HelpView() }.windowResizability(.contentSize).defaultPosition(.center).commandsRemoved()
        Settings { SettingsView().environment(app) }
    }
}
final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { NSApp.setActivationPolicy(ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] != nil ? .accessory : .regular)
        NSWindow.allowsAutomaticWindowTabbing = false }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { MainActor.assumeIsolated { AppModel.shared?.leave(); AppModel.shared?.assistant.stop() } }
}

/// One entry in the menus, the search palette and the keyboard.
struct Action: Identifiable {
    var id: String { group + title }
    var title: String, group: String, keys = "", icon = "circle"
    var run: @MainActor (AppModel) -> Void
    @MainActor static func all(_ a: AppModel) -> [Action] {
        [
            Action(title: a.playing ? "Stop" : "Play", group: "Play", keys: "Space", icon: a.playing ? "stop.fill" : "play.fill") { $0.togglePlay() }, Action(title: a.loopSection ? "Play Whole Song" : "Loop Section", group: "Play", keys: "⌘L", icon: "repeat") { $0.toggleLoop() }, Action(title: "Metronome On or Off", group: "Play", icon: "metronome") { $0.metronome.toggle() }, Action(title: a.countIn ? "Record Without a Count-In" : "Count In Before Recording", group: "Play", icon: "timer") { $0.countIn.toggle() },
            Action(title: "Record", group: "Record", keys: "⌘R", icon: "record.circle") { $0.record() }, Action(title: "Keep What I Just Played", group: "Record", keys: "⇧⌘R", icon: "clock.arrow.circlepath") { $0.keepRecent() }, Action(title: "Notes, Then Rhythm", group: "Record", icon: "hand.tap") { $0.beginBuild() }, Action(title: "Tap a New Rhythm", group: "Record", keys: "⌘T", icon: "hand.tap") { $0.beginTap() }, Action(title: a.keysOpen ? "Hide Keyboard" : "Show Keyboard", group: "Record", icon: "keyboard") { $0.keysOpen.toggle() },
            Action(title: "Choose a Sound", group: "Sound", keys: "⌘B", icon: "square.grid.2x2") { $0.choosing.toggle() }, Action(title: "Next Pattern", group: "Pattern", keys: "⌘]", icon: "chevron.right") { $0.stepIdea(1) }, Action(title: "Previous Pattern", group: "Pattern", keys: "⌘[", icon: "chevron.left") { $0.stepIdea(-1) },
        ] + Add.allCases.map { k in Action(title: "Add \(k.rawValue)", group: "Add", icon: "plus") { $0.add(k) } } + [
            Action(title: "Duplicate Track", group: "Track", icon: "plus.square.on.square") { if let t = $0.trackID { $0.duplicateTrack(t) } }, Action(title: "Delete Track", group: "Track", icon: "trash") { if let t = $0.trackID { $0.deleteTrack(t) } }, Action(title: "Mute Track", group: "Track", icon: "speaker.slash") { $0.editTrack { $0.mute.toggle() } }, Action(title: "Hear Only This Track", group: "Track", icon: "headphones") { $0.editTrack { $0.solo.toggle() } },
            Action(title: "Import Audio…", group: "Track", keys: "⌘I", icon: "waveform") { $0.importPanel() }, Action(title: "Make an Instrument from an Audio File…", group: "Track", icon: "waveform.badge.plus") { $0.importPanel(asSampler: true) },
            Action(title: "New Section with the Same Parts", group: "Song", icon: "plus.rectangle.on.rectangle") { $0.addSection(copying: true) }, Action(title: "New Empty Section", group: "Song", icon: "plus.rectangle") { $0.addSection() }, Action(title: "Repeat This Section", group: "Song", icon: "plus.square.on.square") { $0.duplicateUse() }, Action(title: "Double This Section's Length", group: "Song", icon: "arrow.left.and.right") { $0.doubleSection() }, Action(title: "Build a Whole Song from This Section", group: "Song", icon: "square.stack.3d.up") { $0.buildSong(.song) }, Action(title: "Balance All Levels", group: "Song", icon: "slider.vertical.3") { $0.balance() }, Action(title: "Find the Key", group: "Song", icon: "music.note") { $0.findKey() }, Action(title: "Ask Claude…", group: "Song", keys: "⌘J", icon: "sparkles") { $0.assistant.open = true },
            Action(title: "Mixer", group: "View", keys: "⌘2", icon: "slider.vertical.3") { $0.screen = .mix }, Action(title: "Song", group: "View", keys: "⌘1", icon: "rectangle.split.3x1") { $0.screen = .song }, Action(title: "Versions and Alternates", group: "Versions", icon: "clock") { $0.versions = true }, Action(title: "Save This Version", group: "Versions", keys: "⌘S", icon: "bookmark") { $0.saveNamed() },
            Action(title: "Export…", group: "File", keys: "⌘E", icon: "square.and.arrow.up") { $0.exporting = true }, Action(title: "New Song…", group: "File", keys: "⌘N", icon: "doc") { $0.stop(); $0.showStart = true }, Action(title: "Open…", group: "File", keys: "⌘O", icon: "folder") { $0.openPanel() }, Action(title: "Undo", group: "Edit", keys: "⌘Z", icon: "arrow.uturn.backward") { $0.undo() },
        ] + PartTab.allCases.map { t in Action(title: "Show \(t.title)", group: "View", icon: "rectangle") { $0.screen = .song; $0.tab = t } }
    }
}
struct Menus: Commands {
    var app: AppModel
    @Environment(\.openWindow) private var window
    var body: some Commands {
        CommandGroup(replacing: .help) { Button("Composr Help") { window(id: "help") }.keyboardShortcut("?") }
        CommandGroup(replacing: .newItem) { Button("New Song…") { app.stop(); app.showStart = true }.keyboardShortcut("n"); Button("Open…") { app.openPanel() }.keyboardShortcut("o")
            Menu("Open Recent") { ForEach(app.recents.prefix(12), id: \.self) { u in Button(u.deletingPathExtension().lastPathComponent) { app.open(u) } } } }
        CommandGroup(replacing: .saveItem) { Button("Save Version") { app.saveNamed() }.keyboardShortcut("s").disabled(!app.isOpen); Button("Rename…") { app.renaming = true }.disabled(!app.isOpen); Button("Duplicate") { app.duplicateSong() }.disabled(!app.isOpen); Button("Show in Finder") { if let u = app.store?.url { NSWorkspace.shared.activateFileViewerSelecting([u]) } }.disabled(!app.isOpen); Divider(); Button("Import Audio…") { app.importPanel() }.keyboardShortcut("i").disabled(!app.isOpen); Button("Export…") { app.exporting = true }.keyboardShortcut("e").disabled(!app.isOpen) }
        CommandGroup(replacing: .undoRedo) { Button(app.undoName) { app.undo() }.keyboardShortcut("z").disabled(!app.canUndo); Button(app.redoName) { app.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!app.canRedo) }
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { text(#selector(NSText.cut(_:))) { if app.surface?.copyOut() == true { _ = app.surface?.dropSelection() } else { app.cutPicked() } } }.keyboardShortcut("x"); Button("Copy") { text(#selector(NSText.copy(_:))) { if app.surface?.copyOut() != true { app.copyPicked() } } }.keyboardShortcut("c")
            Button("Paste") { text(#selector(NSText.paste(_:))) { if app.surface?.pasteIn() != true { app.pasteNotes() } } }.keyboardShortcut("v"); Button("Delete") { text(#selector(NSText.delete(_:))) { if app.surface?.dropSelection() != true { app.deletePicked() } } }; Button("Select All") { text(#selector(NSText.selectAll(_:))) { if app.surface?.pickEverything() != true { app.pickAll() } } }.keyboardShortcut("a")
        }
        CommandMenu("Song") {
            Button("Find Anything…") { app.palette = true }.keyboardShortcut("k"); Divider()
            Button(app.playing ? "Stop" : "Play") { app.togglePlay() }; Button(app.recording != nil ? "Finish Recording" : "Record") { app.record() }.keyboardShortcut("r"); Button("Keep What I Just Played") { app.keepRecent() }.keyboardShortcut("r", modifiers: [.command, .shift]); Button("Tap a New Rhythm") { app.beginTap() }.keyboardShortcut("t"); Button(app.loopSection ? "Play Whole Song" : "Loop Section") { app.toggleLoop() }.keyboardShortcut("l"); Divider()
            Button("New Section with the Same Parts") { app.addSection(copying: true) }; Button(app.picked.isEmpty ? "Repeat Section" : "Repeat Notes") { app.picked.isEmpty ? app.duplicateUse() : app.duplicatePicked() }.keyboardShortcut("d"); Button("Double Section Length") { app.doubleSection() }
            Menu("Build a Whole Song from This Section") { ForEach(Arranger.Shape.allCases, id: \.self) { s in Button(s.title) { app.buildSong(s) } } }.disabled(!app.isOpen); Button("Balance All Levels") { app.balance() }.disabled(!app.isOpen); Button("Find the Key") { app.findKey() }.disabled(!app.isOpen); Divider()
            Button(app.assistant.open ? "Hide Claude" : "Ask Claude…") { app.assistant.open.toggle() }.keyboardShortcut("j").disabled(!app.isOpen)
        }
        CommandMenu("Track") { ForEach(Add.allCases, id: \.self) { a in Button("Add \(a.rawValue)") { app.add(a) } }; Divider(); Button("Choose a Sound") { app.choosing.toggle() }.keyboardShortcut("b"); Button("Next Pattern") { app.stepIdea(1) }.keyboardShortcut("]"); Button("Previous Pattern") { app.stepIdea(-1) }.keyboardShortcut("["); Divider(); Button("Duplicate") { if let t = app.trackID { app.duplicateTrack(t) } }; Button("Delete") { if let t = app.trackID { app.deleteTrack(t) } } }
        CommandGroup(before: .sidebar) { Button("Song") { app.screen = .song }.keyboardShortcut("1"); Button("Mixer") { app.screen = .mix }.keyboardShortcut("2"); Button("Versions") { app.versions = true }.keyboardShortcut("3"); Button(app.keysOpen ? "Hide Keyboard" : "Show Keyboard") { app.keysOpen.toggle() }.keyboardShortcut("k", modifiers: [.command, .shift]); Button(app.showChords ? "Hide Empty Chord Row" : "Show Chord Row") { app.showChords.toggle() }; Button("Zoom In") { app.surface?.zoomStep(1.4) }.keyboardShortcut("="); Button("Zoom Out") { app.surface?.zoomStep(1 / 1.4) }.keyboardShortcut("-"); Button("Zoom to Fit") { app.surface?.zoomToFit() }.keyboardShortcut("0"); Button(app.inspecting && !app.assistant.open ? "Hide Settings" : "Show Settings") { app.inspecting = app.assistant.open || !app.inspecting; app.assistant.open = false }.keyboardShortcut("i", modifiers: [.command, .option]); Divider() }
    }
    /// Edit commands belong to a text field while one is being typed in, and to the notes otherwise.
    private func text(_ a: Selector, else f: () -> Void) { if NSApp.keyWindow?.firstResponder is NSTextView { NSApp.sendAction(a, to: nil, from: nil) } else { f() } }
}

/// Plain-key shortcuts, tapping, and the computer keyboard as a piano.
@MainActor enum Keys {
    static let piano: [UInt16: Int] = [0: 0, 13: 1, 1: 2, 14: 3, 2: 4, 3: 5, 17: 6, 5: 7, 16: 8, 4: 9, 32: 10, 38: 11, 40: 12, 31: 13, 37: 14, 35: 15, 41: 16, 39: 17]   // A W S E D F T G Y H U J K O L P ; '
    static let labels = ["A", "W", "S", "E", "D", "F", "T", "G", "Y", "H", "U", "J", "K", "O", "L", "P", ";", "'"]
    private static var pressed: [UInt16: Int] = [:], installed = false, eraser = false
    static func install(_ app: AppModel) {
        if installed { return }; installed = true
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in MainActor.assumeIsolated { handle(e, app) } ? nil : e }
        // Text fields hold the keyboard only while they're being edited; otherwise Space must play.
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { e in
            MainActor.assumeIsolated {
                guard let w = e.window, w.firstResponder is NSTextView, let c = w.contentView else { return }
                var v = c.hitTest(c.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow)
                while let x = v { if x is NSTextField || x is NSTextView { return }; v = x.superview }
                w.makeFirstResponder(nil)
            }
            return e
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { n in MainActor.assumeIsolated { if (n.object as? NSWindow)?.identifier?.rawValue.hasPrefix("main") == true { letGo() } } }
        NotificationCenter.default.addObserver(forName: NSPopover.willCloseNotification, object: nil, queue: nil) { _ in MainActor.assumeIsolated { app.popoverClosed = ProcessInfo.processInfo.systemUptime } }
        letGo()
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { pressed = [:]; app.releaseAll() } }
    }
    /// Clears the focus SwiftUI gives the first text field by itself.
    static func letGo() { for d in [0.0, 0.15, 0.5] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { guard AppModel.shared?.palette != true, let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }), !clicked(w) else { return }; w.makeFirstResponder(nil) } } }
    private static func clicked(_ w: NSWindow) -> Bool { NSApp.currentEvent.map { ($0.type == .leftMouseDown || $0.type == .keyDown) && w.firstResponder is NSTextView } ?? false }
    private static func handle(_ e: NSEvent, _ a: AppModel) -> Bool {
        let host = HostTime.host(e.timestamp), k = e.keyCode
        if e.type == .keyUp { if k == 51 || k == 117 { a.surface?.endErase() }; if let p = pressed.removeValue(forKey: k) { a.up(p, host: host); return true }; return false }
        let typing = e.window?.firstResponder is NSTextView
        if typing || a.palette || a.exporting || a.versions || a.showStart || !a.isOpen || !e.modifierFlags.intersection([.command, .control]).isEmpty || e.window?.identifier?.rawValue.hasPrefix("main") != true { return false }
        let shift = e.modifierFlags.contains(.shift), opt = e.modifierFlags.contains(.option)
        if k == 53 { escape(a); return true }
        if a.build == .tap { if k == 36 { a.finishTap(); return true }; if k == 49 { a.stop(); return true }; if e.isARepeat { return true }; let id = 1000 + Int(k); pressed[k] = id; a.down(id, 0.8, host: host); return true }
        // Letters always play. Nothing else is ever on a letter.
        if a.isPlayable, a.screen == .song, let n = piano[k] {
            if !e.isARepeat, let p = a.isDrums ? padFor(n) : a.octave + n { pressed[k] = p; a.down(p, shift ? 1 : 0.78, host: host) }
            return true
        }
        if a.isPlayable, !a.isDrums { if k == 6 { a.octave = max(24, a.octave - 12); return true }; if k == 7 { a.octave = min(84, a.octave + 12); return true } }
        if a.build == .notes { if k == 51 { if !a.typed.isEmpty { a.typed.removeLast(); a.typedStamp = 0 }; return true }; if k == 36 { a.beginTap(); return true } }
        if k == 49 { if !e.isARepeat { a.togglePlay() }; return true }
        if k == 36 { a.rewind(); return true }
        if k == 51 || k == 117 { remove(a, again: e.isARepeat); return true }
        if [123, 124, 125, 126].contains(k) { return arrow(k, a, shift, opt) }
        return false
    }
    private static func escape(_ a: AppModel) { if a.build == .tap { a.cancelTap() } else if a.build != nil { a.build = nil } else if a.recording != nil { a.stop() } else if a.tab == .notes, !a.picked.isEmpty { a.picked = [] } else if a.surface?.letGo() == true {} else if a.tab == .automation { a.tab = .notes } else if a.review != nil { a.review = nil } else if a.assistant.offer != nil { a.assistant.dismiss() } else if a.compare != nil { a.endCompare() } else if a.keysOpen { a.keysOpen = false } }
    /// Home row first: kick, snare, clap, hats. The row above holds the extras.
    private static let homeRow = [0, 2, 4, 5, 7, 9, 11, 12, 14, 16, 17], upperRow = [1, 3, 6, 8, 10, 13, 15]
    private static func padFor(_ n: Int) -> Int? { (homeRow + upperRow).firstIndex(of: n).flatMap { DrumKit.slots.indices.contains($0) ? DrumKit.slots[$0].0 : nil } }
    static func padLabel(_ pitch: Int) -> String { DrumKit.slots.firstIndex { $0.0 == pitch }.flatMap { i in let o = homeRow + upperRow; return o.indices.contains(i) ? labels[o[i]] : nil } ?? "" }
    /// Delete takes the selection. With nothing selected it takes what's under the pointer, and sweeps while held.
    private static func remove(_ a: AppModel, again: Bool) {
        guard a.screen == .song else { return }
        if !again { eraser = false; if a.tab == .notes, !a.picked.isEmpty { a.deletePicked(); return }; if a.surface?.dropSelection() == true { return }; eraser = true }
        if eraser { _ = a.surface?.beginErase() }
    }
    private static func arrow(_ k: UInt16, _ a: AppModel, _ shift: Bool, _ opt: Bool) -> Bool {
        let dx = k == 123 ? -1 : k == 124 ? 1 : 0, dy = k == 126 ? 1 : k == 125 ? -1 : 0
        if a.tab != .notes || a.picked.isEmpty, a.screen == .song, a.surface?.nudge(dx, dy, fine: opt) == true { return true }
        if a.tab == .notes, !a.picked.isEmpty {
            let key = a.song.key, step = opt ? 1.0 / 96 : a.snap
            a.nudgePicked(Double(dx) * (shift ? a.song.barLength : step)) { p in dy == 0 ? p : shift ? p + dy * 12 : opt || !a.onlyKeyNotes ? p + dy : key.moveInScale(p, by: dy) }
            if dy != 0, a.picked.count == 1, let p = a.pickedNotes.first?.pitch { a.hear([p]) }
            return true
        }
        if dy != 0 { let list = a.song.tracks.filter { $0.kind != .master && $0.kind != .bus }; if let i = list.firstIndex(where: { $0.id == a.trackID }), list.indices.contains(i - dy) { a.trackID = list[i - dy].id }; return true }
        if dx != 0 { if let i = a.song.arrangement.firstIndex(where: { $0.id == a.useID }), a.song.arrangement.indices.contains(i + dx) { a.select(use: a.song.arrangement[i + dx].id) }; return true }
        return false
    }
}
