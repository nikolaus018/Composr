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
            RootView().environment(app).frame(minWidth: 960, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity).onAppear { Keys.install(app); MediaKeys.install(app); if let t = ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] { Task { await SelfTest.start(t, app) } } }.onOpenURL { app.open($0) }
        }.defaultSize(width: 1320, height: 820).windowToolbarStyle(.unified).commands { Menus(app: app) }
        Window("Composr Help", id: "help") { HelpView() }.windowResizability(.contentSize).defaultPosition(.center).commandsRemoved()
        Settings { SettingsView().environment(app) }
    }
}
final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        signal(SIGPIPE, SIG_IGN)   // writing to a helper that just quit is an error to handle, not a reason to quit too
        NSApp.setActivationPolicy(ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] != nil ? .accessory : .regular)
        NSWindow.allowsAutomaticWindowTabbing = false }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { MainActor.assumeIsolated { AppModel.shared?.leave(); AppModel.shared?.assistant.stop() } }
}

/// One entry in the menus, the search palette and the keyboard.
struct Action: Identifiable {
    var id: String { group + title }
    var title: String, group: String, keys = "", icon = "circle"
    /// How the AI does the same thing: a tool, or a tool and what to ask it for. There's no default on purpose: you and the AI have the same features.
    var ai: String
    var run: @MainActor (AppModel) -> Void
    @MainActor static func all(_ a: AppModel) -> [Action] {
        [
            Action(title: a.playing ? "Stop" : "Play", group: "Play", keys: "Space", icon: a.playing ? "stop.fill" : "play.fill", ai: "play") { $0.togglePlay() }, Action(title: a.loopSection ? "Play the Song" : "Play the Pattern", group: "Play", keys: "⌘L", icon: "repeat", ai: "play song") { $0.toggleLoop() }, Action(title: "Metronome On or Off", group: "Play", icon: "metronome", ai: "settings metronome") { $0.metronome.toggle() }, Action(title: a.countIn ? "Record Without a Count-In" : "Count In Before Recording", group: "Play", icon: "timer", ai: "settings count_in") { $0.countIn.toggle() },
            Action(title: "Record", group: "Record", keys: "⌘R", icon: "record.circle", ai: "play record") { $0.record() }, Action(title: "Keep What I Just Played", group: "Record", keys: "⇧⌘R", icon: "clock.arrow.circlepath", ai: "play keep_last") { $0.keepRecent() }, Action(title: "Notes, Then Rhythm", group: "Record", icon: "hand.tap", ai: "change notes") { $0.beginBuild() }, Action(title: "Tap a New Rhythm", group: "Record", keys: "⌘T", icon: "hand.tap", ai: "change notes") { $0.beginTap() }, Action(title: a.keysOpen ? "Hide Keyboard" : "Show Keyboard", group: "Record", icon: "keyboard", ai: "settings keyboard") { $0.keysOpen.toggle() },
            Action(title: "Choose a Sound", group: "Sound", keys: "⌘B", icon: "square.grid.2x2", ai: "change edit_track") { $0.choosing.toggle() }, 
        Action(title: "New Pattern", group: "Pattern", keys: "⌘P", icon: "plus", ai: "change add_pattern") { $0.newPattern() }, Action(title: "New Vocal Pattern", group: "Pattern", icon: "mic.badge.plus", ai: "change add_pattern") { $0.newVocalPattern() }, Action(title: "Duplicate Pattern", group: "Pattern", keys: "⇧⌘P", icon: "plus.square.on.square", ai: "change add_pattern") { $0.newPattern(copy: true) }, Action(title: "Add Samples…", group: "Channel", icon: "waveform", ai: "samples use") { $0.samplePanel() }, Action(title: "Add Voice", group: "Channel", icon: "mic", ai: "change add_track") { $0.addVoice(); $0.pane = .roll }, Action(title: "Lyrics", group: "View", keys: "⌘4", icon: "text.quote", ai: "show lyrics") { $0.writing.toggle() },
            Action(title: "Duplicate Channel", group: "Channel", icon: "plus.square.on.square", ai: "change duplicate_track") { if let t = $0.trackID { $0.duplicateTrack(t) } }, Action(title: "Delete Channel", group: "Channel", icon: "trash", ai: "change delete_track") { if let t = $0.trackID { $0.deleteTrack(t) } }, Action(title: "Mute Channel", group: "Channel", icon: "speaker.slash", ai: "change edit_track") { $0.editTrack { $0.mute.toggle() } }, Action(title: "Hear Only This Channel", group: "Channel", icon: "headphones", ai: "change edit_track") { $0.editTrack { $0.solo.toggle() } },
            Action(title: "Import Audio…", group: "Channel", keys: "⌘I", icon: "waveform", ai: "samples use") { $0.importPanel() }, Action(title: "Make an Instrument from an Audio File…", group: "Channel", icon: "waveform.badge.plus", ai: "samples use") { $0.importPanel(asSampler: true) },
            Action(title: "Double the Pattern", group: "Pattern", icon: "arrow.left.and.right", ai: "change edit_pattern") { $0.doubleSection() }, Action(title: "Balance All Levels", group: "Song", icon: "slider.vertical.3", ai: "change balance") { $0.balance() }, Action(title: "Find the Key", group: "Song", icon: "music.note", ai: "change song") { $0.findKey() }, Action(title: "Ask Claude…", group: "Song", keys: "⌘J", icon: "sparkles", ai: "look") { $0.assistant.ask() }, Action(title: "New Chat with Claude", group: "Song", keys: "⇧⌘J", icon: "square.and.pencil", ai: "look") { $0.assistant.open = true; $0.assistant.chat.startOver() }, Action(title: "Channel Settings", group: "View", icon: "slider.horizontal.3", ai: "show sound") { $0.side = .sound; $0.inspecting = true },
            Action(title: "Mixer", group: "View", keys: "⌘3", icon: "slider.vertical.3", ai: "show mixer") { $0.screen = .mix }, Action(title: "Steps", group: "View", keys: "⌘1", icon: "square.grid.4x3.fill", ai: "show steps") { $0.screen = .song; $0.pane = .steps }, Action(title: "Piano Roll", group: "View", keys: "⌘2", icon: "pianokeys", ai: "show piano roll") { $0.screen = .song; $0.pane = .roll }, Action(title: "Versions and Alternates", group: "Versions", icon: "clock", ai: "versions list") { $0.versions = true }, Action(title: "Save This Version", group: "Versions", keys: "⌘S", icon: "bookmark", ai: "versions save") { $0.saveNamed() },
            Action(title: "Export…", group: "File", keys: "⌘E", icon: "square.and.arrow.up", ai: "export") { $0.exporting = true }, Action(title: "New Song…", group: "File", keys: "⌘N", icon: "doc", ai: "songs new") { $0.stop(); $0.showStart = true }, Action(title: "Open…", group: "File", keys: "⌘O", icon: "folder", ai: "songs open") { $0.openPanel() }, Action(title: "Undo", group: "Edit", keys: "⌘Z", icon: "arrow.uturn.backward", ai: "undo") { $0.undo() },
        ] + PartTab.allCases.map { t in Action(title: "Show \(t.title)", group: "View", icon: "rectangle", ai: "show steps") { $0.screen = .song; $0.tab = t } }
    }
}
struct Menus: Commands {
    var app: AppModel
    /// A song is on screen, so there's something for the commands to work on.
    private var live: Bool { app.isOpen && !app.showStart }
    @Environment(\.openWindow) private var window
    var body: some Commands {
        CommandGroup(replacing: .help) { Button("Composr Help") { window(id: "help") }.keyboardShortcut("?") }
        CommandGroup(replacing: .newItem) { Button("New Song…") { app.stop(); app.showStart = true }.keyboardShortcut("n"); Button("Open…") { app.openPanel() }.keyboardShortcut("o")
            Menu("Open Recent") { ForEach(app.recents.prefix(12), id: \.self) { u in Button(u.deletingPathExtension().lastPathComponent) { app.open(u) } } } }
        CommandGroup(replacing: .saveItem) { Button("Save Version") { app.saveNamed() }.keyboardShortcut("s").disabled(!live); Button("Rename…") { app.renaming = true }.disabled(!live); Button("Duplicate") { app.duplicateSong() }.disabled(!live); Button("Show in Finder") { if let u = app.store?.url { NSWorkspace.shared.activateFileViewerSelecting([u]) } }.disabled(!live); Divider(); Button("Import Audio…") { app.importPanel() }.keyboardShortcut("i").disabled(!live); Button("Export…") { app.exporting = true }.keyboardShortcut("e").disabled(!live) }
        CommandGroup(replacing: .undoRedo) { Button(app.undoName) { typing(false) { app.undo() } }.keyboardShortcut("z").disabled(!app.writing && (!live || !app.canUndo)); Button(app.redoName) { typing(true) { app.redo() } }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!app.writing && (!live || !app.canRedo)) }
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { text(#selector(NSText.cut(_:))) { if app.surface?.copyOut() == true { _ = app.surface?.dropSelection() } else { app.cutPicked() } } }.keyboardShortcut("x"); Button("Copy") { text(#selector(NSText.copy(_:))) { if app.surface?.copyOut() != true { app.copyPicked() } } }.keyboardShortcut("c")
            Button("Paste") { text(#selector(NSText.paste(_:))) { if app.surface?.pasteIn() != true { app.pasteNotes() } } }.keyboardShortcut("v"); Button("Delete") { text(#selector(NSText.delete(_:))) { if app.surface?.dropSelection() != true { app.deletePicked() } } }; Button("Select All") { text(#selector(NSText.selectAll(_:))) { if app.surface?.pickEverything() != true { app.pickAll() } } }.keyboardShortcut("a")
        }
        CommandMenu("Song") {
            Button("Find Anything…") { app.palette = true }.keyboardShortcut("k").disabled(!live); Divider()
            Button(app.playing ? "Stop" : "Play") { app.togglePlay() }.disabled(!live); Button(app.recording != nil ? "Finish Recording" : "Record") { app.record() }.keyboardShortcut("r").disabled(!live); Button("Keep What I Just Played") { app.keepRecent() }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(!live); Button("Tap a New Rhythm") { app.beginTap() }.keyboardShortcut("t").disabled(!live); Button(app.loopSection ? "Play the Song" : "Play the Pattern") { app.toggleLoop() }.keyboardShortcut("l").disabled(!live); Divider()
            Button("New Pattern") { app.newPattern() }.keyboardShortcut("p").disabled(!live); Button("New Vocal Pattern") { app.newVocalPattern() }.disabled(!live); Button("Duplicate Pattern") { app.newPattern(copy: true) }.keyboardShortcut("p", modifiers: [.command, .shift]).disabled(!live); Button("Repeat Selection") { if app.picked.isEmpty { _ = app.surface?.duplicateSelection() } else { app.duplicatePicked() } }.keyboardShortcut("d").disabled(!live); Button("Double the Pattern") { app.doubleSection() }.disabled(!live); Divider()
            Button("Balance All Levels") { app.balance() }.disabled(!live); Button("Find the Key") { app.findKey() }.disabled(!live); Divider()
            Button("Ask Claude…") { app.assistant.ask() }.keyboardShortcut("j").disabled(!live); Button("New Chat with Claude") { app.assistant.open = true; app.assistant.chat.startOver() }.keyboardShortcut("j", modifiers: [.command, .shift]).disabled(!live)
        }
        CommandMenu("Channel") { Group { Button("Choose a Sound") { app.choosing.toggle() }.keyboardShortcut("b"); Button("Add Samples…") { app.samplePanel() }; Button("Add Voice") { app.addVoice(); app.pane = .roll }; Divider(); Button("Previous Sound") { app.stepSound(-1) }.keyboardShortcut("["); Button("Next Sound") { app.stepSound(1) }.keyboardShortcut("]"); Divider(); Button("Duplicate Channel") { if let t = app.trackID { app.duplicateTrack(t) } }; Button("Delete Channel") { if let t = app.trackID { app.deleteTrack(t) } } }.disabled(!live) }
        CommandGroup(before: .sidebar) { Group { Button("Steps") { app.screen = .song; app.pane = .steps }.keyboardShortcut("1"); Button("Piano Roll") { app.screen = .song; app.pane = .roll }.keyboardShortcut("2"); Button("Mixer") { app.screen = app.screen == .mix ? .song : .mix }.keyboardShortcut("3"); Button("Lyrics") { app.writing.toggle() }.keyboardShortcut("4"); Button("Channel Settings") { app.inspecting.toggle() }.keyboardShortcut("6"); Button("Versions") { app.versions = true }.keyboardShortcut("5"); Button(app.browsing ? "Hide Browser" : "Show Browser") { app.browsing.toggle() }.keyboardShortcut("s", modifiers: [.command, .option]); Button(app.keysOpen ? "Hide Keyboard" : "Show Keyboard") { app.keysOpen.toggle() }.keyboardShortcut("k", modifiers: [.command, .shift]); Button("Zoom In") { app.surface?.zoomStep(1.4) }.keyboardShortcut("="); Button("Zoom Out") { app.surface?.zoomStep(1 / 1.4) }.keyboardShortcut("-"); Button("Zoom to Fit") { app.surface?.zoomToFit() }.keyboardShortcut("0"); Button(app.panelOpen ? "Hide Panel" : "Show Panel") { app.panelOpen.toggle() }.keyboardShortcut("i", modifiers: [.command, .option]) }.disabled(!live); Divider() }
    }
    /// Undo belongs to the words while you're writing, and to the song otherwise. Typing is a step in both, so the song's own copy of it isn't undone from here: that would bring back what was just taken away.
    private func typing(_ redo: Bool, else g: () -> Void) { if let v = NSApp.keyWindow?.firstResponder as? NSTextView, let u = v.undoManager, !v.isFieldEditor { if redo ? u.canRedo : u.canUndo { redo ? u.redo() : u.undo() } else if (redo ? app.redoName : app.undoName).hasSuffix("Edit Lyrics") { NSSound.beep() } else { g() } } else { g() } }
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
        if dx != 0 { if let i = a.song.sections.firstIndex(where: { $0.id == a.sectionID }), a.song.sections.indices.contains(i + dx) { a.open(pattern: a.song.sections[i + dx].id) }; return true }
        return false
    }
}
