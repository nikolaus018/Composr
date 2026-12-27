import AVFoundation
import AppKit
import ComposrCore
import ComposrEngine

/// Patterns, where they sit in the playlist, and the channels inside them.
extension AppModel {
    /// The two editors under the playlist.
    enum Pane: String, CaseIterable {
        case steps = "Steps"
        case roll = "Piano Roll"
    }

    /// A new song has four empty drum rows and nothing else. Nothing is ever played for you.
    func newSong(named n: String? = nil, _ then: (() -> Void)? = nil) {
        create(Starter.all[0], named: n) {
            self.edit {
                AppModel.blank(&$0)
                if AppModel.tracksOn { $0 = $0.asNewTracks() }
            }
            self.loopSection = !self.song.isTracked
            self.trackID = self.song.parts.first?.id
            self.pane = .steps
            then?()
        }
    }
    static func blank(_ s: inout Song) {
        guard let i = s.sections.indices.first else { return }
        s.sections[i].name = "Pattern 1"
        s.sections[i].bars = 1
        s.arrangement = [SectionUse(section: s.sections[i].id, at: 0, row: 0)]
        let t = Track(
            name: "Drums", kind: .drums, color: 0, sound: Sound(preset: "808 Kit"),
            effects: Library.preset("808 Kit").effects.map { EffectSlot($0.type, $0.params) }, volume: -6)
        s.tracks.insert(t, at: 0)
        s.sections[i].parts[t.id] = emptyRows([(36, "Kick"), (38, "Snare"), (39, "Clap"), (42, "Hat")], &s)
    }
    private static func emptyRows(_ d: [(Int, String)], _ s: inout Song) -> Part {
        Part(
            lanes: d.map { p, n in
                let r = Rhythm(name: n, length: s.barLength, grid: 0.25)
                s.rhythms.append(r)
                return Lane(name: n, steps: [NoteStep([p])], rhythm: r.id, articulation: Articulation(.ring), follow: .off)
            }, feel: "straight")
    }

    // MARK: Patterns

    private var freeName: String {
        let used = Set(song.sections.map(\.name))
        var k = song.sections.count + 1
        while used.contains("Pattern \(k)") { k += 1 }
        return "Pattern \(k)"
    }
    /// A fresh pattern keeps the channels, so there's something to click straight away. A copy keeps everything.
    func newPattern(copy: Bool = false) {
        var n = SongSection(name: freeName, bars: section?.bars ?? 1, color: song.sections.count)
        if copy, let c = section {
            n = c
            n.id = newID()
            n.name = freeName
            n.color = song.sections.count
        }
        let old = section
        edit(label: copy ? "Duplicate Pattern" : "New Pattern") { s in
            // A pattern for the voice is just that: no empty drum rows.
            if !copy, self.track?.kind != .audio, let old {
                for (t, p) in old.parts where s.track(t)?.kind == .drums {
                    var q = Part(feel: p.feel)
                    q.lanes = p.lanes.map { l in
                        var x = l
                        let r = Rhythm(name: l.name, length: s.barLength, grid: s.rhythm(l.rhythm)?.grid ?? 0.25)
                        s.rhythms.append(r)
                        x.id = newID()
                        x.rhythm = r.id
                        x.muted = false
                        x.tweaks = [:]
                        return x
                    }
                    n.parts[t] = q
                }
            }
            s.pin()
            s.sections.append(n)
        }
        open(pattern: n.id)
    }
    /// An empty pattern for singing, with a voice ready in it. It goes into the playlist where you start to sing, and grows with what you sing.
    func newVocalPattern() {
        asOne("New Vocal Pattern") {
            if track.map(song.isVoice) != true { if let v = song.parts.first(where: song.isVoice) { trackID = v.id } else { addVoice() } }
            let used = Set(song.sections.map { $0.name.lowercased() })
            var n = "Vocals"
            var k = 2
            while used.contains(n.lowercased()) {
                n = "Vocals \(k)"
                k += 1
            }
            let x = SongSection(name: n, bars: 8, color: song.sections.count)
            edit {
                $0.pin()
                $0.sections.append(x)
            }
            open(pattern: x.id)
        }
        pane = .steps
        tab = .notes
    }
    func open(pattern id: ID) {
        stopQuietlyIfRecording()
        let was = sectionID
        if was != id { patternHome = 0 }
        loose(id)
        chooseVoice(from: was)
        picked = []
        pasteAt = nil
        clipID = nil
        review = nil
        overlap = nil
        // Not in the playlist, so in Song mode Play would leave it out. Voices are the exception: they're sung over the song.
        if !loopSection, !playing, !cycling, !song.arrangement.contains(where: { $0.section == id }), !voiceOnly {
            loopSection = true
            reload(jump: 0)
        } else if loopSection || !playing {
            reload()
        }
    }
    private func stopQuietlyIfRecording() { if recording != nil { stop() } }
    func rename(pattern id: ID, _ n: String) {
        let n = n.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        edit(label: "Rename Pattern") { s in if let i = s.sectionIndex(id) { s.sections[i].name = n } }
    }
    func delete(pattern id: ID) {
        guard song.sections.count > 1 else {
            notice = "A song needs at least one pattern."
            return
        }
        edit(label: "Delete Pattern") { s in
            s.pin()
            s.sections.removeAll { $0.id == id }
            s.arrangement.removeAll { $0.section == id }
        }
        if sectionID == nil || song.section(sectionID!) == nil || song.sections.contains(where: { $0.id == sectionID }) == false {
            open(pattern: song.sections[0].id)
        }
    }
    func color(pattern id: ID, _ c: Int) { edit(label: "Change Color") { s in if let i = s.sectionIndex(id) { s.sections[i].color = c } } }

