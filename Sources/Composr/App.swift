import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI

@main struct ComposrApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @State private var app = AppModel()
    var body: some Scene {
        Window("Composr", id: "main") {
            RootView().environment(app).frame(minWidth: 960, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity).onAppear {
                Keys.install(app)
                MediaKeys.install(app)
                if let t = ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] { Task { await SelfTest.start(t, app) } }
            }.onOpenURL { app.open($0) }
        }.defaultSize(width: 1320, height: 820).windowToolbarStyle(.unified).commands { Menus(app: app) }
        Window("Score", id: "score") { ScoreView().environment(app).frame(minWidth: 480, minHeight: 400) }.defaultSize(
            width: 760, height: 900
        )
        .restorationBehavior(.disabled).commandsRemoved()
        Window("Movie", id: "movie") { MovieView().environment(app).frame(minWidth: 520, minHeight: 300) }.defaultSize(
            width: 720, height: 450
        )
        .restorationBehavior(.disabled).commandsRemoved()
        Window("Composr Help", id: "help") { HelpView() }.windowResizability(.contentSize).defaultPosition(.center).restorationBehavior(
            .disabled
        ).commandsRemoved()
        Settings { SettingsView().environment(app) }
    }
}
final class Delegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ n: Notification) { Quiet.begin() }
    func applicationDidFinishLaunching(_ n: Notification) {
        signal(SIGPIPE, SIG_IGN)  // writing to a helper that just quit is an error to handle, not a reason to quit too
        NSApp.setActivationPolicy(
            ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] != nil && ProcessInfo.processInfo.environment["COMPOSR_MENUS"] == nil
                ? .accessory : .regular)
        NSWindow.allowsAutomaticWindowTabbing = false
    }
    /// In a test without a window, a dialog is the last one there is. With it the test ended, halfway and as if all were well.
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { !Quiet.on }
    func applicationWillTerminate(_ n: Notification) {
        if Quiet.on {
            print("FAIL  the app quit in the middle of the test")
            fflush(stdout)
            exit(4)
        }
        MainActor.assumeIsolated {
            AppModel.shared?.leave()
            AppModel.shared?.assistant.stop()
        }
    }
}

/// One command in the menus.
@MainActor struct Action: Identifiable {
    var id: String, title: String, key: KeyEquivalent?, mods: EventModifiers, ai: String, on: Bool, checked: Bool?, run: () -> Void
    /// `ai` is how Claude does the same thing: a tool, or a tool and what to ask it for. It has no default on purpose: you and the AI have the same features, and a test checks it.
    /// `checked` is for one of several things to choose from, like the editors: the one that's on has a checkmark.
    init(
        _ title: String, id: String? = nil, _ key: KeyEquivalent? = nil, _ mods: EventModifiers = .command, ai: String, on: Bool = true,
        checked: Bool? = nil, _ run: @escaping () -> Void
    ) {
        self.id = id ?? title
        self.title = title
        self.key = key
        self.mods = mods
        self.ai = ai
        self.on = on
        self.checked = checked
        self.run = run
    }

