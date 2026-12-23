import AppKit
import SwiftUI
import Observation
import UniformTypeIdentifiers
import ComposrCore
import ComposrEngine
import ComposrAssist

typealias SongSection = ComposrCore.Section

enum Screen: String, CaseIterable { case song, mix }
enum PartTab: String, CaseIterable { case notes, automation
    var title: String { rawValue.capitalized } }
/// Building a line in two steps: first which notes, then when.
enum Build: Equatable { case notes, tap }
/// What to add to a song, in a musician's words.
enum Add: String, CaseIterable { case drums = "Drums", bass = "Bass", chords = "Chords", melody = "Melody", arp = "Arpeggio", pad = "Pad", voice = "Voice or instrument" }

@MainActor @Observable final class AppModel {
    let engine = AudioEngine()
    // Document
    var song = Song(name: "Untitled")
    var history = History()
    var store: ProjectStore?
    var isOpen: Bool { store != nil }
    /// The song before a change, what the change was, and which assistant made it, if one did.
    struct Step { var song: Song, label: String?, by: String? }
    private(set) var undoStack: [Step] = []
    private var redoStack: [Step] = []
    private var lastKey: String?
    private var lastEdit = Date.distantPast
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var undoName: String { undoStack.last?.label.map { "Undo \($0)" } ?? "Undo" }
    var redoName: String { redoStack.last?.label.map { "Redo \($0)" } ?? "Redo" }
    /// Shown until a save works again: losing work quietly is the worst thing an app like this can do.
    private(set) var saveError: String?
    /// The song as it was created. If it's left like that, its file goes again.
    @ObservationIgnored private var fresh: Song?
    // Selection
    var screen = Screen.song { didSet { if screen == .song, track?.kind == .bus || track?.kind == .master { trackID = song.tracks.first { $0.kind != .bus && $0.kind != .master }?.id } } }
    var tab = PartTab.notes
    /// What the automation editor shows.
    var automating = "volume"
    func automate(_ target: String, _ track: ID) { if trackID != track { trackID = track }; screen = .song; automating = target; tab = .automation }
    /// Shows the notes of a recording instead of its takes.
    var tuning = false
    /// The inspector's tab.
    var side = Side.part
    var inspecting = false
    @ObservationIgnored var keysForRecording = false
    var choosing = false
    /// Chords are shown once there are some, or when asked for.
    var showChords = false
    var useID: ID?
    private var looseSection: ID?
    var trackID: ID? { didSet { if trackID != oldValue { laneID = nil; clipID = nil; picked = []; pasteAt = nil; build = nil; review = nil; releaseAll(); updateMIDITarget(); octave = homeOctave } } }
    /// Which line new notes go to, when a part has several.
    var laneID: ID?
    /// Notes selected in the grid.
    var picked: Set<NoteKey> = []
    /// Where the next paste lands: the last empty spot you clicked.
    var pasteAt: Double?
    /// New notes are as long as the last one you shaped.
    @ObservationIgnored var newLength = 1.0
    var clipboard: [GridNote] = []
    @ObservationIgnored weak var grid: NoteCanvas? { didSet { surface = grid } }
    /// The editor that keys and menus act on.
    @ObservationIgnored weak var surface: EditSurface?
    /// Snap, in beats.
    var snap = 0.25
    var onlyKeyNotes = UserDefaults.standard.object(forKey: "onlyKeyNotes") as? Bool ?? true { didSet { UserDefaults.standard.set(onlyKeyNotes, forKey: "onlyKeyNotes") } }
    var clipID: ID?
    /// Edits change just the selected block instead of every use of its section.
    var onlyHere = false
    /// Changing a rhythm changes every line that uses it.
    var linkRhythm = false
    // Transport
    var playing = false
    var loopSection = true
    var metronome = false { didSet { engine.metronome(metronome || build == .tap || recording != nil) } }
    var countIn = true
    var recording: RecordKind?
    enum RecordKind { case notes, audio }
    // Playing in
    var build: Build? { didSet { if build != oldValue { updateMIDITarget() } } }
    var keysOpen = false
    var octave = 60
    var sounding: [Int: Int] = [:]        // pitch → how many sources hold it
    var midiDevices: [String] = []
    var held: [Int: (host: UInt64, velocity: Double, pitches: [Int], beat: Double)] = [:]
    var recent: [Played] = []
    struct Played { var pitch: Int, on: UInt64, off: UInt64, velocity: Double, beat: Double, tap: Bool }
    /// Where the current recording or tapping began in `recent`.
    @ObservationIgnored var mark = 0
    /// Notes gathered in the first step of building a line, and where each tap will take from.
    var typed: [[Int]] = []
    @ObservationIgnored var typedStamp: UInt64 = 0
    @ObservationIgnored var tapCount = 0
    @ObservationIgnored var pedalDown = false
    @ObservationIgnored var pedalled: [Played] = []
    /// The first recording in an empty song runs until you stop, and decides the section's length.
    var openEnded = false
    /// After recording several times round, lets you pick which pass to keep.
    var review: Review?
    struct Review { var passes: [[PlayedNote]], choice: Int?, before: Song }
    /// Counts live notes so views refresh while you play.
    var liveCount = 0
    // Panels
    var browser = false
    var palette = false
    var exporting = false
    var versions = false
    var adding = false
    var showStart = true { didSet { if showStart { findRecents() } } }
    var notice: String?
    var learn: String?
    var controllers: [Int: String] = (UserDefaults.standard.dictionary(forKey: "controllers") as? [String: String])?.reduce(into: [:]) { if let k = Int($1.key) { $0[k] = $1.value } } ?? [:]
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
        if let d = UserDefaults.standard.data(forKey: "audio"), let a = try? JSONDecoder().decode(AudioSettings.self, from: d) { audio = a }
        engine.onError = { m in Task { @MainActor in AppModel.shared?.notice = m } }
        engine.midi.onDevices = { n in Task { @MainActor in AppModel.shared?.midiDevices = n } }
        let e = engine, target = midiTarget
        engine.midi.onMessage = { m in
            // Sound first, on this thread; bookkeeping follows on the main one.
            if let t = target.id, target.sounds { let a = target.pad(m.a); switch m.kind { case .on: e.noteOn(t, a, m.b, host: m.host, midi: true); case .off: e.noteOff(t, a, host: m.host, midi: true); case .bend: e.bend(t, m.b, midi: true)
                case .control where m.a == 64: e.pedal(t, m.b, midi: true); case .control where m.a == 1: e.mod(t, m.b, midi: true); default: break } }
            Task { @MainActor in AppModel.shared?.midi(m) }
        }
        AppModel.shared = self
        engine.start(audio); assistant.start()
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { _ in Task { @MainActor in AppModel.shared?.tick() } }
        findRecents(); DispatchQueue.global(qos: .utility).async { _ = Library.presets.count; Exporter.warmUp() }
    }
    static weak var shared: AppModel?

    // MARK: Files

    static var home: URL {
        if let p = ProcessInfo.processInfo.environment["COMPOSR_HOME"] { return URL(fileURLWithPath: p) }
        return FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("Composr")
    }
    /// Songs on disk, newest first. Read when it may have changed, never while editing.
    private(set) var recents: [URL] = []
    func findRecents() { recents = readRecents() }
    private func readRecents() -> [URL] {
        let u = (try? FileManager.default.contentsOfDirectory(at: AppModel.home, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func date(_ u: URL) -> Date { ((try? FileManager.default.attributesOfItem(atPath: u.appendingPathComponent("song.json").path))?[.modificationDate] as? Date) ?? .distantPast }
        return u.filter { $0.pathExtension == ProjectStore.fileExtension }.map { ($0, date($0)) }.sorted { $0.1 > $1.1 }.map(\.0)
    }
    func create(_ s: Starter, named: String? = nil, _ fill: (() -> Void)? = nil) {
        leave()
        try? FileManager.default.createDirectory(at: AppModel.home, withIntermediateDirectories: true)
        let base = named.map(AppModel.fileName).flatMap { $0.isEmpty ? nil : $0 } ?? (s.name == "Empty" ? "Untitled" : s.name); var name = base, n = 2
        while FileManager.default.fileExists(atPath: AppModel.home.appendingPathComponent(name + ".composr").path) { name = "\(base) \(n)"; n += 1 }
        do {
            let st = try ProjectStore(url: AppModel.home.appendingPathComponent(name + ".composr")), song = Library.song(s, named: name)
            var h = History(); try h.commit(song, message: "Started")
            try st.save(song, h); adopt(st, song, h); fill?(); undoStack = []; fresh = named == nil ? self.song : nil
        } catch { notice = "Couldn't create the song: \(error.localizedDescription)" }
    }
    static func fileName(_ n: String) -> String { n.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") }
    /// Saves the open song before another takes its place. One that was only looked at is removed instead, so the folder doesn't fill up with "Untitled 27".
    func leave() {
        guard let st = store else { return }
        if recording != nil || build != nil { stop() }
        let untouched = fresh.map { $0 == song } == true && history.commits.count <= 1 && ((try? FileManager.default.contentsOfDirectory(atPath: st.audio.path))?.isEmpty ?? true)
        fresh = nil; guard untouched else { saveNow(); return }
        stopQuietly(); saveTask?.cancel(); st.finish(); store = nil; try? FileManager.default.removeItem(at: st.url)
    }
    func open(_ url: URL) {
        if url.standardizedFileURL == store?.url.standardizedFileURL { showStart = false; return }
        leave()
        do { let st = try ProjectStore(url: url), (s, h) = try st.load(); adopt(st, s, h) } catch { notice = "Couldn't open \(url.lastPathComponent): \(error.localizedDescription)" }
    }
    private func adopt(_ st: ProjectStore, _ s: Song, _ h: History) {
        stop()
        store = st; fresh = nil; assistant.songChanged(); history = h; song = s; engine.store.reset(folder: st.audio)
        undoStack = []; redoStack = []; lastKey = nil; compare = nil; hearingOther = false; onlyHere = false; recent = []
        useID = s.arrangement.first(where: { $0.variation.isEmpty })?.id ?? s.arrangement.first?.id; looseSection = s.sections.first?.id
        trackID = s.tracks.first { $0.kind != .bus && $0.kind != .master }?.id
        findRecents(); screen = .song; tab = .notes; showStart = false; loopSection = true; review = nil; build = nil; browser = false; keysOpen = false; choosing = false; inspecting = false; showChords = false
        reload(jump: 0); Keys.letGo()
    }
    /// The song's name is its file's name, so both change together.
    func rename(_ to: String) {
        let n = AppModel.fileName(to); guard let old = store?.url, !n.isEmpty, n != song.name else { return }
        let new = old.deletingLastPathComponent().appendingPathComponent(n + ".composr")
        guard !FileManager.default.fileExists(atPath: new.path) else { notice = "There's already a song called \(n)."; return }
        saveNow()
        do { try FileManager.default.moveItem(at: old, to: new); store = try ProjectStore(url: new); engine.store.folder = store!.audio; edit(label: "Rename") { $0.name = n }; saveNow(); findRecents() } catch { notice = "Couldn't rename the song: \(error.localizedDescription)" }
    }
    func duplicateSong() {
        guard let old = store?.url else { return }; saveNow()
        var n = song.name + " copy", k = 2; while FileManager.default.fileExists(atPath: old.deletingLastPathComponent().appendingPathComponent(n + ".composr").path) { n = song.name + " copy \(k)"; k += 1 }
        let new = old.deletingLastPathComponent().appendingPathComponent(n + ".composr")
        do { try FileManager.default.copyItem(at: old, to: new); open(new); edit { $0.name = n } } catch { notice = "Couldn't duplicate the song: \(error.localizedDescription)" }
    }
    var renaming = false
    var balancing = false
    /// The click that closes a popover should do only that.
    @ObservationIgnored private var swallowing = false
    @ObservationIgnored var popoverClosed = 0.0
    func swallows(start: Bool) -> Bool {
        if start {
            // Pressed before the popover was gone: that press was the one that closed it.
            let pressed = NSApp.currentEvent.map(\.timestamp) ?? 0, now = ProcessInfo.processInfo.systemUptime
            swallowing = (pressed > 1 && pressed <= popoverClosed) || now - popoverClosed < 0.12 || NSApp.windows.contains { $0.isVisible && $0.alphaValue > 0.05 && $0.className.contains("Popover") }
        }
        return swallowing
    }
    func openPanel() {
        let p = NSOpenPanel(); p.allowedContentTypes = [UTType(filenameExtension: "composr", conformingTo: .package) ?? .package]; p.canChooseDirectories = true; p.directoryURL = AppModel.home
        if p.runModal() == .OK, let u = p.url { open(u) }
    }
    private var saveTask: Task<Void, Never>?
    func saveSoon() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in try? await Task.sleep(for: .seconds(0.8)); if Task.isCancelled { return }; self?.save() }
    }
    func save() { store?.saveLater(song, history) { e in Task { @MainActor in AppModel.shared?.saveError = e?.localizedDescription } } }
    /// Tries again after a failed save, for example once there's room on the disk.
    func retrySave() { saveNow(); if saveError == nil { notice = "Saved." } }
    func saveNow() { saveTask?.cancel(); do { try store?.save(song, history); saveError = nil } catch { saveError = error.localizedDescription } }

    // MARK: Editing

    /// Every change to the song goes through here. Repeats of the same `key` in quick succession undo as one.
    func edit(_ key: String? = nil, label: String? = nil, by: String? = nil, _ f: (inout Song) -> Void) {
        var s = song; f(&s); s.prune()
        guard s != song else { return }
        // A drag, a sweep and trying out ideas are one step each, however long they take.
        let whole = ["grid", "erase", "offer"].contains { key?.hasPrefix($0) == true }
        if key == nil || key != lastKey || Date().timeIntervalSince(lastEdit) > 1.2 && !whole { undoStack.append(Step(song: song, label: label, by: by)); if undoStack.count > 300 { undoStack.removeFirst() } } else if let label, !undoStack.isEmpty { undoStack[undoStack.count - 1].label = label }
        lastKey = key; lastEdit = Date(); redoStack = []
        song = s; hearingOther = false; if key != "offer" { assistant.edited() }
        settle(); reload(); saveSoon()
    }
    func undo() { guard let s = undoStack.popLast() else { return }; redoStack.append(Step(song: song, label: s.label, by: s.by)); restore(s.song) }
    func redo() { guard let s = redoStack.popLast() else { return }; undoStack.append(Step(song: song, label: s.label, by: s.by)); restore(s.song) }
    /// Forgets the newest undo step after its change was taken back another way. Only if it's really that one.
    func dropStep(_ label: String, by: String) { lastKey = nil; if let s = undoStack.last, s.label == label, s.by == by { undoStack.removeLast() } }
    /// Whatever comes next is a step of its own.
    func endStep() { lastKey = nil }
    private func restore(_ s: Song) {
        song = s; lastKey = nil; hearingOther = false; assistant.edited(undone: true)
        picked = []; review = nil; settle(); reload(); saveSoon()
    }
    /// Keeps the selection pointing at things that exist.
    private func settle() {
        if let u = useID, !song.arrangement.contains(where: { $0.id == u }) { useID = song.arrangement.first { $0.section == looseSection }?.id ?? song.arrangement.first?.id; if let x = use { looseSection = x.section } }
        if trackID == nil || trackID.map({ song.track($0) == nil }) == true { trackID = song.parts.first?.id }
        if let l = laneID, part?.lanes.contains(where: { $0.id == l }) != true { laneID = nil }
        if useCount < 2, onlyHere { onlyHere = false }
    }

    var use: SectionUse? { song.arrangement.first { $0.id == useID } }
    var sectionID: ID? { use?.section ?? (looseSection.flatMap { song.section($0) }?.id) ?? song.sections.first?.id }
    /// The section as the selected block plays it.
    var section: SongSection? { use.flatMap { song.effective($0) } ?? sectionID.flatMap { song.section($0) } }
    var useCount: Int { song.arrangement.filter { $0.section == sectionID }.count }
    var track: Track? { trackID.flatMap { song.track($0) } }
    var part: Part? { trackID.flatMap { section?.parts[$0] } }
    var lane: Lane? { part?.lanes.first { $0.id == laneID } ?? part?.lanes.first }
    var rhythm: Rhythm? { lane.flatMap { song.rhythm($0.rhythm) } }
    var sectionLength: Double { section.map { song.length(of: $0) } ?? 4 }
    var context: SectionContext? { section.map { SectionContext(song: song, section: $0, transpose: use?.variation.transpose ?? 0) } }
    var editsHere: Bool { onlyHere && use != nil }

    func select(use id: ID?) { useID = id; if let s = use?.section { looseSection = s }; picked = []; pasteAt = nil; clipID = nil; review = nil; if onlyHere && useCount < 2 { onlyHere = false }; if loopSection || !playing { reload(jump: loopSection ? nil : id.flatMap { song.startBeat(of: $0) }) } }
    func select(section id: ID) { looseSection = id; useID = song.arrangement.first { $0.section == id }?.id; picked = []; reload() }

    /// Changes one track's part: in the section itself, or only in the selected block.
    func editPart(_ track: ID? = nil, _ key: String? = nil, label: String? = nil, _ f: (inout Part, inout Song) -> Void) {
        guard let t = track ?? trackID, let sid = sectionID else { return }
        edit(key, label: label) { s in
            guard let si = s.sectionIndex(sid) else { return }
            if editsHere, let ui = s.arrangement.firstIndex(where: { $0.id == useID }) {
                let base = s.sections[si].parts[t]
                var p = s.effective(s.arrangement[ui])?.parts[t] ?? Part(feel: s.feels.first?.id)
                f(&p, &s); s.arrangement[ui].variation.setPart(t, base: base, edited: p)
            } else { var p = s.sections[si].parts[t] ?? Part(feel: s.feels.first?.id); f(&p, &s); s.sections[si].parts[t] = p.isEmpty ? nil : p }
        }
    }
    func editLane(_ id: ID? = nil, _ key: String? = nil, _ f: (inout Lane) -> Void) {
        guard let id = id ?? lane?.id else { return }
        editPart(nil, key) { p, _ in if let i = p.lanes.firstIndex(where: { $0.id == id }) { f(&p.lanes[i]) } }
    }
    /// Changes a rhythm. If other lines share it they keep the old one, unless linked editing is on.
    func editRhythm(_ laneID: ID? = nil, _ key: String? = nil, _ f: (inout Rhythm) -> Void) {
        guard let id = laneID ?? lane?.id else { return }
        let link = linkRhythm
        editPart(nil, key) { p, s in
            guard let i = p.lanes.firstIndex(where: { $0.id == id }), let ri = s.rhythms.firstIndex(where: { $0.id == p.lanes[i].rhythm }) else { return }
            if link || (s.usage(ofRhythm: s.rhythms[ri].id) <= 1 && isOwn(id, s)) { f(&s.rhythms[ri]) } else {
                var r = s.rhythms[ri]; r.id = newID(); f(&r); s.rhythms.append(r); p.lanes[i].rhythm = r.id
            }
        }
    }
    /// The selected block already has its own rhythm for this line.
    private func isOwn(_ lane: ID, _ s: Song) -> Bool { guard editsHere else { return true }; let v = s.arrangement.first { $0.id == useID }?.variation.parts[trackID ?? ""]; return v?.lanes[lane]?.rhythm != nil || v?.added.contains { $0.id == lane } == true }
    func use(rhythm r: Rhythm, lane id: ID? = nil) {
        guard let id = id ?? lane?.id else { return }
        editPart { p, s in
            guard let i = p.lanes.firstIndex(where: { $0.id == id }) else { return }
            if let same = s.rhythms.first(where: { $0.id == r.id || ($0.name == r.name && $0.hits == r.hits && $0.length == r.length) }) { p.lanes[i].rhythm = same.id } else { s.rhythms.append(r); p.lanes[i].rhythm = r.id }
        }
    }
    func editSection(_ key: String? = nil, _ f: (inout SongSection) -> Void) { guard let id = sectionID else { return }; edit(key) { s in if let i = s.sectionIndex(id) { f(&s.sections[i]) } } }
    func setChords(_ c: [ChordEvent]) {
        edit { s in
            if editsHere, let i = s.arrangement.firstIndex(where: { $0.id == useID }) { s.arrangement[i].variation.chords = c == s.section(s.arrangement[i].section)?.chords ? nil : c } else if let id = sectionID, let i = s.sectionIndex(id) { s.sections[i].chords = c }
        }
    }
    func editTrack(_ id: ID? = nil, _ key: String? = nil, label: String? = nil, _ f: (inout Track) -> Void) { guard let id = id ?? trackID else { return }; edit(key.map { $0 + id }, label: label) { s in if let i = s.trackIndex(id) { f(&s.tracks[i]) } } }
    func resetUse(_ track: ID) { edit { s in if let i = s.arrangement.firstIndex(where: { $0.id == useID }) { s.arrangement[i].variation.parts[track] = nil } } }

    // MARK: Tracks, lines, sections

    func addTrack(_ kind: TrackKind, preset: String? = nil) {
        let p = preset ?? (kind == .drums ? "Studio Kit" : "Grand Piano"), names: [TrackKind: String] = [.audio: "Audio", .bus: "Bus"]
        var t = Track(name: names[kind] ?? p, kind: kind, color: song.tracks.count % 10, volume: kind == .bus ? 0 : -6)
        if kind == .instrument || kind == .drums { t.sound = Sound(preset: p); t.effects = freshEffects(Library.preset(p)); t.sends = ["reverb": -20] }
        if kind == .audio { t.sends = ["reverb": -18] }
        edit(label: "Add \(t.name)") { s in s.tracks.insert(t, at: s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count) }
        trackID = t.id; tab = .notes; if kind == .bus { side = .effects }
    }
    func freshEffects(_ p: Preset) -> [EffectSlot] { p.effects.map { EffectSlot($0.type, $0.params, bypass: $0.bypass, sidechain: $0.sidechain) } }
    func addDrum(_ pitch: Int, _ name: String) {
        let len = drumLength
        editPart { p, s in let r = Rhythm(name: name, length: len, grid: 0.25); s.rhythms.append(r); p.lanes.append(Lane(name: name, steps: [NoteStep([pitch])], rhythm: r.id, articulation: Articulation(.ring), follow: .off)) }
    }
    func deleteTrack(_ id: ID) {
        guard let t = song.track(id), t.kind != .master else { return }
        edit(label: "Delete \(t.name)") { $0.remove(track: id) }
    }
    func duplicateTrack(_ id: ID) {
        guard var t = song.track(id) else { return }
        t.id = newID(); t.name += " 2"
        edit(label: "Duplicate Track") { s in s.tracks.insert(t, at: s.trackIndex(id)! + 1); for i in s.sections.indices { s.sections[i].parts[t.id] = s.sections[i].parts[id] }; for i in s.arrangement.indices { s.arrangement[i].variation.parts[t.id] = s.arrangement[i].variation.parts[id] } }
        trackID = t.id
    }
    func moveTrack(_ id: ID, by d: Int) { edit { s in guard let i = s.trackIndex(id) else { return }; let end = s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count, j = min(max(0, i + d), end - 1); guard j != i, i < end else { return }; let t = s.tracks.remove(at: i); s.tracks.insert(t, at: j) } }

    func addSection(copying: Bool = false) {
        var n = SongSection(name: nextName("Section A"), bars: section?.bars ?? 4, chords: section?.chords ?? [], color: song.sections.count)
        if copying, let c = section { n = c; n.id = newID(); n.name = nextName(c.name); n.color = song.sections.count }
        let u = SectionUse(section: n.id)
        edit(label: "Add Section") { s in s.sections.append(n); s.arrangement.insert(u, at: (s.arrangement.firstIndex { $0.id == useID } ?? s.arrangement.count - 1) + 1) }
        onlyHere = false; select(use: u.id)
    }
    /// Section A becomes B; Verse becomes Verse 2.
    private func nextName(_ n: String) -> String {
        let used = Set(song.sections.map(\.name))
        if n.hasPrefix("Section "), n.count == 9 { for c in "ABCDEFGHIJKLMNOPQRSTUVWXYZ" where !used.contains("Section \(c)") { return "Section \(c)" } }
        var base = n; if let i = n.lastIndex(of: " "), Int(n[n.index(after: i)...]) != nil { base = String(n[..<i]) }
        var k = 2; while used.contains("\(base) \(k)") { k += 1 }; return "\(base) \(k)"
    }
    func duplicateUse(_ id: ID? = nil) {
        guard let id = id ?? useID, var u = song.arrangement.first(where: { $0.id == id }) else { return }
        u.id = newID(); edit { s in s.arrangement.insert(u, at: s.arrangement.firstIndex { $0.id == id }! + 1) }; select(use: u.id)
    }
    func place(section id: ID) { let u = SectionUse(section: id); edit { $0.arrangement.append(u) }; select(use: u.id) }
    func removeUse(_ id: ID) {
        guard let i = song.arrangement.firstIndex(where: { $0.id == id }) else { return }
        edit(label: "Remove Section") { $0.arrangement.remove(at: i) }
        if useID == id { select(use: song.arrangement.indices.contains(i) ? song.arrangement[i].id : song.arrangement.last?.id) }
    }
    func deleteSection(_ id: ID) { guard song.sections.count > 1 else { return }; edit { s in s.sections.removeAll { $0.id == id }; s.arrangement.removeAll { $0.section == id } }; select(use: song.arrangement.first?.id); if useID == nil { looseSection = song.sections.first?.id; reload() } }
    /// Moves or copies one track's part into another section.
    func carry(_ track: ID, from a: SectionUse, to b: SectionUse, copy: Bool) {
        guard a.section != b.section, let p = song.effective(a)?.parts[track], !p.isEmpty else { return }
        edit { s in if let i = s.sectionIndex(b.section) { s.sections[i].parts[track] = p }; if let k = s.arrangement.firstIndex(where: { $0.id == b.id }) { s.arrangement[k].variation.parts[track] = nil }
            if !copy, let i = s.sectionIndex(a.section) { s.sections[i].parts[track] = nil; for k in s.arrangement.indices where s.arrangement[k].section == a.section { s.arrangement[k].variation.parts[track] = nil } } }
        select(use: b.id); trackID = track
    }
    func moveUse(_ id: ID, to i: Int) { edit { s in guard let a = s.arrangement.firstIndex(where: { $0.id == id }) else { return }; let u = s.arrangement.remove(at: a); s.arrangement.insert(u, at: min(max(0, i), s.arrangement.count)) } }
    /// Turns a block with differences into a section of its own.
    func makeSeparate(_ id: ID) {
        guard let u = song.arrangement.first(where: { $0.id == id }), var s = song.effective(u) else { return }
        s.id = newID(); if s.name == song.section(u.section)?.name { s.name += " B" }; s.color = song.sections.count
        edit { d in d.sections.append(s); if let i = d.arrangement.firstIndex(where: { $0.id == id }) { var v = Variation(); v.transpose = u.variation.transpose; d.arrangement[i] = SectionUse(id: id, section: s.id, variation: v) } }
        onlyHere = false; select(use: id)
    }
    /// Silences or restores a track in one block.
    func toggle(_ track: ID, in use: ID) {
        edit { s in guard let i = s.arrangement.firstIndex(where: { $0.id == use }), let base = s.section(s.arrangement[i].section)?.parts[track], var p = s.effective(s.arrangement[i])?.parts[track] else { return }; p.muted.toggle(); s.arrangement[i].variation.setPart(track, base: base, edited: p) }
    }

    // MARK: Sounds and effects

    func choose(_ p: Preset, audition: Bool = true) {
        guard let t = track, t.kind == .instrument || t.kind == .drums, p.isDrums == (t.kind == .drums) else {
            addTrack(p.isDrums ? .drums : .instrument, preset: p.name); return
        }
        editTrack(nil, "sound", label: "Change Sound") { $0.take(p) }; octave = homeOctave
        if audition, !playing { let id = trackID!; let notes = p.isDrums ? [36] : [p.center, p.center + 4, p.center + 7]; Task { engine.flush(); for (i, n) in notes.enumerated() { engine.audition(id, n, seconds: p.isDrums ? 0.4 : 1.1 - Double(i) * 0.1); if p.isDrums { try? await Task.sleep(for: .milliseconds(180)); engine.audition(id, 38) } } } }
    }
    func setMacro(_ i: Int, _ v: Double) { editTrack(nil, "macro\(i)") { $0.sound?.macros[i] = v } }
    func setParam(_ id: String, _ v: Double) { editTrack(nil, "param" + id) { $0.sound?.params[id] = v } }

    // MARK: Transport

    var scope: PlayScope { guard loopSection, let s = sectionID else { return .song }; return .section(s, use: useID) }
    func reload(jump: Double? = nil) {
        guard isOpen else { return }
        if hearingOther, let c = compare {
            var sc = scope; if case .section(let id, let u) = sc { sc = c.song.section(id) == nil ? .song : .section(id, use: c.song.arrangement.contains { $0.id == u } ? u : nil) }
            engine.load(c.song, CompileOptions(scope: sc, loop: loopSection && sc != .song ? 0...max(0.25, Compiler.length(c.song, sc)) : nil, slot: 1, jump: jump))
        } else { engine.load(song, CompileOptions(scope: scope, loop: loopSection ? 0...max(0.25, sectionLength) : nil, slot: 0, jump: jump)) }
        updateMIDITarget()
    }
    func toggleLoop() {
        // Keep the music where it is when switching between the section and the whole song.
        let b = engine.beat()
        let start = useID.flatMap { song.startBeat(of: $0) } ?? 0
        if loopSection { loopSection = false; reload(jump: start + max(0, min(b, sectionLength - 0.01))) } else {
            var at = 0.0
            if playing { for u in song.arrangement { let l = song.section(u.section).map(song.length) ?? 0; if b < at + l { useID = u.id; break }; at += l } } else { at = start }
            loopSection = true; reload(jump: max(0, min(b - at, sectionLength - 0.01)))
        }
    }
    func togglePlay() { playing ? stop() : play() }
    func play(from b: Double? = nil) { guard isOpen else { return }; engine.play(from: b); playing = true }
    func stop() {
        if recording == .audio { finishAudio(); return }
        if recording == .notes { finishNotes(stop: true); return }
        if build == .tap { finishTap(); return }
        engine.stop(); playing = false
    }
    /// Where the letter keys play best for this sound: a bass starts low, a flute high.
    var homeOctave: Int { guard track?.kind == .instrument, let s = track?.sound else { return 60 }; if s.sampler != nil { return s.sampler!.slices.isEmpty ? 60 : 36 }; return min(84, max(24, (Library.preset(s.preset).center + 3) / 12 * 12)) }
    func rewind() { seek(0) }
    /// The previous key. Paused, it starts again from the top. Playing, it goes back to where this section starts, or to the one before if it only just started.
    func skipBack() {
        guard isOpen, recording == nil, build == nil else { return }; let b = engine.beat(), uses = song.arrangement
        if !playing { if !loopSection, let u = uses.first { select(use: u.id) }; play(from: 0); return }
        if loopSection || uses.isEmpty { if b > 1 || uses.isEmpty { rewind(); return }; if let i = uses.firstIndex(where: { $0.id == useID }), i > 0 { select(use: uses[i - 1].id) }; rewind(); return }
        let i = section(at: b), start = song.startBeat(of: uses[i].id) ?? 0, to = b - start > 1 || i == 0 ? i : i - 1
        select(use: uses[to].id); seek(song.startBeat(of: uses[to].id) ?? 0)
    }
    func skipAhead() {
        guard isOpen, recording == nil, build == nil else { return }; let uses = song.arrangement
        guard let i = loopSection ? uses.firstIndex(where: { $0.id == useID }) : uses.isEmpty ? nil : section(at: engine.beat()), i + 1 < uses.count else { return }
        select(use: uses[i + 1].id); seek(loopSection ? 0 : song.startBeat(of: uses[i + 1].id) ?? 0)
    }
    private func section(at b: Double) -> Int { song.arrangement.lastIndex { (song.startBeat(of: $0.id) ?? 0) <= b + 0.01 } ?? 0 }
    /// Counts deliberate moves of the playhead, so views can show it while nothing plays.
    var moves = 0
    func seek(_ b: Double) { engine.seek(max(0, b)); DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.moves += 1 } }
    private func tick() {
        engine.renderer.collect()
        let c = engine.renderer.clock.playing
        if playing, !c, recording == nil { playing = false } else if !playing, c { playing = true }
        if playing, !loopSection, engine.beat() > song.totalBeats + 2, recording == nil { stop(); seek(0) }
        if recording == .audio { liveTape += engine.tapePeaks(channel: track?.input ?? 0, from: liveTape.count) }
    }

    func recordAudio() {
        AudioEngine.requestMicrophone { ok in Task { @MainActor in AppModel.shared?.startAudio(ok) } }
    }
    private func startAudio(_ allowed: Bool) {
        guard allowed else { notice = "Composr needs microphone access. Turn it on in System Settings › Privacy & Security › Microphone."; return }
        let from = loopSection || isBlank ? 0 : max(0, engine.beat()); openEnded = isBlank; stopQuietly()
        if openEnded { openUp() }
        engine.metronome(metronome || countIn && song.tracks.allSatisfy { $0.kind == .audio })
        guard engine.record(from: from, countIn: countIn ? song.barLength : 0, loop: loopSection && !openEnded ? sectionLength : 0) else { return }
        liveTape = []; recording = .audio; playing = true
    }
    func stopQuietly() { engine.stop(); playing = false }
    private func finishAudio() {
        recording = nil; playing = false; engine.metronome(metronome)
        guard let t = track, let r = engine.finishRecording(channel: t.input, stereo: t.stereoInput), let folder = store?.audio else { notice = "Nothing was recorded. Check the input in Settings."; return }
        if r.channels[0].map(abs).max() ?? 0 < 0.0001 { notice = "The recording is silent. Check the input device and level in Settings." }
        if r.dropped > 0 { notice = "Some audio was lost because the Mac was too busy (\(r.dropped) samples)." }
        let id = newID(), file = AudioFile(id: id, name: "\(t.name) take", seconds: Double(r.channels[0].count) / engineRate, channels: r.channels.count)
        do { try AudioFiles.write(r.channels, to: folder.appendingPathComponent(id + ".wav")) } catch { notice = "Couldn't save the recording: \(error.localizedDescription)"; return }
        engine.store.insert(id, r.channels)
        let tempo = section?.tempo ?? song.tempo
        if openEnded {
            // The first thing in a song sets how long its section is.
            openEnded = false; let beats = r.passLength * tempo / 60, bars = max(1, Int((beats / song.barLength - 0.15).rounded(.up))), sid = sectionID
            edit { s in s.files.append(file); if let i = s.sections.firstIndex(where: { $0.id == sid }) { s.sections[i].bars = bars; s.sections[i].parts[t.id] = Part(clips: [AudioClip(name: t.name, start: 0, length: beats, takes: [Take(name: "Take 1", file: id, offset: r.passes[0])], tempo: tempo, stretch: .voice)]) } }
            clipID = part?.clips.first?.id
        } else if loopSection {
            let len = sectionLength
            editPart { p, s in
                s.files.append(file)
                let i = p.clips.firstIndex { $0.start == 0 && $0.length == len && $0.tempo == tempo }, n = i.map { p.clips[$0].takes.count } ?? 0
                let takes = r.passes.enumerated().map { Take(name: "Take \(n + $0 + 1)", file: id, offset: $1) }
                if let i { p.clips[i].takes += takes; p.clips[i].comp = [CompSpan(start: 0, take: takes.last!.id)] } else { p.clips = [AudioClip(name: t.name, start: 0, length: len, takes: takes, tempo: tempo, stretch: .voice)] }
            }
            clipID = part?.clips.first?.id
        } else {
            // A take across the song belongs to the block it starts in, and moves with it.
            var at = 0.0
            for u in song.arrangement { let l = song.section(u.section).map(song.length) ?? 0
                if r.startBeat < at + l - 0.001 {
                    let start = r.startBeat - at, clip = AudioClip(name: t.name, start: start, length: r.passLength * tempo / 60, takes: [Take(name: "Take 1", file: id, offset: r.passes[0])], tempo: tempo, stretch: .voice)
                    edit { s in s.files.append(file); if let i = s.arrangement.firstIndex(where: { $0.id == u.id }) { let base = s.section(u.section)?.parts[t.id]; var p = s.effective(s.arrangement[i])?.parts[t.id] ?? Part(); p.clips.append(clip); s.arrangement[i].variation.setPart(t.id, base: base, edited: p) } }
                    useID = u.id; clipID = clip.id; break
                }; at += l }
        }
        reload(jump: 0); play(from: 0)
    }
    /// Plays clicks through the speakers, records them back and stores the remaining delay. Returns milliseconds, or nil if the clicks weren't heard.
    /// With `checking`, the stored correction stays on, so the result is what's left over.
    func measureDelay(checking: Bool = false) async -> Double? {
        guard await withCheckedContinuation({ c in AudioEngine.requestMicrophone { c.resume(returning: $0) } }) else { notice = "Composr needs microphone access for this."; return nil }
        stopQuietly(); build = nil; measuring = true; defer { measuring = false; reload() }
        var s = Song(name: "delay", tempo: 120); let r = Rhythm(name: "click", pattern: "x...x...x...x...")!; s.rhythms = [r]
        s.tracks = [Track(id: "c", name: "c", kind: .drums, sound: Sound(preset: "909 Kit"), volume: 4), Track(id: Song.masterID, name: "m", kind: .master)]
        var sec = SongSection(id: "s", name: "s", bars: 1); sec.parts["c"] = Part(lanes: [Lane(steps: [NoteStep([75])], rhythm: r.id, articulation: Articulation(.ring), follow: .off)]); s.sections = [sec]; s.arrangement = [SectionUse(section: "s")]
        let pair = engine.devicePair; if !checking { engine.retrim([:]) }
        engine.load(s, CompileOptions(scope: .section("s", use: nil), loop: 0...4, jump: 0)); engine.metronome(false)
        guard engine.record(from: 0, countIn: 0, loop: 4) else { engine.retrim(audio.trims); return nil }
        try? await Task.sleep(for: .seconds(7)); let rec = engine.finishRecording(channel: 0, stereo: false); engine.retrim(audio.trims)
        guard let rec else { return nil }
        let ref = await Task.detached { Exporter.render(s, store: AudioStore(), tail: 0)[0] }.value
        let x = rec.channels[0], lags = rec.passes.compactMap { p -> Double? in let a = max(0, Int(p * engineRate)), b = min(x.count, a + ref.count); return b - a > ref.count / 2 ? Alignment.lag(Array(x[a..<b]), ref) : nil }.sorted()
        lastLags = lags.map { $0 * 1000 }
        // Passes must agree; a door slam in one shouldn't set the delay.
        guard lags.count >= 2, let hi = lags.last, hi - lags[0] < 0.004 || lags.count > 2 else { return nil }
        let m = lags[lags.count / 2]; guard lags.filter({ abs($0 - m) < 0.003 }).count >= 2 else { return nil }
        let ms = (m * 10000).rounded() / 10
        if !checking { setTrim(ms, pair) }
        return ms
    }
    var trim: Double { audio.trims[engine.devicePair] ?? 0 }
    func setTrim(_ ms: Double, _ pair: String? = nil) { audio.trims[pair ?? engine.devicePair] = ms; engine.retrim(audio.trims); UserDefaults.standard.set(try? JSONEncoder().encode(audio), forKey: "audio") }
    var measuring = false
    @ObservationIgnored var lastLags: [Double] = []
    func toggleMonitor() {
        guard let t = track, t.kind == .audio else { return }
        if t.monitor { editTrack { $0.monitor = false }; return }
        AudioEngine.requestMicrophone { ok in Task { @MainActor in guard let m = AppModel.shared else { return }; if ok, m.engine.openInput() { m.editTrack { $0.monitor = true } } else if !ok { m.notice = "Composr needs microphone access. Turn it on in System Settings › Privacy & Security › Microphone." } } }
    }
    func importAudio(_ url: URL, asSampler: Bool = false) {
        guard let folder = store?.audio else { return }
        do {
            let r = try AudioFiles.read(url), id = newID(); try AudioFiles.write(r.channels, to: folder.appendingPathComponent(id + ".wav")); engine.store.insert(id, r.channels)
            let name = url.deletingPathExtension().lastPathComponent, f = AudioFile(id: id, name: name, seconds: r.seconds, channels: r.channels.count)
            edit { $0.files.append(f) }
            if asSampler { sampler(f) } else {
                if track?.kind != .audio { addTrack(.audio); editTrack { $0.name = name } }
                let tempo = section?.tempo ?? song.tempo, c = AudioClip(name: name, start: 0, length: r.seconds * tempo / 60, takes: [Take(name: name, file: id, offset: 0)], tempo: tempo)
                editPart { p, _ in p.clips.append(c) }; clipID = c.id
            }
        } catch { notice = "Couldn't import \(url.lastPathComponent): \(error.localizedDescription)" }
    }
    /// Puts a sound file on one drum.
    func usePad(_ url: URL, _ pad: Int, _ name: String) {
        guard let folder = store?.audio, track?.kind == .drums else { return }
        do {
            let r = try AudioFiles.read(url), id = newID(), cut = r.channels.map { Array($0.prefix(Int(12 * engineRate))) }; try AudioFiles.write(cut, to: folder.appendingPathComponent(id + ".wav")); engine.store.insert(id, cut)
            edit(label: "Use Own \(name)") { s in s.files.append(AudioFile(id: id, name: url.deletingPathExtension().lastPathComponent, seconds: Double(cut[0].count) / engineRate, channels: cut.count)); if let i = s.trackIndex(trackID ?? "") { var p = s.tracks[i].sound?.pads ?? [:]; p[pad] = id; s.tracks[i].sound?.pads = p } }
            if !playing, let t = trackID { engine.flush(); engine.audition(t, pad, 0.9) }
        } catch { notice = "Couldn't use \(url.lastPathComponent): \(error.localizedDescription)" }
    }
    func pickPad(_ pad: Int, _ name: String) { let p = NSOpenPanel(); p.allowedContentTypes = [.audio]; p.message = "Choose a sound for \(name)"; if p.runModal() == .OK, let u = p.url { usePad(u, pad, name) } }
    func importPanel(asSampler: Bool = false) { let p = NSOpenPanel(); p.allowedContentTypes = [.audio]; if p.runModal() == .OK, let u = p.url { importAudio(u, asSampler: asSampler) } }
    /// A playable instrument from a recording: pitched, or chopped at its hits.
    func sampler(_ f: AudioFile, chop: Bool = false, offset: Double = 0, length: Double? = nil) {
        var sl: [Double] = []
        if chop, let c = engine.store.channels(f.id) { sl = VoiceAnalysis.slices(c[0], from: offset, length: length ?? f.seconds) }
        let t = Track(name: f.name, kind: .instrument, color: song.tracks.count % 10, sound: Sound(preset: "Your audio", sampler: SamplerSource(file: f.id, slices: sl)), volume: -6)
        edit { s in s.tracks.insert(t, at: s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count) }
        trackID = t.id
        let r = Rhythm(name: "Chops", pattern: chop ? "x.x.x.x.x.x.x.x." : "x...............")!, l = Lane(name: "Line 1", steps: chop ? sl.indices.prefix(8).map { NoteStep([36 + $0]) } : [NoteStep([60])], rhythm: r.id, follow: .off)
        editPart { p, s in s.rhythms.append(r); p.lanes.append(l) }; keysOpen = true; octave = chop ? 36 : 60
    }

    // MARK: Versions

    /// ⌘S. The song itself is always saved; this marks a point to come back to.
    func saveNamed() { let same = history.isClean(song); saveVersion(); notice = same ? "Already saved. Nothing has changed since your last version." : "Version saved." }
    func saveVersion(_ name: String? = nil) {
        do { try history.commit(song, message: name?.isEmpty == false ? name! : defaultVersionName()); saveSoon() } catch { notice = "Couldn't save the version: \(error.localizedDescription)" }
    }
    func defaultVersionName() -> String {
        guard let h = history.headCommit, let old = try? history.song(at: h.id) else { return "First version" }
        let c = SongDiff.changes(from: old, to: song); return c.isEmpty ? "No changes" : c.prefix(2).map { $0.detail.isEmpty ? $0.what : "\($0.what): \($0.detail)" }.joined(separator: ", ") + (c.count > 2 ? " +\(c.count - 2) more" : "")
    }
    func branch(_ name: String) { if !history.isClean(song) { saveVersion() }; if !history.branch(name) { notice = "There's already an alternate called \(name)." }; saveSoon() }
    func switchTo(branch: String) { if !history.isClean(song) { saveVersion() }; do { let s = try history.checkout(branch); undoStack.append(Step(song: song, label: "Switch", by: nil)); restore(s) } catch { notice = "Couldn't open that alternate." } }
    func startCompare(_ c: Commit) { do { compare = (c.id, c.message, try history.song(at: c.id)); hearingOther = true; reload() } catch { notice = "Couldn't open that version." } }
    func endCompare() { compare = nil; hearingOther = false; reload() }
    func flip() { guard compare != nil else { return }; hearingOther.toggle(); reload() }
    func adoptCompared() { guard let c = compare else { return }; if !history.isClean(song) { saveVersion() }; let s = c.song; compare = nil; edit(label: "Go Back to Version") { $0 = s }; if useID == nil { useID = song.arrangement.first?.id } }
    func bring(_ c: SongChange) { guard let o = compare?.song else { return }; edit { s in
        if let t = c.track { s = SongDiff.take(track: t, from: o, into: s) } else if let x = c.section { s = SongDiff.take(section: x, from: o, into: s) } else { switch c.what { case "Tempo": s.tempo = o.tempo; case "Key": s.key = o.key; case "Meter": s.meterTop = o.meterTop; s.meterBottom = o.meterBottom; case "Arrangement": s.arrangement = o.arrangement.filter { u in s.section(u.section) != nil }; default: break } } } }
}

/// Which track MIDI notes go to, readable from the MIDI thread.
final class MIDITarget: @unchecked Sendable {
    private let lock = NSLock(); private var i: ID?, s = true, drums = false
    var id: ID? { lock.withLock { i } }
    var sounds: Bool { lock.withLock { s } }
    func set(_ id: ID?, sounds: Bool, drums d: Bool) { lock.withLock { i = id; s = sounds; drums = d } }
    /// Any keyboard can play drums: standard pad notes as they are, other keys folded onto the pads in order.
    func pad(_ n: Int) -> Int { lock.withLock { drums } ? MIDITarget.pad(n) : n }
    static func pad(_ n: Int) -> Int { DrumKit.slots.contains { $0.0 == n } ? n : DrumKit.slots[mod(n - 60, DrumKit.slots.count)].0 }
}