    /// Moves a take to a voice of its own, so it's heard together with what it covered.
    func separate(_ take: ID, of clip: ID) {
        guard let t = trackID, let x = sectionID else { return }
        var made: ID?
        edit(label: "Move Take to Its Own Track") { made = $0.layer(take: take, of: clip, on: t, in: x) }
        if let made, let n = song.track(made)?.name {
            pane = .steps
            notice = "That take is on \(n) now, with a level, pan and effects of its own."
        }
    }

    /// The other voices a recording could become a take of: those singing over the same stretch of this pattern.
    func joinTargets(_ clip: ID) -> [Track] {
        if isTracked {
            guard let u = useID, let p = song.region(u) else { return [] }
            return song.parts.filter { w in
                w.id != trackID && w.kind == .audio
                    && song.regions(on: w.id).contains { $0.start < p.end - 0.01 && $0.end > p.start + 0.01 }
            }
        }
        guard let t = trackID, let x = section, let own = x.parts[t]?.clips.first(where: { $0.id == clip }) else { return [] }
        return song.tracks.filter { w in
            w.id != t && x.parts[w.id]?.clips.contains { $0.start < own.start + own.length && own.start < $0.start + $0.length } == true
        }
    }
    func join(_ clip: ID, into w: ID) {
        guard let t = trackID, let x = sectionID, let n = song.track(w)?.name else { return }
        var done = false
        edit(label: "Move Into \(n)") { done = $0.join(clip: clip, of: t, into: w, in: x) }
        if done {
            trackID = w
            clipID = nil
        }
    }

    // MARK: Playlist

