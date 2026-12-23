import SwiftUI
import AppKit
import ComposrCore
import ComposrEngine

@main struct ComposrApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @State private var app = AppModel()
    var body: some Scene {
        Window("Composr", id: "main") {
            RootView().environment(app).preferredColorScheme(.dark).tint(Look.now).frame(minWidth: 1080, minHeight: 680).onAppear { Keys.install(app); if ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] != nil { Task { ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] == "mic" ? await SelfTest.microphone(app) : ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] == "shots" ? await SelfTest.shots(app) : await SelfTest.run(app) } } }.onOpenURL { app.open($0) }
        }.defaultSize(width: 1380, height: 880).windowStyle(.hiddenTitleBar).commands { Menus(app: app) }
        Settings { SettingsView().environment(app).preferredColorScheme(.dark) }
    }
}
final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { NSApp.setActivationPolicy(ProcessInfo.processInfo.environment["COMPOSR_SILENT"] != nil ? .accessory : .regular);   // checks stay out of the way
        NSWindow.allowsAutomaticWindowTabbing = false }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { MainActor.assumeIsolated { AppModel.shared?.stop(); AppModel.shared?.saveNow() } }
}

/// One entry in the menus, the search palette and the keyboard.
struct Action: Identifiable {
    var id: String { group + title }
    var title: String, group: String, keys = "", icon = "circle"
    var run: @MainActor (AppModel) -> Void
    @MainActor static func all(_ a: AppModel) -> [Action] {
        var o: [Action] = [
            Action(title: a.playing ? "Stop" : "Play", group: "Play", keys: "Space", icon: a.playing ? "stop.fill" : "play.fill") { $0.togglePlay() }, Action(title: "Go to start", group: "Play", keys: "↩", icon: "backward.end.fill") { $0.rewind() },
            Action(title: a.loopSection ? "Play the whole song" : "Loop this section", group: "Play", keys: "L", icon: "repeat") { $0.toggleLoop() }, Action(title: "Metronome", group: "Play", keys: "M", icon: "metronome") { $0.metronome.toggle() }, Action(title: a.countIn ? "Turn off count-in" : "Turn on count-in", group: "Play", icon: "timer") { $0.countIn.toggle() },
            Action(title: "Record", group: "Play in", keys: "R", icon: "record.circle") { $0.record() }, Action(title: "Keep what I just played", group: "Play in", keys: "⇧R", icon: "clock.arrow.circlepath") { $0.keepRecent() }, Action(title: "Play in notes", group: "Play in", keys: "N", icon: "pianokeys") { $0.screen = .write; $0.tab = .part; $0.entry == .notes ? $0.endEntry() : $0.beginNotes() },
            Action(title: "Tap the rhythm", group: "Play in", keys: "T", icon: "hand.tap") { $0.screen = .write; $0.tab = .part; $0.entry == .tap ? $0.endEntry() : $0.beginTap() }, Action(title: a.keysOpen ? "Hide keyboard" : "Show keyboard", group: "Play in", keys: "K", icon: "keyboard") { $0.keysOpen.toggle() },
            Action(title: "Browse sounds", group: "Sound", keys: "B", icon: "square.grid.2x2") { $0.browser.toggle() },
            Action(title: "New instrument track", group: "Track", keys: "⌘T", icon: "plus") { $0.addTrack(.instrument) }, Action(title: "New drum track", group: "Track", icon: "plus") { $0.addTrack(.drums) }, Action(title: "New audio track", group: "Track", icon: "mic") { $0.addTrack(.audio) }, Action(title: "New bus", group: "Track", icon: "arrow.triangle.merge") { $0.addTrack(.bus) },
            Action(title: "Duplicate track", group: "Track", icon: "plus.square.on.square") { if let t = $0.trackID { $0.duplicateTrack(t) } }, Action(title: "Delete track", group: "Track", icon: "trash") { if let t = $0.trackID { $0.deleteTrack(t) } }, Action(title: "Mute track", group: "Track", icon: "speaker.slash") { $0.editTrack { $0.mute.toggle() } }, Action(title: "Solo track", group: "Track", keys: "S", icon: "headphones") { $0.editTrack { $0.solo.toggle() } },
            Action(title: "Add a line to this part", group: "Track", icon: "plus") { $0.addLane() }, Action(title: "Import audio…", group: "Track", keys: "⌘I", icon: "waveform") { $0.importPanel() }, Action(title: "Make an instrument from an audio file…", group: "Track", icon: "waveform.badge.plus") { $0.importPanel(asSampler: true) },
            Action(title: "New section", group: "Song", icon: "plus.rectangle") { $0.addSection() }, Action(title: "New section from this one", group: "Song", icon: "plus.rectangle.on.rectangle") { $0.addSection(copying: true) }, Action(title: "Repeat this block", group: "Song", keys: "⌘D", icon: "plus.square.on.square") { $0.duplicateUse() }, Action(title: "Remove this block", group: "Song", icon: "minus.square") { if let u = $0.useID { $0.removeUse(u) } },
            Action(title: a.onlyHere ? "Edit every use of this section" : "Edit only this block", group: "Song", icon: "square.dashed") { $0.onlyHere.toggle() },
            Action(title: "Save version", group: "Versions", keys: "⌘S", icon: "bookmark") { $0.saveVersion(); $0.notice = "Version saved." }, Action(title: "Compare with the last version", group: "Versions", icon: "arrow.left.arrow.right") { a in if let c = a.history.headCommit { a.startCompare(c) } }, Action(title: "Switch between the two versions", group: "Versions", keys: "C", icon: "arrow.left.arrow.right") { $0.flip() },
            Action(title: "Export…", group: "File", keys: "⌘E", icon: "square.and.arrow.up") { $0.exporting = true }, Action(title: "New song…", group: "File", keys: "⌘N", icon: "doc") { $0.stop(); $0.showStart = true }, Action(title: "Open…", group: "File", keys: "⌘O", icon: "folder") { $0.openPanel() },
            Action(title: "Undo", group: "Edit", keys: "⌘Z", icon: "arrow.uturn.backward") { $0.undo() }, Action(title: "Redo", group: "Edit", keys: "⇧⌘Z", icon: "arrow.uturn.forward") { $0.redo() },
        ]
        for (i, s) in Screen.allCases.enumerated() { o.append(Action(title: "Go to \(s.title)", group: "View", keys: "⌘\(i + 1)", icon: "rectangle") { $0.screen = s }) }
        for (i, s) in Articulation.Style.allCases.enumerated() { o.append(Action(title: "Length: \(s.title)", group: "Part", keys: "\(i + 1)", icon: "ruler") { $0.editLane { $0.articulation.style = s } }) }
        for t in PartTab.allCases { o.append(Action(title: "Show \(t.title.lowercased())", group: "View", icon: "rectangle") { $0.screen = .write; $0.tab = t }) }
        return o
    }
}
struct Menus: Commands {
    var app: AppModel
    var body: some Commands {
        CommandGroup(replacing: .newItem) { Button("New Song…") { app.stop(); app.showStart = true }.keyboardShortcut("n"); Button("Open…") { app.openPanel() }.keyboardShortcut("o")
            Menu("Open Recent") { ForEach(app.recents().prefix(12), id: \.self) { u in Button(u.deletingPathExtension().lastPathComponent) { app.open(u) } } } }
        CommandGroup(replacing: .saveItem) { Button("Save Version") { app.saveVersion(); app.notice = "Version saved." }.keyboardShortcut("s").disabled(!app.isOpen); Divider(); Button("Import Audio…") { app.importPanel() }.keyboardShortcut("i").disabled(!app.isOpen); Button("Export…") { app.exporting = true }.keyboardShortcut("e").disabled(!app.isOpen) }
        CommandGroup(replacing: .undoRedo) { Button("Undo") { app.undo() }.keyboardShortcut("z").disabled(!app.canUndo); Button("Redo") { app.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!app.canRedo) }
        CommandMenu("Song") {
            Button("Find Anything…") { app.palette = true }.keyboardShortcut("k"); Divider()
            Button(app.playing ? "Stop" : "Play") { app.togglePlay() }; Button(app.loopSection ? "Play Whole Song" : "Loop Section") { app.toggleLoop() }; Button("Record") { app.record() }; Button("Keep What I Just Played") { app.keepRecent() }; Divider()
            Button("New Section") { app.addSection() }; Button("Repeat Block") { app.duplicateUse() }.keyboardShortcut("d")
        }
        CommandMenu("Track") { Button("New Instrument") { app.addTrack(.instrument) }.keyboardShortcut("t"); Button("New Drums") { app.addTrack(.drums) }.keyboardShortcut("t", modifiers: [.command, .shift]); Button("New Audio Track") { app.addTrack(.audio) }.keyboardShortcut("t", modifiers: [.command, .option]); Button("New Bus") { app.addTrack(.bus) }; Divider(); Button("Browse Sounds") { app.browser.toggle() }.keyboardShortcut("b"); Button("Duplicate") { if let t = app.trackID { app.duplicateTrack(t) } }; Button("Delete") { if let t = app.trackID { app.deleteTrack(t) } } }
        CommandGroup(before: .sidebar) { ForEach(Array(Screen.allCases.enumerated()), id: \.1) { i, s in Button(s.title) { app.screen = s }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)"))) }; Divider(); ForEach(PartTab.allCases, id: \.self) { t in Button("Show \(t.title)") { app.screen = .write; app.tab = t } }; Divider() }
    }
}

/// Plain-key shortcuts, tapping, and the computer keyboard as a piano.
@MainActor enum Keys {
    static let piano: [UInt16: Int] = [0: 0, 13: 1, 1: 2, 14: 3, 2: 4, 3: 5, 17: 6, 5: 7, 16: 8, 4: 9, 32: 10, 38: 11, 40: 12, 31: 13, 37: 14, 35: 15, 41: 16, 39: 17]   // A W S E D F T G Y H U J K O L P ; '
    static let labels = ["A", "W", "S", "E", "D", "F", "T", "G", "Y", "H", "U", "J", "K", "O", "L", "P", ";", "'"]
    private static var pressed: [UInt16: Int] = [:], installed = false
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
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { n in MainActor.assumeIsolated { if (n.object as? NSWindow)?.title == "Composr" { letGo() } } }
        letGo()
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { pressed = [:]; app.releaseAll() } }
    }
    /// Clears the focus SwiftUI gives the first text field by itself.
    static func letGo() { for d in [0.0, 0.15, 0.5] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { guard AppModel.shared?.palette != true, let w = NSApp.windows.first(where: { $0.title == "Composr" }), !clicked(w) else { return }; w.makeFirstResponder(nil) } } }
    private static func clicked(_ w: NSWindow) -> Bool { NSApp.currentEvent.map { ($0.type == .leftMouseDown || $0.type == .keyDown) && w.firstResponder is NSTextView } ?? false }
    private static func handle(_ e: NSEvent, _ a: AppModel) -> Bool {
        let host = HostTime.host(e.timestamp), k = e.keyCode
        if e.type == .keyUp { if let p = pressed.removeValue(forKey: k) { a.up(p, host: host); return true }; return false }
        let typing = e.window?.firstResponder is NSTextView
        if typing || a.palette || a.exporting || a.showStart || !a.isOpen || !e.modifierFlags.intersection([.command, .control]).isEmpty || e.window?.title != "Composr" { return false }
        let shift = e.modifierFlags.contains(.shift), opt = e.modifierFlags.contains(.option)
        if a.entry == .tap {
            if k == 53 || k == 36 { a.endEntry(); return true }
            if e.isARepeat { return true }
            let id = 1000 + Int(k); pressed[k] = id; a.down(id, 0.8, host: host); return true
        }
        if a.keysOpen || a.entry == .notes {
            if let n = piano[k] { if !e.isARepeat { let p = a.octave + n; pressed[k] = p; a.down(p, shift ? 1 : 0.75, host: host) }; return true }
            if k == 6 { a.octave = max(12, a.octave - 12); return true }; if k == 7 { a.octave = min(96, a.octave + 12); return true }
        }
        if a.entry == .notes { if k == 47 || k == 48 { a.enterRest(); return true }; if k == 51 { a.deleteStep(); return true }; if k == 36 || k == 53 { a.endEntry(); return true } }
        if k == 53 { if a.recording != nil { a.stop(); return true }; if a.compare != nil { a.endCompare(); return true }; if a.keysOpen { a.keysOpen = false; return true }; a.stepIndex = nil; a.ordinals = []; return true }
        if k == 49 { if !e.isARepeat { a.togglePlay() }; return true }
        if k == 36 { a.rewind(); return true }
        if k == 51 || k == 117 { remove(a); return true }
        if [123, 124, 125, 126].contains(k) { return arrow(k, a, shift, opt) }
        guard !e.isARepeat, let c = e.charactersIgnoringModifiers?.lowercased() else { return false }
        switch c {
        case "r": shift ? a.keepRecent() : a.record(); case "l": a.toggleLoop(); case "m": a.metronome.toggle(); case "n": a.screen = .write; a.tab = .part; a.beginNotes(); case "t": a.screen = .write; a.tab = .part; a.beginTap(); case "k": a.keysOpen = true
        case "b": a.browser.toggle(); case "s": a.editTrack { $0.solo.toggle() }; case "c": a.flip()
        case "1", "2", "3", "4", "5": let s = Articulation.Style.allCases[Int(c)! - 1]; if let i = a.stepIndex { a.editLane { l in if l.steps.indices.contains(i) { l.steps[i].articulation = l.steps[i].articulation?.style == s ? nil : Articulation(s) } } } else { a.editLane { $0.articulation.style = s } }
        default: return false
        }
        return true
    }
    private static func remove(_ a: AppModel) {
        if !a.ordinals.isEmpty { let o = a.ordinals; a.editLane { l in for i in o { l.tweaks[i, default: Tweak()].muted = true } }; a.ordinals = [] } else if a.stepIndex != nil { a.deleteStep() } else if let c = a.clipID { a.editPart { p, _ in p.clips.removeAll { $0.id == c } }; a.clipID = nil }
    }
    private static func arrow(_ k: UInt16, _ a: AppModel, _ shift: Bool, _ opt: Bool) -> Bool {
        let dx = k == 123 ? -1 : k == 124 ? 1 : 0, dy = k == 126 ? 1 : k == 125 ? -1 : 0
        if !a.ordinals.isEmpty {
            let o = a.ordinals
            a.editLane(nil, "nudge") { l in for i in o { var t = l.tweaks[i] ?? Tweak(); if dx != 0 { t.shift += Double(dx) * (shift ? 0.25 : 1.0 / 48) }; if dy != 0 { t.pitch += shift ? dy * 12 : dy }; l.tweaks[i] = t.isEmpty ? nil : t } }
            return true
        }
        if let l = a.lane, l.source == .written, let i = a.stepIndex {
            if dx != 0 { a.stepIndex = min(max(0, i + dx), l.steps.count - 1); return true }
            let key = a.song.key
            a.editLane(nil, "step") { l in for n in l.steps[i].notes.indices { let p = l.steps[i].notes[n].pitch; l.steps[i].notes[n].pitch = min(120, max(12, shift ? p + dy * 12 : opt ? p + dy : key.moveInScale(p, by: dy))) } }
            if let t = a.trackID, let p = a.lane?.steps[i].notes.first?.pitch, !a.playing { a.engine.audition(t, p) }
            return true
        }
        if dy != 0 { let list = a.song.tracks.filter { $0.kind != .master && $0.kind != .bus }; if let i = list.firstIndex(where: { $0.id == a.trackID }), list.indices.contains(i - dy) { a.trackID = list[i - dy].id }; return true }
        if dx != 0 { if let i = a.song.arrangement.firstIndex(where: { $0.id == a.useID }), a.song.arrangement.indices.contains(i + dx) { a.select(use: a.song.arrangement[i + dx].id) }; return true }
        return false
    }
}
