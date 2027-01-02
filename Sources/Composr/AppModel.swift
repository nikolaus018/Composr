import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import ComposrReference
import Observation
import SwiftUI
import UniformTypeIdentifiers

typealias SongSection = ComposrCore.Section

enum Screen: String, CaseIterable { case song, mix }
enum PartTab: String, CaseIterable {
    case notes, automation
    var title: String { rawValue.capitalized }
}
@MainActor @Observable final class AppModel {
    let engine = AudioEngine()
    // Document
    var song = Song(name: "Untitled") {
        didSet {
            let h = Head(song)
            if h != head { head = h }
            if song.lyrics != lyrics { lyrics = song.lyrics }
            keepChosen()
        }
    }
    /// The chosen track on its own. Whoever shows its settings asks for this, and rests while notes are moved or other tracks are mixed.
    /// Asking the song meant that dragging one note built the whole inspector anew at every step.
    private(set) var track: Track?
    /// Where the chosen track can go, and whether it's a voice.
    struct Reach: Equatable {
        struct Bus: Equatable, Identifiable { var id: ID, name: String, open: Bool }
        var buses: [Bus] = [], voice = false
    }
    private(set) var reach = Reach()
    private func keepChosen() {
        let t = trackID.flatMap { song.track($0) }
        if t != track { track = t }
        let a =
            t.map { t in
                Reach(
                    buses: t.kind == .master
                        ? []
                        : song.buses.filter { $0.id != t.id }.map { .init(id: $0.id, name: $0.name, open: song.canSend(t.id, to: $0.id)) },
                    voice: song.isVoice(t))
            } ?? Reach()
        if a != reach { reach = a }
    }
    /// The words on their own, so the lyrics page rests while notes change.
    private(set) var lyrics: String?
    /// What the window's frame shows of the song. It changes far less often than the song, so typing a note doesn't rebuild the toolbar and the menus.
    struct Head: Equatable {
        var name = "", tempo = 100.0, key = Key(0, .minor), bar = 4.0, unit = 1.0, lines = BarLines(bar: 4)
        /// Where the last region ends.
        var end = 0.0
        /// Whether it has drums, and whether somebody sang on it: what Claude offers by itself goes by that.
        var drums = false, sung = false
        /// What changes on the way, for what's shown at the playhead.
        var tempos: [TempoChange] = [], keys: [KeyChange] = []
        init(_ s: Song) {
            tempos = s.tempoTrack ?? []
            keys = s.keyTrack ?? []
            name = s.name
            tempo = s.tempo
            key = s.key
            bar = s.barLength
            unit = s.beatUnit
            lines = s.barLines
            end = s.totalBeats
            func plays(_ t: Track) -> Bool { s.sections.contains { $0.parts[t.id]?.isEmpty == false } }
            drums = s.tracks.contains { $0.kind == .drums && plays($0) }
            sung = s.tracks.contains { $0.kind == .audio && plays($0) && s.isVoice($0) }
        }
    }
    private(set) var head = Head(Song(name: "Untitled"))
    var history = History()
    var store: ProjectStore? { didSet { tellAgain() } }
    /// Counts up once everything about a switch is in place. SwiftUI may redraw in the middle of a change, before the new value is there, and a view that reads the old one then isn't told again: a song was open, and the window went on showing the list. Views that choose between whole screens read this too.
    private(set) var settled = 0
    @ObservationIgnored private var settling = false
    private func tellAgain() {
        guard !settling else { return }
        settling = true
        Task {
            settling = false
            settled += 1
        }
    }
    var isOpen: Bool { store != nil }
    /// The song before a change, what the change was, and which assistant made it, if one did.
    struct Step {
        var song: Song, label: String?, by: String?
        /// The notes that were selected then.
        var picked: Set<NoteKey> = []
    }
    @ObservationIgnored private(set) var undoStack: [Step] = [] { didSet { names() } }
    @ObservationIgnored private(set) var redoStack: [Step] = [] { didSet { names() } }
    private func names() {
        let u = undoStack.last.map { $0.label.map { "Undo \($0)" } ?? "Undo" }
        let r = redoStack.last.map { $0.label.map { "Redo \($0)" } ?? "Redo" }
        let b = undoStack.last?.by
        if u != undoing { undoing = u }
        if r != redoing { redoing = r }
        if b != undoingBy { undoingBy = b }
    }
    private var undoing: String?
    private var redoing: String?
    /// The assistant whose change would be undone next.
    private(set) var undoingBy: String?
    private var lastKey: String?
    private var lastEdit = Date.distantPast
    var canUndo: Bool { undoing != nil }
    var canRedo: Bool { redoing != nil }
    var undoName: String { undoing ?? "Undo" }
    var redoName: String { redoing ?? "Redo" }
    /// Shown until a save works again: losing work quietly is the worst thing an app like this can do.
    var saveError: String?
    /// The song as it was created. If it's left like that, its file goes again.
    @ObservationIgnored private var fresh: Song?
    // Selection
    var screen = Screen.song {
        didSet {
            tellAgain()
            if screen == .song, track?.kind == .bus || track?.kind == .master {
                trackID = song.tracks.first { $0.kind != .bus && $0.kind != .master }?.id
            }
        }
    }
    var tab = PartTab.notes {
        didSet {
            tellAgain()
            toEditor()
        }
    }
    /// What the automation editor shows.
    var automating = "volume"
    func automate(_ target: String, _ track: ID) {
        if trackID != track { trackID = track }
        screen = .song
        automating = target
        tab = .automation
    }
    /// Steps or piano roll.
    var pane = Pane.steps {
        didSet {
            if pane == .roll, isDrums, let t = lastTune.flatMap({ song.track($0) }) ?? song.parts.first(where: { $0.kind != .drums }) {
                trackID = t.id
            }
            // Steps are for drums. On another track, ⌘1 goes to the drums there are.
            if pane == .steps, !isDrums, let t = song.parts.first(where: { $0.kind == .drums }) { trackID = t.id }
            tellAgain()
            if pane != oldValue { tab = .notes }
            toEditor()
        }
    }
    @ObservationIgnored var lastTune: ID?
    var browsing = UserDefaults.standard.object(forKey: "browsing") as? Bool ?? true {
        willSet { if newValue != browsing { WindowHold.shared.hold() } }
        didSet {
            // One that only made room is open again next time. SwiftUI says closed once more when a panel has gone, which isn't somebody closing it.
            if !arranging, browsing != oldValue { UserDefaults.standard.set(browsing, forKey: "browsing") }
            if browsing, !oldValue { browserUp = Date() }
            if browsing != oldValue { changed(.browser, browsing) }
            if !browsing, oldValue { Keys.leaveList() }
        }
    }
    /// How wide the window is.
    @ObservationIgnored var room: CGFloat = 1400 {
        didSet {
            fitColumns()
            if !fits(shown) || !displaced.isEmpty { arrangeSoon() }
            let c = room < 1080
            if c != compact { compact = c }
        }
    }
    /// What can be open beside the song. Each has its own button, and they know nothing of each other: only the room decides how many there are.
    private enum Beside: CaseIterable {
        case browser, inspector, lyrics, claude
        var path: ReferenceWritableKeyPath<AppModel, Bool> {
            switch self {
            case .browser: \.browsing
            case .inspector: \.panelOpen
            case .lyrics: \.lyricsOpen
            case .claude: \.claudeOpen
            }
        }
    }
    /// Which of them are open. A change of this slides, a change of the window's size or a pull at an edge doesn't.
    var beside: [Bool] { [browsing, panelOpen, lyricsOpen, claudeOpen] }
    /// What the song needs beside its panels.
    private static let songNeeds = 560.0
    /// How wide the two that macOS lays out are right now.
    @ObservationIgnored var browserWidth = 216.0 { didSet { if browserWidth != oldValue { fitColumns() } } }
    @ObservationIgnored var inspectorWidth = 320.0 { didSet { if inspectorWidth != oldValue { fitColumns() } } }
    /// Whether these leave the song enough room, with lyrics and Claude as narrow as they get. One always does.
    private func fits(_ b: [Beside]) -> Bool {
        b.count < 2
            || room
                - b.reduce(0) {
                    $0 + ($1 == .browser ? browserWidth : $1 == .inspector ? inspectorWidth : AppModel.columnWidths.lowerBound)
                } >= AppModel.songNeeds
    }
    /// Lyrics and Claude as they're drawn: as wide as you made them, or narrower while there's too little room for that.
    private(set) var columns = (lyrics: 320.0, claude: 320.0)
    private func fitColumns() {
        // Who only makes room in a moment doesn't count any more, or the words would wrap twice.
        let will = plan().shown
        let least = AppModel.columnWidths.lowerBound
        let free =
            room - AppModel.songNeeds - (will.contains(.browser) ? browserWidth : 0) - (will.contains(.inspector) ? inspectorWidth : 0)
        let (l, k) = (will.contains(.lyrics), will.contains(.claude))
        // One that's leaving slides away as wide as it was.
        var c = (lyrics: lyricsOpen && !l ? columns.lyrics : lyricsWidth, claude: claudeOpen && !k ? columns.claude : claudeWidth)
        let over = (l ? c.lyrics : 0) + (k ? c.claude : 0) - free
        if over > 0 {
            // Each gives of what it has to spare.
            let a = l ? c.lyrics - least : 0
            let b = k ? c.claude - least : 0
            let part = a + b > 0 ? min(1, over / (a + b)) : 0
            c = (c.lyrics - a * part, c.claude - b * part)
        }
        if c != columns { columns = c }
    }
    /// Pulls one of them to a width. The other one stays, and so does the room the song needs.
    func pull(claude: Bool, to w: Double) {
        let other = claude ? lyricsOpen ? columns.lyrics : 0 : claudeOpen ? columns.claude : 0
        let free = room - AppModel.songNeeds - (browsing ? browserWidth : 0) - (panelOpen ? inspectorWidth : 0) - other
        let r = AppModel.columnWidths
        let v = max(r.lowerBound, min(r.upperBound, free, w))
        if claude {
            (lyricsWidth, claudeWidth) = (lyricsOpen ? columns.lyrics : lyricsWidth, v)
        } else {
            (lyricsWidth, claudeWidth) = (v, claudeOpen ? columns.claude : claudeWidth)
        }
    }
    /// The open ones, the newest last.
    @ObservationIgnored private lazy var shown = Beside.allCases.filter { self[keyPath: $0.path] }
    /// Those that made room for another one. They come back when there's room again.
    @ObservationIgnored private var displaced: [Beside] = []
    @ObservationIgnored private var arranging = false
    @ObservationIgnored private var arrangement: Task<Void, Never>?
    /// One of them is about to give way.
    var makingRoom: Bool { arrangement != nil || !fits(shown) }
    /// When another panel closed last.
    @ObservationIgnored private var gone = Date.distantPast
    /// When the browser came on screen.
    @ObservationIgnored var browserUp = Date.distantPast
    private func changed(_ b: Beside, _ on: Bool) {
        shown.removeAll { $0 == b }
        if on { shown.append(b) } else if b != .browser { gone = Date() }
        fitColumns()
        guard !arranging else { return }
        displaced.removeAll { $0 == b }
        arrangeSoon()
    }
    /// A moment later, never in the middle of the change itself: SwiftUI's list quits the app when the browser goes while it's still being filled.
    private func arrangeSoon() {
        guard arrangement == nil else { return }
        arrangement = Task {
            let young = 0.7 + browserUp.timeIntervalSinceNow
            if young > 0 { try? await Task.sleep(for: .seconds(young)) }
            // It comes back when what took its place has slid away. Side by side for a moment, the two would make the window wider.
            while !browsing, plan().shown.contains(.browser), case let left = 0.45 + gone.timeIntervalSinceNow, left > 0 {
                try? await Task.sleep(for: .seconds(left))
            }
            arrangement = nil
            arrange()
        }
    }
    /// The one just opened stays. The browser goes first, then lyrics or Claude, whichever has been open longer. The track's settings go last.
    private func plan() -> (shown: [Beside], displaced: [Beside]) {
        var (s, d) = (shown, displaced)
        while !fits(s) {
            let others = s.dropLast()
            let b = others.contains(.browser) ? .browser : others.first { $0 != .inspector } ?? .inspector
            s.removeAll { $0 == b }
            d.append(b)
        }
        while let b = d.last, fits(s + [b]) {
            d.removeLast()
            // It was there before the others.
            s.removeAll { $0 == b }
            s.insert(b, at: 0)
        }
        return (s, d)
    }
    private func arrange() {
        arranging = true
        defer { arranging = false }
        let p = plan()
        displaced = p.displaced
        // Without a slide for the browser: when it moves together with others, SwiftUI answers with the state before and closes it again.
        for b in Beside.allCases where self[keyPath: b.path] != p.shown.contains(b) { self[keyPath: b.path].toggle() }
        shown = p.shown
        fitColumns()
    }
    /// Little room: labels keep to the essentials.
    private(set) var compact = false
    let browser = Browser()
    @ObservationIgnored var guideMemo: (edits: Int, sitting: Int, notes: GuideNotes)?
    @ObservationIgnored var ghostMemo: (parts: [Part], rhythms: [Rhythm], chords: [ChordEvent], length: Double, notes: [GridNote])?
    /// Other channels' notes, faintly, behind the ones you're writing.
    var ghosts = UserDefaults.standard.object(forKey: "ghosts") as? Bool ?? true {
        didSet { UserDefaults.standard.set(ghosts, forKey: "ghosts") }
    }
    /// Hears the mix in mono. It changes nothing in the song, and exports stay as they are.
    var hearsMono = false { didSet { engine.renderer.monoCheck.store(hearsMono, ordering: .relaxed) } }
    /// How fast the song is played, without changing it: for practicing, or for singing something hard more slowly. What's recorded goes along afterwards.
    var pace = 1.0 {
        didSet {
            guard pace != oldValue else { return }
            reload()
        }
    }
    /// Takes nobody hears don't take up room in the editor.
    var hidesSilentTakes = UserDefaults.standard.bool(forKey: "hidesSilentTakes") {
        didSet { UserDefaults.standard.set(hidesSilentTakes, forKey: "hidesSilentTakes") }
    }
    /// Lyrics and Claude used to be tabs of the inspector. Whoever had one open there finds it open in its own place, and the inspector closed.
    private static func wasTab(_ n: String, _ key: String) -> Bool {
        let u = UserDefaults.standard
        return u.object(forKey: key) == nil && u.string(forKey: "panel") == n && u.object(forKey: "panelOpen") as? Bool ?? true
    }
    /// Whether Claude is part of the interface at all. Without it there's no button, no panel, and nothing anywhere that asks it: a music program without AI.
    var usesClaude = AppModel.wantsClaude {
        didSet {
            UserDefaults.standard.set(usesClaude, forKey: "usesClaude")
            guard !usesClaude else { return }
            // Also when it only made room: it mustn't come back with the others.
            displaced.removeAll { $0 == .claude }
            claudeOpen = false
            assistant.chat.rest()
        }
    }
    private static var wantsClaude: Bool { UserDefaults.standard.object(forKey: "usesClaude") as? Bool ?? true }
    /// Claude is only there for those who open it.
    var claudeOpen =
        AppModel.wantsClaude && (UserDefaults.standard.object(forKey: "claudeOpen") as? Bool ?? AppModel.wasTab("Claude", "claudeOpen"))
    {
        didSet {
            if !arranging, claudeOpen != oldValue { UserDefaults.standard.set(claudeOpen, forKey: "claudeOpen") }
            if claudeOpen != oldValue { changed(.claude, claudeOpen) }
            if !claudeOpen, oldValue, !arranging { Keys.takeBack(self) }
        }
    }
    var lyricsOpen = UserDefaults.standard.object(forKey: "lyricsOpen") as? Bool ?? AppModel.wasTab("Lyrics", "lyricsOpen") {
        didSet {
            if !arranging, lyricsOpen != oldValue { UserDefaults.standard.set(lyricsOpen, forKey: "lyricsOpen") }
            if lyricsOpen != oldValue { changed(.lyrics, lyricsOpen) }
            if !lyricsOpen, oldValue, !arranging { Keys.takeBack(self) }
        }
    }
    static let columnWidths: ClosedRange<Double> = 280...440
    @ObservationIgnored private var claudeWidth = AppModel.width("claudeWidth") {
        didSet {
            UserDefaults.standard.set(claudeWidth, forKey: "claudeWidth")
            fitColumns()
        }
    }
    @ObservationIgnored private var lyricsWidth = AppModel.width("lyricsWidth") {
        didSet {
            UserDefaults.standard.set(lyricsWidth, forKey: "lyricsWidth")
            fitColumns()
        }
    }
    private static func width(_ key: String) -> Double {
        min(columnWidths.upperBound, max(columnWidths.lowerBound, UserDefaults.standard.object(forKey: key) as? Double ?? 320))
    }
    @ObservationIgnored private var panelMoved = Date.distantPast
    /// What SwiftUI says about the inspector: somebody pulled it shut. While it slides, that's only the end of an earlier change told late.
    /// Opened again too soon, it once closed by itself.
    func inspector(_ on: Bool) { if on != panelOpen, panelMoved.timeIntervalSinceNow < -0.8 { panelOpen = on } }
    /// The inspector: the chosen track, and nothing else.
    var panelOpen =
        AppModel.wasTab("Claude", "claudeOpen") || AppModel.wasTab("Lyrics", "lyricsOpen")
        ? false : UserDefaults.standard.object(forKey: "panelOpen") as? Bool ?? true
    {
        willSet { if newValue != panelOpen { WindowHold.shared.hold() } }
        didSet {
            if !arranging, panelOpen != oldValue { UserDefaults.standard.set(panelOpen, forKey: "panelOpen") }
            if panelOpen != oldValue {
                panelMoved = Date()
                changed(.inspector, panelOpen)
            }
        }
    }
    var writing: Bool {
        get { lyricsOpen }
        set {
            if newValue, (lyrics ?? "").isEmpty { singing = false }
            if lyricsOpen != newValue { lyricsOpen = newValue }
        }
    }
    /// The lyrics follow the song instead of being written.
    var singing = UserDefaults.standard.bool(forKey: "singing") {
        didSet {
            UserDefaults.standard.set(singing, forKey: "singing")
            if !singing, timingLines != nil {
                timingLines = nil
                timed = [:]
                stop()
            }
        }
    }
    /// Lines still to be tapped in, and the ones that are.
    var timingLines: [Int]?
    var timed: [Int: Double] = [:]
    var inspecting: Bool {
        get { panelOpen }
        set { if panelOpen != newValue { panelOpen = newValue } }
    }
    /// Shows the notes of a recording instead of its takes.
    var tuning = false
    /// Which of the takes that sound together is being tuned.
    var tuneVoice = 0
    /// Which settings of the channel to bring into view.
    var side = Side.sound { didSet { sideWanted = side } }
    /// Asked for, and not yet shown.
    var sideWanted: Side?
    /// The effect that was clicked in the mixer. It's unfolded and the others are folded up, so it's in view whatever else the channel has.
    var effectOpen: ID?
    @ObservationIgnored var keysForRecording = false
    var choosing = false
    /// Goes to the next or the previous sound that was found, while the list of sounds is open.
    @ObservationIgnored var stepFound: ((Int) -> Void)?
    var useID: ID?
    /// Regions chosen in the tracks, or a stretch of time across them. One or the other.
    var regionsPicked: Set<ID> = []
    var span: TimeSpan? {
        didSet {
            // All the tracks one can see means the whole song, the hidden ones too, or they'd be left behind when time moves.
            guard let t = span, t != oldValue else { return }
            let away = song.parts.filter { $0.hidden == true && !showsHidden }.map(\.id)
            guard !away.isEmpty, !away.allSatisfy(t.tracks.contains), rows.allSatisfy({ t.tracks.contains($0.id) }) else { return }
            span!.tracks.formUnion(away)
        }
    }
    /// Tracks chosen together, by their names. What's done to one of them is done to all.
    var tracksPicked: Set<ID> = []
    /// The tracks a control on this one speaks for, itself first.
    func together(_ id: ID) -> [ID] {
        guard tracksPicked.count > 1, tracksPicked.contains(id) else { return [id] }
        return [id] + song.parts.map(\.id).filter { $0 != id && tracksPicked.contains($0) }
    }
    /// Chooses a track: alone, with ⌘ besides the others, with ⇧ all up to it.
    func pick(track id: ID, _ m: NSEvent.ModifierFlags) {
        let all = rows.map(\.id)
        if m.contains(.command) {
            var p = tracksPicked.isEmpty ? Set([trackID].compactMap { $0 }) : tracksPicked
            p.formSymmetricDifference([id])
            tracksPicked = p.count > 1 ? p : []
            if p.contains(id) {
                if trackID != id { trackID = id }
            } else if trackID == id, let o = all.first(where: p.contains) {
                trackID = o
            }
        } else if m.contains(.shift), let a = all.firstIndex(where: { $0 == trackID }), let b = all.firstIndex(of: id), a != b {
            tracksPicked = Set(all[min(a, b)...max(a, b)])
        } else {
            if !tracksPicked.isEmpty { tracksPicked = [] }
            if trackID != id { trackID = id }
        }
    }
    /// The same change on every track chosen together.
    func editTracks(_ id: ID, _ key: String? = nil, label: String, _ f: @escaping (inout Track) -> Void) {
        let all = together(id)
        guard all.count > 1 else { return editTrack(id, key, label: label, f) }
        edit(key.map { $0 + "all" }, label: label) { s in for i in s.tracks.indices where all.contains(s.tracks[i].id) { f(&s.tracks[i]) } }
    }
    /// How far apart a held key or pad repeats, in beats. 0 plays it once.
    var noteRepeat = 0.0
    static let repeats: [(name: String, beats: Double)] = [
        ("1/4", 1), ("1/8", 0.5), ("1/8 Triplet", 1.0 / 3), ("1/16", 0.25), ("1/16 Triplet", 1.0 / 6), ("1/32", 0.125),
        ("1/32 Triplet", 1.0 / 12), ("1/64", 0.0625),
    ]
    /// The effect that's left out for a comparison, by its slot.
    var comparing: ID?
    /// The parts of the song as scenes, in place of the tracks.
    var scenes = false {
        didSet { if scenes, !oldValue { screen = .song } }
    }
    let live = LiveSet()
    let stepInput = StepInput()
    /// The window with the movie is wanted.
    var watching = false
    let movie = MoviePlayer()
    /// The window with the sheet music is wanted.
    var scoring = false
    /// And its print window with it.
    var printing = false
    /// Counts up when the cursor is wanted in the search field above the songs.
    var songSearch = 0
    var showsHidden = false
    /// Draws what changes over time across the regions of each track.
    var showsCurves = UserDefaults.standard.object(forKey: "showsCurves") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsCurves, forKey: "showsCurves") }
    }
    /// The open region's notes as a list instead of the piano roll.
    var listing = false
    /// The tracks as they're listed.
    var rows: [Track] {
        let shown = showsHidden ? song.parts : song.parts.filter { $0.hidden != true }
        guard let f = song.folded else { return shown }
        // A folded group is there once, where its first track is.
        var seen = Set<String>()
        return shown.filter { t in t.group.map { !f.contains($0) || seen.insert($0).inserted } ?? true }
    }
    /// The tracks a row stands for: more than one when its group is folded.
    func stack(_ t: Track) -> [Track] {
        guard let g = t.group, song.folded?.contains(g) == true else { return [t] }
        return song.parts.filter { $0.group == g && (showsHidden || $0.hidden != true) }
    }
    func fold(_ g: String, _ on: Bool) {
        edit(label: on ? "Fold Group" : "Unfold Group") { $0.fold(g, on) }
        // What's chosen stays in sight.
        if on, let t = track, t.group == g, let r = rows.first(where: { $0.group == g }), r.id != t.id { trackID = r.id }
    }
    func hide(_ t: ID) {
        editTrack(t, label: "Hide Track") { $0.hidden = $0.hidden == true ? nil : true }
        if trackID == t, !showsHidden, let o = rows.first { trackID = o.id }
    }
    /// What was copied from the tracks. It can be pasted into another song too.
    @ObservationIgnored var regionClip: Excerpt?
    /// Asks how often something should repeat.
    var repeating = false
    /// What regions snap to, in beats. 0 follows the zoom.
    var regionSnap = UserDefaults.standard.double(forKey: "regionSnap") {
        didSet { UserDefaults.standard.set(regionSnap, forKey: "regionSnap") }
    }
    /// Automation drawn over a region goes where the region goes.
    var curvesFollow = UserDefaults.standard.object(forKey: "curvesFollow") as? Bool ?? true {
        didSet { UserDefaults.standard.set(curvesFollow, forKey: "curvesFollow") }
    }
    /// The toolbar counts minutes and seconds instead of bars.
    var showsTime = UserDefaults.standard.bool(forKey: "showsTime") {
        didSet { UserDefaults.standard.set(showsTime, forKey: "showsTime") }
    }
    func clock(at b: Double) -> String {
        let t = Int(song.seconds(until: b) * 10 + 0.01)
        return String(format: "%d:%02d.%d", t / 600, t / 10 % 60, t % 10)
    }
    var trackHeight = CGFloat(UserDefaults.standard.object(forKey: "trackHeight") as? Double ?? 60) {
        didSet { UserDefaults.standard.set(Double(trackHeight), forKey: "trackHeight") }
    }
    var trackID: ID? {
        didSet {
            if trackID != oldValue {
                // Something on screen can be a moment behind the song, so what was pressed may be gone already.
                if let t = trackID, song.track(t) == nil, !song.parts.isEmpty {
                    trackID = oldValue.flatMap { song.track($0) == nil ? nil : $0 } ?? song.parts.first?.id
                    if trackID == oldValue { return }
                }
                // Before anything below asks what kind of track it is.
                keepChosen()
                laneID = nil
                clipID = nil
                picked = []
                pasteAt = nil
                // Regions chosen on other tracks aren't what the next command should be about.
                if let t = trackID, !regionsPicked.isEmpty,
                    !song.arrangement.contains(where: { regionsPicked.contains($0.id) && song.track(of: $0) == t })
                {
                    regionsPicked = []
                }
                review = nil
                releaseAll()
                if let o = oldValue {
                    engine.bend(o, 0)
                    engine.pedal(o, 0)
                }
                updateMIDITarget()
                octave = homeOctave
                if let k = track?.kind, k == .instrument || k == .audio { lastTune = trackID }
                if let t = trackID, use.flatMap({ song.track(of: $0) }) != t {
                    useID = nearestRegion(on: t)
                    fitEditor()
                }
            }
        }
    }
    /// Which line new notes go to, when a part has several.
    var laneID: ID?
    /// Notes selected in the grid.
    var picked: Set<NoteKey> = []
    /// Where the next paste lands: the last empty spot you clicked.
    var pasteAt: Double?
    /// The notes as they were copied, from which region, and where the playhead was.
    @ObservationIgnored var copied: [GridNote] = []
    @ObservationIgnored var copiedAt: (use: ID?, beat: Double) = (nil, 0)
    @ObservationIgnored var copiedFirst: (use: ID?, beat: Double) = (nil, 0)
    /// New notes are as long as the last one you shaped.
    @ObservationIgnored var newLength = 1.0
    var clipboard: [GridNote] = []
    /// A copied row of the steps view, with the rhythms it needs in case they're gone from the song by the time it's pasted.
    var rowClip: RowClip? {
        didSet {
            if case .part(let p, _) = rowClip {
                rowRhythms = Dictionary(p.lanes.compactMap { l in song.rhythm(l.rhythm).map { (l.rhythm, $0) } }) { a, _ in a }
            }
        }
    }
    @ObservationIgnored var rowRhythms: [ID: Rhythm] = [:]
    @ObservationIgnored weak var grid: NoteCanvas? { didSet { if let grid, grid !== oldValue || surface == nil { appeared(grid) } } }
    /// The editor that keys and menus act on: where you clicked last.
    @ObservationIgnored weak var surface: EditSurface?
    /// The tracks, wherever the keys go right now.
    @ObservationIgnored weak var tracksCanvas: TracksCanvas?
    /// The one below the playlist.
    @ObservationIgnored private weak var editor: EditSurface?
    /// An editor came on screen. With a block selected, Delete, ⌘C and ⌘D go on meaning the block: clicking it opens its pattern below, which used to take the keys away, and so did pressing Play.
    func appeared(_ s: EditSurface) {
        if let t = surface as? TracksCanvas, t !== s, t.window != nil, t.busy {
            editor = s
            return
        }
        if s is TracksCanvas {
            if surface == nil { surface = s }
            return
        }
        editor = s
        surface = s
    }
    /// You chose an editor yourself, so the keys go there.
    private func toEditor() { if surface is TracksCanvas, let editor { surface = editor } }
    /// How far each editor was zoomed in and what it showed, so a look at the mixer doesn't lose your place.
    struct Place { var zoomX: CGFloat?, zoomY: CGFloat? = nil, at = CGPoint.zero, notesInView = false }
    @ObservationIgnored var places: [String: Place] = [:]
    /// A copied recording, or the stretch of it that was selected.
    @ObservationIgnored var audioClip: AudioClip?
    /// Which chord a note drawn in the piano roll becomes, in the key of the song. Nil is a single note.
    var stamp: Int?
    /// How far quantizing goes: 100 is all the way onto the grid.
    var quantizeStrength = UserDefaults.standard.object(forKey: "quantizeStrength") as? Int ?? 100 {
        didSet { UserDefaults.standard.set(quantizeStrength, forKey: "quantizeStrength") }
    }
    /// The notes to draw for one that was put there.
    func stamped(_ n: GridNote) -> [GridNote] {
        guard let s = stamp else { return [n] }
        return NoteEffects.chord(on: n.pitch, shape: s, key: keyHere).filter { (0...127).contains($0) }.map {
            var m = n
            m.pitch = $0
            return m
        }
    }
    /// Snap, in beats.
    var snap = 0.25
    /// Shows only the rows of the song's scale in the piano roll.
    var onlyKeyNotes = UserDefaults.standard.bool(forKey: "onlyKeyNotes") {
        didSet { UserDefaults.standard.set(onlyKeyNotes, forKey: "onlyKeyNotes") }
    }
    var clipID: ID? { didSet { if clipID != oldValue { tuneVoice = 0 } } }
    // Transport
    var playing = false
    /// The stretch of the song that can repeat, in beats, and whether it does. It stays where it was when it's switched off.
    private(set) var cycle: ClosedRange<Double>?
    private(set) var cycling = false
    var metronome = false { didSet { engine.metronome(metronome || recording == .notes) } }
    var countIn = true
    /// How many bars are counted in before a recording begins.
    var countInBars = max(1, UserDefaults.standard.object(forKey: "countInBars") as? Int ?? 1) {
        didSet { UserDefaults.standard.set(countInBars, forKey: "countInBars") }
    }
    func countInBeats(at b: Double) -> Double { countIn ? Double(countInBars) * song.barLength(at: b) : 0 }
    /// The bar the playhead is in begins here.
    var barAtHead: Double { song.barStart(engine.beat()) }
    /// The bars where the open region lies. Its editors count in these.
    var meterHere: BarLines.Run { song.barLines.run(at: useID.flatMap { song.region($0) }?.start ?? recordingFrom) }
    var barHere: Double { meterHere.length }
    /// The metronome: its sound, clicks for each beat and volume. The same in every song.
    struct Click: Codable, Equatable { var sound = 0, split = 1, volume = 0.6 }
    var click =
        UserDefaults.standard.data(forKey: "click").flatMap { try? JSONDecoder().decode(Click.self, from: $0) } ?? Click()
    {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(click), forKey: "click")
            engine.click(sound: click.sound, split: click.split, volume: click.volume)
        }
    }
    var recording: RecordKind?
    enum RecordKind { case notes, audio }
    // Playing in
    var keysOpen = false
    var octave = 60
    var sounding: [Int: Int] = [:]  // pitch → how many sources hold it
    var midiDevices: [String] = []
    /// Keys that are down, and the channel each one is playing.
    var held: [Int: (host: UInt64, velocity: Double, pitch: Int, beat: Double, track: ID)] = [:]
    var recent: [Played] = []
    struct Played { var pitch: Int, on: UInt64, off: UInt64, velocity: Double, beat: Double }
    /// Where the current recording began in `recent`.
    @ObservationIgnored var mark = 0
    @ObservationIgnored var pedalDown = false
    @ObservationIgnored var pedalled: [Played] = []
    /// After recording several times round, lets you pick which pass to keep.
    var review: Review?
    /// `over` when there were notes already, and `keep` whether they stay.
    struct Review { var passes: [[PlayedNote]], choice: Int?, before: Song, over = false, keep = true }
    /// A take was just sung over an earlier one. You choose which of them is heard, or both.
    var overlap: Overlap?
    struct Overlap {
        enum Keep: String, CaseIterable {
            case new = "New"
            case old = "Earlier"
            case both = "Both"
        }
        var after: Song, section: ID, use: ID, track: ID, clip: ID, take: ID, was: [CompSpan], length: Double, from: Int, to: Int,
            keep = Keep.new
    }
    /// Counts live notes so views refresh while you play.
    var liveCount = 0
    // Panels
    var exporting = false
    /// The popover also finds the key that suits the voice.
    var findsKey = false
    @ObservationIgnored let voiceRange = RangeWatch()
    /// What the key finder said last, until it's used. Somebody who then asks for that key by name means this move.
    @ObservationIgnored var keyFound: VoiceRange.Fit?
    /// The part of the song that layers are sung for.
    var layersFor = ""
    var tunerOpen = false {
        didSet { if !tunerOpen { mic.stop() } }
    }
    /// Whether the popover shows the microphone check instead of the note that comes in.
    var checksMic = false
    let mic = MicWatch()
    /// The note that comes in. Tests give one, without a microphone.
    @ObservationIgnored var madeUpPitch: (() -> Double?)?
    var heardPitch: Double? { madeUpPitch.map { $0() } ?? engine.inputPitch(track?.input ?? 0) }
    /// What's being worked out right now. It's shown over the song, wherever it was started.
    var finishing: String? {
        didSet {
            guard finishing == nil else { return }
            finished = nil
            stopFinishing = nil
        }
    }
    /// How much of it is done, from 0 to 1, if that's known.
    var finished: Double?
    /// Gives it up, for work that takes long enough to change your mind.
    var stopFinishing: (() -> Void)?
    var checking = false
    /// The sheet for tracks from another song.
    var bringing = false
    /// How many bytes of unused recordings wait for a yes.
    var cleaning: Int?
    /// Counts changes of the cover, which is a file and not part of the song itself.
    var covers = 0
    /// The list of everything this song's folder holds.
    var listingAudio = false
    /// The notepad of the song is open.
    var jotting = false
    /// Counts saved templates, so menus show them.
    var setups = 0
    func clearClips() {
        audioClip = nil
        if case .part(_, .audio) = rowClip { rowClip = nil }
    }
    /// Whether moving a control while the song plays writes automation.
    var autoWrite = AutomationMode.off { didSet { if autoWrite != oldValue { endWriting() } } }
    @ObservationIgnored var inHand: [String: Written] = [:]
    @ObservationIgnored var writeSerial = 0
    var mixFilter = MixFilter.all
    /// How loud the song has been since it was started.
    @ObservationIgnored let loudness = LoudnessMeter()
    let mixReference = MixReference()
    @ObservationIgnored private var wasPlaying = false
    @ObservationIgnored var writtenTo = 0.0
    var referencing = false {
        didSet { if !referencing { referenced = nil } }
    }
    /// The song its window opens with, instead of the search.
    @ObservationIgnored var referenced: Heard?
    var versions = false
    var showStart = true {
        didSet {
            tellAgain()
            if showStart {
                findRecents()
                if sheetUp {
                    exporting = false
                    referencing = false
                    bringing = false
                    checking = false
                    versions = false
                }
            }
        }
    }
    /// Something in front of the song wants an answer first, so the menus wait, as in every Mac app.
    var sheetUp: Bool { exporting || referencing || versions || bringing || checking || listingAudio || repeating || jotting }
    var notice: String?
    var learn: String?
    /// What the lane under the piano roll shows; nil is velocity.
    var underNotes = UserDefaults.standard.string(forKey: "underNotes").flatMap(ControlLane.Kind.init) {
        didSet { UserDefaults.standard.set(underNotes?.rawValue, forKey: "underNotes") }
    }
    /// How wheels and pedal were turned while recording, in beats of the song.
    @ObservationIgnored var turned: [(kind: ControlLane.Kind, beat: Double, value: Double)] = []
    var controllers: [Int: String] =
        (UserDefaults.standard.dictionary(forKey: "controllers") as? [String: String])?.reduce(into: [:]) {
            if let k = Int($1.key) { $0[k] = $1.value }
        } ?? [:]
    // Compare
    var compare: (id: String, name: String, song: Song)?
    var hearingOther = false
    var audio = AudioSettings()
    var liveTape: [Float] = []

    private var ticker: Timer?
    let midiTarget = MIDITarget()
    /// What AI assistants do here.
    let assistant = Assistant()

    init() {
        Shelf.open(References.folder.deletingLastPathComponent().appendingPathComponent("My Effects.json"))
        Shelf.told = { t in Task { @MainActor in AppModel.shared?.notice = t } }
        if let d = UserDefaults.standard.data(forKey: "audio"), let a = try? JSONDecoder().decode(AudioSettings.self, from: d) { audio = a }
        engine.onError = { m in Task { @MainActor in AppModel.shared?.notice = m } }
        engine.midi.onDevices = { n in
            Task { @MainActor in
                guard let a = AppModel.shared else { return }
                if n.count < a.midiDevices.count {
                    a.releaseAll()
                    if let t = a.trackID { a.engine.pedal(t, 0) }
                }
                a.midiDevices = n
            }
        }  // a keyboard pulled out mid-note can't send its key-up
        let e = engine
        e.click(sound: click.sound, split: click.split, volume: click.volume)
        let target = midiTarget
        engine.midi.onMessage = { m in
            // Sound first, on this thread; bookkeeping follows on the main one.
            if let t = target.id {
                let a = target.pad(m.a)
                switch m.kind {
                case .on: e.noteOn(t, a, m.b, host: m.host, midi: true)
                case .off: e.noteOff(t, a, host: m.host, midi: true)
                case .bend: e.bend(t, m.b, midi: true)
                case .control where m.a == 64: e.pedal(t, m.b, midi: true)
                case .control where m.a == 1: e.mod(t, m.b, midi: true)
                default: break
                }
            }
            Task { @MainActor in AppModel.shared?.midi(m) }
        }
        engine.onDevicesChanged = { Task { @MainActor in NotificationCenter.default.post(name: AppModel.devicesChanged, object: nil) } }
        AppModel.shared = self
        fitColumns()
        engine.start(audio)
        assistant.start()
        // In every mode, so nothing waits while a menu is open or something is dragged.
        let t = Timer(timeInterval: 1.0 / 20, repeats: true) { _ in MainActor.assumeIsolated { AppModel.shared?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
        // The window never waits for the disk: a slow or guarded folder must not look like an app that won't start.
        Task {
            let l = await Task.detached { AppModel.readRecents() }.value
            if recents.isEmpty { recents = l }
            recentsRead = true
        }
        DispatchQueue.global(qos: .utility).async {
            _ = Library.presets.count
            Exporter.warmUp()
        }
    }
    static weak var shared: AppModel?
    static let devicesChanged = Notification.Name("composr.devices")

    // MARK: Files

    nonisolated static var home: URL {
        if let p = ProcessInfo.processInfo.environment["COMPOSR_HOME"] { return URL(fileURLWithPath: p) }
        return Folders.songs
    }
    /// Songs on disk, newest first. Read when it may have changed, never while editing.
    private(set) var recents: [URL] = []
    /// False only for the moment before the folder has been read for the first time.
    private(set) var recentsRead = false
    func findRecents() {
        recents = AppModel.readRecents()
        recentsRead = true
    }
    nonisolated private static func readRecents() -> [URL] {
        let u =
            (try? FileManager.default.contentsOfDirectory(at: AppModel.home, includingPropertiesForKeys: [.contentModificationDateKey]))
            ?? []
        return u.filter(Folders.isSong).map { ($0, SongInfo.date($0)) }.sorted { $0.1 > $1.1 }.map(\.0)
    }
    func create(_ s: Starter, named: String? = nil, _ fill: (() -> Void)? = nil) {
        leave()
        try? FileManager.default.createDirectory(at: AppModel.home, withIntermediateDirectories: true)
        let base = named.map(AppModel.fileName).flatMap { $0.isEmpty ? nil : $0 } ?? (s.name == "Empty" ? "Untitled" : s.name)
        var name = base
        var n = 2
        while FileManager.default.fileExists(atPath: AppModel.home.appendingPathComponent(name + ".composr").path) {
            name = "\(base) \(n)"
            n += 1
        }
        do {
            let st = try ProjectStore(url: AppModel.home.appendingPathComponent(name + ".composr"))
            let new = Library.song(s, named: name)
            let song = fill == nil ? AppModel.asTracks(new) : new
            var h = History()
            try h.commit(song, message: "Started")
            try st.save(song, h)
            adopt(st, song, h)
            fill?()
            if fill != nil {
                var g = History()
                try g.commit(self.song, message: "Started")
                history = g
            }
            undoStack = []
            fresh = named == nil ? self.song : nil
        } catch { notice = "Couldn’t create the song: \(error.localizedDescription)" }
    }
    /// This song was asked for, so it stays even if nothing is written in it.
    func keepFresh() { fresh = nil }
    static func fileName(_ n: String) -> String {
        n.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    }
    /// Saves the open song before another takes its place. One that was only looked at is removed instead, so the folder doesn't fill up with "Untitled 27".
    func leave() {
        guard let st = store else { return }
        if recording != nil { stop() }
        let untouched =
            fresh.map { $0 == song } == true && assistant.chat.lines.isEmpty && assistant.chat.past.isEmpty && history.commits.count <= 1
            && ((try? FileManager.default.contentsOfDirectory(atPath: st.audio.path))?.isEmpty ?? true)
        fresh = nil
        guard untouched else {
            saveNow()
            return
        }
        stopQuietly()
        saveTask?.cancel()
        st.finish()
        store = nil
        try? FileManager.default.removeItem(at: st.url)
    }
    func open(_ url: URL) {
        if url.standardizedFileURL == store?.url.standardizedFileURL {
            showStart = false
            return
        }
        // Read first, and only then let go of the song that's open. If this one can't be read, nothing has changed.
        do {
            let st = try ProjectStore(opening: url)
            var (s, h) = try st.load()
            s.name = url.deletingPathExtension().lastPathComponent
            if !s.isTracked {
                // The song as it was stays beside the converted one, and as a version.
                let old = url.appendingPathComponent("song-patterns.json")
                if !FileManager.default.fileExists(atPath: old.path) {
                    try FileManager.default.copyItem(at: url.appendingPathComponent("song.json"), to: old)
                }
                if !h.isClean(s) { _ = try? h.commit(s, message: "Before tracks", date: Date()) }
                s = s.toTracks()
            }
            let when =
                ((try? FileManager.default.attributesOfItem(atPath: url.appendingPathComponent("song.json").path))?[.modificationDate]
                    as? Date) ?? Date()
            leave()
            adopt(st, s, h)
            marked = false
            opened = when
            switch st.damage {
            case .song(let d)?:
                notice =
                    "This song\u{2019}s file was damaged. You see its version from \(d.formatted(date: .abbreviated, time: .shortened)). The damaged file is kept in the song\u{2019}s folder."
            case .versions?: notice = "This song\u{2019}s older versions can\u{2019}t be read. The song itself is fine."
            case nil: break
            }
        } catch { notice = "Couldn’t open \(url.lastPathComponent): \(error.localizedDescription)" }
    }
    /// Counts the songs that were opened. What was worked out in the background for one of them mustn't land in the next.
    @ObservationIgnored private(set) var sitting = 0
    private func adopt(_ st: ProjectStore, _ s: Song, _ h: History) {
        stop()
        sitting += 1
        sungBefore = SungBefore()
        pace = 1
        if case .part(_, .audio) = rowClip { rowClip = nil }
        marked = true
        store = st
        fresh = nil
        notice = nil
        history = h
        song = s
        // Knows the new song already: one Claude opened to work on once counted as an empty one, and every fix to it as a beat that had grown too long.
        assistant.songChanged()
        engine.store.reset(folder: st.audio)
        undoStack = []
        redoStack = []
        lastKey = nil
        compare = nil
        hearingOther = false
        recent = []
        places = [:]
        audioClip = nil
        useID = s.arrangement.first(where: { $0.variation.isEmpty })?.id ?? s.arrangement.first?.id
        trackID = s.tracks.first { $0.kind != .bus && $0.kind != .master }?.id
        findRecents()
        screen = .song
        tab = .notes
        showStart = false
        pane = .steps
        lastTune = nil
        timingLines = nil
        timed = [:]
        again = nil
        if (s.lyrics ?? "").isEmpty { singing = false }
        regionsPicked = []
        tracksPicked = []
        comparing = nil
        span = nil
        armed = []
        around = true
        cycle = nil
        cycling = false
        review = nil
        overlap = nil
        keysOpen = false
        choosing = false
        reload(jump: 0)
        Keys.letGo()
        recoverTake()
        findSinging()
        mixReference.opened(self)
        Memory.giveBack()
        let used = s.audioInUse
        let gone = s.files.filter {
            used.contains($0.id) && !FileManager.default.fileExists(atPath: st.audio.appendingPathComponent($0.id + ".wav").path)
        }.map(\.name)
        if !gone.isEmpty {
            notice =
                gone.count == 1
                ? "The recording \(gone[0]) is missing from this song’s folder, so it stays silent."
                : "\(gone.count) recordings are missing from this song’s folder, so they stay silent: \(gone.prefix(4).joined(separator: ", "))\(gone.count > 4 ? "…" : ".")"
        }
    }
    /// Works out which part of every take has singing in it, for songs recorded before that was written down. What you hear stays the same.
    private func findSinging() {
        let st = engine.store
        let here = sitting
        let clips: [AudioClip] = song.sections.flatMap { x in x.parts.values.flatMap(\.clips) }
        let todo: [Take] = clips.filter(\.recorded).flatMap(\.takes).filter { $0.sung == nil }
        guard !todo.isEmpty else { return }
        let shared = Dictionary(grouping: todo, by: \.file)
        Task {
            let found = await Task.detached(priority: .utility) { () -> [ID: Take.Stretch] in
                var o: [ID: Take.Stretch] = [:]
                for (f, l) in shared {
                    guard let x = st.channels(f)?.first else { continue }
                    let starts = l.map(\.offset).sorted()
                    for t in l {
                        let from = max(0, t.offset)
                        let to = starts.first { $0 > t.offset + 0.5 }
                        if let r = VoiceAnalysis.voiced(x, from: from, to: to) { o[t.id] = Take.Stretch(r.lowerBound, r.upperBound) }
                    }
                }
                return o
            }.value
            guard sitting == here, !found.isEmpty, recording == nil else { return }
            let clean = undoStack.isEmpty
            var s = song
            for i in s.sections.indices {
                for k in Array(s.sections[i].parts.keys) {
                    for c in s.sections[i].parts[k]!.clips.indices {
                        for t in s.sections[i].parts[k]!.clips[c].takes.indices {
                            let q = s.sections[i].parts[k]!.clips[c].takes[t]
                            if q.sung == nil, let r = found[q.id] { s.sections[i].parts[k]!.clips[c].takes[t].sung = r }
                        }
                    }
                }
            }
            song = s
            if clean { store?.expect(s) }
        }
    }
    /// The song's name is its file's name, so both change together.
    func rename(_ to: String) {
        let n = AppModel.fileName(to)
        guard let old = store?.url, !n.isEmpty, n != song.name else { return }
        let new = old.deletingLastPathComponent().appendingPathComponent(n + ".composr")
        guard !FileManager.default.fileExists(atPath: new.path) || new.path.lowercased() == old.path.lowercased() else {
            notice = "There’s already a song called \(n)."
            return
        }
        saveNow()
        do {
            try FileManager.default.moveItem(at: old, to: new)
            store = try ProjectStore(url: new)
            engine.store.folder = store!.audio
            assistant.chat.renamed(to: new)
            MixReference.moved(old, to: store!.url)
            edit(label: "Rename") { $0.name = n }
            saveNow()
            findRecents()
        } catch { notice = "Couldn’t rename the song: \(error.localizedDescription)" }
    }
    /// Renames a song that isn't open.
    func rename(file u: URL, to: String) {
        if u.standardizedFileURL == store?.url.standardizedFileURL {
            rename(to)
            return
        }
        let n = AppModel.fileName(to)
        let new = u.deletingLastPathComponent().appendingPathComponent(n + ".composr")
        guard !n.isEmpty, new != u else { return }
        guard !FileManager.default.fileExists(atPath: new.path) || new.path.lowercased() == u.path.lowercased() else {
            notice = "There’s already a song called \(n)."
            return
        }
        do {
            try FileManager.default.moveItem(at: u, to: new)
            MixReference.moved(u, to: new)
        } catch { notice = "Couldn’t rename the song: \(error.localizedDescription)" }
        findRecents()
    }
    func duplicateSong() {
        guard let old = store?.url else { return }
        if recording != nil { stop() }
        if let new = duplicate(file: old) { open(new) }
    }
    var renaming = false
    /// Asks for a name, for things that are kept for every song.
    struct Naming {
        var title: String, ask: String
        /// Something that was only just made goes again when it isn't given a name.
        var drop: (() -> Void)? = nil
        /// Whether something has this name already, which would be lost.
        var taken: ((String) -> Bool)? = nil
        var keep: (String) -> Void
    }
    var naming: Naming?
    /// A name that's taken, and what happens when somebody means it.
    var replacing: (name: String, go: () -> Void)?
    var named = ""
    /// Effects waiting to be pasted on another channel.
    var effectsCopied: [EffectSlot] = []
    func pasteEffects(on t: ID, after slot: ID? = nil) {
        let new = effectsCopied
        guard !new.isEmpty else { return }
        editTrack(t, label: new.count == 1 ? "Paste Effect" : "Paste Effects") { x in
            guard let i = x.effects.firstIndex(where: { $0.id == slot }) else { return x.take(new, adding: true) }
            var c = x
            c.effects = []
            c.take(new)
            x.effects.insert(contentsOf: c.effects, at: i + 1)
        }
    }
    var balancing = false
    /// A song an assistant wants to throw away. Only the musician can say yes.
    var trashing: URL?
    /// Songs just moved to the Trash, and where they are now, for Undo.
    var trashed: [(from: URL, to: URL)] = []
    /// What's selected in the list of songs, and the one being renamed there.
    var songsPicked: Set<URL> = []
    var songRenaming: URL?
    func use(audio a: AudioSettings) {
        let reopen = a.output != audio.output || a.input != audio.input || a.buffer != audio.buffer
        audio = a
        UserDefaults.standard.set(try? JSONEncoder().encode(a), forKey: "audio")
        if reopen { engine.apply(a) }
    }
    /// The click that closes a popover should do only that.
    @ObservationIgnored private var swallowing = false
    @ObservationIgnored var popoverClosed = 0.0
    func swallows(start: Bool) -> Bool {
        if start {
            // Pressed before the popover was gone: that press was the one that closed it.
            let pressed = NSApp.currentEvent.map(\.timestamp) ?? 0
            let now = ProcessInfo.processInfo.systemUptime
            swallowing =
                (pressed > 1 && pressed <= popoverClosed) || now - popoverClosed < 0.12
                || NSApp.windows.contains { $0.isVisible && $0.alphaValue > 0.05 && $0.className.contains("Popover") }
        }
        return swallowing
    }
    func openPanel() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: Folders.songType, conformingTo: .package)].compactMap { $0 }
        p.canChooseDirectories = true
        p.directoryURL = AppModel.home
        if p.runModal() == .OK, let u = p.url { open(u) }
    }
    private var saveTask: Task<Void, Never>?
    /// On the disk within a second of the change. Later changes don't push it back: while someone kept turning a knob, nothing was saved at all.
    func saveSoon() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            if Task.isCancelled { return }
            self?.saveTask = nil
            self?.save()
        }
    }
    func save() { store?.saveLater(song, history) { e in Task { @MainActor in AppModel.shared?.saveError = e?.localizedDescription } } }
    /// Tries again after a failed save, for example once there's room on the disk.
    func retrySave() {
        saveNow()
        if saveError == nil { notice = "Saved." }
    }
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        do {
            try store?.save(song, history)
            saveError = nil
        } catch { saveError = error.localizedDescription }
        // What Finder shows of it is drawn when a changed song is left, not while someone's working.
        if saveError == nil, let u = store?.url, edits != drawn {
            drawn = edits
            Portrait.keep(song, in: u, store: engine.store, cover: cover)
        }
    }
    @ObservationIgnored private var drawn = 0

    // MARK: Editing

    /// How takes that were deleted had been set up, for when they're sung again.
    @ObservationIgnored private var sungBefore = SungBefore()
    /// Every change to the song goes through here. Repeats of the same `key` in quick succession undo as one.
    func edit(_ key: String? = nil, label: String? = nil, by: String? = nil, _ f: (inout Song) -> Void) {
        var s = song
        f(&s)
        s.absorb()
        s.prune()
        s = AppModel.asTracks(s)
        let made = s
        s.keepSetups(from: song)
        // The song's own tempo is the one it begins with.
        if s.tempo != song.tempo, s.tempoTrack == song.tempoTrack, s.tempoTrack?.first?.beat ?? 1 < 0.01 { s.tempoTrack![0].bpm = s.tempo }
        guard s != song else { return }
        if let n = Song.broken(lock: song, s) {
            notice = "\(n) is locked, so nothing was changed. Control-click its name to unlock it."
            return
        }
        if !marked {
            marked = true
            if !history.isClean(song) { _ = try? history.commit(song, message: "Where you left off", date: opened) }
        }
        // A drag, a sweep and trying out ideas are one step each, however long they take.
        let whole = ["grid", "erase", "offer", "recordchoice"].contains { key?.hasPrefix($0) == true }
        if key == nil || key != lastKey || Date().timeIntervalSince(lastEdit) > 1.2 && !whole {
            undoStack.append(Step(song: song, label: label, by: by, picked: picked))
            if undoStack.count > 1000 {
                undoStack.removeFirst()
                forgotten += 1
            }
        } else if let label, !undoStack.isEmpty {
            undoStack[undoStack.count - 1].label = label
        }
        if key?.hasPrefix("record") != true {
            if review != nil { review = nil }
            if overlap != nil { overlap = nil }
        }  // choosing another pass now would take this change back
        lastKey = key
        lastEdit = Date()
        redoStack = []
        sungBefore.follow(from: song, to: made)
        song = s
        edits += 1
        hearingOther = false
        if key != "offer" { assistant.edited() }
        settle()
        reload()
        saveSoon()
    }
    /// Taking the song back while something is being recorded into it would pull the floor away.
    private var busyRecording: Bool { recording != nil }
    func undo() {
        guard !busyRecording, let s = undoStack.popLast() else { return }
        redoStack.append(Step(song: song, label: s.label, by: s.by, picked: picked))
        if s.by != nil, assistant.offer?.choice == nil { assistant.mark(undone: true) }
        restore(s.song, s.picked)
    }
    func redo() {
        guard !busyRecording, let s = redoStack.popLast() else { return }
        undoStack.append(Step(song: song, label: s.label, by: s.by, picked: picked))
        if s.by != nil { assistant.mark(undone: false) }
        restore(s.song, s.picked)
    }
    /// Forgets the newest undo step after its change was taken back another way. Only if it's really that one.
    func dropStep(_ label: String, by: String) {
        lastKey = nil
        if let s = undoStack.last, s.label == label, s.by == by { undoStack.removeLast() }
    }
    /// How many steps there have been, counting the oldest ones that were let go.
    var stepMark: Int { forgotten + undoStack.count }
    @ObservationIgnored private var forgotten = 0
    /// Undo ends when a song is closed. So the way it was when you came back is kept as a version, once you change something.
    @ObservationIgnored private var marked = true
    @ObservationIgnored private var opened = Date()
    /// Makes everything since `n` one step, with an assistant's name on it if one did it.
    func markSteps(from n: Int, by: String?, label: String) {
        let n = max(0, n - forgotten)
        guard undoStack.count > n else { return }
        undoStack.removeSubrange((n + 1)...)
        undoStack[n].by = by
        undoStack[n].label = label
        lastKey = nil
    }
    /// Several changes that are one thing to the person making them.
    func asOne(_ label: String, _ f: () -> Void) {
        lastKey = nil
        let n = stepMark
        f()
        markSteps(from: n, by: nil, label: label)
    }
    /// Takes the newest steps off the list without changing the song: they belong to the step before.
    func joinSteps(from n: Int) {
        let k = undoStack.count - max(0, n - forgotten)
        if k > 0, k < undoStack.count { undoStack.removeLast(k) }
    }
    /// Whatever comes next is a step of its own.
    func endStep() { lastKey = nil }
    private func restore(_ s: Song, _ chosen: Set<NoteKey> = []) {
        song = AppModel.asTracks(s)
        edits += 1
        lastKey = nil
        hearingOther = false
        assistant.edited(undone: true)
        picked = []
        review = nil
        overlap = nil
        settle()
        // What was selected before is again, as far as it's there. And what's copied begins from the start.
        if !chosen.isEmpty, track?.kind == .instrument { picked = chosen.intersection(gridNotes.map(NoteKey.init)) }
        if !copied.isEmpty {
            clipboard = copied
            copiedAt = copiedFirst
        }
        reload()
        saveSoon()
    }
    /// Keeps the selection pointing at things that exist.
    private func settle() {
        if let u = useID, !song.arrangement.contains(where: { $0.id == u }) {
            useID = trackID.flatMap { nearestRegion(on: $0) }
        }
        if trackID == nil || trackID.map({ song.track($0) == nil }) == true { trackID = song.parts.first?.id }
        if !regionsPicked.isEmpty {
            let there = Set(song.arrangement.map(\.id))
            if !regionsPicked.isSubset(of: there) { regionsPicked.formIntersection(there) }
        }
        if let l = laneID, part?.lanes.contains(where: { $0.id == l }) != true { laneID = nil }
        if !tracksPicked.isEmpty {
            tracksPicked.formIntersection(song.parts.map(\.id))
            if tracksPicked.count < 2 { tracksPicked = [] }
        }
    }

    var use: SectionUse? { song.arrangement.first { $0.id == useID } }
    var sectionID: ID? { use?.section }
    /// What the open region plays.
    var section: SongSection? { use.flatMap { song.effective($0) } }
    var part: Part? { trackID.flatMap { section?.parts[$0] } }
    var lane: Lane? { part?.lanes.first { $0.id == laneID } ?? part?.lanes.first }
    var rhythm: Rhythm? { lane.flatMap { song.rhythm($0.rhythm) } }
    /// The key where the open region begins.
    var keyHere: Key { song.keyTrack == nil ? song.key : useID.flatMap { song.region($0) }.map { song.key(at: $0.start) } ?? song.key }
    var sectionLength: Double { section.map { song.length(of: $0) } ?? 4 }
    var context: SectionContext? {
        if let u = useID, var c = song.regionContext(u) {
            c.transpose = trackID.map(song.transposes) == false ? 0 : use?.variation.transpose ?? 0
            return c
        }
        return section.map {
            SectionContext(song: song, section: $0, transpose: trackID.map(song.transposes) == false ? 0 : use?.variation.transpose ?? 0)
        }
    }
    /// The selected block plays this channel its own way, so changes belong to the block and leave the pattern alone.
    var editsHere: Bool { trackID.map { use?.variation.parts[$0] != nil } ?? false }
    /// The editor that fits what's selected.
    func showEditor() {
        screen = .song
        pane = isDrums ? .steps : .roll
    }
    func hearRow(_ r: RackState.Row) {
        guard !playing, r.kind == .steps else { return }
        engine.audition(r.track, r.pitch, 0.9)
    }

    /// Changes one track's part: in the section itself, or only in the selected block.
    func editPart(_ track: ID? = nil, _ key: String? = nil, label: String? = nil, _ f: (inout Part, inout Song) -> Void) {
        guard let t = track ?? trackID, song.track(t) != nil, let sid = sectionID else { return }  // an editor may still be showing a channel that was just deleted
        edit(key, label: label) { s in
            guard let si = s.sectionIndex(sid) else { return }
            if let ui = s.arrangement.firstIndex(where: { $0.id == useID }), s.arrangement[ui].section == sid,
                s.arrangement[ui].variation.parts[t] != nil
            {
                let base = s.sections[si].parts[t]
                var p = s.effective(s.arrangement[ui])?.parts[t] ?? Part(feel: s.groove(of: s.sections[si]))
                f(&p, &s)
                s.arrangement[ui].variation.setPart(t, base: base, edited: p)
            } else {
                var p = s.sections[si].parts[t] ?? Part(feel: s.groove(of: s.sections[si]))
                f(&p, &s)
                s.sections[si].parts[t] = p
            }
        }
    }
    /// The other regions that were chosen together with the open one. What's set for it is set for them.
    var alongside: [ID] {
        guard let u = useID, regionsPicked.count > 1, regionsPicked.contains(u) else { return [] }
        return song.arrangement.filter { $0.id != u && regionsPicked.contains($0.id) }.map(\.id)
    }
    /// The same change in every chosen region that has notes or drums.
    func editParts(_ key: String? = nil, label: String? = nil, _ f: (inout Part, inout Song) -> Void) {
        let more = alongside
        guard !more.isEmpty else { return editPart(nil, key, label: label, f) }
        guard let t = trackID, let sid = sectionID else { return }
        edit(key.map { $0 + "all" }, label: label) { s in
            var done: Set<ID> = []
            let all = [(sid, t)] + more.compactMap { u in s.region(u).flatMap { p in s.track(of: p.use).map { (p.use.section, $0) } } }
            for (x, t) in all where done.insert(x).inserted {
                guard let i = s.sectionIndex(x), var p = s.sections[i].parts[t], x == sid || !p.lanes.isEmpty else { continue }
                f(&p, &s)
                s.sections[i].parts[t] = p
            }
        }
    }
    /// The same change to every chosen recording.
    func editClips(_ key: String? = nil, _ f: (inout AudioClip) -> Void) {
        guard let u = useID else { return }
        let all = [u] + alongside
        edit(key.map { $0 + "all" }, label: "Change Recordings") { s in
            // Linked regions share one recording, so it changes once.
            var done: Set<ID> = []
            for u in all { if let c = s.clip(in: u), done.insert(c.id).inserted { s.change(clipIn: u, f) } }
        }
    }
    func editLane(_ id: ID? = nil, _ key: String? = nil, _ f: (inout Lane) -> Void) {
        guard let id = id ?? lane?.id else { return }
        editPart(nil, key) { p, _ in if let i = p.lanes.firstIndex(where: { $0.id == id }) { f(&p.lanes[i]) } }
    }
    func setChords(_ c: [ChordEvent]) {
        edit(label: "Change Chords") { s in
            if let u = useID, let p = s.region(u) { s.setHarmony(c, from: p.start, to: p.end) }
        }
    }
    func editTrack(_ id: ID? = nil, _ key: String? = nil, label: String? = nil, _ f: (inout Track) -> Void) {
        guard let id = id ?? trackID else { return }
        // Holding Option moves one track of a group alone.
        let along = song.track(id)?.group != nil && !NSEvent.modifierFlags.contains(.option)
        if autoWrite != .off, writes(id, f) {
            if along { writesAlong(id) }
            return
        }
        let k = key.map { $0 + id }
        let base = k != nil && k == lastKey && Date().timeIntervalSince(lastEdit) < 1.2 ? undoStack.last?.song ?? song : song
        edit(k, label: label) { s in
            guard let i = s.trackIndex(id) else { return }
            f(&s.tracks[i])
            if along { s.follow(id, from: base) }
        }
    }

    // MARK: Tracks, lines, sections

    func addTrack(_ kind: TrackKind, preset: String? = nil) {
        let p = preset ?? (kind == .drums ? "808 Kit" : "Grand Piano")
        let names: [TrackKind: String] = [.audio: "Audio", .bus: "Bus"]
        var t = Track(name: names[kind] ?? p, kind: kind, color: song.tracks.count % 10, volume: kind == .bus ? 0 : -6)
        if kind == .instrument || kind == .drums {
            t.sound = Sound(preset: p)
            t.effects = freshEffects(Library.preset(p))
            t.sends = kind == .drums ? [:] : ["reverb": -20]
        }
        if kind == .audio { t.sends = ["reverb": -20] }
        t.name = freeName(t.name)
        t.sends = t.sends.filter { song.track($0.key) != nil }  // the reverb may have been deleted
        edit(label: "Add \(t.name)") { s in
            s.tracks.insert(t, at: s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count)
        }
        trackID = t.id
        tab = .notes
        if kind == .bus { side = .effects }
    }
    /// Another voice, on a channel of its own. It sounds like the one you have, and nothing is sung on it yet.
    func addVoice(like id: ID? = nil) {
        let voices = song.parts.filter(song.isVoice)
        let t = song.voice(
            like: id.flatMap { song.track($0) } ?? track.flatMap { song.isVoice($0) ? $0 : nil } ?? voices.first {
                section?.parts[$0.id]?.clips.isEmpty == false
            } ?? voices.first)
        edit(label: "Add \(t.name)") { s in
            let end = s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count
            s.tracks.insert(t, at: voices.last.flatMap { s.trackIndex($0.id) }.map { $0 + 1 } ?? end)
            // The first one starts with what was set up for the microphone. The others are like the voice that's there.
            if voices.isEmpty, let c = Shelf.now.firstVoice { s.use(c, on: t.id) }
        }
        trackID = t.id
        tab = .notes
    }
    /// Someone who opens a pattern for singing wants to sing, so a voice is chosen.
    /// In another pattern than before, it's the one that's heard there.
    func chooseVoice(from was: ID?) {
        guard let x = section, song.forVoices(x), x.parts[trackID ?? ""]?.clips.isEmpty != false,
            was != sectionID || track.map(song.isVoice) != true, let t = song.parts.first(where: { x.parts[$0.id]?.clips.isEmpty == false })
        else { return }
        trackID = t.id
    }
    /// Two channels with the same name can't be told apart in the mixer.
    func freeName(_ n: String) -> String {
        let used = Set(song.tracks.map { $0.name.lowercased() })
        guard used.contains(n.lowercased()) else { return n }
        var k = 2
        while used.contains("\(n) \(k)".lowercased()) { k += 1 }
        return "\(n) \(k)"
    }
    func freshEffects(_ p: Preset) -> [EffectSlot] {
        p.effects.map { EffectSlot($0.type, $0.params, bypass: $0.bypass, sidechain: $0.sidechain, sidechainPad: $0.sidechainPad) }
    }
    func addDrum(_ pitch: Int, _ name: String) {
        let len = sectionLength
        editPart { p, s in
            let r = Rhythm(name: name, length: len, grid: 0.25)
            s.rhythms.append(r)
            p.lanes.append(Lane(name: name, steps: [NoteStep([pitch])], rhythm: r.id, articulation: Articulation(.ring), follow: .off))
        }
    }
    func deleteTrack(_ id: ID) {
        guard let t = song.track(id), t.kind != .master else { return }
        edit(label: "Delete \(t.name)") { $0.remove(track: id) }
    }
    func duplicateTrack(_ id: ID, regions: Bool = true) {
        guard var t = song.track(id)?.copied(), t.kind != .master else { return }
        t.name = freeName(t.name)
        edit(label: "Duplicate Track") { s in
            s.tracks.insert(t, at: s.trackIndex(id)! + 1)
            if regions {
                let r = s.regions(on: id).map(\.use.id)
                let keep = s.tracks
                s.copyRegions(r, to: t.id)
                s.tracks = keep
            }
        }
        trackID = t.id
    }
    /// Puts a channel where another one is.
    func moveTrack(_ id: ID, to other: ID) {
        guard id != other, let a = song.trackIndex(id), let b = song.trackIndex(other) else { return }
        moveTrack(id, by: b - a)
    }
    func moveTrack(_ id: ID, by d: Int) {
        edit(label: "Move Track") { s in
            guard let i = s.trackIndex(id) else { return }
            let end = s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count
            let j = min(max(0, i + d), end - 1)
            guard j != i, i < end else { return }
            let t = s.tracks.remove(at: i)
            s.tracks.insert(t, at: j)
        }
    }

    // MARK: Sounds and effects

    func choose(_ p: Preset, audition: Bool = true) {
        guard let t = track, t.kind == .instrument || t.kind == .drums, p.isDrums == (t.kind == .drums) else {
            addTrack(p.isDrums ? .drums : .instrument, preset: p.name)
            return
        }
        editTrack(nil, "sound", label: "Change Sound") { $0.take(p) }
        octave = homeOctave
        if audition, !playing {
            let id = trackID!
            let notes = p.isDrums ? [36] : [p.center, p.center + 4, p.center + 7]
            Task {
                engine.flush()
                for (i, n) in notes.enumerated() {
                    engine.audition(id, n, seconds: p.isDrums ? 0.4 : 1.1 - Double(i) * 0.1)
                    if p.isDrums {
                        try? await Task.sleep(for: .milliseconds(180))
                        engine.audition(id, 38)
                    }
                }
            }
        }
    }
    /// ⌘F: into the search field of the songs, or of the browser.
    func search() {
        if showStart || !isOpen {
            songSearch += 1
        } else {
            browsing = true
            browser.cursor = .search
        }
    }
    /// Closed, the browser gives the keyboard back to the song. SwiftUI would hand it to the next text it finds, and Space and the notes you play went into the lyrics.
    func toggleBrowser() {
        // By itself it only slides after a click on its own button.
        withAnimation(Look.slide) { browsing.toggle() }
        guard !browsing else { return }
        Keys.takeBack(self)
    }
    /// An instrument's sounds open beside its name in the piano roll. A kit has no piano roll, so its kits open in the browser.
    func chooseSound() {
        screen = .song
        tab = .notes
        if isDrums {
            pane = .steps
            browser.kind = .sounds
            browser.query = ""
            browser.open.insert("Drums")
            browsing = true
            browser.cursor = .search
        } else {
            pane = .roll
            choosing.toggle()
        }
    }
    func setMacro(_ i: Int, _ v: Double) {
        editTrack(nil, "macro\(i)") { t in
            guard let s = t.sound else { return }
            (s.sampler != nil ? Preset.userAudio : Library.preset(s.preset)).turn(i, to: v, &t.sound!)
        }
    }
    func setParam(_ id: String, _ v: Double) { editTrack(nil, "param" + id) { $0.sound?.params[id] = v } }

    // MARK: Transport

    /// While you record and hear yourself through the app, nothing may come late.
    @ObservationIgnored var direct = false
    /// The beat is turned down by this much, in decibels, while a voice is recorded. Nothing of it is in the take, the mix or an export.
    var beatWhileRecording = max(-24, min(0, UserDefaults.standard.double(forKey: "beatwhilerecording"))) {
        didSet { UserDefaults.standard.set(beatWhileRecording, forKey: "beatwhilerecording") }
    }
    /// The tracks being sung on right now.
    @ObservationIgnored private(set) var singingOn: Set<ID> = []
    private func quieter(_ o: inout CompileOptions) {
        guard !singingOn.isEmpty else { return }
        o.beat = Float(pow(10, beatWhileRecording / 20))
        o.singing = singingOn
    }
    func reload(jump: Double? = nil) {
        guard isOpen else { return }
        if live.on {
            loadLive(jump: jump)
            return
        }
        if hearingOther, let c = compare {
            engine.load(c.song.played(at: pace), CompileOptions(scope: .song, loop: loopRange, slot: 1, jump: jump))
        } else {
            var o = CompileOptions(scope: .song, loop: loopRange, slot: 0, jump: jump)
            o.direct = direct
            quieter(&o)
            engine.load(song.carryingGuide().played(at: pace), o)
        }
        updateMIDITarget()
        listenIn()
    }
    /// A track that's switched to input monitoring is heard, also in a song that was just opened, or when Claude or undo switched it on. The button would be lit and nothing come through.
    private func listenIn() {
        guard song.tracks.contains(where: { $0.monitor && $0.kind == .audio }) else {
            listened = false
            return
        }
        guard !listened, !engine.inputReady, ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] == nil else { return }
        listened = true  // once, so a missing microphone isn't reported with every edit
        guard AudioEngine.microphoneAllowed else { return }
        engine.openInput()
    }
    @ObservationIgnored private var listened = false
    /// Songs and versions from before are made of patterns. They come back as tracks.
    static func asTracks(_ s: Song) -> Song { s.isTracked ? s : s.toTracks() }
    /// The part of the song that's repeating right now.
    var loopRange: ClosedRange<Double>? {
        if cycling, !live.on { return cycle }
        guard around, recording != .audio, !live.on else { return nil }
        // Nothing is there yet to go round, so the first notes can take as long as they like.
        if recording == .notes, isBlank { return nil }
        // While a song is only a few bars long it goes round by itself: that's how a beat gets made.
        // Asked of the head, not of the song: the toolbar shows this, and was put together anew with every note that moved.
        let end = head.end
        return end > 0.1 && head.lines.number(end) + 1 <= 9.003 ? 0...max(head.bar, head.lines.up(end - 0.04)) : nil
    }
    /// Turned off by hand, a short song plays to its end like any other.
    private var around = true
    /// Repeats a stretch of the song, or with nil plays on to the end again.
    func loop(_ r: ClosedRange<Double>?) {
        guard recording == nil else { return }
        guard let r, r.upperBound - r.lowerBound > 0.24 else {
            if !cycling, loopRange != nil {
                around = false
                reload()
            }
            if cycling {
                around = false
                cycling = false
                reload()
            }
            return
        }
        cycle = max(0, r.lowerBound)...r.upperBound
        cycling = true
        let b = engine.beat()
        reload(jump: playing && !cycle!.contains(b) ? cycle!.lowerBound : nil)
    }
    /// Loops the selected blocks, the last loop, or everything there is.
    func toggleCycle() {
        if loopRange != nil {
            loop(nil)
            return
        }
        if let t = span { return loop(t.a...t.b) }
        let p = song.placed.filter { regionsPicked.contains($0.use.id) }
        if let a = p.map(\.start).min(), let b = p.map(\.end).max() {
            loop(a...b)
        } else {
            loop(cycle ?? 0...max(song.barLength, song.totalBeats))
        }
    }
    func togglePlay() { playing ? stop() : play() }
    func play(from b: Double? = nil) {
        guard isOpen else { return }
        Preview.shared.stop()
        var b = b
        if b != nil { again = nil }
        if b == nil, let r = loopRange {
            let now = engine.beat()
            if now < r.lowerBound - 0.001 || now > r.upperBound - 0.01 { b = r.lowerBound }
        }
        engine.play(from: b)
        playing = true
    }
    func stop() {
        if recording == .audio {
            finishAudio()
            return
        }
        if recording == .notes {
            finishNotes(stop: true)
            return
        }
        engine.stop()
        if !playing { engine.silence() }
        playing = false
        Preview.shared.stop()
        endLive()
    }
    /// Where the letter keys play best for this sound: a bass starts low, a flute high.
    var homeOctave: Int {
        guard track?.kind == .instrument, let s = track?.sound else { return 60 }
        if s.sampler != nil { return s.sampler!.slices.isEmpty ? min(84, max(24, (s.sampler!.root + 3) / 12 * 12)) : 36 }
        return min(84, max(24, (Library.preset(s.preset).center + 3) / 12 * 12))
    }
    func rewind() {
        seek(loopRange?.lowerBound ?? 0)
    }
    /// Every beat where something starts, for jumping around the song.
    private var stops: [Double] {
        if let m = song.markers, !m.isEmpty { return Array(Set([0] + m.map(\.at) + m.map(\.end))).sorted() }
        return Array(Set([0] + song.placed.map(\.start))).sorted()
    }
    /// The previous key. Paused, it plays from the top. Playing, it goes to where this part began, or to the one before if it only just started.
    func skipBack() {
        guard isOpen, recording == nil else { return }
        let b = engine.beat()
        if !playing {
            play(from: 0)
            return
        }
        seek(stops.last { $0 < b - 1 } ?? 0)
    }
    func skipAhead() {
        guard isOpen, recording == nil else { return }
        let b = engine.beat()
        if let n = stops.first(where: { $0 > b + 0.05 }) { seek(n) }
    }
    /// Counts deliberate moves of the playhead, so views can show it while nothing plays.
    var moves = 0
    func seek(_ b: Double) {
        guard recording == nil else { return }
        again = nil
        engine.seek(max(0, b))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.moves += 1 }
    }
    /// Moves the playhead to a beat of the open region, wherever that is in the song.
    func seek(inRegion b: Double) {
        guard let p = useID.flatMap({ song.region($0) }) else { return }
        // The region repeats, or is heard from its middle on: the round the playhead is in stays the one.
        let head = engine.beat()
        let k = head >= p.start && head < p.end && p.natural > 0 ? ((head - p.origin) / p.natural + 1e-9).rounded(.down) * p.natural : 0
        seek(min(p.end - 0.01, max(p.start, p.origin + k + b)))
    }
    /// Something can be heard, or could be a moment ago. Meters only move while it's true: at rest they used a quarter of a processor core for nothing.
    private(set) var audible = false
    @ObservationIgnored private var quietSince = 0.0
    private func tick() {
        // Three seconds are enough for every meter to fall all the way.
        let now = ProcessInfo.processInfo.systemUptime
        if playing || recording != nil || engine.renderer.heard.take() > 0.0005 { quietSince = now }
        let on = now - quietSince < 3
        if on != audible { audible = on }
        engine.renderer.collect()
        engine.revive()
        let c = engine.renderer.clock.playing
        if playing, !c, recording == nil { playing = false } else if !playing, c { playing = true }
        watchWriting()
        if playing != wasPlaying {
            wasPlaying = playing
            if playing {
                engine.renderer.master.clear()
                loudness.reset()
            }
        }
        var out: [SIMD2<Float>] = []
        while let v = engine.renderer.master.pop() { out.append(v) }
        loudness.feed(out)
        tickLive()
        if playing, !live.on, engine.beat() > max(head.end, loopRange?.upperBound ?? 0) + 2, recording == nil {
            stop()
            let was = again
            seek(0)
            again = was
        }
        if recording == .audio, let p = punch, engine.beat() > p.upperBound + 0.4 {
            stop()
            return
        }
        if recording == .audio {
            liveTape += engine.tapePeaks(channel: track?.input ?? 0, from: liveTape.count)
            if !placed, let l = engine.recordingLead {
                placed = true
                note(lead: l)
            }
            if engine.takeUnkept, !warned {
                warned = true
                notice = "This take can\u{2019}t be written to the disk while you record. Make room, and stop now if it matters."
            }
        }
    }

    /// A take that tests give, so that Record and Stop run as they do for a singer, without a microphone.
    @ObservationIgnored var madeUpTake: ((Double) -> Recording)?
    func recordAudio() {
        if madeUpTake != nil { return startAudio(true) }
        AudioEngine.requestMicrophone { ok in Task { @MainActor in AppModel.shared?.startAudio(ok) } }
    }
    /// The beat of the song where Record would begin, if you pressed it now.
    var voiceStart: Double {
        if cycling, let c = cycle { return c.lowerBound }
        // Trying again right after a take goes back to where that one began. Otherwise it begins on a bar line, so the count-in fits the beat.
        return again ?? song.barStart(engine.beat(), early: 0.3)
    }
    /// Sings on this channel, or stops if something is recording already.
    func record(on id: ID) {
        if recording == nil, trackID != id { trackID = id }
        record()
    }
    /// Gets everything in place for singing, and says where it begins.
    func readyVoice() -> Double {
        let from = voiceStart
        if !cycling { around = false }  // a song is sung through, unless a loop was chosen
        stopQuietly()
        reload(jump: from)
        engine.flush()
        return from
    }
    private func startAudio(_ allowed: Bool) {
        guard allowed else {
            notice = "Composr needs microphone access. Turn it on in System Settings › Privacy & Security › Microphone."
            return
        }
        // Bars were chosen on this track: only they are sung again. The song comes in a bar earlier, and it stops by itself.
        punch = cycling ? nil : span.flatMap { t in trackID.map(t.tracks.contains) == true ? t.a...t.b : nil }
        if let p = punch { engine.seek(max(0, p.lowerBound - song.barLength(at: p.lowerBound - 0.1))) }
        again = punch == nil ? again : max(0, punch!.lowerBound - song.barLength(at: punch!.lowerBound - 0.1))
        direct = recordsOn.contains(where: \.monitor)
        singingOn = Set(recordsOn.map(\.id))
        let from = readyVoice()
        // Over a beat of a few bars nobody wants to sing into silence: it goes on under the voice for as long as that takes.
        // A melody to sing along to isn't the beat: it may be longer, and it isn't repeated.
        let long = song.withoutGuides().totalBeats
        let end = song.barLines.up(long - 0.04)
        under = !cycling && punch == nil && long > 0.1 && song.bar(end) <= 9.003 && !isBlank ? end : nil
        if let under {
            var s = song
            s.repeatTime(
                0, under, tracks: s.everything.subtracting(s.guides.map(\.id)), times: Int(1600 / under), moving: false, linked: true)
            var o = CompileOptions(scope: .song, loop: nil, slot: 0, jump: from)
            o.direct = direct
            quieter(&o)
            engine.load(s.played(at: pace), o)
            engine.flush()
        }
        engine.metronome(metronome)
        let round = loopRange.map { $0.upperBound - $0.lowerBound } ?? 0
        let input = track?.input ?? 0
        if madeUpTake != nil { engine.play(from: from, countIn: countInBeats(at: from)) }
        guard
            madeUpTake != nil
                || engine.record(
                    from: from, countIn: countInBeats(at: from), loop: round, spool: unfinished("caf"),
                    channels: recordsOn.count > 1
                        ? recordsOn.map(\.input).min()!...recordsOn.map { $0.input + ($0.stereoInput ? 1 : 0) }.max()!
                        : track?.stereoInput == true ? input...input + 1 : input < 2 && engine.inputChannels > 1 ? 0...1 : input...input)
        else {
            // Nothing was begun, so nothing of it may stay: not the beat that goes on for ever, nor the bars that were to be sung again.
            direct = false
            singingOn = []
            under = nil
            punch = nil
            reload()
            return
        }
        liveTape = []
        recording = .audio
        recordingTo = trackID
        playing = true
        placed = false
        warned = false
        together = recordsOn.dropFirst().map(\.id)
        firstInput = recordsOn.count > 1 ? recordsOn.map(\.input).min()! : track?.stereoInput == true || input >= 2 ? input : 0
        recordingFrom = from
        note(lead: nil)
    }
    // While you record, the take is also written to the song's folder, with a note of where it belongs. If Composr or the Mac goes down, it's put back when the song is opened again.
    private struct Unfinished: Codable {
        var track: ID, beat: Double, lead: Double?
        /// The tracks that recorded along, and which input the first channel in the file is.
        var others: [ID]?, first: Int?
    }
    @ObservationIgnored private var together: [ID] = []
    @ObservationIgnored private var firstInput = 0
    /// The disk was full while recording, and that was said.
    @ObservationIgnored private var warned = false
    private func unfinished(_ ext: String) -> URL? { store?.url.appendingPathComponent("unfinished." + ext) }
    @ObservationIgnored private var placed = false
    @ObservationIgnored var recordingFrom = 0.0
    /// How long the beat is that goes round while somebody sings over it.
    @ObservationIgnored private var under: Double?
    /// The bars that are being sung again. What was there before and after stays.
    private(set) var punch: ClosedRange<Double>?
    private func note(lead: Double?) {
        guard let t = recordingTo, let u = unfinished("json") else { return }
        try? JSONEncoder().encode(
            Unfinished(track: t, beat: recordingFrom, lead: lead, others: together.isEmpty ? nil : together, first: firstInput)
        ).write(to: u, options: .atomic)
    }
    private func forgetUnfinished() {
        for e in ["caf", "json"] { if let u = unfinished(e) { try? FileManager.default.removeItem(at: u) } }
    }
    /// Brings back a take that was cut off by a crash.
    private func recoverTake() {
        guard let f = unfinished("caf"), FileManager.default.fileExists(atPath: f.path) else { return }
        guard let r = try? AudioFiles.read(f) else {
            // Nothing worth keeping fits into so little. Anything larger is set aside, never thrown away: someone sang it.
            let size = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.size] as? Int ?? 0
            guard size > 200_000, let to = store?.url.appendingPathComponent("damaged take \(newID()).caf") else {
                forgetUnfinished()
                return
            }
            if (try? FileManager.default.moveItem(at: f, to: to)) != nil {
                forgetUnfinished()
                notice =
                    "Composr closed while you were recording, and that take can’t be read. It’s kept in the song’s folder as \(to.lastPathComponent)."
            }
            return
        }
        guard r.seconds > 1, r.channels.contains(where: { $0.contains { abs($0) > 0.0001 } }) else {
            forgetUnfinished()
            return
        }
        // Without the note, or with its channel gone, the take still comes back: on a voice, at the start of the song.
        let u = unfinished("json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Unfinished.self, from: $0) }
        if let t = u?.track, song.track(t)?.kind == .audio {
            trackID = t
        } else if let v = song.parts.first(where: song.isVoice) {
            trackID = v.id
        } else {
            addVoice()
        }
        let lead = min(max(0, u?.lead ?? 0), r.seconds - 0.5)
        // The chosen track comes last, so it's the one that's open afterwards.
        let main = trackID
        var all = true
        var back: [String] = []
        for id in (u?.others ?? []).filter({ $0 != main && song.track($0)?.kind == .audio }) + [main].compactMap({ $0 }) {
            guard let t = song.track(id) else { continue }
            let last = r.channels.count - 1
            // An interface with other inputs may be connected by now, so what's in the file decides.
            let at = min(max(0, t.input - (u?.first ?? 0)), last)
            let chans =
                last == 0
                ? r.channels
                : t.stereoInput && at < last
                    ? [r.channels[at], r.channels[at + 1]]
                    : [r.channels[u?.others == nil && last == 1 ? AudioEngine.pick(at, r.channels) : at]]
            guard id == main || chans[0].contains(where: { abs($0) > 0.0001 }) else { continue }
            trackID = id
            all =
                keepVoice(
                    Recording(channels: chans, passes: [lead], passLength: r.seconds - lead, startBeat: u?.beat ?? 0, dropped: 0),
                    play: false)
                && saveError == nil && all
            back.append(t.name)
        }
        if all { forgetUnfinished() }
        notice =
            "Composr closed while you were recording. The take is back, on \(back.isEmpty ? "a voice" : back.reversed().formatted(.list(type: .and)))."
    }
    func stopQuietly() {
        engine.stop()
        playing = false
    }
    /// The channel a recording began on. It goes there even if you looked at another one meanwhile.
    @ObservationIgnored var recordingTo: ID?
    /// Tracks that record along with the chosen one, each from its own input.
    var armed: Set<ID> = []
    /// The audio tracks a recording goes to now, the chosen one first.
    var recordsOn: [Track] {
        guard let t = track, t.kind == .audio else { return [] }
        return [t] + song.parts.filter { $0.kind == .audio && $0.id != t.id && armed.contains($0.id) }
    }
    func arm(_ id: ID) {
        guard recording == nil else { return }
        armed.formSymmetricDifference([id])
        // Two tracks from the same input would be the same recording twice, so a newly armed one takes the next free input.
        guard armed.contains(id), let t = song.track(id) else { return }
        let others = song.parts.filter { $0.kind == .audio && $0.id != id && (armed.contains($0.id) || $0.id == trackID) }
        let taken = Set(others.flatMap { $0.stereoInput ? [$0.input, $0.input + 1] : [$0.input] })
        if taken.contains(t.input), let free = (0..<max(1, engine.inputChannels)).first(where: { !taken.contains($0) }) {
            editTrack(id, label: "Choose Input") { $0.input = free }
        }
    }
    /// Where the last take began, until you go somewhere else.
    @ObservationIgnored private var again: Double?
    func backToRecording() {
        if let t = recordingTo, t != trackID, song.track(t) != nil { trackID = t }
        recordingTo = nil
    }
    private func finishAudio() {
        recording = nil
        backToRecording()
        playing = false
        engine.metronome(metronome)
        let all = recordsOn
        let got =
            madeUpTake.map { [$0(recordingFrom)] } ?? (all.isEmpty ? [] : engine.finishRecordings(all.map { ($0.input, $0.stereoInput) }))
        let lowered = !singingOn.isEmpty && beatWhileRecording < 0
        singingOn = []
        if direct || lowered {
            direct = false
            reload()
        }
        guard let t = track, let r = got.first ?? nil else {
            if all.isEmpty { _ = engine.finishRecording(channel: 0, stereo: false) }
            forgetUnfinished()
            notice = "Nothing was recorded. Check the input in Settings."
            return
        }
        let n = stepMark
        if all.count > 1 {
            keepTogether(all, got)
            if saveError == nil { forgetUnfinished() }
            return
        }
        let kept = keepVoice(r)
        if kept, saveError == nil { forgetUnfinished() }
        if kept, r.channel != t.input {
            let was = overlap
            edit("record") { s in if let i = s.trackIndex(t.id) { s.tracks[i].input = r.channel } }
            joinSteps(from: max(n + 1, stepMark - 1))
            if var o = was {
                if let i = o.after.trackIndex(t.id) { o.after.tracks[i].input = r.channel }
                overlap = o
            }
            notice = "Your microphone is on input \(r.channel + 1) of \(inputName), so \(t.name) records from there now."
        }
    }
    /// Several tracks recorded at once: each gets its own, and all of it is one step.
    func keepTogether(_ on: [Track], _ got: [Recording?]) {
        let n = stepMark
        let bars = punch
        let beat = under
        let first = on[0].id
        var bad: [String] = []
        // The chosen track comes last, so it's the one that's open afterwards.
        for (t, r) in zip(on, got).reversed() {
            guard let r else {
                bad.append(t.name)
                continue
            }
            trackID = t.id
            punch = bars
            under = t.id == first ? beat : nil
            notice = nil
            keepVoice(r, play: false)
            overlap = nil
            if notice?.contains("silent") == true { bad.append(t.name) }
        }
        markSteps(from: n, by: nil, label: "Record")
        notice =
            bad.isEmpty
            ? nil : "Nothing came in for \(bad.joined(separator: ", ")). Check which input \(bad.count == 1 ? "it uses" : "they use")."
        play(from: got.compactMap { $0?.startBeat }.first ?? 0)
    }
    /// The microphone or interface recordings come from.
    var inputName: String {
        let all = Devices.all()
        let id =
            audio.input.flatMap { u in all.first { $0.uid == u && $0.inputs > 0 } }
            ?? Devices.defaultID(input: true).flatMap { d in all.first { $0.id == d } }
        return id?.name ?? "No Microphone"
    }
    /// For tests: a recording made over a short beat, without a microphone.
    func voiceUnder(_ r: Recording) {
        under = song.barLines.up(song.withoutGuides().totalBeats - 0.04)
        keepVoice(r, play: false)
    }
    func again(bars: ClosedRange<Double>, _ r: Recording) {
        punch = bars
        keepVoice(r, play: false)
    }
    /// Puts a finished recording where it belongs.
    /// - Returns: false when it couldn't be written to disk, so the copy made while recording has to stay.
    @discardableResult func keepVoice(_ r: Recording, play hear: Bool = true) -> Bool {
        defer { saveNow() }
        guard let t = track, let folder = store?.audio else { return false }
        if r.channels[0].map(abs).max() ?? 0 < 0.0001 {
            notice =
                engine.lidMutesInput
                ? "The recording is silent: a MacBook turns its own microphone off while the lid is closed."
                : "The recording is silent. Check the input device and level in Settings."
            reload()
            return true
        }
        guard r.passLength > 0.5 else {
            reload()
            return true
        }  // stopped again before the count-in was over
        defer { mended(r) }
        let id = newID()
        let file = AudioFile(id: id, name: "\(t.name) take", seconds: Double(r.channels[0].count) / engineRate, channels: r.channels.count)
        do { try AudioFiles.write(r.channels, to: folder.appendingPathComponent(id + ".wav")) } catch {
            notice = "Couldn’t save the recording: \(error.localizedDescription) It comes back when you open the song again."
            reload()
            return false
        }
        engine.store.insert(id, r.channels)
        // Every take is brought to the same loudness, so singing closer or further away doesn't change the mix.
        // Sung over tempo changes, a second isn't worth the same everywhere. The song's own map says which beat was heard when.
        let clock = Compiler.tempoMap(song.played(at: pace), .song)
        let zero = clock.sample(r.startBeat)
        func beat(_ s: Double) -> Double { clock.beat(zero + s * engineRate) }
        let even = Exporter.evening(r.channels)
        let clipped = r.channels.contains { c in
            var run = 0
            return c.contains { v in
                run = abs(v) > 0.985 ? run + 1 : 0
                return run >= 3
            }
        }
        func levelled(_ t: Take) -> Take {
            var t = t
            t.gain = even
            return t
        }
        // Across the song: another take of what was sung there before, or a region of its own. In a loop, every time round is a take.
        // Only what was sung counts. Whoever listens to the first part and sings the second keeps the first.
        let all = r.channels[0]
        let long = Double(all.count) / engineRate
        var sung = r.passes.compactMap { p in
            VoiceAnalysis.voiced(all, from: max(0, p), to: r.passes.count > 1 ? p + r.passLength : nil).map { (pass: p, part: $0) }
        }
        // Too quiet to tell. It's kept all the same, but it doesn't push aside what's already there.
        let faint = sung.isEmpty
        if faint { sung = [(r.passes[0], max(0, r.passes[0])...max(long, r.passes[0] + 0.1))] }
        let start = beat(sung[0].part.lowerBound - sung[0].pass)
        var kept: Song.Kept?
        let earlier = song
        let bars = punch
        punch = nil
        let before = sungBefore
        edit(label: "Record") { s in
            for q in sung {
                do {
                    var at = beat(q.part.lowerBound - q.pass)
                    var end = beat(q.part.upperBound - q.pass)
                    var offset = q.part.lowerBound
                    if let p = bars {
                        // Exactly the chosen bars, also where the singing began earlier or went on.
                        offset += (clock.sample(p.lowerBound) - clock.sample(at)) / engineRate
                        at = p.lowerBound
                        end = p.upperBound
                    } else if !faint, q.part.lowerBound > q.pass {
                        let later = s.joinLater(on: t.id, at: at, file: all, offset: offset, air: 0.11, store: engine.store)
                        offset += later
                        at = beat(q.part.lowerBound + later - q.pass)
                    }
                    let long = end - at
                    // As fast as what's already there, so it can become a take of it.
                    let there = s.regions(on: t.id).filter { $0.start < end && $0.end > at }.max {
                        min($0.end, end) - max($0.start, at) < min($1.end, end) - max($1.start, at)
                    }
                    let own = song.bpm(at: at) * pace
                    let other = there.flatMap { s.clip(in: $0.use.id) }.flatMap { $0.stretch == .off ? nil : $0.tempo }
                    let tempo = other ?? own
                    // Sung at another speed than what's there, or while the tempo changed: which second belongs where.
                    let secs = long * 60 / own
                    let bent =
                        clock.flow(from: at, long)?.bends(at: tempo)
                        ?? (abs(tempo - own) < 1e-6 ? [] : [(at: 0, to: 0), (at: secs, to: secs * own / tempo)])
                    kept = s.keep(
                        onTrack: t.id, take: file, offset: max(0, offset), start: at, beats: long, tempo: tempo, gain: even,
                        use: !faint, bent: bent, style: before.style(on: t.id, from: at, to: end),
                        exact: bars != nil)
                }
            }
        }
        guard let kept else { return false }
        let step = stepMark
        if let under, let p = song.region(kept.use), p.end > under + 0.5 {
            // The song now has what was heard while singing.
            let n = stepMark
            let v = t.id
            edit("record") { s in
                let all = s.everything.subtracting([v]).subtracting(s.guides.map(\.id))
                s.repeatTime(0, under, tracks: all, times: Int((p.end / under - 0.02).rounded(.up)) - 1, moving: false, linked: true)
            }
            joinSteps(from: n)
            notice = "The beat goes on under your voice now, as you heard it."
        }
        under = nil
        useID = kept.use
        clipID = kept.clip
        if !faint, earlier.takeStyle(of: t.id) == nil {
            place(kept, t.id, from: start, beats: beat(sung[0].part.upperBound - sung[0].pass) - start)
        }
        if faint {
            notice =
                kept.take > 1
                ? "That take is almost silent, so you still hear the one before. Turn the microphone up a little."
                : "That take is almost silent. Turn the microphone up a little."
        } else if sung.count > 1 {
            notice = "Kept \(sung.count) takes. You hear the last one; pick the best parts of each below."
            // Nobody has chosen anything among them yet, so the best lines are put together right away.
            if kept.take == sung.count { bestLines(kept.use, after: "Kept \(sung.count) takes.") }
        } else {
            if kept.take > 1, bars == nil { offerOverlap(kept, t.id, earlier, start) }
            if kept.stopped {
                notice = "The end of your take runs into the next part, so it stops there. Pull its right edge to hear the rest."
            }
        }
        if let k = t.sings, !faint { layered(kept.use, k, from: step) }
        if clipped { notice = "Parts of that take are too loud and crackle. Turn the microphone down a little." }
        reload(jump: r.startBeat)
        if hear {
            play(from: r.startBeat)
            again = r.startBeat
        }
        return true
    }
    /// The first take of a voice is put at a level where it sits in the beat. Later ones have the same level, so it's only worked out once, and it never touches a level somebody chose.
    /// Takes whose level is still being worked out in the background.
    @ObservationIgnored private(set) var placings = 0
    private func place(_ k: Song.Kept, _ t: ID, from a: Double, beats: Double) {
        placings += 1
        let s = song
        let st = engine.store
        let here = sitting
        Task {
            defer { placings -= 1 }
            guard
                let g = await Task.detached(
                    priority: .utility, operation: { Exporter.placing(voice: t, from: a, to: a + beats, in: s, store: st) }
                ).value, abs(g) >= 1
            else { return }
            while recording != nil { try? await Task.sleep(for: .milliseconds(200)) }
            guard sitting == here, let i = song.sectionIndex(k.section),
                let c = song.sections[i].parts[t]?.clips.firstIndex(where: { $0.id == k.clip }),
                song.sections[i].parts[t]!.clips[c].gain == s.section(k.section)?.parts[t]?.clips.first(where: { $0.id == k.clip })?.gain,
                song.track(t)?.volume == s.track(t)?.volume
            else { return }
            let n = stepMark
            edit("record") { $0.sections[i].parts[t]!.clips[c].gain = min(18, max(-24, $0.sections[i].parts[t]!.clips[c].gain + g)) }
            joinSteps(from: n)
            if var o = overlap {
                o.after = song
                overlap = o
            }
        }
    }
    /// Says what went wrong while recording, once the take itself is safe. After a stumble the next take gets a bigger buffer, so it doesn't happen again.
    private func mended(_ r: Recording) {
        guard r.lost > 0.02 || r.moved > 0.03 || r.dropped > 200 else { return }
        let sizes = [32, 64, 128, 256, 512, 1024]
        let roomy = track?.monitor == true ? 256 : 512
        let next = r.stalls > 0 || r.dropped > 0 ? sizes.first { $0 > audio.buffer && $0 <= roomy } : nil
        notice =
            (r.lost > 0.02
                ? "The microphone dropped out for \(String(format: "%.1f", max(0.1, r.lost))) seconds. That moment is silent, and everything after it is still in time."
                : r.moved > 0.03
                    ? "Playback stumbled for a moment. What you sang is back in time with the song."
                    : "The Mac was too busy for a moment, so a little of the take is missing.")
            + (next.map { " The buffer is \($0) samples now, to prevent that." } ?? "")
        if let next {
            var a = audio
            a.buffer = next
            use(audio: a)
        }
    }
    /// Asks which take should be heard, if the new one really covers something that was sung before. Going on where the last part ended needs no question.
    private func offerOverlap(_ k: Song.Kept, _ t: ID, _ before: Song, _ start: Double) {
        guard let c = song.section(k.section)?.parts[t]?.clips.first(where: { $0.id == k.clip }), let new = c.takes.last,
            let old = before.sections.lazy.compactMap({ $0.parts[t]?.clips.first { $0.id == k.clip } }).first,
            let origin = song.origin(of: k.use), let mine = c.compRegions.first(where: { $0.take.id == new.id })
        else { return }
        // Earlier takes moved along if the region grew to the front.
        let shift = (old.takes.first?.offset ?? 0) - (c.takes.first?.offset ?? 0)
        let beats = shift * c.tempo / 60
        let was = old.comp.enumerated().map { CompSpan(start: $0.offset == 0 ? 0 : $0.element.start + beats, take: $0.element.take) }
        let end = beats + old.length
        let at = origin + c.start + mine.start
        let over = min(end, mine.end) - max(beats, mine.start)
        guard over > 1 else {
            notice = "Added what you sang from bar \(Int(song.bar(start) + 0.05)). Everything before it stays."
            return
        }
        overlap = Overlap(
            after: song, section: k.section, use: k.use, track: t, clip: k.clip, take: new.id, was: was, length: end,
            from: Int(song.bar(at) + 0.05), to: max(1, Int((song.bar(origin + c.start + mine.end) - 1.05).rounded(.up))))
    }
    /// Hears the new take, the one before it, or both at once. Undo takes back the choice first, and only then the recording.
    func keep(_ k: Overlap.Keep) {
        guard var o = overlap, recording == nil else { return }
        o.keep = k
        edit("recordchoice", label: "Choose \(k.rawValue)") { s in
            s = o.after
            guard let i = s.sectionIndex(o.section), let c = s.sections[i].parts[o.track]?.clips.firstIndex(where: { $0.id == o.clip })
            else { return }
            var x = s.sections[i].parts[o.track]!.clips[c]
            switch k {
            // Nothing else over the new one, not even a take that was set to play along before.
            case .new:
                if let t = x.takes.first(where: { $0.id == o.take }) {
                    let r = x.reach(of: t)
                    for q in x.takes where q.hear == true && x.reach(of: q).overlaps(r) { x.hear(q.id, nil) }
                }
            // What was heard before stays exactly as it was, and the new one sounds on top of it.
            case .both:
                x.comp = o.was + (o.length < x.length - 0.01 ? [CompSpan(start: o.length, take: o.take)] : [])
                x.hear(o.take, true)
            case .old:
                x.comp = o.was
                x.length = o.length
            }
            s.sections[i].parts[o.track]!.clips[c] = x
        }
        overlap = o
        useID = o.use
        if track?.id != o.track { trackID = o.track }
        clipID = o.clip
    }
    /// Plays clicks through the speakers, records them back and stores the remaining delay. Returns milliseconds, or nil if the clicks weren't heard.
    /// With `checking`, the stored correction stays on, so the result is what's left over.
    func measureDelay(checking: Bool = false) async -> Double? {
        guard await withCheckedContinuation({ c in AudioEngine.requestMicrophone { c.resume(returning: $0) } }) else {
            notice = "Composr needs microphone access for this."
            return nil
        }
        stopQuietly()
        measuring = true
        defer {
            measuring = false
            engine.metronome(metronome)
            reload()
        }
        var s = Song(name: "delay", tempo: 120)
        let r = Rhythm(name: "click", pattern: "x...x...x...x...")!
        s.rhythms = [r]
        s.tracks = [
            Track(id: "c", name: "c", kind: .drums, sound: Sound(preset: "909 Kit"), volume: 4),
            Track(id: Song.masterID, name: "m", kind: .master),
        ]
        var sec = SongSection(id: "s", name: "s", bars: 1)
        sec.parts["c"] = Part(lanes: [Lane(steps: [NoteStep([75])], rhythm: r.id, articulation: Articulation(.ring), follow: .off)])
        s.sections = [sec]
        s.arrangement = [SectionUse(section: "s")]
        let pair = engine.devicePair
        if !checking { engine.retrim([:]) }
        engine.load(s, CompileOptions(scope: .section("s", use: nil), loop: 0...4, jump: 0))
        engine.metronome(false)
        guard engine.record(from: 0, countIn: 0, loop: 4) else {
            engine.retrim(audio.trims)
            return nil
        }
        try? await Task.sleep(for: .seconds(7))
        let rec = engine.finishRecording(channel: 0, stereo: false)
        engine.retrim(audio.trims)
        guard let rec else { return nil }
        let ref = await Task.detached { Exporter.render(s, store: AudioStore(), tail: 0)[0] }.value
        let x = rec.channels[0]
        let lags = rec.passes.compactMap { p -> Double? in
            let a = max(0, Int(p * engineRate))
            let b = min(x.count, a + ref.count)
            return b - a > ref.count / 2 ? Alignment.lag(Array(x[a..<b]), ref) : nil
        }.sorted()
        lastLags = lags.map { $0 * 1000 }
        // Passes must agree; a door slam in one shouldn't set the delay.
        guard lags.count >= 2, let hi = lags.last, hi - lags[0] < 0.004 || lags.count > 2 else { return nil }
        let m = lags[lags.count / 2]
        guard lags.filter({ abs($0 - m) < 0.003 }).count >= 2 else { return nil }
        let ms = (m * 10000).rounded() / 10
        if !checking { setTrim(ms, pair) }
        return ms
    }
    var trim: Double { audio.trims[engine.devicePair] ?? 0 }
    func setTrim(_ ms: Double, _ pair: String? = nil) {
        audio.trims[pair ?? engine.devicePair] = ms
        engine.retrim(audio.trims)
        UserDefaults.standard.set(try? JSONEncoder().encode(audio), forKey: "audio")
    }
    var measuring = false
    @ObservationIgnored var lastLags: [Double] = []
    /// Opens the microphone and shows which note comes in, or how it sounds from there.
    func tuner(mic: Bool = false, key: Bool = false) {
        checksMic = mic
        findsKey = key
        if track?.kind != .audio, let t = song.parts.first(where: { $0.kind == .audio }) { trackID = t.id }
        // Tests look at it without a microphone, so macOS has nothing to ask.
        if ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] != nil {
            tunerOpen = true
            return
        }
        AudioEngine.requestMicrophone { ok in
            Task { @MainActor in
                guard let m = AppModel.shared else { return }
                if ok, m.engine.openInput() {
                    m.tunerOpen = true
                } else if !ok {
                    m.notice = "Composr needs microphone access. Turn it on in System Settings › Privacy & Security › Microphone."
                }
            }
        }
    }
    /// Whether you hear yourself through a track, and those chosen together with it.
    func toggleMonitor(_ id: ID? = nil) {
        guard let t = (id ?? trackID).flatMap({ song.track($0) }), t.kind == .audio else { return }
        let on = !t.monitor
        let set = { (m: AppModel) in
            m.editTracks(t.id, label: on ? "Turn Input Monitoring On" : "Turn Input Monitoring Off") {
                if $0.kind == .audio { $0.monitor = on }
            }
        }
        // Tests switch it without a microphone, so macOS has nothing to ask.
        if !on || ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] != nil { return set(self) }
        let here = sitting
        AudioEngine.requestMicrophone { ok in
            Task { @MainActor in
                guard let m = AppModel.shared, m.sitting == here else { return }
                if ok, m.engine.openInput() {
                    set(m)
                } else if !ok {
                    m.notice = "Composr needs microphone access. Turn it on in System Settings › Privacy & Security › Microphone."
                }
            }
        }
    }
    func importAudio(_ url: URL, asSampler: Bool = false) {
        if !asSampler, MIDIFile.isMIDI(url) {
            importMIDI(url)
            return
        }
        guard let folder = store?.audio else { return }
        let tags = SampleTags.read(url)
        // All of it, from the bar the playhead is in. On the chosen track when that holds recordings, otherwise on one of its own.
        if !asSampler, !tags.isLoop {
            drop(url, at: barAtHead, on: track?.kind == .audio ? trackID : nil)
            return
        }
        if !asSampler, tags.isLoop {
            addLoop(url, tags)
            return
        }
        do {
            let r = try AudioFiles.read(url)
            let id = newID()
            try AudioFiles.write(r.channels, to: folder.appendingPathComponent(id + ".wav"))
            engine.store.insert(id, r.channels)
            let name = url.deletingPathExtension().lastPathComponent
            let f = AudioFile(id: id, name: name, seconds: r.seconds, channels: r.channels.count)
            asOne("Import \(name)") {
                edit { $0.files.append(f) }
                sampler(f)
            }
        } catch { notice = "Couldn’t import \(url.lastPathComponent): \(error.localizedDescription)" }
    }
    /// Puts a sound file on one drum.
    func usePad(_ url: URL, _ pad: Int, _ name: String) {
        guard let folder = store?.audio, track?.kind == .drums else { return }
        do {
            let r = try AudioFiles.read(url)
            let id = newID()
            let cut = r.channels.map { Array($0.prefix(Int(12 * engineRate))) }
            if r.seconds > 12.05 { notice = "\(url.lastPathComponent) is long for a drum, so its first 12 seconds are used." }
            try AudioFiles.write(cut, to: folder.appendingPathComponent(id + ".wav"))
            engine.store.insert(id, cut)
            edit(label: "Use Own \(name)") { s in
                s.files.append(
                    AudioFile(
                        id: id, name: url.deletingPathExtension().lastPathComponent, seconds: Double(cut[0].count) / engineRate,
                        channels: cut.count))
                if let i = s.trackIndex(trackID ?? "") {
                    var p = s.tracks[i].sound?.pads ?? [:]
                    p[pad] = id
                    s.tracks[i].sound?.pads = p
                    if s.tracks[i].sound?.params["p\(pad).level"] == nil {
                        s.tracks[i].sound?.params["p\(pad).level"] = SampleKit.level(pad)
                    }
                }
            }
            if !playing, let t = trackID {
                engine.flush()
                engine.audition(t, pad, 0.9)
            }
        } catch { notice = "Couldn’t use \(url.lastPathComponent): \(error.localizedDescription)" }
    }
    func pickPad(_ pad: Int, _ name: String) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.message = "Choose a sound for \(name)"
        if p.runModal() == .OK, let u = p.url { usePad(u, pad, name) }
    }
    func importPanel(asSampler: Bool = false) {
        let p = NSOpenPanel()
        p.allowedContentTypes = asSampler ? [.audio] : [.audio, .midi]
        p.allowsMultipleSelection = asSampler
        if asSampler { p.message = "Choose one recording, or several of the same instrument at different notes" }
        guard p.runModal() == .OK, let u = p.url else { return }
        if p.urls.count > 1 { instrument(from: p.urls) } else { importAudio(u, asSampler: asSampler) }
    }
    /// A playable instrument from a recording: pitched, or chopped at its hits.
    func sampler(_ f: AudioFile, chop: Bool = false, offset: Double = 0, length: Double? = nil) {
        var sl: [Double] = []
        if chop, let c = engine.store.channels(f.id) { sl = VoiceAnalysis.slices(c[0], from: offset, length: length ?? f.seconds) }
        let t = Track(
            name: f.name, kind: .instrument, color: song.tracks.count % 10,
            sound: Sound(preset: "Your audio", sampler: SamplerSource(file: f.id, slices: sl)), volume: -6)
        asOne(chop ? "Chop" : "Make Instrument") {
            edit { s in s.tracks.insert(t, at: s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count) }
            trackID = t.id
            newRegion(on: t.id, at: barAtHead)
            let r = Rhythm(name: "Chops", pattern: chop ? "x.x.x.x.x.x.x.x." : "x...............")!
            let l = Lane(
                name: "Line 1", steps: chop ? sl.indices.prefix(8).map { NoteStep([36 + $0]) } : [NoteStep([60])], rhythm: r.id,
                follow: .off)
            editPart { p, s in
                s.rhythms.append(r)
                p.lanes.append(l)
            }
            keysOpen = true
            octave = chop ? 36 : 60
        }
    }

    // MARK: Versions

    /// ⌘S. The song itself is always saved; this marks a point to come back to.
    func saveNamed() {
        let same = history.isClean(song)
        saveVersion()
        notice = same ? "Already saved. Nothing has changed since your last version." : "Version saved."
    }
    func saveVersion(_ name: String? = nil) {
        do {
            try history.commit(song, message: name?.isEmpty == false ? name! : defaultVersionName())
            saveSoon()
        } catch { notice = "Couldn’t save the version: \(error.localizedDescription)" }
    }
    func defaultVersionName() -> String {
        guard let h = history.headCommit, let old = try? history.song(at: h.id) else { return "First version" }
        let c = SongDiff.changes(from: old, to: song)
        return c.isEmpty
            ? "Saved version"
            : c.prefix(2).map { $0.detail.isEmpty ? $0.what : "\($0.what): \($0.detail)" }.joined(separator: ", ")
                + (c.count > 2 ? " +\(c.count - 2) more" : "")
    }
    func branch(_ name: String) {
        if !history.isClean(song) { saveVersion() }
        if !history.branch(name) { notice = "There’s already an alternative called \(name)." }
        saveSoon()
    }
    /// Counts changes, for what was measured before one.
    @ObservationIgnored private(set) var edits = 0
    func rename(branch b: String, to n: String) {
        let n = n.trimmingCharacters(in: .whitespaces)
        guard n != b, !n.isEmpty else { return }
        if !history.rename(b, to: n) { notice = "There’s already an alternative called \(n)." }
        saveSoon()
    }
    /// Takes an alternative off the list. Its versions stay, so nothing in it is lost.
    func delete(branch b: String) {
        guard b != "main" else { return }
        if history.head == b { switchTo(branch: "main") }
        _ = history.deleteBranch(b)
        saveSoon()
    }
    func switchTo(branch: String) {
        if !history.isClean(song) { saveVersion() }
        do {
            let s = try history.checkout(branch)
            undoStack.append(Step(song: song, label: "Switch", by: nil))
            redoStack = []
            restore(s)
        } catch { notice = "Couldn’t open that alternative." }
    }
    func startCompare(_ c: Commit) {
        do {
            compare = (c.id, c.message, AppModel.asTracks(try history.song(at: c.id)))
            hearingOther = true
            reload()
        } catch { notice = "Couldn’t open that version." }
    }
    func endCompare() {
        compare = nil
        hearingOther = false
        reload()
    }
    func flip() {
        guard compare != nil else { return }
        hearingOther.toggle()
        reload()
    }
    func adoptCompared() {
        guard let c = compare else { return }
        if !history.isClean(song) { saveVersion() }
        let s = c.song
        compare = nil
        edit(label: "Go Back to Version") { $0 = s }
        if useID == nil { useID = song.arrangement.first?.id }
    }
    func bring(_ c: SongChange) {
        guard let o = compare?.song else { return }
        edit { s in
            if let t = c.track {
                s = SongDiff.take(track: t, from: o, into: s)
            } else if let x = c.section {
                s = SongDiff.take(section: x, from: o, into: s)
            } else {
                switch c.what {
                case "Tempo": s.tempo = o.tempo
                case "Key": s.key = o.key
                case "Meter": s.setMeter(o.meterTop, o.meterBottom)
                case "Tempo Changes": s.tempoTrack = o.tempoTrack
                case "Key Changes": s.keyTrack = o.keyTrack
                case "Time Signatures": s.meterTrack = o.meterTrack
                case "Lyrics": s.lyrics = o.lyrics
                case "Chords": s.harmony = o.harmony
                case "Parts": s.markers = o.markers
                case "Concert Pitch": s.tuning = o.tuning
                case "Playlist": s.arrangement = o.arrangement.filter { u in s.section(u.section) != nil }
                default: break
                }
            }
        }
    }
}

/// Which track MIDI notes go to, readable from the MIDI thread.
final class MIDITarget: @unchecked Sendable {
    private let lock = NSLock()
    private var i: ID?, drums = false, fixed: Int?
    var id: ID? { lock.withLock { i } }
    func set(_ id: ID?, drums d: Bool, fixed f: Int?) {
        lock.withLock {
            i = id
            drums = d
            fixed = f
        }
    }
    /// Any keyboard can play drums: standard pad notes as they are, other keys folded onto the pads in order.
    func pad(_ n: Int) -> Int {
        if let f = lock.withLock({ fixed }) { return f }
        return lock.withLock { drums } ? MIDITarget.pad(n) : n
    }
    static func pad(_ n: Int) -> Int { DrumKit.slots.contains { $0.0 == n } ? n : DrumKit.slots[mod(n - 60, DrumKit.slots.count)].0 }
}
