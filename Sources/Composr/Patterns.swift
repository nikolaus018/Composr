import AppKit
import AVFoundation
import ComposrCore
import ComposrEngine

/// Patterns, where they sit in the playlist, and the channels inside them.
extension AppModel {
    /// The two editors under the playlist.
    enum Pane: String, CaseIterable { case steps = "Steps", roll = "Piano Roll" }

    /// A new song has four empty drum rows and nothing else. Nothing is ever played for you.
    func newSong(named n: String? = nil, _ then: (() -> Void)? = nil) { create(Starter.all[0], named: n) { self.edit { AppModel.blank(&$0) }; self.trackID = self.song.parts.first?.id; self.pane = .steps; then?() } }
    static func blank(_ s: inout Song) {
        guard let i = s.sections.indices.first else { return }; s.sections[i].name = "Pattern 1"; s.sections[i].bars = 1; s.arrangement = [SectionUse(section: s.sections[i].id, at: 0, row: 0)]
        let t = Track(name: "Drums", kind: .drums, color: 0, sound: Sound(preset: "808 Kit"), effects: Library.preset("808 Kit").effects.map { EffectSlot($0.type, $0.params) }, volume: -6); s.tracks.insert(t, at: 0); s.sections[i].parts[t.id] = emptyRows([(36, "Kick"), (39, "Clap"), (42, "Hat"), (38, "Snare")], &s)
    }
    private static func emptyRows(_ d: [(Int, String)], _ s: inout Song) -> Part { Part(lanes: d.map { p, n in let r = Rhythm(name: n, length: s.barLength, grid: 0.25); s.rhythms.append(r); return Lane(name: n, steps: [NoteStep([p])], rhythm: r.id, articulation: Articulation(.ring), follow: .off) }, feel: "straight") }

    // MARK: Patterns

    var patternColor: Int { section?.color ?? 0 }
    private var freeName: String { let used = Set(song.sections.map(\.name)); var k = song.sections.count + 1; while used.contains("Pattern \(k)") { k += 1 }; return "Pattern \(k)" }
    /// A fresh pattern keeps the channels, so there's something to click straight away. A copy keeps everything.
    func newPattern(copy: Bool = false) {
        var n = SongSection(name: freeName, bars: section?.bars ?? 1, color: song.sections.count); if copy, let c = section { n = c; n.id = newID(); n.name = freeName; n.color = song.sections.count }
        let old = section; edit(label: copy ? "Duplicate Pattern" : "New Pattern") { s in
            if !copy, let old { for (t, p) in old.parts where s.track(t)?.kind == .drums { var q = Part(feel: p.feel); q.lanes = p.lanes.map { l in var x = l; let r = Rhythm(name: l.name, length: s.barLength, grid: s.rhythm(l.rhythm)?.grid ?? 0.25); s.rhythms.append(r); x.id = newID(); x.rhythm = r.id; x.muted = false; x.tweaks = [:]; return x }; n.parts[t] = q } }
            s.pin(); s.sections.append(n)
        }
        open(pattern: n.id)
    }
    func open(pattern id: ID) { stopQuietlyIfRecording(); loose(id); picked = []; pasteAt = nil; clipID = nil; review = nil; if loopSection || !playing { reload() } }
    private func stopQuietlyIfRecording() { if recording != nil || build != nil { stop() } }
    func rename(pattern id: ID, _ n: String) { let n = n.trimmingCharacters(in: .whitespaces); guard !n.isEmpty else { return }; edit(label: "Rename Pattern") { s in if let i = s.sectionIndex(id) { s.sections[i].name = n } } }
    func delete(pattern id: ID) {
        guard song.sections.count > 1 else { notice = "A song needs at least one pattern."; return }
        edit(label: "Delete Pattern") { s in s.pin(); s.sections.removeAll { $0.id == id }; s.arrangement.removeAll { $0.section == id } }; if sectionID == nil || song.section(sectionID!) == nil || song.sections.contains(where: { $0.id == sectionID }) == false { open(pattern: song.sections[0].id) }
    }
    func color(pattern id: ID, _ c: Int) { edit(label: "Change Color") { s in if let i = s.sectionIndex(id) { s.sections[i].color = c } } }

    // MARK: Playlist

