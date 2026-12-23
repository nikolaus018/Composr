import AppKit
import SwiftUI
import Observation
import UniformTypeIdentifiers
import ComposrCore
import ComposrEngine

typealias SongSection = ComposrCore.Section

enum Screen: String, CaseIterable { case write, arrange, mix, versions
    var title: String { rawValue.capitalized } }
enum PartTab: String, CaseIterable { case part, sound, effects, automation
    var title: String { rawValue.capitalized } }
/// What the keys you play are currently for.
enum Entry: Equatable { case none, notes, tap }

@MainActor @Observable final class AppModel {
    let engine = AudioEngine()
    // Document
    var song = Song(name: "Untitled")
    var history = History()
    var store: ProjectStore?
    var isOpen: Bool { store != nil }
    private var undoStack: [Song] = []
    private var redoStack: [Song] = []
    private var lastKey: String?
    private var lastEdit = Date.distantPast
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    private(set) var saveError: String?
    // Selection
    var screen = Screen.write { didSet { if screen != oldValue { screenChanged() } } }
    var tab = PartTab.part
    var useID: ID?
    private var looseSection: ID?
    var trackID: ID? { didSet { if trackID != oldValue { laneID = nil; clipID = nil; stepIndex = nil; ordinals = []; endEntry(); updateMIDITarget() } } }
    var laneID: ID? { didSet { if laneID != oldValue { stepIndex = nil; ordinals = [] } } }
    var stepIndex: Int?
    var ordinals: Set<Int> = []
    var clipID: ID?
    /// Edits change just the selected block instead of every use of its section.
    var onlyHere = false
    /// Changing a rhythm changes every line that uses it.
    var linkRhythm = false
    // Transport
    var playing = false
    var loopSection = true
    var metronome = false { didSet { engine.metronome(metronome || entry == .tap || recording != nil) } }
    var countIn = true
    private(set) var recording: RecordKind?
    enum RecordKind { case notes, audio }
    // Playing in
    var entry = Entry.none
    var keysOpen = false
    var octave = 60
    var sounding: [Int: Int] = [:]        // pitch → how many sources hold it
    var midiDevices: [String] = []
    private var held: [Int: (host: UInt64, velocity: Double, pitches: [Int])] = [:]
    private(set) var recent: [Played] = []
    struct Played { var pitch: Int, on: UInt64, off: UInt64, velocity: Double, beat: Double, tap: Bool }
    private var tapCount = 0
    private var tapLast = -1.0
    private var entryStamp: UInt64 = 0
    private var tapStart = 0
    // Panels
    var browser = false
    var palette = false
    var exporting = false
    var showStart = true
    var notice: String?
    var learn: String?
    var controllers: [Int: String] = (UserDefaults.standard.dictionary(forKey: "controllers") as? [String: String])?.reduce(into: [:]) { if let k = Int($1.key) { $0[k] = $1.value } } ?? [:]
    // Compare
    var compare: (id: String, name: String, song: Song)?
    var hearingOther = false
    var audio = AudioSettings()
    var liveTape: [Float] = []

    private var ticker: Timer?
    private let midiTarget = MIDITarget()

    init() {
        if let d = UserDefaults.standard.data(forKey: "audio"), let a = try? JSONDecoder().decode(AudioSettings.self, from: d) { audio = a }
        engine.onError = { m in Task { @MainActor in AppModel.shared?.notice = m } }
        engine.midi.onDevices = { n in Task { @MainActor in AppModel.shared?.midiDevices = n } }
        let e = engine, target = midiTarget
        engine.midi.onMessage = { m in
            // Sound first, on this thread; bookkeeping follows on the main one.
            if let t = target.id, target.sounds { switch m.kind { case .on: e.noteOn(t, m.a, m.b, host: m.host, midi: true); case .off: e.noteOff(t, m.a, host: m.host, midi: true); case .bend: e.bend(t, m.b, midi: true)
                case .control where m.a == 64: e.pedal(t, m.b, midi: true); case .control where m.a == 1: e.mod(t, m.b, midi: true); default: break } }
            Task { @MainActor in AppModel.shared?.midi(m) }
        }
        AppModel.shared = self
        engine.start(audio)
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { _ in Task { @MainActor in AppModel.shared?.tick() } }
        DispatchQueue.global(qos: .utility).async { _ = Library.presets.count; Exporter.warmUp() }
    }
    static weak var shared: AppModel?

    // MARK: Files