    /// The lowest row with nothing in the way.
    func freeRow(_ a: Double, _ b: Double, from r: Int = 0) -> Int {
        var r = r
        let p = song.placed
        while p.contains(where: { ($0.use.row ?? 0) == r && $0.start < b - 0.01 && $0.end > a + 0.01 }) { r += 1 }
        return r
    }
    @discardableResult func place(pattern id: ID, at: Double, row: Int, key: String? = nil) -> ID? {
        guard song.section(id) != nil else { return nil }
        let u = SectionUse(section: id, at: max(0, at), row: max(0, row))
        edit(key, label: "Place Pattern") {
            $0.pin()
            $0.arrangement.append(u)
        }
        useID = u.id
        return u.id
    }
    func change(blocks ids: Set<ID>, _ key: String? = nil, label: String, _ f: (inout SectionUse) -> Void) {
        edit(key, label: label) { s in
            s.pin()
            for i in s.arrangement.indices where ids.contains(s.arrangement[i].id) { f(&s.arrangement[i]) }
        }
    }
    func remove(blocks ids: Set<ID>) {
        guard !ids.isEmpty else { return }
        edit(label: ids.count == 1 ? "Delete Block" : "Delete Blocks") {
            $0.pin()
            $0.arrangement.removeAll { ids.contains($0.id) }
        }
    }
    /// Copies blocks, by default right after themselves.
    func duplicate(blocks ids: Set<ID>, by dt: Double? = nil, rows: Int = 0, key: String? = nil) -> Set<ID> {
        let p = song.placed.filter { ids.contains($0.use.id) }
        guard let a = p.map(\.start).min(), let b = p.map(\.end).max() else { return [] }
        let step = dt ?? b - a
        let new = p.map { q -> SectionUse in
            var u = q.use
            u.id = newID()
            u.at = q.start + step
            u.row = (u.row ?? 0) + rows
            return u
        }
        edit(key, label: "Duplicate") {
            $0.pin()
            $0.arrangement += new
        }
        return Set(new.map(\.id))
    }
    /// Gives one block a pattern of its own, so changing it leaves the others alone.
    func makeUnique(_ use: ID) {
        guard let u = song.arrangement.first(where: { $0.id == use }), var s = song.effective(u) else { return }
        s.id = newID()
        s.name = freeName
        s.color = song.sections.count
        edit(label: "Make Unique") { d in
            d.pin()
            d.sections.append(s)
            if let i = d.arrangement.firstIndex(where: { $0.id == use }) {
                var v = Variation()
                v.transpose = u.variation.transpose
                d.arrangement[i].section = s.id
                d.arrangement[i].variation = v
            }
        }
        select(use: use)
    }

    /// Cuts the selected blocks where the playhead is, or with nothing selected every block it's in. In the audio editor it cuts the recording.
    func splitAtPlayhead() {
        if isTracked, !(surface is ClipCanvas) { return splitRegions(at: engine.beat()) }
        if let c = surface as? ClipCanvas {
            if let b = local(self), c.split(at: b) { return }
            NSSound.beep()
            return
        }
        let b = (songBeat * 4).rounded() / 4
        let all = song.placed.filter { b > $0.start + 0.01 && b < $0.end - 0.01 }
        let mine = all.filter { playlist?.picked.contains($0.use.id) == true }
        split(mine.isEmpty ? all.map(\.use.id) : mine.map(\.use.id), at: b)
    }
    func pullFront(_ id: ID, to b: Double, _ key: String? = nil) { edit(key, label: "Trim Block") { $0.pullFront(of: id, to: b) } }
    func split(_ ids: [ID], at b: Double) {
        guard !ids.isEmpty else {
            NSSound.beep()
            return
        }
        edit(label: ids.count == 1 ? "Split Block" : "Split Blocks") { s in for i in ids { s.split(block: i, at: b) } }
    }

    // MARK: Copying rows