    static func all(_ a: AppModel) -> [Action] { menus(a).flatMap { $0.1.flatMap { $0 } } }
    /// By the menu they're in.
    static func menus(_ a: AppModel) -> [(String, [[Action]])] {
        [
            ("File", new(a) + save(a) + file(a)), ("Edit", edit(a) + find(a) + notes(a)), ("Transport", transport(a)), ("Song", song(a)),
            ("Region", region(a)), ("Track", channel(a)), ("View", view(a)),
        ]
    }
    static func edit(_ a: AppModel) -> [[Action]] {
        [
            [
                Action("Deselect All", "a", [.command, .shift], ai: "show") {
                    // In a text it's the text's own selection.
                    if let v = NSApp.keyWindow?.firstResponder as? NSTextView {
                        v.setSelectedRange(NSRange(location: NSMaxRange(v.selectedRange()), length: 0))
                        return
                    }
                    a.picked = []
                    a.regionsPicked = []
                    a.span = nil
                    _ = a.surface?.letGo()
                }
            ],
            [
                Action("Duplicate", "d", ai: "change region") {
                    if a.picked.isEmpty { _ = a.surface?.duplicateSelection() } else { a.duplicatePicked() }
                }, Action("Split at Playhead", "t", ai: "change region") { a.splitAtPlayhead() },
                Action("Quantize Notes", "u", ai: "change edit_notes") { a.quantize() },
                Action("Words on Notes…", ai: "change notes", on: a.track?.kind == .instrument && !a.picked.isEmpty) { a.typeWords() },
            ],
        ]
    }
    /// Puts the cursor into the search field that's on screen, or the one of the browser.
    static func find(_ a: AppModel) -> [[Action]] {
        [[Action(a.showStart || !a.isOpen ? "Find Songs…" : "Find Sounds…", id: "Find", "f", ai: "find") { a.search() }]]
    }
    static func new(_ a: AppModel) -> [[Action]] {
        [
            [
                Action("New Song", "n", ai: "songs new") { a.newSong() }, Action("Songs…", "o", ai: "songs list") { a.showLibrary() },
                Action("Open Other…", "o", [.command, .shift], ai: "songs open") { a.openPanel() },
            ]
        ]
    }
    static func save(_ a: AppModel) -> [[Action]] {
        [
            [
                Action("Save Version", "s", ai: "versions save") { a.saveNamed() },
                Action("Versions…", "5", ai: "versions list") { a.versions = true },
            ],
            [
                Action("Import Audio or MIDI…", "i", ai: "samples use") { a.importPanel() },
                Action("Export…", "e", ai: "export") { a.exporting = true },
            ],
            [
                Action("Print Score…", id: "Print", "p", ai: "show score", on: a.isOpen) {
                    a.printing = true
                    a.scoring = true
                }
            ],
        ]
    }
    /// Works for the open song, and in the list of songs for the one that's selected.
    static func file(_ a: AppModel) -> [[Action]] {
        let u = a.songInQuestion
        let list = a.showStart || !a.isOpen
        let many = list && !a.songsPicked.isEmpty
        return [
            [
                Action("Rename Song…", ai: "songs rename", on: u != nil) { if list { a.songRenaming = u } else { a.renaming = true } },
                Action("Duplicate Song", ai: "songs duplicate", on: u != nil) {
                    if let u, list { a.duplicate(file: u) } else { a.duplicateSong() }
                },
                Action("Save as Template…", ai: "songs save_template", on: !list && a.isOpen) { a.saveTemplate() },
                Action("Notes About the Song…", ai: "change song", on: !list && a.isOpen) { a.jotting = true },
                Action("Recordings and Samples…", ai: "songs audio", on: !list && a.isOpen) { a.listingAudio = true },
                Action("Clean Up Unused Recordings…", ai: "songs clean_up", on: !list && a.isOpen && a.recording == nil) { a.askCleanUp() },
                Action("Show in Finder", ai: "songs list", on: u != nil || many) {
                    NSWorkspace.shared.activateFileViewerSelecting(list ? Array(a.songsPicked) : u.map { [$0] } ?? [])
                },
            ],
            [
                Action("Move Song to Trash", list ? .delete : nil, ai: "songs trash", on: u != nil || many) {
                    if let v = NSApp.keyWindow?.firstResponder as? NSTextView {
                        v.deleteToBeginningOfLine(nil)
                    } else if list {
                        a.trash(Array(a.songsPicked))
                    } else {
                        a.trashing = u
                    }
                }
            ],
        ]
    }
    static func transport(_ a: AppModel) -> [[Action]] {
        [
            [
                Action(a.playing ? "Stop" : "Play", id: "Play", ai: "play") { a.togglePlay() },
                Action(a.recording != nil ? "Stop Recording" : "Record", id: "Record", "r", ai: "play record") { a.record() },
                Action("Capture Last Performance", "r", [.command, .shift], ai: "play keep_last") { a.keepRecent() },
                Action("Go to Beginning", ai: "play song") { a.rewind() },
                Action("Go to Position…", "g", ai: "play song", on: a.isOpen) { a.askPosition() },
                Action("Previous Bar", .leftArrow, [.command, .option], ai: "play song", on: a.isOpen) { a.step(bars: -1) },
                Action("Next Bar", .rightArrow, [.command, .option], ai: "play song", on: a.isOpen) { a.step(bars: 1) },
                Action("Previous Part", .leftArrow, [.command, .control], ai: "play song", on: a.isOpen) { a.step(parts: -1) },
                Action("Next Part", .rightArrow, [.command, .control], ai: "play song", on: a.isOpen) { a.step(parts: 1) },
                Action("Play Selection", ai: "play part", on: a.selectedTime != nil) { if let t = a.selectedTime { a.play(from: t.a) } },
            ],
            [
                Action(a.loopRange != nil ? "Turn Loop Off" : "Turn Loop On", id: "Loop", "l", [.command, .shift], ai: "play loop") {
                    a.toggleCycle()
                }
            ],
            [
                Action("Play Slower", ai: "settings playback_speed", on: a.pace > 0.51 && a.recording == nil) {
                    a.pace = max(0.5, a.pace - 0.1)
                },
                Action("Play Faster", ai: "settings playback_speed", on: a.pace < 1.49 && a.recording == nil) {
                    a.pace = min(1.5, a.pace + 0.1)
                },
                Action("Normal Speed", ai: "settings playback_speed", on: a.pace != 1 && a.recording == nil) { a.pace = 1 },
            ],
            [
                Action(
                    a.autoWrite == .off ? "Record Automation" : "Stop Recording Automation", id: "Record Automation", "a",
                    [.command, .control],
                    ai: "settings record_automation"
                ) { a.autoWrite = a.autoWrite == .off ? .touch : .off }
            ],
            [
                Action(
                    a.metronome ? "Turn Metronome Off" : "Turn Metronome On", id: "Metronome", "m", [.command, .shift],
                    ai: "settings metronome"
                ) { a.metronome.toggle() },
                Action(
                    a.hearsGuide || a.song.guides.isEmpty ? "Mute Guide Melody" : "Play Guide Melody", id: "Guide Melody",
                    ai: "change edit_track", on: !a.song.guides.isEmpty
                ) { a.hearGuide(!a.hearsGuide) },
                Action(a.countIn ? "Turn Count-In Off" : "Turn Count-In On", id: "Count-In", ai: "settings count_in") {
                    a.countIn.toggle()
                },
            ],
        ]
    }
    static func song(_ a: AppModel) -> [[Action]] {
        [
            [
                Action("Detect Key", ai: "change song") { a.findKey() }, Action("Transpose Up", ai: "change song") { a.transposeSong(1) },
                Action("Transpose Down", ai: "change song") { a.transposeSong(-1) },
            ],
            [
                Action("Balance Levels", ai: "change balance", on: !a.balancing) { a.balance() },
                Action("Master for Streaming", ai: "change master", on: a.finishing == nil) { a.master(to: -14) },
                Action("Check Before Release…", ai: "listen check") { a.checking = true },
            ],
            [Action("Listen to a Reference Song…", ai: "reference") { a.referencing = true }],
        ]
            + [
                [
                    Action("Write Lyrics", id: "Lyrics", "4", ai: "show lyrics") {
                        if a.writing, LyricsText.typing || a.singing {
                            a.writing = false
                        } else {
                            a.writing = true
                            LyricsText.focus()
                        }
                    }
                ]
            ]
            + (a.usesClaude
                ? [
                    [
                        Action("Ask Claude…", "j", ai: "look") { a.assistant.ask() },
                        Action("New Chat with Claude", "j", [.command, .shift], ai: "look") {
                            a.assistant.open = true
                            a.assistant.chat.startOver()
                        },
                    ]
                ] : [])
    }
    /// What can be done to the selected notes, or to all of them.
    static func notes(_ a: AppModel) -> [[Action]] {
        let some = a.track?.kind == .instrument && !a.gridNotes.isEmpty
        func act(_ t: NoteTool) -> Action {
            Action(t.title, ai: "change edit_notes", on: some || t.forDrums && a.isDrums && a.part?.lanes.isEmpty == false) { a.use(t) }
        }
        return [
            [
                Action(
                    a.pickedNotes.isEmpty || a.pickedNotes.contains { !$0.muted } ? "Mute Notes" : "Unmute Notes", id: "Mute Notes", "m",
                    .control,
                    ai: "change edit_notes", on: some && !a.picked.isEmpty
                ) { a.muteNotes() }
            ], [act(.legato), act(.overlaps), act(.join)], [act(.half), act(.double), act(.reverse)],
            [act(.strumUp), act(.strumDown)], [act(.humanize), act(.vary), act(.thin)], [act(.fit), act(.invert)],
        ]
    }
    static func region(_ a: AppModel) -> [[Action]] {
        let some = a.span != nil || !a.regionsPicked.isEmpty
        let one = !a.chosenRegions.isEmpty
        let t = a.track
        return [
            [
                Action("New Region", "n", [.command, .option], ai: "change notes", on: a.isPlayable) {
                    if let t { a.newRegion(on: t.id, at: a.barAtHead) }
                },
                Action("Repeat", ai: "change region", on: some) { a.repeatSelection(1) },
                Action("Repeat\u{2026}", id: "RepeatTimes", "d", [.command, .shift], ai: "change time", on: some) { a.repeating = true },
                Action(
                    "Turn Repeats into Regions", ai: "change region",
                    on: a.chosenRegions.contains { u in a.song.region(u).map { $0.skip + $0.length > $0.natural + 0.01 } == true }
                ) { a.unloopPicked() },
                Action("Linked Copy After", ai: "change region", on: !a.regionsPicked.isEmpty) { a.repeatSelection(1, linked: true) },
                Action("Unlink from Its Copies", ai: "change region", on: one) {
                    let ids = a.chosenRegions
                    a.edit(label: "Unlink") { s in for u in ids { s.unlink(u) } }
                },
            ],
            [
                Action("Join Regions", "j", [.command, .option], ai: "change region", on: a.regionsPicked.count > 1) { a.joinRegions() },
                Action(
                    a.song.arrangement.contains { a.regionsPicked.contains($0.id) && $0.muted != true } || a.regionsPicked.isEmpty
                        ? "Mute Regions" : "Unmute Regions",
                    id: "Mute Regions", "m", [.command, .control], ai: "change region", on: one
                ) {
                    let ids = Set(a.chosenRegions)
                    let v = a.song.arrangement.contains { ids.contains($0.id) && $0.muted != true }
                    a.edit(label: v ? "Mute Region" : "Unmute Region") { s in
                        for i in s.arrangement.indices where ids.contains(s.arrangement[i].id) { s.arrangement[i].muted = v ? true : nil }
                    }
                },
                Action("Bounce in Place", ai: "samples bounce", on: one) { a.bouncePicked() },
                Action(
                    "Split into Instruments", ai: "samples split",
                    on: a.finishing == nil && a.chosenRegions.count == 1 && a.chosenRegions.first.flatMap { a.song.clip(in: $0) } != nil
                ) { a.splitPicked() },
                Action(
                    "Line Up with Song", ai: "change recording",
                    on: a.finishing == nil && a.chosenRegions.count == 1 && a.chosenRegions.first.flatMap { a.song.clip(in: $0) } != nil
                ) { a.lineUp() },
                Action(
                    "Audio to Notes", ai: "samples to_notes",
                    on: a.finishing == nil && a.chosenRegions.count == 1 && a.chosenRegions.first.flatMap { a.song.clip(in: $0) } != nil
                ) { a.notesFromPicked() },
                Action("Move to Playhead", ai: "change region", on: !a.regionsPicked.isEmpty) {
                    let ids = Array(a.regionsPicked)
                    let to = max(0, a.engine.beat())
                    a.edit(label: "Move to Playhead") { s in
                        let first = s.placed.filter { ids.contains($0.use.id) }.map(\.start).min() ?? 0
                        s.move(ids, by: to - first, curves: a.curvesFollow)
                    }
                },
                // For what leads up to something: a riser, a swoosh, a pickup.
                Action("Move End to Playhead", ai: "change region", on: !a.regionsPicked.isEmpty) {
                    let ids = Array(a.regionsPicked)
                    let to = max(0, a.engine.beat())
                    a.edit(label: "Move End to Playhead") { s in
                        let last = s.placed.filter { ids.contains($0.use.id) }.map(\.end).max() ?? to
                        s.move(ids, by: to - last, curves: a.curvesFollow)
                    }
                },
            ],
            [
                Action("Insert a Bar", ai: "change time") {
                    a.insertBars(1, at: a.song.barStart(a.span?.a ?? a.engine.beat()))
                },
                Action("Remove Selected Time", ai: "change time", on: a.span != nil) { a.removeTime() },
                Action("Name This Part\u{2026}", ai: "change parts") {
                    if let t = a.span {
                        let m = Marker(name: a.freePartName, at: t.a, length: t.length, color: a.song.markers?.count ?? 0)
                        a.edit(label: "Add Part") { $0.place([m]) }
                        a.rename(marker: m.id, new: true)
                    } else {
                        a.addPart(at: a.barAtHead)
                    }
                },
            ],
            [Action("Delete Region", ai: "change region", on: some) { a.deleteSelection() }],
        ]
    }
    static func channel(_ a: AppModel) -> [[Action]] {
        let t = a.track
        let plays = t != nil && t?.kind != .master
        return [
            [
                Action("Choose Sound…", "b", ai: "change edit_track", on: a.isPlayable) { a.chooseSound() },
                Action("Previous Sound", "[", ai: "change edit_track", on: a.isPlayable) { a.stepSound(-1) },
                Action("Next Sound", "]", ai: "change edit_track", on: a.isPlayable) { a.stepSound(1) },
            ],
            [
                Action("Add Drums", ai: "change add_track", on: a.isOpen) { a.addPlain(.drums) },
                Action("Add Instrument", ai: "change add_track", on: a.isOpen) { a.addPlain(.instrument) },
                Action("Add Effects Bus", ai: "change add_track", on: a.isOpen) {
                    a.addTrack(.bus)
                    a.screen = .mix
                },
                Action("Add Samples…", ai: "samples use") { a.samplePanel() },
                Action("Add Voice", ai: "change add_track") {
                    a.addVoice()
                    a.pane = .roll
                }, Action("Add Instrument from Audio File…", ai: "samples instrument") { a.importPanel(asSampler: true) },
                Action(a.song.guide == nil ? "Add Guide Melody" : "Show Guide Melody", id: "Add Guide Melody", ai: "change add_track") {
                    a.openGuide()
                },
                Action("Put Lyrics on Notes", ai: "change guide", on: a.song.guide != nil && a.lyrics?.isEmpty == false) { a.putWords() },
                Action("Add Tracks from Another Song…", ai: "songs bring_tracks") { a.bringing = true },
                Action("Match Takes", ai: "change match_takes", on: t?.kind == .audio && a.finishing == nil) { a.matchTakes() },
                Action(
                    a.stepInput.on ? "Turn Step Input Off" : "Turn Step Input On", id: "Step Input", ai: "change notes",
                    on: a.track?.kind == .instrument
                ) { a.toggleStepInput() },
                Action("Tuner…", ai: "show tuner") { a.tuner() },
                Action("Microphone Check…", ai: "show microphone check") { a.tuner(mic: true) },
                Action("Find Your Key…", ai: "listen microphone") { a.tuner(key: true) },
                Action(
                    "Choose Best Lines", ai: "change recording",
                    on: a.finishing == nil && a.recording == nil && a.useID.flatMap { a.song.clip(in: $0) }.map { $0.stretch == .voice && $0.takes.count > 1 } == true
                ) { a.bestLines() },
            ],
            [
                Action(t?.mute == true ? "Unmute" : "Mute", id: "Mute", "m", [.control, .shift], ai: "change edit_track", on: plays) {
                    a.editTrack(label: "Mute") { $0.mute.toggle() }
                },
                Action(t?.solo == true ? "Unsolo" : "Solo", id: "Solo", "s", [.control, .shift], ai: "change edit_track", on: plays) {
                    if let t = a.trackID { a.solo(t) }
                },
                Action("Turn Off All Solos", ai: "change edit_track", on: a.song.tracks.contains { $0.solo }) { a.clearSolos() },
                Action("Turn Off All Mutes", ai: "change edit_track", on: a.song.tracks.contains { $0.mute }) { a.clearMutes() },
                Action(
                    t?.monitor == true ? "Turn Input Monitoring Off" : "Turn Input Monitoring On", id: "Input Monitoring", "i", .control,
                    ai: "change edit_track", on: t?.kind == .audio
                ) { a.toggleMonitor() },
            ],
            [
                Action(
                    "Save Channel Preset…", ai: "change channel_preset", on: t.map { $0.kind != .instrument && $0.kind != .drums } == true
                ) {
                    if let t { a.saveChannel(t.id) }
                },
                Action(
                    "Duplicate Track", ai: "change duplicate_track", on: plays
                ) { if let t = a.trackID { a.duplicateTrack(t) } },
                Action("Delete Track", ai: "change delete_track", on: plays) {
                    if let t = a.trackID { a.deleteTrack(t) }
                },
            ],
        ]
    }
    static func view(_ a: AppModel) -> [[Action]] {
        let notes = a.track?.kind == .instrument
        let grid = a.screen == .song && a.tab == .notes
        /// What lies under the piano roll.
        func lane(_ n: String, _ l: ControlLane.Kind?) -> Action {
            Action(n, ai: "show piano roll", on: notes, checked: notes && grid && !a.listing && a.underNotes == l) { a.showLane(l) }
        }
        return [
            [
                Action("Steps", "1", ai: "show steps", checked: grid && a.isDrums) {
                    a.screen = .song
                    a.tab = .notes
                    a.pane = .steps
                },
                Action("Piano Roll", "2", ai: "show piano roll", checked: grid && notes && !a.listing) {
                    a.screen = .song
                    a.tab = .notes
                    a.pane = .roll
                    a.listing = false
                },
                Action("Event List", ai: "show event list", on: notes, checked: grid && notes && a.listing) {
                    a.screen = .song
                    a.showLane(a.underNotes)
                    a.listing = true
                },
                Action("Automation", "6", ai: "show automation", on: a.track != nil, checked: a.screen == .song && a.tab == .automation) {
                    a.screen = .song
                    a.tab = a.tab == .automation ? .notes : .automation
                },
            ],
            [lane("Velocity Lane", nil), lane("Pitch Bend Lane", .bend), lane("Modulation Lane", .mod), lane("Sustain Lane", .sustain)],
            [
                Action("Zoom In", "+", ai: "show steps") { a.surface?.zoomStep(1.4) },
                Action("Zoom Out", "-", ai: "show steps") { a.surface?.zoomStep(1 / 1.4) },
                Action("Zoom to Fit", "0", ai: "show steps") { a.surface?.zoomToFit() },
                Action("Zoom to Selection", ai: "show bars", on: a.span != nil || !a.regionsPicked.isEmpty) { a.zoomToSelection() },
            ],
            [
                Action(a.screen == .mix ? "Hide Mixer" : "Show Mixer", id: "Mixer", "3", ai: "show mixer") {
                    a.screen = a.screen == .mix ? .song : .mix
                },
                Action(a.scenes ? "Hide Scenes" : "Show Scenes", id: "Scenes", "g", [.command, .option], ai: "show scenes") {
                    a.scenes.toggle()
                },
                Action(a.keysOpen ? "Hide Musical Typing" : "Show Musical Typing", id: "Keyboard", "k", ai: "settings keyboard") {
                    a.keysOpen.toggle()
                },
                Action(a.scoring ? "Hide Score" : "Show Score", id: "Score", ai: "show score", on: a.isOpen) { a.scoring.toggle() },
                Action(a.watching ? "Hide Movie" : "Show Movie", id: "Movie", ai: "songs movie", on: a.isOpen) { a.watching.toggle() },
            ],
            [
                Action(a.browsing ? "Hide Browser" : "Show Browser", id: "Browser", "s", [.command, .control], ai: "settings browser") {
                    a.toggleBrowser()
                },
                Action(a.lyricsOpen ? "Hide Lyrics" : "Show Lyrics", id: "Lyrics Panel", ai: "show lyrics") { a.lyricsOpen.toggle() },
            ]
                + (a.usesClaude
                    ? [Action(a.claudeOpen ? "Hide Claude" : "Show Claude", id: "Claude", ai: "look") { a.claudeOpen.toggle() }] : [])
                + [
                    Action(a.panelOpen ? "Hide Inspector" : "Show Inspector", id: "Panel", "i", [.command, .option], ai: "show sound") {
                        a.panelOpen.toggle()
                    }
                ],
        ]
    }
}
struct Menus: Commands {
    var app: AppModel
    /// A song is on screen, so there's something for the commands to work on.
    private var live: Bool { app.isOpen && !app.showStart && !app.sheetUp && !YouTube.shared.inFront }
    @Environment(\.openWindow) private var window
    var body: some Commands {
        CommandGroup(replacing: .help) { Button("Composr Help") { window(id: "help") }.keyboardShortcut("?") }
        CommandGroup(replacing: .newItem) {
            MenuItems(groups: Action.new(app), live: !app.sheetUp)
            let _ = app.setups
            let ready = AppModel.templateList()
            Menu("New from Template") {
                ForEach(ready, id: \.self) { u in Button(u.deletingPathExtension().lastPathComponent) { app.newSong(from: u) } }
                if !ready.isEmpty {
                    Divider()
                    Button("Show Templates in Finder") { NSWorkspace.shared.activateFileViewerSelecting([ready[0]]) }
                }
            }.disabled(app.sheetUp || ready.isEmpty)
            Menu("Open Recent") {
                ForEach(app.recents.prefix(12), id: \.self) { u in Button(u.deletingPathExtension().lastPathComponent) { app.open(u) } }
            }.disabled(app.sheetUp)
        }
        // Replacing this group takes the system's Close away as well.
        CommandGroup(replacing: .saveItem) {
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w")
            Divider()
            MenuItems(groups: Array(Action.save(app).prefix(1)), live: live)
            Divider()
            MenuItems(groups: Action.file(app), live: !app.sheetUp)
            Divider()
            MenuItems(groups: Array(Action.save(app).dropFirst()), live: live)
        }
        CommandGroup(replacing: .undoRedo) {
            Button(YouTube.shared.inFront ? "Undo" : app.showStart && !app.trashed.isEmpty ? "Undo Move to Trash" : app.undoName) {
                if !YouTube.shared.inFront, app.showStart, !app.trashed.isEmpty { app.putBack() } else { typing(false) { app.undo() } }
            }.keyboardShortcut("z").disabled(
                !YouTube.shared.inFront && !(app.showStart && !app.trashed.isEmpty) && !app.writing && (!live || !app.canUndo))
            Button(YouTube.shared.inFront ? "Redo" : app.redoName) { typing(true) { app.redo() } }.keyboardShortcut(
                "z", modifiers: [.command, .shift]
            ).disabled(!YouTube.shared.inFront && !app.writing && (!live || !app.canRedo))
            Menu("Undo History") {
                ForEach(Array(app.undoStack.suffix(25).reversed().enumerated()), id: \.offset) { i, s in
                    Button("Back to Before \(s.label ?? "Change")") { app.undo(steps: i + 1) }
                }
            }.disabled(!live || !app.canUndo)
        }
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { text(#selector(NSText.cut(_:))) { if app.surface?.cutOut() != true { app.cutPicked() } } }.keyboardShortcut("x")
            Button("Copy") { text(#selector(NSText.copy(_:))) { if app.surface?.copyOut() != true { app.copyPicked() } } }.keyboardShortcut(
                "c")
            Button("Paste") { text(#selector(NSText.paste(_:))) { if app.surface?.pasteIn() != true { app.pasteNotes() } } }
                .keyboardShortcut("v")
            Button("Delete") { text(#selector(NSText.delete(_:))) { if app.surface?.dropSelection() != true { app.deletePicked() } } }
            Button("Select All") { text(#selector(NSText.selectAll(_:))) { if app.surface?.pickEverything() != true { app.pickAll() } } }
                .keyboardShortcut("a")
            MenuItems(groups: Array(Action.edit(app).prefix(1)), live: live)
            Divider()
            MenuItems(groups: Action.find(app), live: !app.sheetUp && !YouTube.shared.inFront)
            Divider()
            Group {
                MenuItems(groups: Array(Action.edit(app).dropFirst()), live: live)
                Picker("Quantize Strength", selection: Bindable(app).quantizeStrength) {
                    ForEach([100, 90, 75, 50, 25], id: \.self) { Text("\($0)%").tag($0) }
                }
                Menu("Change Notes") { MenuItems(groups: Action.notes(app), live: live) }
            }.disabled(!live)
        }
        CommandMenu("Transport") { MenuItems(groups: Action.transport(app), live: live) }
        CommandMenu("Song") { MenuItems(groups: Action.song(app), live: live) }
        CommandMenu("Region") {
            MenuItems(groups: Action.region(app), live: live)
        }
        CommandMenu("Track") { MenuItems(groups: Action.channel(app), live: live) }
        CommandGroup(before: .sidebar) {
            MenuItems(groups: Action.view(app), live: live)
            Divider()
        }
    }
    /// Undo belongs to the words while you're writing, and to the song otherwise. Typing is a step in both, so the song's own copy of it isn't undone from here: that would bring back what was just taken away.
    private func typing(_ redo: Bool, else g: () -> Void) {
        if YouTube.shared.inFront {
            let u = NSApp.keyWindow?.firstResponder?.undoManager
            if redo { u?.redo() } else { u?.undo() }
        } else if let v = NSApp.keyWindow?.firstResponder as? NSTextView, let u = v.undoManager, !v.isFieldEditor {
            if redo ? u.canRedo : u.canUndo {
                redo ? u.redo() : u.undo()
            } else if (redo ? app.redoName : app.undoName).hasSuffix("Edit Lyrics") {
                beep()
            } else {
                g()
            }
        } else {
            g()
        }
    }
    /// Edit commands belong to a text field while one is being typed in, and to the notes otherwise.
    private func text(_ a: Selector, else f: () -> Void) {
        if NSApp.keyWindow?.firstResponder is NSTextView || !live { NSApp.sendAction(a, to: nil, from: nil) } else { f() }
    }
}
/// Commands with a line between groups.
struct MenuItems: View {
    var groups: [[Action]], live = true
    var body: some View {
        ForEach(Array(groups.enumerated()), id: \.0) { i, g in
            if i > 0 { Divider() }
            ForEach(g) { a in
                if Shortcuts.shared.isOwn(a) {
                    // Your own keys are taken as they are. The usual ones move to where they're easy to reach on your keyboard.
                    if let k = Shortcuts.shared.current(a) {
                        button(a).keyboardShortcut(KeyEquivalent(k.key), modifiers: k.mods, localization: .custom)
                    } else {
                        button(a)
                    }
                } else if let k = a.key {
                    button(a).keyboardShortcut(k, modifiers: a.mods)
                } else {
                    button(a)
                }
            }
        }
    }
    @ViewBuilder private func button(_ a: Action) -> some View {
        if let on = a.checked {
            Toggle(a.title, isOn: Binding(get: { on }, set: { _ in a.run() })).disabled(!live || !a.on)
        } else {
            Button(a.title) { a.run() }.disabled(!live || !a.on)
        }
    }
}

/// Plain-key shortcuts, and the computer keyboard as a piano.
@MainActor enum Keys {
    static let piano: [UInt16: Int] = [
        0: 0, 13: 1, 1: 2, 14: 3, 2: 4, 3: 5, 17: 6, 5: 7, 16: 8, 4: 9, 32: 10, 38: 11, 40: 12, 31: 13, 37: 14, 35: 15, 41: 16, 39: 17,
    ]  // A W S E D F T G Y H U J K O L P ; '
    /// What's printed on the keys that play, from the lowest up. On a German keyboard Z and Y are the other way round, and Ö and Ä follow the L.
    static var labels: [String] {
        if let k = printed { return k }
        let k = piano.sorted { $0.value < $1.value }.map { Keyboard.name($0.key) }
        printed = k
        return k
    }
    private static var printed: [String]?
    /// The keys that move an octave down and up.
    static var octaveKeys: (down: String, up: String) { (Keyboard.name(6), Keyboard.name(7)) }
    /// What the brackets that step through sounds are on this keyboard: ⌘Ö and ⌘Ä on a German one. macOS moves them there by itself.
    static var stepKeys: String {
        let l = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        let k = ["Previous Sound", "Next Sound"].compactMap { n in l.first { $0.title == n }?.keyEquivalent.uppercased() }.filter {
            !$0.isEmpty
        }
        return k.count == 2 ? "⌘\(k[0]) and ⌘\(k[1])" : "The Track menu"
    }
    /// The cursor is in a text.
    static var typing: Bool { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.firstResponder is NSTextView }
    /// Someone was typing when the window stopped being the active one.
    private static var writing = false
    private static var pressed: [UInt16: Int] = [:], installed = false, eraser = false
    static func install(_ app: AppModel) {
        if installed { return }
        installed = true
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in MainActor.assumeIsolated { handle(e, app) } ? nil : e }
        // Text fields hold the keyboard only while they're being edited; otherwise Space must play.
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { e in
            MainActor.assumeIsolated {
                guard let w = e.window, w.firstResponder is NSTextView, let c = w.contentView else { return }
                var v = c.hitTest(c.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow)
                while let x = v {
                    if x is NSTextField || x is NSTextView { return }
                    v = x.superview
                }
                w.makeFirstResponder(nil)
            }
            return e
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { n in
            MainActor.assumeIsolated {
                if (n.object as? NSWindow)?.identifier?.rawValue.hasPrefix("main") == true {
                    if writing {
                        writing = false
                        pickUp()
                    } else {
                        letGo()
                    }
                }
            }
        }
        // Coming back from another app, a popover or a sheet, the cursor is where it was. It was cleared once, and the next words played the drums.
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { n in
            MainActor.assumeIsolated {
                if let w = n.object as? NSWindow, w.identifier?.rawValue.hasPrefix("main") == true {
                    writing = wrote && w.firstResponder is NSTextView
                    pen = (w.firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : $0 }
                }
            }
        }
        NotificationCenter.default.addObserver(forName: NSPopover.willCloseNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated {
                app.popoverClosed = ProcessInfo.processInfo.systemUptime
                if !wrote {
                    writing = false
                    takeBack(app)
                }
                wrote = true
            }
        }
        // SwiftUI moves the cursor of the window below into a text field as soon as a popover opens, so what counts is where it was before.
        NotificationCenter.default.addObserver(forName: NSPopover.willShowNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { wrote = window?.firstResponder is NSTextView }
        }
        DistributedNotificationCenter.default().addObserver(forName: Keyboard.changed, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                printed = nil
                app.liveCount += 1
            }
        }
        letGo()
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                pressed = [:]
                app.releaseAll()
            }
        }
    }
    /// The text you were in. SwiftUI sometimes lets go of it while the window isn't in front.
    private static weak var pen: NSView?
    private static func pickUp() {
        for d in [0.0, 0.1, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) {
                guard let v = pen, let w = v.window, !(w.firstResponder is NSTextView),
                    !(NSApp.currentEvent.map { $0.type == .leftMouseDown && ProcessInfo.processInfo.systemUptime - $0.timestamp < 1 }
                        ?? false)
                else { return }
                w.makeFirstResponder(v)
            }
        }
    }
    /// Whether you were in a text when the open popover appeared. Without a popover it says nothing against it.
    private static var wrote = true
    private static var window: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true } }
    /// When something with a text field closes, SwiftUI hands the cursor to the next one it finds, like the message to Claude. The notes you played then were typed there. A field you click or ask for keeps it.
    static func takeBack(_ a: AppModel) {
        let asked = a.assistant.chat.focus
        for d in [0.02, 0.1, 0.3, 0.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) {
                guard a.assistant.chat.focus == asked, NSApp.currentEvent?.type != .leftMouseDown, let w = window,
                    w.firstResponder is NSTextView
                else { return }
                w.makeFirstResponder(nil)
            }
        }
    }
    /// The browser slides away with its list still in the window. The keys would go on working in there, unseen.
    static func leaveList() {
        for d in [0.02, 0.15, 0.4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) {
                guard AppModel.shared?.browsing == false, let w = window, w.firstResponder is NSTableView else { return }
                w.makeFirstResponder(nil)
            }
        }
    }
    /// Clears the focus SwiftUI gives the first text field by itself.
    static func letGo() {
        for d in [0.0, 0.15, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) {
                guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }), !clicked(w) else { return }
                w.makeFirstResponder(nil)
            }
        }
    }
    private static func clicked(_ w: NSWindow) -> Bool {
        NSApp.currentEvent.map { ($0.type == .leftMouseDown || $0.type == .keyDown) && w.firstResponder is NSTextView } ?? false
    }
    private static func handle(_ e: NSEvent, _ a: AppModel) -> Bool {
        let host = HostTime.host(e.timestamp)
        let k = e.keyCode
        if e.type == .keyUp {
            if k == 51 || k == 117 { a.surface?.endErase() }
            if let p = pressed.removeValue(forKey: k) {
                a.up(p, host: host)
                return true
            }
            return false
        }
        let typing = e.window?.firstResponder is NSTextView
        // From the search field on into what was found.
        if typing, k == 125, a.browsing, e.window === window,
            ((e.window?.firstResponder as? NSTextView)?.delegate as? NSView) is NSSearchField
        {
            a.browser.cursor = .list
            return true
        }
        if typing, k == 125 || k == 126, a.choosing, let f = a.stepFound, e.window?.identifier?.rawValue.hasPrefix("main") != true {
            f(k == 125 ? 1 : -1)
            return true
        }
        if typing || a.exporting || a.referencing || a.versions || a.showStart || !a.isOpen
            || !e.modifierFlags.intersection([.command, .control]).isEmpty || e.window?.identifier?.rawValue.hasPrefix("main") != true
        {
            return false
        }
        let shift = e.modifierFlags.contains(.shift)
        let opt = e.modifierFlags.contains(.option)
        // In a list, arrows and Return are the list's, and Delete is nobody's. They used to move and delete what was selected in the song.
        if e.window?.firstResponder is NSTableView, [36, 51, 117, 123, 124, 125, 126].contains(k) { return k == 51 || k == 117 }
        if k == 53 {
            escape(a)
            return true
        }
        // Tapping in the lyrics: the big keys tap. They'd stop the music or jump to its start, just when you mean "now".
        if a.timingLines != nil, k == 49 || k == 36 {
            if !e.isARepeat { if a.playing { a.tapLine() } else { a.togglePlay() } }
            return true
        }
        // Letters always play. Nothing else is ever on a letter.
        if a.isPlayable, a.screen == .song, let n = piano[k] {
            if !e.isARepeat, let p = a.isDrums ? padFor(n) : a.octave + n {
                pressed[k] = p
                a.down(p, shift ? 1 : 0.78, host: host)
            }
            return true
        }
        if a.isPlayable, !a.isDrums {
            if k == 6 {
                a.octave = max(24, a.octave - 12)
                return true
            }
            if k == 7 {
                a.octave = min(84, a.octave + 12)
                return true
            }
        }
        // Space stops whatever is sounding. A sound from the browser counts.
        if k == 49 {
            if !e.isARepeat { if !a.playing, a.recording == nil, Preview.shared.playing { Preview.shared.stop() } else { a.togglePlay() } }
            return true
        }
        if k == 36 {
            a.rewind()
            return true
        }
        if a.stepsIn, a.picked.isEmpty, k == 51 || k == 123 || k == 124 {
            if k == 51 { a.stepBack() } else { a.step(rest: k == 124 ? 1 : -1) }
            return true
        }
        if k == 51 || k == 117 {
            remove(a, again: e.isARepeat)
            return true
        }
        if [123, 124, 125, 126].contains(k) { return arrow(k, a, shift, opt) }
        return false
    }
    private static func escape(_ a: AppModel) {
        // Quiet first: a long sound shouldn't have to be waited out.
        if !a.playing, a.recording == nil { a.engine.silence() }
        if Preview.shared.playing {
            Preview.shared.stop()
            return
        }
        if a.recording != nil {
            a.stop()
        } else if a.timingLines != nil {
            a.cancelTiming()
        } else if a.tab == .notes, !a.picked.isEmpty {
            a.picked = []
        } else if a.surface?.letGo() == true {
        } else if a.tab == .automation {
            a.tab = .notes
        } else if a.review != nil {
            a.review = nil
        } else if a.overlap != nil {
            a.overlap = nil
        } else if a.assistant.offer != nil {
            a.assistant.dismiss()
        } else if a.compare != nil {
            a.endCompare()
        } else if a.stepInput.on {
            a.stepInput.on = false
        } else if a.keysOpen {
            a.keysOpen = false
        }
    }
    /// Home row first: kick, snare, clap, hats. The row above holds the extras.
    private static let homeRow = [0, 2, 4, 5, 7, 9, 11, 12, 14, 16, 17], upperRow = [1, 3, 6, 8, 10, 13, 15]
    private static func padFor(_ n: Int) -> Int? {
        (homeRow + upperRow).firstIndex(of: n).flatMap { DrumKit.slots.indices.contains($0) ? DrumKit.slots[$0].0 : nil }
    }
    static func padLabel(_ pitch: Int) -> String {
        DrumKit.slots.firstIndex { $0.0 == pitch }.flatMap { i in
            let o = homeRow + upperRow
            return o.indices.contains(i) ? labels[o[i]] : nil
        } ?? ""
    }
    /// Delete takes the selection. With nothing selected it takes what's under the pointer, and sweeps while held.
    private static func remove(_ a: AppModel, again: Bool) {
        guard a.screen == .song else { return }
        if !again {
            eraser = false
            if a.tab == .notes, !a.picked.isEmpty {
                a.deletePicked()
                return
            }
            if a.surface?.dropSelection() == true { return }
            eraser = true
        }
        if eraser { _ = a.surface?.beginErase() }
    }
    private static func arrow(_ k: UInt16, _ a: AppModel, _ shift: Bool, _ opt: Bool) -> Bool {
        let dx = k == 123 ? -1 : k == 124 ? 1 : 0
        let dy = k == 126 ? 1 : k == 125 ? -1 : 0
        if a.tab != .notes || a.picked.isEmpty, a.screen == .song, a.surface?.nudge(dx, dy, fine: opt) == true { return true }
        if a.tab == .notes, !a.picked.isEmpty {
            let key = a.keyHere
            let step = opt ? 1.0 / 96 : a.snap
            a.nudgePicked(Double(dx) * (shift ? a.barHere : step)) { p in
                dy == 0 ? p : shift ? p + dy * 12 : opt || !a.onlyKeyNotes ? p + dy : key.moveInScale(p, by: dy)
            }
            if dy != 0, a.picked.count == 1, let p = a.pickedNotes.first?.pitch { a.hear([p]) }
            return true
        }
        if dy != 0 {
            // The tracks you see: not the hidden ones, and a folded group once.
            let list = a.rows
            if let i = list.firstIndex(where: { $0.id == a.trackID }), list.indices.contains(i - dy) { a.trackID = list[i - dy].id }
            return true
        }
        // Left and right move the playhead by a bar, or a beat with ⌥. They never take what you're working on away.
        if dx != 0 {
            guard a.recording == nil else { return true }
            let b = a.engine.beat()
            let l = a.song.barLines
            let one = l.run(at: dx > 0 ? b : b - 0.01).unit
            let to =
                opt
                ? max(0, dx > 0 ? ((b + 0.01) / one).rounded(.down) * one + one : ((b - 0.01) / one).rounded(.up) * one - one)
                : max(0, dx > 0 ? l.up(b + 0.01) : l.down(b - 0.01))
            a.seek(to)
            return true
        }
        return false
    }
}