    static var home: URL {
        if let p = ProcessInfo.processInfo.environment["COMPOSR_HOME"] { return URL(fileURLWithPath: p) }
        return FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("Composr")
    }
    func recents() -> [URL] {
        let u = (try? FileManager.default.contentsOfDirectory(at: AppModel.home, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func date(_ u: URL) -> Date { ((try? FileManager.default.attributesOfItem(atPath: u.appendingPathComponent("song.json").path))?[.modificationDate] as? Date) ?? .distantPast }
        return u.filter { $0.pathExtension == ProjectStore.fileExtension }.sorted { date($0) > date($1) }
    }
    func create(_ s: Starter) {
        try? FileManager.default.createDirectory(at: AppModel.home, withIntermediateDirectories: true)
        var name = s.name == "Empty" ? "Untitled" : s.name, n = 2
        while FileManager.default.fileExists(atPath: AppModel.home.appendingPathComponent(name + ".composr").path) { name = "\(s.name == "Empty" ? "Untitled" : s.name) \(n)"; n += 1 }
        do {
            let st = try ProjectStore(url: AppModel.home.appendingPathComponent(name + ".composr")), song = Library.song(s, named: name)
            var h = History(); try h.commit(song, message: "Started")
            try st.save(song, h); adopt(st, song, h)
        } catch { notice = "Couldn't create the song: \(error.localizedDescription)" }
    }
    func open(_ url: URL) {
        saveNow()
        do { let st = try ProjectStore(url: url), (s, h) = try st.load(); adopt(st, s, h) } catch { notice = "Couldn't open \(url.lastPathComponent): \(error.localizedDescription)" }
    }
    private func adopt(_ st: ProjectStore, _ s: Song, _ h: History) {
        stop(); saveNow()
        store = st; history = h; song = s; engine.store.reset(folder: st.audio)
        undoStack = []; redoStack = []; lastKey = nil; compare = nil; hearingOther = false; onlyHere = false; recent = []
        useID = s.arrangement.first(where: { $0.variation.isEmpty })?.id ?? s.arrangement.first?.id; looseSection = s.sections.first?.id
        trackID = s.tracks.first { $0.kind != .bus && $0.kind != .master }?.id
        screen = .write; tab = .part; showStart = false; loopSection = true
        reload(jump: 0); Keys.letGo()
    }
    func openPanel() {
        let p = NSOpenPanel(); p.allowedContentTypes = [UTType(filenameExtension: "composr", conformingTo: .package) ?? .package]; p.canChooseDirectories = true; p.directoryURL = AppModel.home
        if p.runModal() == .OK, let u = p.url { open(u) }
    }
    private var saveTask: Task<Void, Never>?
    private func saveSoon() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in try? await Task.sleep(for: .seconds(0.8)); if Task.isCancelled { return }; self?.save() }
    }
    private func save() { store?.saveLater(song, history) { e in Task { @MainActor in AppModel.shared?.saveError = e?.localizedDescription } } }
    func saveNow() { saveTask?.cancel(); do { try store?.save(song, history); saveError = nil } catch { saveError = error.localizedDescription } }

    // MARK: Editing