    /// The lowest row with nothing in the way.
    func freeRow(_ a: Double, _ b: Double, from r: Int = 0) -> Int { var r = r; let p = song.placed; while p.contains(where: { ($0.use.row ?? 0) == r && $0.start < b - 0.01 && $0.end > a + 0.01 }) { r += 1 }; return r }
    @discardableResult func place(pattern id: ID, at: Double, row: Int, key: String? = nil) -> ID? {
        guard song.section(id) != nil else { return nil }; let u = SectionUse(section: id, at: max(0, at), row: max(0, row)); edit(key, label: "Place Pattern") { $0.pin(); $0.arrangement.append(u) }; useID = u.id; return u.id
    }
    func change(blocks ids: Set<ID>, _ key: String? = nil, label: String, _ f: (inout SectionUse) -> Void) { edit(key, label: label) { s in s.pin(); for i in s.arrangement.indices where ids.contains(s.arrangement[i].id) { f(&s.arrangement[i]) } } }
    func remove(blocks ids: Set<ID>) { guard !ids.isEmpty else { return }; edit(label: ids.count == 1 ? "Remove Block" : "Remove Blocks") { $0.pin(); $0.arrangement.removeAll { ids.contains($0.id) } } }
    /// Copies blocks, by default right after themselves.
    func duplicate(blocks ids: Set<ID>, by dt: Double? = nil, rows: Int = 0, key: String? = nil) -> Set<ID> {
        let p = song.placed.filter { ids.contains($0.use.id) }; guard let a = p.map(\.start).min(), let b = p.map(\.end).max() else { return [] }; let step = dt ?? b - a
        let new = p.map { q -> SectionUse in var u = q.use; u.id = newID(); u.at = q.start + step; u.row = (u.row ?? 0) + rows; return u }; edit(key, label: "Duplicate") { $0.pin(); $0.arrangement += new }; return Set(new.map(\.id))
    }
    /// Gives one block a pattern of its own, so changing it leaves the others alone.
    func makeUnique(_ use: ID) {
        guard let u = song.arrangement.first(where: { $0.id == use }), var s = song.effective(u) else { return }; s.id = newID(); s.name = freeName; s.color = song.sections.count
        edit(label: "Make Unique") { d in d.pin(); d.sections.append(s); if let i = d.arrangement.firstIndex(where: { $0.id == use }) { var v = Variation(); v.transpose = u.variation.transpose; d.arrangement[i].section = s.id; d.arrangement[i].variation = v } }; select(use: use)
    }

    // MARK: Channels

    func addDrumRow(_ pitch: Int, _ name: String) {
        if track?.kind != .drums || track?.sound?.sampler != nil { if let t = song.parts.first(where: { $0.kind == .drums && $0.sound?.sampler == nil }) { trackID = t.id } else { addTrack(.drums, preset: "808 Kit"); editTrack { $0.name = "Drums" } } }
        if part?.lanes.contains(where: { $0.steps.first?.notes.first?.pitch == pitch }) != true { addDrum(pitch, name) }; laneID = part?.lanes.last?.id; pane = .steps
    }
    func addSound(_ p: Preset) {
        if p.isDrums { addTrack(.drums, preset: p.name); edit("addkit") { s in if let t = trackID, let i = s.sectionIndex(sectionID ?? "") { s.sections[i].parts[t] = AppModel.emptyRows([(36, "Kick"), (38, "Snare"), (42, "Hat"), (46, "Open hat")], &s) } }; pane = .steps } else { addTrack(.instrument, preset: p.name); pane = .roll }
    }
    /// Gives a drum channel its usual rows in a pattern where it had none.
    func startRows(_ t: ID) {
        guard let id = sectionID else { return }; let known = song.sections.lazy.compactMap { $0.parts[t]?.lanes }.first { !$0.isEmpty }?.compactMap { l in l.steps.first?.notes.first.map { ($0.pitch, l.name) } }, one = song.track(t)?.sound?.sampler != nil
        let d = known ?? (one ? [(60, song.track(t)?.name ?? "")] : [(36, "Kick"), (39, "Clap"), (42, "Hat"), (38, "Snare")]); edit(label: "Add Steps") { s in if let i = s.sectionIndex(id) { let feel = s.sections[i].parts[t]?.feel; var p = AppModel.emptyRows(d, &s); p.feel = feel ?? "straight"; s.sections[i].parts[t] = p } }
    }
    /// A sound file becomes a row of steps, played from start to end each time.
    func addSample(_ url: URL) {
        guard let folder = store?.audio else { return }
        do {
            let r = try AudioFiles.read(url), id = newID(), cut = r.channels.map { Array($0.prefix(Int(60 * engineRate))) }; try AudioFiles.write(cut, to: folder.appendingPathComponent(id + ".wav")); engine.store.insert(id, cut)
            let name = url.deletingPathExtension().lastPathComponent, t = Track(name: String(name.prefix(40)), kind: .drums, color: song.tracks.count % 10, sound: Sound(preset: "Your audio", params: ["oneShot": 1], sampler: SamplerSource(file: id)), volume: -6), sid = sectionID
            edit(label: "Add \(name)") { s in s.files.append(AudioFile(id: id, name: name, seconds: Double(cut[0].count) / engineRate, channels: cut.count)); s.tracks.insert(t, at: s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count); if let i = s.sectionIndex(sid ?? "") { s.sections[i].parts[t.id] = AppModel.emptyRows([(60, t.name)], &s) } }
            trackID = t.id; pane = .steps
        } catch { notice = "Couldn't use \(url.lastPathComponent): \(error.localizedDescription)" }
    }
    func samplePanel() { let p = NSOpenPanel(); p.allowedContentTypes = [.audio]; p.allowsMultipleSelection = true; p.message = "Choose sounds to add as channels"; if p.runModal() == .OK { p.urls.forEach(addSample) } }
    /// Turns a row of steps into notes, so a sample can be played at any pitch.
    func playOnKeys(_ id: ID) { edit(label: "Play on Keys") { s in if let i = s.trackIndex(id) { s.tracks[i].kind = .instrument; s.tracks[i].sound?.params["oneShot"] = nil }; for k in s.sections.indices { if var p = s.sections[k].parts[id] { for l in p.lanes.indices { p.lanes[l].articulation = Articulation(.legato) }; s.sections[k].parts[id] = p } } }; trackID = id; pane = .roll }

