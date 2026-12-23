import AppKit
import ComposrCore
import ComposrEngine
import ComposrAssist

// Everything about getting music in: keys, recording, tapping, editing notes, and ready-made parts.
extension AppModel {
    // MARK: Keys

    var isDrums: Bool { track?.kind == .drums }
    var isPlayable: Bool { track?.kind == .instrument || track?.kind == .drums }
    func updateMIDITarget() { midiTarget.set(isPlayable ? trackID : nil, sounds: build != .tap, drums: isDrums) }

    func midi(_ m: MIDIMessage) {
        switch m.kind {
        case .on: down(m.a, m.b, host: m.host, sounded: build != .tap)
        case .off: up(m.a, host: m.host, sounded: build != .tap)
        case .control:
            if m.a == 64 { pedal(m.b > 0.5, m.host); return }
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
    /// A held pedal keeps notes going, so it has to lengthen what gets written down too.
    private func pedal(_ on: Bool, _ host: UInt64) {
        pedalDown = on
        if !on { for var p in pedalled { p.off = host; keepPlayed(p) }; pedalled = []; liveCount += 1 }
    }
    private func keepPlayed(_ p: Played) { recent.append(p); if recent.count > 6000 { let n = recent.count - 4000; recent.removeFirst(n); mark = max(0, mark - n) } }

    /// A key went down, from any keyboard. `sounded` when the MIDI thread already played it.
    func down(_ raw: Int, _ velocity: Double, host: UInt64 = HostTime.now, sounded: Bool = false) {
        guard let t = track, isPlayable, held[raw] == nil else { return }
        if trackMuted { notice = "\(t.name) is muted, so you won't hear it." }
        let pitch = isDrums ? MIDITarget.pad(raw) : raw
        var pitches = [pitch]
        if build == .tap { pitches = nextTap(); for p in pitches { engine.noteOn(t.id, p, velocity, host: host) } } else if !sounded { engine.noteOn(t.id, pitch, velocity, host: host) }
        held[raw] = (host, velocity, pitches, playing ? engine.beat(at: host) : -1)
        for p in pitches { sounding[p, default: 0] += 1 }
        if build == .notes {
            // Keys struck within 90 ms belong to one chord.
            if typedStamp > 0, HostTime.seconds(host) - HostTime.seconds(typedStamp) < 0.09, !typed.isEmpty { typed[typed.count - 1].append(pitch) } else { typed.append([pitch]); typedStamp = host }
        }
        liveCount += 1
    }
    private var trackMuted: Bool { track?.mute == true || (song.tracks.contains { $0.solo } && track?.solo == false) }
    func up(_ raw: Int, host: UInt64 = HostTime.now, sounded: Bool = false) {
        guard let h = held.removeValue(forKey: raw), let t = trackID else { return }
        for p in h.pitches { if let n = sounding[p] { sounding[p] = n > 1 ? n - 1 : nil } }
        if build == .tap || !sounded { for p in h.pitches { engine.noteOff(t, p, host: host) } }
        let p = Played(pitch: h.pitches.first ?? raw, on: h.host, off: host, velocity: h.velocity, beat: h.beat, tap: build == .tap)
        if pedalDown, !isDrums, build == nil { pedalled.append(p) } else { keepPlayed(p) }
        liveCount += 1
    }
    func releaseAll() { for p in Array(held.keys) { up(p) } }

    /// What has been played since recording began, for drawing as it happens.
    var liveNotes: [GridNote] {
        _ = liveCount
        guard recording == .notes || build == .tap, let id = lane?.id ?? trackID else { return [] }
        let k = beatsPerSecond, now = playing ? engine.beat() : 0, len = openEnded ? .infinity : sectionLength
        var o = (Array(recent.dropFirst(mark)) + pedalled).filter { $0.beat >= -0.1 }.map { GridNote(lane: id, time: $0.beat, pitch: $0.pitch, velocity: $0.velocity, length: (HostTime.seconds($0.off) - HostTime.seconds($0.on)) * k) }
        // Only the pass being played now; older ones are chosen between afterwards.
        if !isDrums, len.isFinite, let i = o.indices.dropFirst().last(where: { o[$0].time < o[$0 - 1].time - 0.5 }) { o = Array(o[i...]) }
        for h in held.values where h.beat >= -0.1 { for p in h.pitches { o.append(GridNote(lane: id, time: h.beat, pitch: p, velocity: h.velocity, length: max(0.05, now - h.beat))) } }
        return o
    }
    var beatsPerSecond: Double { (section?.tempo ?? song.tempo) / 60 }

    // MARK: Recording

    /// Nothing has been written anywhere yet.
    var isBlank: Bool { song.arrangement.count <= 1 && song.sections.allSatisfy { s in s.parts.values.allSatisfy { p in p.clips.isEmpty && p.lanes.allSatisfy { l in l.source == .written && (l.steps.isEmpty || song.rhythm(l.rhythm)?.hits.isEmpty != false) } } } }
    /// Gives an open-ended take room to run.
    func openUp() {
        var s = song; if let id = sectionID, let i = s.sectionIndex(id) { s.sections[i].bars = 256 }
        engine.load(s, CompileOptions(scope: scope, loop: nil, jump: 0))
    }
    func record() {
        if recording == .audio { stop(); return }
        if recording == .notes { finishNotes(stop: false); return }
        guard isOpen else { return }
        if build == .tap { finishTap() }; build = nil; review = nil; picked = []
        guard let t = track, t.kind != .bus, t.kind != .master else { notice = "Choose the track you want to record on."; return }
        if t.kind == .audio { recordAudio(); return }
        releaseAll(); pedalled = []; recording = .notes; mark = recent.count; tab = .notes; if midiDevices.isEmpty, !keysOpen { keysOpen = true; keysForRecording = true }
        engine.metronome(true)
        if playing { return }   // join in where the music is
        openEnded = isBlank
        if openEnded { openUp() }
        engine.play(from: loopSection || openEnded ? 0 : nil, countIn: countIn ? song.barLength : 0); playing = true
    }
    func finishNotes(stop: Bool) {
        releaseAll(); if pedalDown { for p in pedalled { keepPlayed(p) } }; pedalled = []
        let got = Array(recent.dropFirst(min(mark, recent.count))).filter { $0.beat >= -0.2 && !$0.tap }.sorted { $0.on < $1.on }, wasOpen = openEnded
        recording = nil; openEnded = false; engine.metronome(metronome); if keysForRecording { keysOpen = false; keysForRecording = false }
        if stop || got.isEmpty && wasOpen { engine.stop(); playing = false }
        guard !got.isEmpty else { reload(jump: wasOpen ? 0 : nil); return }
        var offset = 0.0; if !loopSection, !wasOpen, let u = useID { offset = song.startBeat(of: u) ?? 0 }
        write(got.map { PlayedNote(pitch: $0.pitch, start: max(0, $0.beat - offset), length: max(0.05, (HostTime.seconds($0.off) - HostTime.seconds($0.on)) * beatsPerSecond), velocity: $0.velocity) }, open: wasOpen)
        // You hear what you played straight away.
        if wasOpen { reload(jump: 0); if !stop { engine.play(from: 0); playing = true } }
    }
    /// Uses the most recent playing even though nothing was recording.
    func keepRecent() {
        releaseAll()
        var g: [Played] = []
        for p in recent.reversed() where !p.tap { if let l = g.last, HostTime.seconds(l.on) - HostTime.seconds(p.off) > 3 { break }; g.append(p) }
        g.reverse(); guard let first = g.first else { notice = "Play something first, then keep it."; return }
        let k = beatsPerSecond, loose = g.contains { $0.beat < 0 }
        write(g.sorted { $0.on < $1.on }.map { PlayedNote(pitch: $0.pitch, start: loose ? (HostTime.seconds($0.on) - HostTime.seconds(first.on)) * k : $0.beat, length: max(0.05, (HostTime.seconds($0.off) - HostTime.seconds($0.on)) * k), velocity: $0.velocity) }, open: loose && isBlank)
        if !playing { play(from: 0) }
    }
    private func write(_ all: [PlayedNote], open: Bool) {
        let before = song
        var passes: [[PlayedNote]] = [[]]
        if open { passes = [all] } else { for n in all { if let l = passes.last?.last, n.start < l.start - 0.5 { passes.append([]) }; passes[passes.count - 1].append(n) } }
        if isDrums { put(all, on: before, open: open); return }
        // A few stray notes at the end of the last time round don't count as a pass.
        let most = passes.map(\.count).max() ?? 0; passes = passes.filter { $0.count * 3 >= most }
        put(passes.last ?? all, on: before, open: open)
        if passes.count > 1 { review = Review(passes: passes, choice: passes.count - 1, before: before) }
    }
    /// Swaps in another pass, or all of them together.
    func choosePass(_ i: Int?) {
        guard var r = review else { return }
        r.choice = i; put(i.map { r.passes[$0] } ?? r.passes.flatMap { $0 }, on: r.before, open: false); review = r
    }
    private func put(_ all: [PlayedNote], on base: Song, open: Bool) {
        guard let t = track, let sid = sectionID else { return }
        // A first take starts where you started playing. Bars spent getting ready aren't part of it.
        let bar = song.barLength, wait = open ? (((all.map(\.start).min() ?? 0) + 0.13) / bar).rounded(.down) * bar : 0, played = wait > 0 ? all.map { var n = $0; n.start = max(0, n.start - wait); return n } : all
        let blank = isBlank && song == base || open
        let bars = open ? Listen.bars(played, bar: bar) : nil, len = bars.map { Double($0) * bar } ?? sectionLength
        let notes = played.map { n -> PlayedNote in var n = n; n.start = n.start.truncatingRemainder(dividingBy: len); if len - n.start < 0.12 { n.start = 0 }; return n }
        let triplet = Capture.isTriplet(notes.map(\.start)), grid = triplet ? 1.0 / 3 : 0.25
        var said: [String] = []
        edit("record") { s in
            s = base
            if let b = bars, let i = s.sectionIndex(sid) { s.sections[i].bars = b }
            // The first playing in a song tells us its key and chords, so everything added later fits.
            if blank, t.kind == .instrument, let k = Listen.key(played) { if k != s.key { said.append("in \(k.name)") }; s.key = k }
            if t.kind == .instrument, let i = s.sectionIndex(sid), s.sections[i].chords.isEmpty, Set(notes.map { mod($0.pitch, 12) }).count >= 3 {
                let c = Listen.chords(notes, length: len, bar: bar, key: s.key)
                if !c.isEmpty { s.sections[i].chords = c; said.append("chords " + c.map { $0.chord.symbol(flats: s.key.prefersFlats) }.joined(separator: ", ")) }
            }
        }
        let cx = context ?? SectionContext(song: song, section: song.section(sid)!)
        editPart(nil, "record") { p, s in
            if t.kind == .drums {
                for (pitch, hits) in Dictionary(grouping: notes, by: \.pitch) {
                    var r = Capture.rhythm(taps: hits, name: DrumKit.slots.first { $0.0 == pitch }?.1 ?? "Pad", length: len, grid: grid)
                    if let i = p.lanes.firstIndex(where: { $0.steps.first?.notes.first?.pitch == pitch }) {
                        // Recording more drums adds to what's there.
                        if let old = s.rhythm(p.lanes[i].rhythm) { for h in NoteEdit.repeated(old, to: len).hits where !r.hits.contains(where: { abs($0.time - h.time) < 0.12 }) { r.hits.append(h) }; r.hits.sort { $0.time < $1.time } }
                        s.rhythms.append(r); p.lanes[i].rhythm = r.id
                    } else { s.rhythms.append(r); p.lanes.append(Lane(name: r.name, steps: [NoteStep([pitch])], rhythm: r.id, articulation: Articulation(.ring), follow: .off)) }
                }
            } else {
                let hands: [(String, [PlayedNote])] = Capture.hands(notes).map { [("Left hand", $0.low), ("Right hand", $0.high)] } ?? [("Played", notes)]
                p.lanes = hands.map { name, ns in
                    let l = Lane(name: name, rhythm: "", articulation: Articulation(.played), follow: cx.chords.isEmpty ? .off : .line)
                    let (l2, r) = NoteEdit.write(ns.map { GridNote(lane: l.id, time: $0.start, pitch: $0.pitch, velocity: $0.velocity, held: $0.length) }, to: l, in: cx, grid: grid, name: name)
                    s.rhythms.append(r); return l2
                }
            }
            if p.feel == nil || p.feel == "straight" || p.feel == s.feels.first?.id { p.feel = triplet ? "triplet" : "straight" }
        }
        snap = grid; laneID = nil
        if !said.isEmpty { notice = "Heard you playing " + said.joined(separator: ", ") + "." }
    }

    // MARK: Building a line: notes first, then tap

    func beginBuild() { guard track?.kind == .instrument else { return }; if recording != nil { finishNotes(stop: false) }; tab = .notes; keysOpen = true; typed = []; typedStamp = 0; review = nil; build = .notes }
    /// Taps a new rhythm under the notes already there, or the ones just entered.
    func beginTap() {
        guard isPlayable else { return }
        releaseAll(); if build != .notes || typed.isEmpty { typed = isDrums ? [[lane?.steps.first?.notes.first?.pitch ?? 36]] : grouped() }
        guard !typed.isEmpty else { notice = "Put some notes in first, then tap their rhythm."; build = nil; return }
        tapCount = 0; mark = recent.count; build = .tap; engine.metronome(true)
        // The line goes quiet while it's being tapped, so you hear only yourself against the rest.
        var s = song; let only = isDrums ? lane?.id : nil
        if let t = trackID, let id = sectionID, let i = s.sectionIndex(id) {
            func hush(_ l: inout [Lane]) { for k in l.indices where only == nil || l[k].id == only { l[k].muted = true } }
            if var p = s.sections[i].parts[t] { hush(&p.lanes); s.sections[i].parts[t] = p }
            if let u = s.arrangement.firstIndex(where: { $0.id == useID }), var q = s.arrangement[u].variation.parts[t] { hush(&q.added); for k in q.lanes.keys where only == nil || k == only { q.lanes[k]?.muted = true }; s.arrangement[u].variation.parts[t] = q }
        }
        if !loopSection { loopSection = true }
        engine.load(s, CompileOptions(scope: scope, loop: 0...sectionLength, jump: 0)); if playing { return }
        engine.play(from: 0, countIn: song.barLength); playing = true
    }
    private func grouped() -> [[Int]] {
        var o: [[Int]] = [], at = -1.0
        for n in gridNotes where laneID == nil || n.lane == laneID { if n.time - at < 0.07, !o.isEmpty { o[o.count - 1].append(n.pitch) } else { o.append([n.pitch]); at = n.time } }
        return o
    }
    private func nextTap() -> [Int] { defer { tapCount += 1 }; return typed.isEmpty ? [60] : typed[tapCount % typed.count] }
    func restartTap() { mark = recent.count; tapCount = 0; liveCount += 1 }
    func finishTap() {
        guard build == .tap else { build = nil; return }
        releaseAll(); let notes = typed, only = isDrums ? lane?.id : nil
        let taps = Array(recent.dropFirst(min(mark, recent.count))).filter { $0.tap && $0.beat >= -0.2 }.sorted { $0.on < $1.on }
        build = nil; engine.metronome(metronome)
        guard !taps.isEmpty else { reload(); return }
        var passes: [[Played]] = [[]]
        for t in taps { if let l = passes.last?.last, t.beat < l.beat - 0.5 { passes.append([]) }; passes[passes.count - 1].append(t) }
        let most = passes.map(\.count).max()!, pick = passes.last { $0.count * 2 >= most }!, len = sectionLength, bar = song.barLength
        let hits = pick.map { PlayedNote(pitch: 0, start: max(0, $0.beat), length: (HostTime.seconds($0.off) - HostTime.seconds($0.on)) * beatsPerSecond, velocity: 0.8) }
        var r = Capture.rhythm(taps: hits, name: "Tapped", length: len); if Capture.isTriplet(hits.map(\.start)) { r.grid = 1.0 / 3 }
        r = Capture.crop(Capture.compact(r, bar: bar), bar: bar)
        guard let cx = context else { return }
        editPart { p, s in
            if let only { s.rhythms.append(r); if let i = p.lanes.firstIndex(where: { $0.id == only }) { p.lanes[i].rhythm = r.id }; return }
            // Notes go to the taps in order. Once they have all been used they come round again, moved to fit the chords.
            let full = NoteEdit.repeated(r, to: len)
            var base = p.lanes.first { $0.id == laneID } ?? p.lanes.first ?? Lane(name: "Line", rhythm: "", articulation: Articulation(.legato))
            var grid: [GridNote] = [], firstChord: [Int: Chord] = [:]
            for (i, h) in full.hits.enumerated() {
                let k = i % notes.count, now = cx.chord(at: (h.time * 4).rounded() / 4); if i < notes.count, let now { firstChord[k] = now }
                for q in notes[k] { grid.append(GridNote(lane: base.id, time: h.time, pitch: i < notes.count ? q : firstChord[k].flatMap { f in now.map { Chord.follow(q, from: f, to: $0, key: cx.key) } } ?? q, velocity: h.velocity, held: h.length)) }
            }
            if base.articulation.style == .played { base.articulation = Articulation(.legato) }
            if cx.chords.isEmpty { base.follow = .off }
            let (l, r2) = NoteEdit.write(grid, to: base, in: cx, grid: r.grid, name: base.name); s.rhythms.append(r2)
            if let i = p.lanes.firstIndex(where: { $0.id == l.id }) { p.lanes[i] = l } else { p.lanes.append(l) }
        }
        reload()
    }

    // MARK: Notes on the grid

    var gridNotes: [GridNote] { guard let p = part, let cx = context else { return [] }; return NoteEdit.notes(p, in: cx, rhythms: song.rhythms) }
    /// Where each note is drawn: tightened, but without swing and drift, so the grid stays readable.
    func spans(_ notes: [GridNote]) -> [NoteKey: Span] {
        guard let p = part, let cx = context else { return [:] }
        return NoteEdit.spans(notes, p, in: cx, rhythms: song.rhythms, feels: song.feels).mapValues { Span(start: $0.start, length: $0.length) }
    }
    /// The notes with the lengths you see. Editing starts from these, so touching one note never changes another.
    var solidNotes: [GridNote] { let n = gridNotes, s = spans(n); return n.map { var x = $0; if x.length == nil { x.length = s[NoteKey(x)]?.length }; return x } }
    var pickedNotes: [GridNote] { gridNotes.filter { picked.contains(NoteKey($0)) } }
    /// Replaces the part's notes with an edited set.
    func setNotes(_ notes: [GridNote], select: [GridNote]? = nil, key: String? = nil) {
        guard let cx = context else { return }
        let g = song.feel(part?.feel)?.grid ?? 0.25, name = track?.name ?? "Line", art = Library.preset(track?.sound?.preset ?? "").articulation
        editPart(nil, key) { p, s in
            if p.lanes.isEmpty, let id = notes.first?.lane { p.lanes = [Lane(id: id, name: name, rhythm: "", articulation: art.style == .cut ? Articulation(.legato) : art, follow: cx.chords.isEmpty ? .off : .line)] }
            for i in p.lanes.indices {
                let (l, r) = NoteEdit.write(notes, to: p.lanes[i], in: cx, grid: g)
                p.lanes[i] = l; s.rhythms.append(r)
            }
        }
        if let select { picked = Set(select.map(NoteKey.init)) }
    }
    /// A note moved in time. A step finer than the feel's grid is a decision, so the note then stays exactly there instead of being tightened back.
    func moved(_ n: GridNote, by dt: Double, _ span: Span? = nil) -> GridNote {
        guard abs(dt) > 1e-9 else { return n }; var n = n; let g = song.feel(part?.feel)?.grid ?? 0.25, k = dt / g
        if n.exact || abs(k - k.rounded()) < 0.001 { n.time += dt } else { n.time = (span?.start ?? n.time) + dt; n.exact = true }; return n
    }
    func addNote(at t: Double, _ pitch: Int) {
        let id = lane?.id ?? newID(), n = GridNote(lane: id, time: t, pitch: pitch, length: min(newLength, max(0.0625, sectionLength - t)), exact: true)
        var all = solidNotes.filter { !($0.lane == id && $0.pitch == pitch && abs($0.time - t) < 0.02) }; all.append(n)
        setNotes(all, select: [n]); hear([pitch])
    }
    func changePicked(_ key: String? = nil, solid: Bool = true, _ f: (inout GridNote) -> Void) {
        var all = solid ? solidNotes : gridNotes, now: [GridNote] = []
        for i in all.indices where picked.contains(NoteKey(all[i])) { f(&all[i]); all[i].time = min(sectionLength - 0.01, max(0, all[i].time)); all[i].pitch = min(120, max(12, all[i].pitch)); now.append(all[i]) }
        setNotes(all, select: now, key: key)
    }
    /// Moves the selected notes with the arrow keys.
    func nudgePicked(_ dt: Double, _ pitch: (Int) -> Int) { let s = spans(gridNotes); changePicked("nudge") { n in n = self.moved(n, by: dt, s[NoteKey(n)]); n.pitch = pitch(n.pitch) } }
    func deletePicked() { let k = picked; guard !k.isEmpty else { return }; setNotes(solidNotes.filter { !k.contains(NoteKey($0)) }, select: []) }
    func pickAll() { if track?.kind == .instrument { picked = Set(gridNotes.map(NoteKey.init)) } }
    var canPaste: Bool { !clipboard.isEmpty && track?.kind == .instrument }
    func copyPicked() { let p = solidNotes.filter { picked.contains(NoteKey($0)) }; if !p.isEmpty { clipboard = p; pasteAt = nil } }
    func cutPicked() { let at = pickedNotes.map(\.time).min(); copyPicked(); deletePicked(); pasteAt = at }
    /// Puts copied notes where you last clicked, or right after the ones they came from.
    func pasteNotes() {
        guard canPaste, let first = clipboard.map(\.time).min(), let last = clipboard.map({ $0.time + ($0.length ?? 0.25) }).max() else { return }
        let bar = song.barLength, span = last - first, unit = span > bar * 0.75 ? bar : 1, base = (first / unit).rounded(.down) * unit, at = pasteAt.map { $0 } ?? base + ((last - base) / unit - 0.01).rounded(.up) * unit, dt = pasteAt == nil ? at - base : at - first
        let id = lane?.id ?? newID(), new = clipboard.map { n -> GridNote in var n = n; n.time += dt; n.lane = id; return n }.filter { $0.time < sectionLength - 0.01 }
        guard !new.isEmpty else { notice = "There's no room there. Click where the notes should start, then paste."; return }
        let k = Set(new.map(NoteKey.init)); setNotes(solidNotes.filter { !k.contains(NoteKey($0)) } + new, select: new); clipboard = new; pasteAt = nil
    }
    func duplicatePicked() {
        let p = pickedNotes; guard let a = p.map(\.time).min(), let b = p.map(\.time).max() else { return }
        let span = max(1, ((b - a) + 0.25).rounded(.up)), bar = song.barLength, step = span <= 1 ? 1 : span <= 2 ? 2 : (span / bar).rounded(.up) * bar
        let new = p.map { var n = $0; n.time += step; return n }.filter { $0.time < sectionLength - 0.01 }
        guard !new.isEmpty else { notice = "There's no room after these notes. Make the section longer first."; return }
        let k = Set(new.map(NoteKey.init)); setNotes(solidNotes.filter { !k.contains(NoteKey($0)) } + new, select: new)
    }
    func hear(_ pitches: [Int], _ v: Double = 0.75) { guard !playing || pitches.count == 1, let t = trackID else { return }; for p in pitches { engine.audition(t, p, v, seconds: 0.35) } }

    // MARK: Drum patterns

    /// How long the drum pattern is before it repeats.
    var drumLength: Double { min(sectionLength, part?.lanes.compactMap { song.rhythm($0.rhythm)?.length }.max() ?? song.barLength) }
    func setDrumLength(_ n: Double) { editPart { p, s in for i in p.lanes.indices { if let r = s.rhythm(p.lanes[i].rhythm) { var q = NoteEdit.repeated(r, to: n); q.id = newID(); s.rhythms.append(q); p.lanes[i].rhythm = q.id } } } }
    /// Changes one drum's hits over the whole visible pattern.
    func editDrum(_ lane: ID, _ key: String? = nil, _ f: @escaping (inout Rhythm) -> Void) {
        let n = drumLength
        editPart(nil, key) { p, s in
            guard let i = p.lanes.firstIndex(where: { $0.id == lane }), let r = s.rhythm(p.lanes[i].rhythm) else { return }
            var q = NoteEdit.repeated(r, to: n); f(&q); if q == r { return }
            if s.usage(ofRhythm: r.id) <= 1, !editsHere, let k = s.rhythms.firstIndex(where: { $0.id == r.id }) { s.rhythms[k] = q } else { q.id = newID(); s.rhythms.append(q); p.lanes[i].rhythm = q.id }
        }
    }

    // MARK: Adding parts

    func add(_ a: Add) {
        adding = false
        if a == .voice { addTrack(.audio); editTrack { $0.name = "Voice" }; return }
        let sound: [Add: String] = [.drums: "Studio Kit", .bass: "Finger Bass", .chords: "Grand Piano", .melody: "Electric Piano", .arp: "Analog Pluck", .pad: "Warm Analog Pad"]
        let kind: [Add: PartIdea.Kind] = [.drums: .drums, .bass: .bass, .chords: .chords, .melody: .melody, .arp: .arp, .pad: .chords]
        addTrack(a == .drums ? .drums : .instrument, preset: sound[a])
        if let i = PartIdea.of(kind[a]!).first(where: { $0.name == [.drums: "Pop", .bass: "With the kick", .chords: "Two a bar", .melody: "Simple hook", .arp: "Up and down", .pad: "Held, wide"][a]! }) { use(i) }
        if !playing { play(from: 0) }
    }
    func use(_ i: PartIdea) {
        guard let t = track else { return }
        if i.kind != .drums { needChords() }
        let center = i.kind == .bass ? min(40, Library.preset(t.sound?.preset ?? "").center) : i.kind == .melody ? max(67, Library.preset(t.sound?.preset ?? "").center) : Library.preset(t.sound?.preset ?? "").center
        let (l, r) = i.make(chords: section?.chords ?? [], key: song.key, center: center), id = part?.lanes.first?.id
        editPart { p, s in
            s.rhythms += r; p.lanes = l; if let id, p.lanes.count == 1 { p.lanes[0].id = id }
            p.feel = i.feel ?? (i.kind == .drums ? "straight" : p.feel ?? self.drumFeel(s) ?? "straight")
        }
        laneID = nil; picked = []; tab = .notes
    }
    /// New parts lean the same way as the drums.
    private func drumFeel(_ s: Song) -> ID? { s.tracks.first { $0.kind == .drums }.flatMap { t in section?.parts[t.id]?.feel } }
    private func needChords() {
        guard let s = section, s.chords.isEmpty else { return }
        let i = ProgressionLibrary.all.first { $0.name == (song.key.scale.isMinorish ? "Minor pop" : "Four chords") }!
        setChords(ProgressionLibrary.chords(i, in: song.key, barLength: song.barLength).filter { $0.beat < sectionLength - 0.01 })
        notice = "Added some chords to play over. Click one to change it."
    }
    var ideaKinds: [PartIdea.Kind] { guard let t = track else { return [] }; if t.kind == .drums { return [.drums] }; return Library.preset(t.sound?.preset ?? "").category == "Bass" ? [.bass] : [.chords, .arp, .melody] }
    var idea: PartIdea? {
        guard let l = part?.lanes, let f = l.first else { return nil }
        if isDrums { return PartIdea.of(.drums).first { i in let m = i.make(chords: [], key: song.key, center: 36); return m.lanes.count == l.count && zip(m.rhythms, l).allSatisfy { r, x in song.rhythm(x.rhythm)?.pattern == r.pattern } } }
        guard l.count == 1, let r = song.rhythm(f.rhythm) else { return nil }
        return ideaKinds.flatMap { PartIdea.of($0) }.first { i in i.name == f.name && i.make(chords: [], key: song.key, center: 60).rhythms.first.map { $0.hits == r.hits && $0.length == r.length } == true }
    }
    func stepIdea(_ d: Int) { let l = ideaKinds.flatMap { PartIdea.of($0) }; guard !l.isEmpty else { return }; let i = idea.flatMap { x in l.firstIndex(of: x) }; use(l[mod((i ?? (d > 0 ? -1 : 0)) + d, l.count)]) }
    func stepSound(_ d: Int) {
        guard let t = track, let n = t.sound?.preset else { return }
        let c = t.kind == .drums ? "Drums" : Library.preset(n).category, l = Library.presets.filter { $0.category == c }; guard let i = l.firstIndex(where: { $0.name == n }) else { return }
        choose(l[mod(i + d, l.count)])
    }
}

extension NoteEdit {
    /// The same rhythm written out, or cut, to a length.
    static func repeated(_ r: Rhythm, to n: Double) -> Rhythm {
        guard abs(r.length - n) > 0.001, r.length > 0.01 else { return r }
        var o = r, k = 0.0; o.hits = []; o.length = n
        while k * r.length < n - 0.001 { o.hits += r.hits.map { var h = $0; h.time += k * r.length; return h }.filter { $0.time < n - 0.001 }; k += 1 }
        return o
    }
}
extension AppModel {
    // MARK: Whole-song helpers

    var lengthName: String { switch lane?.articulation.style { case .short: "Short"; case .ring: "Ring On"; case .played: "As Played"; default: "Connected" } }
    /// Arranges the open section into a full song. Everything it leaves out stays in the add menu.
    func buildSong(_ shape: Arranger.Shape) {
        guard let id = sectionID, recording == nil, build == nil else { return }
        do { let s = try Arranger.build(song, from: id, shape: shape); edit(label: "Build a Whole Song") { $0 = s }; onlyHere = false; if let u = song.arrangement.first { useID = u.id }; if loopSection { loopSection = false }; reload(jump: 0); notice = "Built \(Int(song.totalBeats / song.barLength)) bars. Drag blocks around, or click a part and leave it out." } catch { notice = error.localizedDescription }
    }
    /// Sets every fader from how loud each track really is.
    func balance() {
        guard isOpen, !balancing else { return }; balancing = true; let s = song, st = engine.store
        Task { let v = await Task.detached { Balancer.levels(s, store: st) }.value; balancing = false; guard song.tracks.map(\.id) == s.tracks.map(\.id) else { return }
            guard !v.isEmpty else { notice = "Nothing plays yet, so there's nothing to balance."; return }; edit(label: "Balance Levels") { d in for (t, x) in v { if let i = d.trackIndex(t) { d.tracks[i].volume = x } } }; notice = "Levels balanced. Trust your ears from here." }
    }
    /// Works out the key from everything that's played.
    func findKey() {
        var all: [PlayedNote] = []
        for x in song.sections { for t in song.parts where t.kind == .instrument { if let p = x.parts[t.id] { all += NoteEdit.solid(p, in: SectionContext(song: song, section: x), rhythms: song.rhythms, feels: song.feels).map { PlayedNote(pitch: $0.pitch, start: $0.time, length: $0.length ?? 0.5, velocity: $0.velocity) } } } }
        guard let k = Listen.key(all) else { notice = "There aren't enough different notes yet to tell the key."; return }
        if k == song.key { notice = "It's in \(k.name), as set." } else { edit(label: "Change Key") { $0.key = k }; notice = "It sounds like \(k.name)." }
    }
    func trash(_ u: URL) {
        if u.standardizedFileURL == store?.url.standardizedFileURL { stop(); saveNow(); store = nil; showStart = true }
        do { try FileManager.default.trashItem(at: u, resultingItemURL: nil) } catch { notice = "Couldn't move it to the Trash: \(error.localizedDescription)" }; findRecents()
    }
    /// The lines the length and feel controls act on: the chosen one, or all of them.
    private func eachLane(_ key: String? = nil, _ f: @escaping (inout Lane) -> Void) { let only = laneID; editPart(nil, key) { p, _ in for i in p.lanes.indices where only == nil || p.lanes[i].id == only { f(&p.lanes[i]) } } }
    func setLength(_ s: Articulation.Style) { eachLane { l in l.articulation.style = s; for i in l.steps.indices { l.steps[i].articulation = nil; for k in l.steps[i].notes.indices { l.steps[i].notes[k].length = nil } } } }
    func setShort(_ v: Double) { eachLane("short") { $0.articulation.amount = min(0.95, max(0.05, v)) } }
    func stretchPicked(_ k: Double) {
        guard var p = part, let cx = context else { return }
        p.muted = false; let r = Resolver.resolve(p, in: cx, rhythms: song.rhythms, feels: song.feels)
        changePicked { n in let now = r.isEmpty ? 0.5 : n.length ?? r.filter { $0.lane == n.lane && $0.pitch == n.pitch + cx.transpose }.min { abs($0.raw - n.time) < abs($1.raw - n.time) }?.length ?? 0.5; n.length = min(self.sectionLength, max(0.0625, now * k)) }
    }
    func swapRhythm(_ r: Rhythm) {
        typed = []; guard let cx = context, let l = lane else { return }
        let notes = gridNotes.filter { $0.lane == l.id }; var groups: [[GridNote]] = []
        for n in notes { if let g = groups.last, n.time - g[0].time < 0.07 { groups[groups.count - 1].append(n) } else { groups.append([n]) } }
        guard !groups.isEmpty else { return }
        let full = NoteEdit.repeated(r, to: cx.length)
        // Each new hit takes the notes that were sounding there, so the harmony stays put while the rhythm changes.
        let new = full.hits.flatMap { h -> [GridNote] in let g = groups.last { $0[0].time <= h.time + 0.05 } ?? groups[0]; return g.map { GridNote(lane: l.id, time: h.time, pitch: $0.pitch, velocity: h.velocity) } }
        setNotes(gridNotes.filter { $0.lane != l.id } + new)
    }
    func readChords() {
        guard let s = section else { return }
        let n = gridNotes.map { PlayedNote(pitch: $0.pitch, start: $0.time, length: $0.held ?? $0.length ?? 1, velocity: $0.velocity) }, c = Listen.chords(n, length: song.length(of: s), bar: song.barLength, key: song.key)
        guard !c.isEmpty else { notice = "I couldn't hear clear chords in this part."; return }
        // The notes already fit these chords, so they mustn't move because of them.
        let keep = gridNotes; setChords(c); setNotes(keep); notice = "Chords: " + c.map { $0.chord.symbol(flats: song.key.prefersFlats) }.joined(separator: ", ") + "."
    }
    func cancelTap() { build = nil; typed = []; engine.metronome(metronome); reload() }
    func setBars(_ n: Int) { guard let id = sectionID else { return }; edit("bars", label: "Change Length") { $0.setBars(n, section: id) } }
    func doubleSection() {
        guard let s = section else { return }; let l = song.length(of: s); setBars(s.bars * 2)
        editSection { x in for (t, var p) in x.parts { p.clips += p.clips.map { var c = $0; c.id = newID(); c.start += l; return c }; for i in p.automation.indices { p.automation[i].points += p.automation[i].points.map { var q = $0; q.beat += l; return q } }; x.parts[t] = p } }
    }
}