    /// Every change to the song goes through here. Repeats of the same `key` in quick succession undo as one.
    func edit(_ key: String? = nil, _ f: (inout Song) -> Void) {
        var s = song; f(&s)
        guard s != song else { return }
        if key == nil || key != lastKey || Date().timeIntervalSince(lastEdit) > 1.2 { undoStack.append(song); if undoStack.count > 300 { undoStack.removeFirst() } }
        lastKey = key; lastEdit = Date(); redoStack = []
        song = s; hearingOther = false
        reload(); saveSoon()
    }
    func undo() { guard let s = undoStack.popLast() else { return }; redoStack.append(song); restore(s) }
    func redo() { guard let s = redoStack.popLast() else { return }; undoStack.append(song); restore(s) }
    private func restore(_ s: Song) {
        song = s; lastKey = nil; hearingOther = false
        if let u = useID, !s.arrangement.contains(where: { $0.id == u }) { useID = s.arrangement.first?.id }
        if let t = trackID, s.track(t) == nil { trackID = s.tracks.first?.id }
        if let l = laneID, part?.lanes.contains(where: { $0.id == l }) != true { laneID = nil }
        reload(); saveSoon()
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

    func select(use id: ID?) { useID = id; if let s = use?.section { looseSection = s }; ordinals = []; stepIndex = nil; clipID = nil; if onlyHere && useCount < 2 { onlyHere = false }; if loopSection || !playing { reload(jump: loopSection ? nil : id.flatMap { song.startBeat(of: $0) }) } }
    func select(section id: ID) { looseSection = id; useID = song.arrangement.first { $0.section == id }?.id; ordinals = []; reload() }

    /// Changes one track's part: in the section itself, or only in the selected block.
    func editPart(_ track: ID? = nil, _ key: String? = nil, _ f: (inout Part, inout Song) -> Void) {
        guard let t = track ?? trackID, let sid = sectionID else { return }
        edit(key) { s in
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
    func editTrack(_ id: ID? = nil, _ key: String? = nil, _ f: (inout Track) -> Void) { guard let id = id ?? trackID else { return }; edit(key) { s in if let i = s.trackIndex(id) { f(&s.tracks[i]) } } }
    func resetUse(_ track: ID) { edit { s in if let i = s.arrangement.firstIndex(where: { $0.id == useID }) { s.arrangement[i].variation.parts[track] = nil } } }

    // MARK: Tracks, lines, sections

    func addTrack(_ kind: TrackKind, preset: String? = nil) {
        let p = preset ?? (kind == .drums ? "Studio Kit" : "Grand Piano"), names: [TrackKind: String] = [.audio: "Audio", .bus: "Bus"]
        var t = Track(name: names[kind] ?? p, kind: kind, color: song.tracks.count % 10, volume: kind == .bus ? 0 : -6)
        if kind == .instrument || kind == .drums { t.sound = Sound(preset: p); t.effects = freshEffects(Library.preset(p)); t.sends = ["reverb": -20] }
        if kind == .audio { t.sends = ["reverb": -18] }
        edit { s in s.tracks.insert(t, at: s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count) }
        trackID = t.id
        if kind == .instrument { addLane() } else if kind == .drums { for (n, pt, pat) in [("Kick", 36, "X.......X......."), ("Snare", 38, "....X.......X..."), ("Closed hat", 42, "x.x.x.x.x.x.x.x.")] { addDrum(pt, n, pat) } }
        tab = kind == .bus ? .effects : .part
    }
    func freshEffects(_ p: Preset) -> [EffectSlot] { p.effects.map { EffectSlot($0.type, $0.params, bypass: $0.bypass, sidechain: $0.sidechain) } }
    func addLane(_ source: NoteSource? = nil) {
        let r = Rhythm(name: "New rhythm", pattern: "x...x...x...x...")!, pr = track?.sound.map { Library.preset($0.preset) }
        let src = source ?? ((section?.chords.isEmpty ?? true) ? .written : part?.lanes.isEmpty ?? true ? .chords(.close) : .written)
        let l = Lane(name: "Line \((part?.lanes.count ?? 0) + 1)", source: src, rhythm: r.id, articulation: pr?.articulation ?? Articulation(.legato), center: pr?.center ?? 60)
        editPart { p, s in s.rhythms.append(r); p.lanes.append(l) }
        laneID = l.id
    }
    func addDrum(_ pitch: Int, _ name: String, _ pattern: String = "................") {
        let r = Rhythm(name: name, pattern: pattern)!, l = Lane(name: name, steps: [NoteStep([pitch])], rhythm: r.id, articulation: Articulation(.ring), follow: .off)
        editPart { p, s in s.rhythms.append(r); p.lanes.append(l) }
        laneID = l.id
    }
    func deleteTrack(_ id: ID) {
        guard let t = song.track(id), t.kind != .master else { return }
        edit { s in s.tracks.removeAll { $0.id == id }; for i in s.sections.indices { s.sections[i].parts[id] = nil }; for i in s.arrangement.indices { s.arrangement[i].variation.parts[id] = nil }
            for i in s.tracks.indices { s.tracks[i].sends[id] = nil; if s.tracks[i].output == id { s.tracks[i].output = nil }; for k in s.tracks[i].effects.indices where s.tracks[i].effects[k].sidechain == id { s.tracks[i].effects[k].sidechain = nil } } }
        if trackID == id { trackID = song.tracks.first?.id }
    }
    func duplicateTrack(_ id: ID) {
        guard var t = song.track(id) else { return }
        t.id = newID(); t.name += " 2"
        edit { s in s.tracks.insert(t, at: s.trackIndex(id)! + 1); for i in s.sections.indices { s.sections[i].parts[t.id] = s.sections[i].parts[id] }; for i in s.arrangement.indices { s.arrangement[i].variation.parts[t.id] = s.arrangement[i].variation.parts[id] } }
        trackID = t.id
    }
    func moveTrack(_ id: ID, by d: Int) { edit { s in guard let i = s.trackIndex(id), s.tracks.indices.contains(i + d), s.tracks[i + d].kind != .master else { return }; s.tracks.swapAt(i, i + d) } }

    func addSection(copying: Bool = false) {
        var n = SongSection(name: "Section \(song.sections.count + 1)", bars: section?.bars ?? 4, chords: section?.chords ?? [], color: song.sections.count)
        if copying, let c = section { n = c; n.id = newID(); n.name = c.name + " B"; n.color = song.sections.count }
        let u = SectionUse(section: n.id)
        edit { s in s.sections.append(n); s.arrangement.insert(u, at: (s.arrangement.firstIndex { $0.id == useID } ?? s.arrangement.count - 1) + 1) }
        onlyHere = false; select(use: u.id)
    }
    func duplicateUse(_ id: ID? = nil) {
        guard let id = id ?? useID, var u = song.arrangement.first(where: { $0.id == id }) else { return }
        u.id = newID(); edit { s in s.arrangement.insert(u, at: s.arrangement.firstIndex { $0.id == id }! + 1) }; select(use: u.id)
    }
    func place(section id: ID) { let u = SectionUse(section: id); edit { $0.arrangement.append(u) }; select(use: u.id) }
    func removeUse(_ id: ID) {
        guard let i = song.arrangement.firstIndex(where: { $0.id == id }) else { return }
        edit { $0.arrangement.remove(at: i) }
        if useID == id { select(use: song.arrangement.indices.contains(i) ? song.arrangement[i].id : song.arrangement.last?.id) }
    }
    func deleteSection(_ id: ID) { guard song.sections.count > 1 else { return }; edit { s in s.sections.removeAll { $0.id == id }; s.arrangement.removeAll { $0.section == id } }; select(use: song.arrangement.first?.id); if useID == nil { looseSection = song.sections.first?.id; reload() } }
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
        editTrack(nil, "sound") { t in
            // Effects that came with the old sound go; ones the user added stay.
            let old = t.sound.map { Library.preset($0.preset) }.map { $0.effects.map(\.type) } ?? []
            var kept = t.effects; for o in old { if let i = kept.firstIndex(where: { $0.type == o && $0.sidechain == nil }) { kept.remove(at: i) } }
            if let s = t.sound, t.name == s.preset || t.name == "Grand Piano" { t.name = p.name }
            t.sound = Sound(preset: p.name); t.effects = freshEffects(p) + kept
        }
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
    private func screenChanged() { endEntry(); if screen == .arrange, loopSection { toggleLoop() } else if screen == .write, !loopSection, !playing { toggleLoop() } }
    func togglePlay() { playing ? stop() : play() }
    func play(from b: Double? = nil) { guard isOpen else { return }; engine.play(from: b); playing = true }
    func stop() {
        if recording == .audio { finishAudio(); return }
        if recording == .notes { finishNotes(); return }
        if entry == .tap { endEntry() }
        engine.stop(); playing = false
    }
    func rewind() { engine.seek(0) }
    func seek(_ b: Double) { engine.seek(max(0, b)) }
    private func tick() {
        engine.renderer.collect()
        let c = engine.renderer.clock.playing
        if playing, !c, recording == nil { playing = false } else if !playing, c { playing = true }
        if playing, !loopSection, engine.beat() > song.totalBeats + 2, recording == nil { stop(); seek(0) }
        if recording == .audio { liveTape += engine.tapePeaks(channel: track?.input ?? 0, from: liveTape.count) }
    }

    // MARK: Playing in

    private func updateMIDITarget() { let ok = track?.kind == .instrument || track?.kind == .drums; midiTarget.set(ok ? trackID : nil, sounds: entry != .tap) }
    private func midi(_ m: MIDIMessage) {
        switch m.kind {
        case .on: down(m.a, m.b, host: m.host, sounded: entry != .tap)
        case .off: up(m.a, host: m.host, sounded: entry != .tap)
        case .control:
            if let l = learn { controllers[m.a] = l; learn = nil; UserDefaults.standard.set(controllers.reduce(into: [String: String]()) { $0["\($1.key)"] = $1.value }, forKey: "controllers"); return }
            if let t = controllers[m.a] { control(t, m.b) } else if (20...24).contains(m.a) || (70...74).contains(m.a) { control("macro.\(m.a % 10 % 5)", m.b) } else if m.a == 7 { control("volume", m.b) }
        case .start: if !playing { play() }
        case .stop: if playing { stop() }
        case .bend: break
        }
    }
    private func control(_ t: String, _ v: Double) {
        if t == "volume" { editTrack(nil, "cc") { $0.volume = v <= 0.001 ? -60 : 60 * (v - 0.8333) } } else if t.hasPrefix("macro."), let i = Int(t.dropFirst(6)), track?.sound != nil { setMacro(i, v) } else if t == "play", v > 0.5 { togglePlay() } else if t == "record", v > 0.5 { record() }
    }
    /// A key went down, from any keyboard. `sounded` when the MIDI thread already played it.
    func down(_ pitch: Int, _ velocity: Double, host: UInt64 = HostTime.now, sounded: Bool = false) {
        guard let t = track, t.kind == .instrument || t.kind == .drums else { return }
        guard held[pitch] == nil else { return }
        var pitches = [pitch]
        if entry == .tap { pitches = tapPitches(host); for p in pitches { engine.noteOn(t.id, p, velocity, host: host) } } else if !sounded { engine.noteOn(t.id, pitch, velocity, host: host) }
        held[pitch] = (host, velocity, pitches); for p in pitches { sounding[p, default: 0] += 1 }
        if entry == .notes { enter(pitch, host) }
    }
    func up(_ pitch: Int, host: UInt64 = HostTime.now, sounded: Bool = false) {
        guard let h = held.removeValue(forKey: pitch), let t = trackID else { return }
        for p in h.pitches { if let n = sounding[p] { sounding[p] = n > 1 ? n - 1 : nil } }
        if entry == .tap || !sounded { for p in h.pitches { engine.noteOff(t, p, host: host) } }
        recent.append(Played(pitch: pitch, on: h.host, off: host, velocity: h.velocity, beat: playing ? engine.beat(at: h.host) : -1, tap: entry == .tap)); if recent.count > 4000 { recent.removeFirst(1000) }
    }
    func releaseAll() { for p in Array(held.keys) { up(p) } }
    /// Tapping any key performs the line's own notes, one step per tap.
    private func tapPitches(_ host: UInt64) -> [Int] {
        guard let l = lane, let cx = context else { return [60] }
        let b = playing ? engine.beat(at: host) : 0
        if b < tapLast - 0.5 { tapCount = 0 }
        tapLast = b; defer { tapCount += 1 }
        var one = l; one.muted = false; one.tweaks = [:]; one.restart = .flow
        let r = Rhythm(id: "tap", name: "", length: cx.length, hits: (0...tapCount).map { Hit(min(b, cx.length - 0.02) * Double($0 + 1) / Double(tapCount + 1)) }); one.rhythm = "tap"
        let n = Resolver.resolve(Part(lanes: [one]), in: cx, rhythms: [r], feels: []), o = n.map(\.ordinal).max()
        return n.filter { $0.ordinal == o }.map(\.pitch)
    }
    func beginNotes() { guard lane != nil || track?.kind == .instrument else { return }; if part?.lanes.isEmpty ?? true { addLane(.written) }; if lane?.source != .written { editLane { $0.source = .written; $0.steps = [] } }; entry = .notes; keysOpen = true; stepIndex = nil; entryStamp = 0 }
    private func enter(_ pitch: Int, _ host: UInt64) {
        let over = context?.chord(at: playing ? engine.beat(at: host) : 0)
        // Keys struck within 90 ms belong to one chord.
        let joins = entryStamp > 0 && HostTime.seconds(host) - HostTime.seconds(entryStamp) < 0.09
        if !joins { entryStamp = host }
        editLane { l in
            if joins, let i = stepIndex.map({ $0 }) ?? l.steps.indices.last, l.steps.indices.contains(i) { if !l.steps[i].notes.contains(where: { $0.pitch == pitch }) { l.steps[i].notes.append(StepNote(pitch)); l.steps[i].notes.sort { $0.pitch < $1.pitch } } } else {
                let at = stepIndex.map { min($0 + 1, l.steps.count) } ?? l.steps.count; l.steps.insert(NoteStep([pitch], over: over), at: at); if stepIndex != nil { stepIndex = at }
            }
        }
    }
    func enterRest() { editLane { l in let at = stepIndex.map { min($0 + 1, l.steps.count) } ?? l.steps.count; l.steps.insert(NoteStep([], over: context?.chord(at: 0)), at: at); if stepIndex != nil { stepIndex = at } } }
    func deleteStep() { editLane { l in guard let i = stepIndex ?? l.steps.indices.last, l.steps.indices.contains(i) else { return }; l.steps.remove(at: i); if stepIndex != nil { stepIndex = l.steps.isEmpty ? nil : max(0, i - 1) } } }

    func beginTap() {
        guard let l = lane else { return }
        releaseAll(); entry = .tap; keysOpen = false; tapCount = 0; tapLast = -1; tapStart = recent.count; updateMIDITarget(); engine.metronome(true)
        // The line goes quiet while it's being tapped, so you hear only yourself against the rest.
        silenced = l.id; var s = song; if let t = trackID, let sid = sectionID, let si = s.sectionIndex(sid) { mute(l.id, t, &s, si) }
        if !loopSection { loopSection = true }
        engine.load(s, CompileOptions(scope: scope, loop: 0...sectionLength, jump: playing ? nil : 0)); if !playing { play(from: 0) }
    }
    private var silenced: ID?
    private func mute(_ l: ID, _ t: ID, _ s: inout Song, _ si: Int) {
        if let i = s.sections[si].parts[t]?.lanes.firstIndex(where: { $0.id == l }) { s.sections[si].parts[t]!.lanes[i].muted = true }
        if let u = s.arrangement.firstIndex(where: { $0.id == useID }) { s.arrangement[u].variation.parts[t]?.lanes[l]?.muted = true; if let i = s.arrangement[u].variation.parts[t]?.added.firstIndex(where: { $0.id == l }) { s.arrangement[u].variation.parts[t]!.added[i].muted = true } }
    }
    func endEntry() {
        guard entry != .none else { return }
        releaseAll()
        let was = entry; entry = .none; updateMIDITarget()
        guard was == .tap else { return }
        silenced = nil; engine.metronome(metronome || recording != nil)
        let taps = Array(recent.dropFirst(min(tapStart, recent.count))).filter { $0.tap && $0.beat >= 0 }.sorted { $0.on < $1.on }, bar = song.barLength, len = sectionLength
        guard !taps.isEmpty else { reload(); return }
        // The last pass that was properly tapped wins; a stray tap after it doesn't.
        var passes: [[Played]] = [[]]
        for t in taps { if let l = passes.last?.last, t.beat < l.beat - 0.5 { passes.append([]) }; passes[passes.count - 1].append(t) }
        let most = passes.map(\.count).max()!, pick = passes.last { $0.count * 2 >= most }!
        let tempo = section?.tempo ?? song.tempo, notes = pick.map { PlayedNote(pitch: 0, start: $0.beat, length: (HostTime.seconds($0.off) - HostTime.seconds($0.on)) * tempo / 60, velocity: $0.velocity) }
        var r = Capture.rhythm(taps: notes, name: "Tapped", length: len); if Capture.isTriplet(notes.map(\.start)) { r.grid = 1.0 / 3 }
        r = Capture.compact(r, bar: bar)
        r = Capture.crop(r, bar: bar)
        editPart { p, s in s.rhythms.append(r); if let i = p.lanes.firstIndex(where: { $0.id == lane?.id }) { p.lanes[i].rhythm = r.id; p.lanes[i].tweaks = [:] } }
        reload()
    }

    // MARK: Recording

    func record() {
        if recording != nil { stop(); return }
        guard isOpen, let t = track else { return }
        endEntry()
        if t.kind == .audio { recordAudio() } else if t.kind == .instrument || t.kind == .drums {
            recording = .notes; tapStart = recent.count; keysOpen = keysOpen || midiDevices.isEmpty; engine.metronome(true)
            let from = playing ? nil : (loopSection ? 0 : max(0, engine.beat())) as Double?
            if !playing { engine.play(from: from, countIn: countIn ? song.barLength : 0); playing = true }
        } else { notice = "Choose an instrument, drum or audio track to record on." }
    }
    private func finishNotes() {
        releaseAll(); let got = Array(recent.dropFirst(min(tapStart, recent.count))).filter { $0.beat >= 0 }
        recording = nil; engine.stop(); playing = false; engine.metronome(metronome); keep(got)
    }
    /// Uses the most recent playing even though nothing was recording.
    func keepRecent() {
        // Everything since the last pause of three seconds.
        var g: [Played] = []
        for p in recent.reversed() where !p.tap { if let l = g.last, HostTime.seconds(l.on) - HostTime.seconds(p.off) > 3 { break }; g.append(p) }
        g.reverse(); guard let first = g.first else { notice = "Play something first, then keep it."; return }
        if g.contains(where: { $0.beat < 0 }) { let k = (section?.tempo ?? song.tempo) / 60; g = g.map { var p = $0; p.beat = (HostTime.seconds($0.on) - HostTime.seconds(first.on)) * k; return p } }
        keep(g)
    }
    private func keep(_ got: [Played]) {
        guard !got.isEmpty, let t = track else { reload(); return }
        let got = got.sorted { $0.on < $1.on }   // they arrive in the order keys were let go
        let k = (section?.tempo ?? song.tempo) / 60; var offset = 0.0
        if !loopSection, let u = useID { offset = song.startBeat(of: u) ?? 0 }
        let len = sectionLength; var notes = got.map { PlayedNote(pitch: $0.pitch, start: $0.beat - offset, length: max(0.05, (HostTime.seconds($0.off) - HostTime.seconds($0.on)) * k), velocity: $0.velocity) }
        // Later loop passes replace earlier ones for a melody, and add to each other for drums.
        if t.kind != .drums { var passes: [[PlayedNote]] = [[]]; for n in notes { if let l = passes.last?.last, n.start < l.start - 0.5 { passes.append([]) }; passes[passes.count - 1].append(n) }; let most = passes.map(\.count).max()!; notes = passes.last { $0.count * 2 >= most }! }
        notes = notes.compactMap { var n = $0; if n.start >= len { n.start = n.start.truncatingRemainder(dividingBy: len) }; return n.start > -0.3 ? n : nil }
        guard !notes.isEmpty else { reload(); return }
        let trip = Capture.isTriplet(notes.map(\.start)), grid = trip ? 1.0 / 3 : 0.25, chords = section?.chords ?? []
        editPart { p, s in
            if t.kind == .drums {
                for (pitch, hits) in Dictionary(grouping: notes, by: \.pitch).sorted(by: { $0.key < $1.key }) {
                    let r = Capture.compact(Capture.rhythm(taps: hits, name: DrumKit.slots.first { $0.0 == pitch }?.1 ?? "Pad", length: len, grid: grid), bar: s.barLength); s.rhythms.append(r)
                    if let i = p.lanes.firstIndex(where: { $0.steps.first?.notes.first?.pitch == pitch }) { p.lanes[i].rhythm = r.id; p.lanes[i].tweaks = [:] } else { p.lanes.append(Lane(name: r.name, steps: [NoteStep([pitch])], rhythm: r.id, articulation: Articulation(.ring), follow: .off)) }
                }
            } else {
                let groups: [(String, [PlayedNote])] = Capture.hands(notes).map { [("Left hand", $0.low), ("Right hand", $0.high)] } ?? [("Played", notes)]
                p.lanes = groups.map { name, g in let (st, r) = Capture.split(g, name: name, length: len, grid: grid, chords: chords); s.rhythms.append(r); return Lane(name: name, steps: st, rhythm: r.id, articulation: Articulation(.played), follow: chords.isEmpty ? .off : .line) }
                if let f = s.feels.first(where: { $0.id == (trip ? "triplet" : "natural") }) { p.feel = f.id }
            }
        }
        laneID = part?.lanes.first?.id; reload()
    }
    private func recordAudio() {
        AudioEngine.requestMicrophone { ok in Task { @MainActor in AppModel.shared?.startAudio(ok) } }
    }
    private func startAudio(_ allowed: Bool) {
        guard allowed else { notice = "Composr needs microphone access. Turn it on in System Settings › Privacy & Security › Microphone."; return }
        stopQuietly()
        let from = loopSection ? 0 : max(0, engine.beat())
        engine.metronome(metronome || countIn && song.tracks.allSatisfy { $0.kind == .audio })
        guard engine.record(from: from, countIn: countIn ? song.barLength : 0, loop: loopSection ? sectionLength : 0) else { return }
        liveTape = []; recording = .audio; playing = true
    }
    private func stopQuietly() { engine.stop(); playing = false }
    private func finishAudio() {
        recording = nil; playing = false; engine.metronome(metronome)
        guard let t = track, let r = engine.finishRecording(channel: t.input, stereo: t.stereoInput), let folder = store?.audio else { notice = "Nothing was recorded. Check the input in Settings."; return }
        if r.channels[0].map(abs).max() ?? 0 < 0.0001 { notice = "The recording is silent. Check the input device and level in Settings." }
        if r.dropped > 0 { notice = "Some audio was lost because the Mac was too busy (\(r.dropped) samples)." }
        let id = newID(), file = AudioFile(id: id, name: "\(t.name) take", seconds: Double(r.channels[0].count) / engineRate, channels: r.channels.count)
        do { try AudioFiles.write(r.channels, to: folder.appendingPathComponent(id + ".wav")) } catch { notice = "Couldn't save the recording: \(error.localizedDescription)"; return }
        engine.store.insert(id, r.channels)
        let tempo = section?.tempo ?? song.tempo
        if loopSection {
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
        reload()
    }
    /// Plays clicks through the speakers, records them back and stores the remaining delay. Returns milliseconds, or nil if the clicks weren't heard.
    /// With `checking`, the stored correction stays on, so the result is what's left over.
    func measureDelay(checking: Bool = false) async -> Double? {
        guard await withCheckedContinuation({ c in AudioEngine.requestMicrophone { c.resume(returning: $0) } }) else { notice = "Composr needs microphone access for this."; return nil }
        stopQuietly(); endEntry(); measuring = true; defer { measuring = false; reload() }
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
    func importPanel(asSampler: Bool = false) { let p = NSOpenPanel(); p.allowedContentTypes = [.audio]; if p.runModal() == .OK, let u = p.url { importAudio(u, asSampler: asSampler) } }
    /// A playable instrument from a recording: pitched, or chopped at its hits.
    func sampler(_ f: AudioFile, chop: Bool = false, offset: Double = 0, length: Double? = nil) {
        var sl: [Double] = []
        if chop, let c = engine.store.channels(f.id) { sl = VoiceAnalysis.slices(c[0], from: offset, length: length ?? f.seconds) }
        let t = Track(name: f.name, kind: .instrument, color: song.tracks.count % 10, sound: Sound(preset: "Your audio", sampler: SamplerSource(file: f.id, slices: sl)), volume: -6)
        edit { s in s.tracks.insert(t, at: s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count) }
        trackID = t.id
        let r = Rhythm(name: "Chops", pattern: chop ? "x.x.x.x.x.x.x.x." : "x...............")!, l = Lane(name: "Line 1", steps: chop ? sl.indices.prefix(8).map { NoteStep([36 + $0]) } : [NoteStep([60])], rhythm: r.id, follow: .off)
        editPart { p, s in s.rhythms.append(r); p.lanes.append(l) }; keysOpen = true; if chop { octave = 36 }
    }

    // MARK: Versions

    func saveVersion(_ name: String? = nil) {
        do { try history.commit(song, message: name?.isEmpty == false ? name! : defaultVersionName()); saveSoon() } catch { notice = "Couldn't save the version: \(error.localizedDescription)" }
    }
    func defaultVersionName() -> String {
        guard let h = history.headCommit, let old = try? history.song(at: h.id) else { return "First version" }
        let c = SongDiff.changes(from: old, to: song); return c.isEmpty ? "No changes" : c.prefix(2).map { $0.detail.isEmpty ? $0.what : "\($0.what): \($0.detail)" }.joined(separator: ", ") + (c.count > 2 ? " +\(c.count - 2) more" : "")
    }
    func branch(_ name: String) { if !history.isClean(song) { saveVersion() }; if !history.branch(name) { notice = "There's already an alternate called \(name)." }; saveSoon() }
    func switchTo(branch: String) { if !history.isClean(song) { saveVersion() }; do { let s = try history.checkout(branch); undoStack.append(song); restore(s) } catch { notice = "Couldn't open that alternate." } }
    func startCompare(_ c: Commit) { do { compare = (c.id, c.message, try history.song(at: c.id)); hearingOther = true; reload() } catch { notice = "Couldn't open that version." } }
    func endCompare() { compare = nil; hearingOther = false; reload() }
    func flip() { guard compare != nil else { return }; hearingOther.toggle(); reload() }
    func adoptCompared() { guard let c = compare else { return }; if !history.isClean(song) { saveVersion() }; let s = c.song; compare = nil; edit { $0 = s }; if useID == nil { useID = song.arrangement.first?.id } }
    func bring(_ c: SongChange) { guard let o = compare?.song else { return }; edit { s in
        if let t = c.track { s = SongDiff.take(track: t, from: o, into: s) } else if let x = c.section { s = SongDiff.take(section: x, from: o, into: s) } else { switch c.what { case "Tempo": s.tempo = o.tempo; case "Key": s.key = o.key; case "Meter": s.meterTop = o.meterTop; s.meterBottom = o.meterBottom; case "Arrangement": s.arrangement = o.arrangement.filter { u in s.section(u.section) != nil }; default: break } } } }
}

/// Which track MIDI notes go to, readable from the MIDI thread.
final class MIDITarget: @unchecked Sendable {
    private let lock = NSLock(); private var i: ID?, s = true
    var id: ID? { lock.withLock { i } }
    var sounds: Bool { lock.withLock { s } }
    func set(_ id: ID?, sounds: Bool) { lock.withLock { i = id; s = sounds } }
}