    /// What one row plays: the steps of a drum, or everything on another channel.
    enum RowClip {
        case steps(Rhythm)
        case part(Part, TrackKind)
    }
    func copyRow() -> Bool {
        guard let t = track, let p = part else { return false }
        if t.kind == .drums {
            guard let r = rhythm, !r.hits.isEmpty else { return false }
            rowClip = .steps(r)
        } else {
            guard !p.isEmpty else { return false }
            rowClip = .part(p, t.kind)
        }
        return true
    }
    func pasteRow() -> Bool {
        guard let c = rowClip, let t = track else { return false }
        let len = sectionLength
        switch c {
        case .steps(let r):
            guard t.kind == .drums else {
                notice = "Steps go onto a drum. Choose one first."
                return true
            }
            if lane == nil { startRows(t.id) }
            guard let l = lane?.id else { return true }
            endStep()
            editDrum(l) { q in
                q.grid = r.grid
                q.hits = NoteEdit.repeated(r, to: len).hits.filter { $0.time < len - 0.001 }
            }
        case .part(let p, let k):
            guard t.kind == k else {
                notice = k == .audio ? "A recording goes onto a voice or audio track." : "Notes go onto an instrument. Choose one first."
                return true
            }
            editPart(label: "Paste") { q, s in
                var n = p
                for i in n.lanes.indices {
                    n.lanes[i].id = newID()
                    if var r = s.rhythm(n.lanes[i].rhythm) ?? self.rowRhythms[n.lanes[i].rhythm] {
                        r.id = newID()
                        s.rhythms.append(r)
                        n.lanes[i].rhythm = r.id
                    }
                }
                for i in n.clips.indices { n.clips[i].id = newID() }
                q = n
            }
        }
        return true
    }
    func clearRow() {
        guard let t = track else { return }
        if t.kind == .drums {
            if let l = lane?.id {
                endStep()
                editDrum(l) { $0.hits = [] }
            }
        } else {
            editPart(label: "Cut") { p, _ in
                p.lanes = []
                p.clips = []
            }
        }
    }

    // MARK: Channels