    /// One swing for everything in the pattern.
    var swing: Double { section?.parts.values.compactMap { song.feel($0.feel)?.swing }.max() ?? 50 }
    func setSwing(_ v: Double) {
        guard let id = sectionID else { return }; let v = v < 50.5 ? 50 : v
        edit("swing", label: "Change Swing") { s in guard let i = s.sectionIndex(id) else { return }; var made: [ID: ID] = [:]
            for t in s.sections[i].parts.keys.sorted() { let old = s.sections[i].parts[t]?.feel ?? "straight"; if made[old] == nil { var f = s.feel(old) ?? FeelLibrary.all[0]; f.swing = v; if FeelLibrary.all.contains(where: { $0.id == f.id }) || s.sections.contains(where: { $0.id != id && $0.parts.values.contains { $0.feel == old } }) { f.id = newID(); f.name = "Pattern feel"; s.feels.append(f) } else if let k = s.feels.firstIndex(where: { $0.id == f.id }) { s.feels[k] = f }; made[old] = f.id }; s.sections[i].parts[t]?.feel = made[old] } }
    }
}

/// Plays a sound from the browser without touching the song.
@MainActor final class Preview {
    static let shared = Preview(); private var player: AVAudioPlayer?, job: Task<Void, Never>?
    private var silent: Bool { ProcessInfo.processInfo.environment["COMPOSR_SILENT"] != nil }
    func stop() { job?.cancel(); player?.stop(); player = nil }
    func play(_ u: URL) { stop(); guard !silent, let p = try? AVAudioPlayer(contentsOf: u) else { return }; p.volume = 0.8; p.play(); player = p }
    func play(_ p: Preset) {
        stop(); guard !silent else { return }
        job = Task {
            let d = await Task.detached { () -> Data? in
                var s = Song(name: "p", tempo: 120, key: Key(0, .minor)); let t = Track(id: "t", name: "t", kind: p.isDrums ? .drums : .instrument, sound: Sound(preset: p.name), effects: p.effects.map { EffectSlot($0.type, $0.params) }, volume: -4); s.tracks = [t, Track(id: Song.masterID, name: "M", kind: .master)]
                var x = SongSection(id: "s", name: "s", bars: 1); func hit(_ n: Int, _ at: Double, _ l: Double) -> Lane { let r = Rhythm(name: "\(n)\(at)", length: 4, hits: [Hit(at, velocity: 0.85, length: l, exact: true)]); s.rhythms.append(r); return Lane(steps: [NoteStep([n])], rhythm: r.id, articulation: Articulation(.played), follow: .off) }
                x.parts["t"] = Part(lanes: p.isDrums ? [hit(36, 0, 0.5), hit(38, 1, 0.5), hit(42, 0.5, 0.25), hit(42, 1.5, 0.25)] : [hit(p.center, 0, 1.6), hit(p.center + 7, 0.5, 1.1)]); s.sections = [x]; s.arrangement = [SectionUse(section: "s")]
                let a = Exporter.render(s, store: AudioStore(), tail: 1).map { Array($0.prefix(Int(2.2 * engineRate))) }, f = FileManager.default.temporaryDirectory.appendingPathComponent("composr-preview-\(newID()).wav"); defer { try? FileManager.default.removeItem(at: f) }
                try? AudioFiles.write(a, to: f, format: .wav16); return try? Data(contentsOf: f)
            }.value
            guard !Task.isCancelled, let d, let q = try? AVAudioPlayer(data: d) else { return }; q.volume = 0.8; q.play(); player = q
        }
    }
}
extension AppModel {
    /// How finely the drums' steps divide the bar. Steps that already hold something stay where they are.
    func setGrid(_ g: Double) { guard let id = sectionID else { return }; edit(label: "Change Steps") { s in guard let i = s.sectionIndex(id) else { return }; for t in s.parts where t.kind == .drums { guard var p = s.sections[i].parts[t.id] else { continue }; for k in p.lanes.indices { if var r = s.rhythm(p.lanes[k].rhythm) { r.id = newID(); r.grid = g; s.rhythms.append(r); p.lanes[k].rhythm = r.id } }; s.sections[i].parts[t.id] = p } } }
    func clearPattern() { guard let id = sectionID else { return }; edit(label: "Clear Pattern") { s in guard let i = s.sectionIndex(id) else { return }; for (t, var p) in s.sections[i].parts { if s.track(t)?.kind == .drums { for k in p.lanes.indices { let r = Rhythm(name: p.lanes[k].name, length: s.barLength, grid: s.rhythm(p.lanes[k].rhythm)?.grid ?? 0.25); s.rhythms.append(r); p.lanes[k].rhythm = r.id }; p.automation = [] } else { p = Part(feel: p.feel) }; s.sections[i].parts[t] = p.isEmpty ? nil : p } } }
}