    /// Solo for a whole channel, or for one drum of a kit.
    func solo(_ t: ID, pad: Int? = nil) {
        editTrack(t, label: "Solo") { x in
            guard let pad else {
                x.solo.toggle()
                x.soloPads = nil
                return
            }
            var p = x.solo ? x.soloPads ?? [] : []
            p.formSymmetricDifference([pad])
            x.soloPads = p.isEmpty ? nil : p
            x.solo = !p.isEmpty
        }
    }
    func isSoloed(_ t: Track, pad: Int? = nil) -> Bool { t.solo && (pad == nil || t.soloPads == nil || t.soloPads!.contains(pad!)) }
    func addDrumRow(_ pitch: Int, _ name: String) {
        asOne("Add \(name)") {
            if track?.kind != .drums || track?.sound?.sampler != nil {
                if let t = song.parts.first(where: { $0.kind == .drums && $0.sound?.sampler == nil }) {
                    trackID = t.id
                } else {
                    addTrack(.drums, preset: "808 Kit")
                    editTrack { $0.name = "Drums" }
                }
            }
            if part?.lanes.contains(where: { $0.steps.first?.notes.first?.pitch == pitch }) != true { addDrum(pitch, name) }
            laneID = part?.lanes.last?.id
            pane = .steps
        }
    }
    /// What a double-click in the browser does. Trying kits over a beat changes its kit, and an instrument without notes becomes the new sound. Everything else is a new channel.
    func use(sound p: Preset) {
        if p.isDrums,
            let t = isDrums && track?.sound?.sampler == nil
                ? track : song.parts.first(where: { $0.kind == .drums && $0.sound?.sampler == nil })
        {
            swap(t.id, p)
        } else if !p.isDrums, let t = track, t.kind == .instrument, t.sound?.sampler == nil,
            !song.sections.contains(where: { $0.parts[t.id]?.lanes.contains { !$0.steps.isEmpty } == true })
        {
            swap(t.id, p)
        } else {
            addSound(p)
        }
    }
    func swap(_ id: ID, _ p: Preset) {
        trackID = id
        let was = track?.name ?? ""
        choose(p)
        notice = was == track?.name ? "\(was) now plays \(p.name)." : nil
        pane = p.isDrums ? .steps : .roll
    }
    func addSound(_ p: Preset) {
        if song.isTracked { return addTrack(sound: p) }
        asOne("Add \(p.name)") {
            if p.isDrums {
                addTrack(.drums, preset: p.name)
                edit("addkit") { s in
                    if let t = trackID, let i = s.sectionIndex(sectionID ?? "") {
                        s.sections[i].parts[t] = AppModel.emptyRows([(36, "Kick"), (38, "Snare"), (42, "Hat"), (46, "Open hat")], &s)
                    }
                }
                pane = .steps
            } else {
                addTrack(.instrument, preset: p.name)
                pane = .roll
            }
        }
    }
    /// Gives a drum channel its usual rows in a pattern where it had none.
    func startRows(_ t: ID) {
        guard let id = sectionID else { return }
        let known = song.sections.lazy.compactMap { $0.parts[t]?.lanes }.first { !$0.isEmpty }?.compactMap { l in
            l.steps.first?.notes.first.map { ($0.pitch, l.name) }
        }
        let one = song.track(t)?.sound?.sampler != nil
        let d = known ?? (one ? [(60, song.track(t)?.name ?? "")] : [(36, "Kick"), (38, "Snare"), (39, "Clap"), (42, "Hat")])
        edit(label: "Add Steps") { s in
            if let i = s.sectionIndex(id) {
                let feel = s.sections[i].parts[t]?.feel
                var p = AppModel.emptyRows(d, &s)
                p.feel = feel ?? "straight"
                s.sections[i].parts[t] = p
            }
        }
    }
    /// A sound file becomes a row of steps, played from start to end each time.
    func addSample(_ url: URL) {
        guard let folder = store?.audio else { return }
        do {
            let r = try AudioFiles.read(url)
            let id = newID()
            let cut = r.channels.map { Array($0.prefix(Int(60 * engineRate))) }
            try AudioFiles.write(cut, to: folder.appendingPathComponent(id + ".wav"))
            engine.store.insert(id, cut)
            let name = url.deletingPathExtension().lastPathComponent
            let t = Track(
                name: String(name.prefix(40)), kind: .drums, color: song.tracks.count % 10,
                sound: Sound(preset: "Your audio", params: ["oneShot": 1], sampler: SamplerSource(file: id)), volume: -6)
            let sid = sectionID
            edit(label: "Add \(name)") { s in
                s.files.append(AudioFile(id: id, name: name, seconds: Double(cut[0].count) / engineRate, channels: cut.count))
                s.tracks.insert(t, at: s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count)
                if !s.isTracked, let i = s.sectionIndex(sid ?? "") { s.sections[i].parts[t.id] = AppModel.emptyRows([(60, t.name)], &s) }
            }
            trackID = t.id
            pane = .steps
        } catch { notice = "Couldn't use \(url.lastPathComponent): \(error.localizedDescription)" }
    }
    func samplePanel() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.allowsMultipleSelection = true
        p.message = "Choose sounds to add as tracks"
        if p.runModal() == .OK { p.urls.forEach(addSample) }
    }
    /// Turns a row of steps into notes, so a sample can be played at any pitch. The note it sounds at is found by listening, so it's in tune with everything else.
    func playOnKeys(_ id: ID) {
        let m = song.track(id)?.sound?.sampler
        let note = m.flatMap {
            $0.root == 60 && $0.slices.isEmpty ? engine.store.channels($0.file).flatMap { VoiceAnalysis.root($0[0]) } : nil
        }
        let root = note.map { min(120, max(12, Int($0.rounded()))) }
        edit(label: "Play on Keys") { s in
            if let i = s.trackIndex(id) {
                s.tracks[i].kind = .instrument
                s.tracks[i].sound?.params["oneShot"] = nil
                // Low sounds are basses: one note at a time, so they never pile up.
                if let note, let root {
                    s.tracks[i].sound?.sampler?.root = root
                    s.tracks[i].sound?.params["tune"] = ((Double(root) - note) * 100).rounded() / 100
                    if root < 46 {
                        s.tracks[i].sound?.params["mono"] = 1
                        s.tracks[i].sound?.params["ampR"] = 0.09
                    }
                }
            }
            for k in s.sections.indices {
                if var p = s.sections[k].parts[id] {
                    for l in p.lanes.indices {
                        p.lanes[l].articulation = Articulation(.legato)
                        if let root {
                            for q in p.lanes[l].steps.indices {
                                for n in p.lanes[l].steps[q].notes.indices where p.lanes[l].steps[q].notes[n].pitch == 60 {
                                    p.lanes[l].steps[q].notes[n].pitch = root
                                }
                            }
                        }
                    }
                    s.sections[k].parts[id] = p
                }
            }
        }
        trackID = id
        pane = .roll
        octave = homeOctave
    }

    /// One swing for everything in the pattern.
    var swing: Double { section?.parts.values.compactMap { song.feel($0.feel)?.swing }.max() ?? 50 }
    func setSwing(_ v: Double) {
        guard let id = sectionID else { return }
        edit("swing", label: "Change Swing") { $0.setSwing(v < 50.5 ? 50 : v, section: id) }
    }
}

/// Plays a sound from the browser without touching the song. Whatever it plays can be stopped at any moment.
@MainActor @Observable final class Preview {
    static let shared = Preview()
    /// The last sound clicked: a sound's name, or the path of a file or kit.
    private(set) var what: String?
    private(set) var playing = false
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var job: Task<Void, Never>?
    private var silent: Bool { ProcessInfo.processInfo.environment["COMPOSR_SILENT"] != nil }
    var name: String {
        what.map {
            $0.hasPrefix("/")
                ? (SampleFile.types.contains(($0 as NSString).pathExtension.lowercased())
                    ? (($0 as NSString).lastPathComponent as NSString).deletingPathExtension : ($0 as NSString).lastPathComponent) : $0
        } ?? ""
    }
    /// How far it is and how long it lasts, in seconds.
    var time: (now: Double, all: Double) { player.map { ($0.currentTime, $0.duration) } ?? (0, 0) }
    func stop() {
        job?.cancel()
        job = nil
        player?.stop()
        player = nil
        if playing { playing = false }
        if sounding { sounding = false }
    }
    func close() {
        stop()
        what = nil
    }
    func toggle() { playing ? stop() : what.map(play) }
    func play(_ x: String) {
        stop()
        what = x
        if x.hasPrefix(AppModel.mine), let s = Shelf.now.sounds?[String(x.dropFirst(AppModel.mine.count))] {
            play(Library.preset(s.sound.preset), s)
            return
        }
        if Library.exists(x) {
            play(Library.preset(x))
            return
        }
        let u = URL(fileURLWithPath: x)
        if Folders.isSong(u) {
            play(song: u)
            return
        }
        // A kit is heard as a few hits in a row.
        if let k = SampleKit(u) {
            playing = true
            job = Task {
                for q in [36, 38, 42, 42] {
                    guard !Task.isCancelled else { return }
                    guard let f = k.pads[q] ?? k.pads[39], let p = try? AVAudioPlayer(contentsOf: f) else { continue }
                    start(p, 0.8 * pow(10, SampleKit.level(q) / 20))
                    try? await Task.sleep(for: .milliseconds(q == 38 ? 380 : 260))
                }
                await finish()
            }
        } else if let p = try? AVAudioPlayer(contentsOf: u) {
            playing = true
            start(p, 0.8)
            job = Task { await finish() }
        } else {
            what = nil
        }
    }
    /// Something is coming out of the speakers. A song has to be put together first.
    private(set) var sounding = false
    @ObservationIgnored private var rendered: [(key: String, data: Data)] = []
    /// About twenty seconds from where most of a song plays at once.
    private func play(song u: URL) {
        playing = true
        let k = u.path + "\(SongInfo.date(u).timeIntervalSince1970)"
        let had = rendered.first { $0.key == k }?.data
        job = Task {
            let d: Data? =
                if let had { had } else {
                    await Task.detached { () -> Data? in
                        guard
                            var s = (try? Data(contentsOf: u.appendingPathComponent("song.json"))).flatMap({
                                try? JSONDecoder().decode(Song.self, from: $0)
                            })
                        else { return nil }
                        let long = 20 * s.tempo / 60
                        let a = s.fullest(long)
                        s = s.excerpt(a, a + long)
                        guard !s.arrangement.isEmpty else { return nil }
                        let x = Exporter.render(s, store: AudioStore(folder: u.appendingPathComponent("audio")), tail: 1)
                        let f = FileManager.default.temporaryDirectory.appendingPathComponent("composr-song-\(newID()).wav")
                        defer { try? FileManager.default.removeItem(at: f) }
                        guard x[0].contains(where: { abs($0) > 0.0005 }) else { return nil }
                        try? AudioFiles.write(x, to: f, format: .wav16)
                        return try? Data(contentsOf: f)
                    }.value
                }
            guard !Task.isCancelled else { return }
            guard let d, let q = try? AVAudioPlayer(data: d) else {
                close()
                AppModel.shared?.notice = "There's nothing to hear in \u{201C}\(u.deletingPathExtension().lastPathComponent)\u{201D} yet."
                return
            }
            if had == nil { rendered = Array((rendered + [(k, d)]).suffix(6)) }
            start(q, 0.9)
            await finish()
            if !Task.isCancelled { what = nil }
        }
    }
    private func start(_ p: AVAudioPlayer, _ v: Double) {
        p.volume = silent ? 0 : Float(v)
        p.currentDevice = AppModel.shared?.audio.output
        p.play()
        player = p
        sounding = true
    }
    private func finish() async {
        while !Task.isCancelled, player?.isPlaying == true { try? await Task.sleep(for: .milliseconds(80)) }
        if !Task.isCancelled { stop() }
    }
    private func play(_ p: Preset, _ mine: SavedSound? = nil) {
        playing = true
        job = Task {
            let d = await Task.detached { () -> Data? in
                var s = Song(name: "p", tempo: 120, key: Key(0, .minor))
                var t = Track(
                    id: "t", name: "t", kind: p.isDrums ? .drums : .instrument, sound: Sound(preset: p.name),
                    effects: p.effects.map { EffectSlot($0.type, $0.params) }, volume: -4)
                mine?.apply(to: &t)
                s.tracks = [t, Track(id: Song.masterID, name: "M", kind: .master)]
                var x = SongSection(id: "s", name: "s", bars: 1)
                func hit(_ n: Int, _ at: Double, _ l: Double) -> Lane {
                    let r = Rhythm(name: "\(n)\(at)", length: 4, hits: [Hit(at, velocity: 0.85, length: l, exact: true)])
                    s.rhythms.append(r)
                    return Lane(steps: [NoteStep([n])], rhythm: r.id, articulation: Articulation(.played), follow: .off)
                }
                x.parts["t"] = Part(
                    lanes: p.isDrums
                        ? [hit(36, 0, 0.5), hit(38, 1, 0.5), hit(42, 0.5, 0.25), hit(42, 1.5, 0.25)]
                        : [hit(p.center, 0, 1.6), hit(p.center + 7, 0.5, 1.1)])
                s.sections = [x]
                s.arrangement = [SectionUse(section: "s")]
                let a = Exporter.render(s, store: AudioStore(), tail: 1).map { Array($0.prefix(Int(2.2 * engineRate))) }
                let f = FileManager.default.temporaryDirectory.appendingPathComponent("composr-preview-\(newID()).wav")
                defer { try? FileManager.default.removeItem(at: f) }
                try? AudioFiles.write(a, to: f, format: .wav16)
                return try? Data(contentsOf: f)
            }.value
            guard !Task.isCancelled else { return }
            guard let d, let q = try? AVAudioPlayer(data: d) else {
                stop()
                return
            }
            start(q, 0.8)
            await finish()
        }
    }
}
extension AppModel {
    func setGrid(_ g: Double) {
        guard let id = sectionID else { return }
        edit(label: "Change Steps") { $0.setGrid(g, section: id) }
    }
    func clearPattern() {
        guard let id = sectionID else { return }
        edit(label: "Clear Pattern") { $0.clear(section: id) }
    }
}
