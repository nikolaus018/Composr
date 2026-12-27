import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine

// Everything about getting music in: keys, recording and editing notes.
extension AppModel {
    // MARK: Keys

    var isDrums: Bool { track?.kind == .drums }
    var isPlayable: Bool { track?.kind == .instrument || track?.kind == .drums }
    func updateMIDITarget() {
        midiTarget.set(isPlayable ? trackID : nil, drums: isDrums, fixed: isDrums && track?.sound?.sampler != nil ? 60 : nil)
    }

    func midi(_ m: MIDIMessage) {
        switch m.kind {
        case .on: down(m.a, m.b, host: m.host, sounded: true)
        case .off: up(m.a, host: m.host, sounded: true)
        case .control:
            if m.a == 64 {
                pedal(m.b > 0.5, m.host)
                return
            }
            if m.a == 1, learn == nil, controllers[1] == nil {
                turn(.mod, m.b, m.host)
                return
            }
            if let l = learn {
                controllers[m.a] = l
                learn = nil
                UserDefaults.standard.set(
                    controllers.reduce(into: [String: String]()) { $0["\($1.key)"] = $1.value }, forKey: "controllers")
                return
            }
            if let t = controllers[m.a] {
                control(t, m.b)
            } else if (20...24).contains(m.a) || (70...74).contains(m.a) {
                control("macro.\(m.a % 10 % 5)", m.b)
            } else if m.a == 7 {
                control("volume", m.b)
            }
        case .start: if !playing { play() }
        case .stop: if playing { stop() }
        case .bend: turn(.bend, (m.b + 1) / 2, m.host)
        }
    }
    private func control(_ t: String, _ v: Double) {
        if t == "volume" {
            editTrack(nil, "cc") { $0.volume = v <= 0.001 ? -60 : 60 * (v - 0.8333) }
        } else if t.hasPrefix("macro."), let i = Int(t.dropFirst(6)), track?.sound != nil {
            setMacro(i, v)
        } else if t == "play", v > 0.5 {
            togglePlay()
        } else if t == "record", v > 0.5 {
            record()
        }
    }
    /// A held pedal keeps notes going, so it has to lengthen what gets written down too.
    private func pedal(_ on: Bool, _ host: UInt64) {
        pedalDown = on
        if !on {
            for var p in pedalled {
                p.off = host
                keepPlayed(p)
            }
            pedalled = []
            liveCount += 1
        }
    }
    private func turn(_ k: ControlLane.Kind, _ v: Double, _ host: UInt64) {
        guard recording == .notes, playing, track?.kind == .instrument else { return }
        turned.append((k, engine.beat(at: host), v))
    }
    /// Writes the wheels as they were turned into a region. Between the first and the last movement they replace what was there.
    func keepTurned() {
        defer { turned = [] }
        guard isTracked, let u = useID, let p = song.region(u) else { return }
        for k in ControlLane.Kind.allCases {
            var q = turned.filter { $0.kind == k }
            // Only the last time round.
            if let i = q.indices.dropFirst().last(where: { q[$0].beat < q[$0 - 1].beat - 0.5 }) { q = Array(q[i...]) }
            var pts: [AutomationPoint] = []
            for x in q {
                let b = x.beat - p.origin
                guard b > -0.05, b < p.natural else { continue }
                if let l = pts.last {
                    // Held still for a while, it moves from there, not all the way since.
                    if b - l.beat > 0.12 { pts.append(AutomationPoint(b - 0.02, l.value)) }
                    if b - l.beat < 1.0 / 64 { pts.removeLast() }
                }
                pts.append(AutomationPoint(max(0, b), x.value))
            }
            guard let a = pts.first, let z = pts.last else { continue }
            var l = part?.control(k) ?? ControlLane(k)
            l.write(pts, from: a.beat, to: z.beat)
            setControl(l, label: "Record")
        }
    }
    /// Shows the piano roll with this below the notes; nil is velocity.
    func showLane(_ k: ControlLane.Kind?) {
        screen = .song
        tab = .notes
        pane = .roll
        listing = false
        underNotes = k
    }
    /// Pitch bend, modulation or pedal of the open region.
    func setControl(_ l: ControlLane, key: String? = nil, label: String? = nil) {
        editPart(nil, key, label: label ?? "Draw \(l.kind.title)") { p, _ in p.setControl(l) }
    }
    private func keepPlayed(_ p: Played) {
        recent.append(p)
        if recent.count > 6000 {
            let n = recent.count - 4000
            recent.removeFirst(n)
            mark = max(0, mark - n)
        }
    }

    /// A key went down, from any keyboard. `sounded` when the MIDI thread already played it.
    func down(_ raw: Int, _ velocity: Double, host: UInt64 = HostTime.now, sounded: Bool = false) {
        guard let t = track, isPlayable, held[raw] == nil else { return }
        if trackMuted { notice = "\(t.name) is muted, so you won't hear it." }
        let pitch = isDrums ? (track?.sound?.sampler != nil ? 60 : MIDITarget.pad(raw)) : raw
        if !sounded { engine.noteOn(t.id, pitch, velocity, host: host) }
        held[raw] = (host, velocity, pitch, playing ? engine.beat(at: host) : -1, t.id)
        sounding[pitch, default: 0] += 1
        liveCount += 1
    }
    private var trackMuted: Bool { track?.mute == true || (song.tracks.contains { $0.solo } && track?.solo == false) }
    func up(_ raw: Int, host: UInt64 = HostTime.now, sounded: Bool = false) {
        guard let h = held.removeValue(forKey: raw) else { return }
        let t = h.track
        if let n = sounding[h.pitch] { sounding[h.pitch] = n > 1 ? n - 1 : nil }
        if !sounded { engine.noteOff(t, h.pitch, host: host) }
        let p = Played(pitch: h.pitch, on: h.host, off: host, velocity: h.velocity, beat: h.beat)
        if pedalDown, !isDrums { pedalled.append(p) } else { keepPlayed(p) }
        liveCount += 1
    }
    func releaseAll() { for p in Array(held.keys) { up(p) } }

    /// What has been played since recording began, for drawing as it happens.
    var liveNotes: [GridNote] {
        _ = liveCount
        guard recording == .notes, let id = lane?.id ?? trackID else { return [] }
        let k = beatsPerSecond
        let now = playing ? engine.beat() : 0
        let len = openEnded ? .infinity : sectionLength
        var o = (Array(recent.dropFirst(mark)) + pedalled).filter { $0.beat >= -0.1 }.map {
            GridNote(
                lane: id, time: $0.beat, pitch: $0.pitch, velocity: $0.velocity,
                length: (HostTime.seconds($0.off) - HostTime.seconds($0.on)) * k)
        }
        // Only the pass being played now; older ones are chosen between afterwards.
        if !isDrums, len.isFinite, let i = o.indices.dropFirst().last(where: { o[$0].time < o[$0 - 1].time - 0.5 }) { o = Array(o[i...]) }
        for h in held.values where h.beat >= -0.1 {
            o.append(GridNote(lane: id, time: h.beat, pitch: h.pitch, velocity: h.velocity, length: max(0.05, now - h.beat)))
        }
        return o
    }
    var beatsPerSecond: Double { (section?.tempo ?? song.tempo) / 60 }

    // MARK: Recording

    /// Nothing has been written anywhere yet.
    var isBlank: Bool {
        (isTracked || song.arrangement.count <= 1)
            && song.sections.allSatisfy { s in
                s.parts.values.allSatisfy { p in
                    p.clips.isEmpty
                        && p.lanes.allSatisfy { l in
                            l.source == .written && (l.steps.isEmpty || song.rhythm(l.rhythm)?.hits.isEmpty != false)
                        }
                }
            }
    }
    /// Gives an open-ended take room to run.
    func openUp() {
        var s = song
        if let id = sectionID, let i = s.sectionIndex(id) { s.sections[i].bars = 256 }
        engine.load(s, CompileOptions(scope: scope, loop: nil, jump: 0))
    }
    func record() {
        if recording == .audio {
            stop()
            return
        }
        if recording == .notes {
            finishNotes(stop: false)
            return
        }
        guard isOpen else { return }
        review = nil
        overlap = nil
        picked = []
        Preview.shared.stop()
        guard let t = track, t.kind != .bus, t.kind != .master else {
            notice = "Choose the track you want to record on."
            return
        }
        if t.kind == .audio {
            recordAudio()
            return
        }
        releaseAll()
        pedalled = []
        turned = []
        recording = .notes
        recordingTo = trackID
        mark = recent.count
        tab = .notes
        if midiDevices.isEmpty, !keysOpen {
            keysOpen = true
            keysForRecording = true
        }
        engine.metronome(true)
        if playing { return }  // join in where the music is
        openEnded = isBlank && !isTracked
        if openEnded { openUp() }
        if isTracked, isBlank {
            reload()
            engine.flush()
        }
        let bar = song.barLength
        let here = isTracked ? ((max(0, engine.beat()) + 0.3) / bar).rounded(.down) * bar : nil
        recordingFrom = loopRange?.lowerBound ?? here ?? 0
        engine.play(from: loopSection || openEnded ? 0 : loopRange?.lowerBound ?? here, countIn: countInBeats)
        playing = true
    }
    func finishNotes(stop: Bool) {
        releaseAll()
        if pedalDown { for p in pedalled { keepPlayed(p) } }
        pedalled = []
        let got = Array(recent.dropFirst(min(mark, recent.count))).filter { $0.beat >= -0.2 }.sorted { $0.on < $1.on }
        let wasOpen = openEnded
        recording = nil
        backToRecording()
        openEnded = false
        engine.metronome(metronome)
        if keysForRecording {
            keysOpen = false
            keysForRecording = false
        }
        if stop || got.isEmpty && wasOpen {
            engine.stop()
            playing = false
        }
        guard !got.isEmpty else {
            // Only the wheels were turned, over what's there already.
            if isTracked, let t = trackID, let b = turned.first?.beat,
                let u = song.regions(on: t).first(where: { $0.start <= b + 0.01 && $0.end > b })?.use.id
            {
                let n = stepMark
                useID = u
                regionsPicked = [u]
                keepTurned()
                joinSteps(from: n + 1)
            }
            reload(jump: wasOpen ? 0 : nil)
            return
        }
        if isTracked {
            let first = isBlank
            keepOnTrack(
                got.map {
                    ($0.beat, max(0.05, (HostTime.seconds($0.off) - HostTime.seconds($0.on)) * beatsPerSecond), $0.pitch, $0.velocity)
                })
            // You hear the first thing you played straight away, from its beginning.
            if first, !stop { reload(jump: recordingFrom) }
            return
        }
        var offset = 0.0
        if !loopSection, !wasOpen, let u = useID { offset = song.origin(of: u) ?? 0 }
        // Played ahead of the block, over another part of the song: it keeps its place in the bars. All of it at the block's start would be one big chord.
        let len = max(0.25, sectionLength)
        func into(_ b: Double) -> Double {
            b > -0.25 ? max(0, b) : (b.truncatingRemainder(dividingBy: len) + len).truncatingRemainder(dividingBy: len)
        }
        write(
            got.map {
                PlayedNote(
                    pitch: $0.pitch, start: into($0.beat - offset),
                    length: max(0.05, (HostTime.seconds($0.off) - HostTime.seconds($0.on)) * beatsPerSecond), velocity: $0.velocity)
            }, open: wasOpen)
        // You hear what you played straight away.
        if wasOpen {
            reload(jump: 0)
            if !stop {
                engine.play(from: 0)
                playing = true
            }
        }
    }
    /// Uses the most recent playing even though nothing was recording.
    func keepRecent() {
        releaseAll()
        var g: [Played] = []
        for p in recent.reversed() {
            if let l = g.last, HostTime.seconds(l.on) - HostTime.seconds(p.off) > 3 { break }
            g.append(p)
        }
        g.reverse()
        guard let first = g.first else {
            notice = "Play something first, then capture it."
            return
        }
        let k = beatsPerSecond
        let loose = g.contains { $0.beat < 0 }
        if isTracked {
            // Played while nothing ran, it goes where the playhead is.
            let bar = song.barLength
            let at = (max(0, engine.beat()) / bar).rounded(.down) * bar
            let t0 = HostTime.seconds(first.on)
            keepOnTrack(
                g.sorted { $0.on < $1.on }.map {
                    (
                        loose ? at + (HostTime.seconds($0.on) - t0) * k : $0.beat,
                        max(0.05, (HostTime.seconds($0.off) - HostTime.seconds($0.on)) * k), $0.pitch, $0.velocity
                    )
                })
            if !playing { play(from: at) }
            return
        }
        write(
            g.sorted { $0.on < $1.on }.map {
                PlayedNote(
                    pitch: $0.pitch, start: loose ? (HostTime.seconds($0.on) - HostTime.seconds(first.on)) * k : $0.beat,
                    length: max(0.05, (HostTime.seconds($0.off) - HostTime.seconds($0.on)) * k), velocity: $0.velocity)
            }, open: loose && isBlank)
        if !playing { play(from: 0) }
    }
    /// Notes that were played along with the song go into the region they fall in, which grows with them, or into a new one.
    private func keepOnTrack(_ all: [(beat: Double, length: Double, pitch: Int, velocity: Double)]) {
        guard let t = trackID, let first = all.map(\.beat).min(), let last = all.map({ $0.beat + $0.length }).max() else { return }
        let bar = song.barLength
        let a = max(0, ((first + 0.13) / bar).rounded(.down) * bar)
        let b = max(a + bar, ((last - 0.15) / bar).rounded(.up) * bar)
        let n = stepMark
        let there = song.regions(on: t).first { $0.start <= first + 0.13 && $0.end > first + 0.13 && $0.use.muted != true }
        var u = there?.use.id
        if let p = there, b > p.end + 0.01, p.length <= p.natural + 0.001 {
            // It grows as far as there's room.
            let next = song.regions(on: t).first { $0.start >= p.end - 0.01 }?.start ?? .infinity
            edit("record", label: "Record") { $0.trim(p.use.id, end: min(b, next)) }
        } else if there == nil {
            edit("record", label: "Record") { u = $0.newRegion(on: t, at: a, length: b - a) }
        }
        guard let u, let p = song.region(u) else { return }
        useID = u
        regionsPicked = [u]
        span = nil
        keepTurned()
        write(
            // In the order they were played: that's how the rounds of a loop are told apart.
            all.map { PlayedNote(pitch: $0.pitch, start: max(0, $0.beat - p.origin), length: $0.length, velocity: $0.velocity) },
            open: false)
        joinSteps(from: n + 1)
    }
    private func write(_ all: [PlayedNote], open: Bool) {
        let before = song
        var passes: [[PlayedNote]] = [[]]
        if open {
            passes = [all]
        } else {
            for n in all {
                if let l = passes.last?.last, n.start < l.start - 0.5 { passes.append([]) }
                passes[passes.count - 1].append(n)
            }
        }
        if isDrums {
            put(all, on: before, open: open)
            return
        }
        // A few stray notes at the end of the last time round don't count as a pass.
        let most = passes.map(\.count).max() ?? 0
        passes = passes.filter { $0.count * 3 >= most }
        // What was there stays, as with drums. Recording a second line once deleted the first without a word.
        let over = !gridNotes.isEmpty
        put(passes.last ?? all, on: before, open: open)
        if passes.count > 1 || over { review = Review(passes: passes, choice: passes.count - 1, before: before, over: over) }
    }
    /// Swaps in another pass, or all of them together.
    func choosePass(_ i: Int?, keep: Bool? = nil) {
        guard var r = review else { return }
        r.choice = i
        r.keep = keep ?? r.keep
        let n = stepMark
        put(i.map { r.passes[$0] } ?? r.passes.flatMap { $0 }, on: r.before, open: false, keep: r.keep)
        joinSteps(from: n)
        review = r
    }
    private func put(_ all: [PlayedNote], on base: Song, open: Bool, keep: Bool = true) {
        guard let t = track, let sid = sectionID else { return }
        // A first take starts where you started playing. Bars spent getting ready aren't part of it.
        let bar = song.barLength
        let wait = open ? (((all.map(\.start).min() ?? 0) + 0.13) / bar).rounded(.down) * bar : 0
        let played =
            wait > 0
            ? all.map {
                var n = $0
                n.start = max(0, n.start - wait)
                return n
            } : all
        let blank = isBlank && song == base || open
        let bars = open ? Listen.bars(played, bar: bar) : nil
        let len = bars.map { Double($0) * bar } ?? sectionLength
        let notes = played.map { n -> PlayedNote in
            var n = n
            n.start = n.start.truncatingRemainder(dividingBy: len)
            if len - n.start < 0.12 { n.start = 0 }
            return n
        }
        let triplet = Capture.isTriplet(notes.map(\.start))
        let grid = triplet ? 1.0 / 3 : 0.25
        var said: [String] = []
        edit("record") { s in
            s = base
            if let b = bars, let i = s.sectionIndex(sid) { s.sections[i].bars = b }
            // The first playing in a song tells us its key and chords, so everything added later fits.
            if blank, t.kind == .instrument, let k = Listen.key(played) {
                if k != s.key { said.append("in \(k.name)") }
                s.key = k
            }
            let place = isTracked ? useID.flatMap { s.region($0) } : nil
            let named = place.map { !s.chords(from: $0.start, to: $0.end).isEmpty } ?? (s.section(sid)?.chords.isEmpty == false)
            if t.kind == .instrument, let i = s.sectionIndex(sid), !named, Set(notes.map { mod($0.pitch, 12) }).count >= 3 {
                let c = Listen.chords(notes, length: len, bar: bar, key: s.key)
                if !c.isEmpty {
                    if let place {
                        let at = c.map { ChordEvent(beat: $0.beat + place.origin - place.start, chord: $0.chord) }
                        s.setHarmony(at, from: place.start, to: place.end)
                    } else {
                        s.sections[i].chords = c
                    }
                    said.append("chords " + c.map { $0.chord.symbol(flats: s.key.prefersFlats) }.joined(separator: ", "))
                }
            }
        }
        let cx = context ?? SectionContext(song: song, section: song.section(sid)!)
        editPart(nil, "record") { p, s in
            if t.kind == .drums {
                for (pitch, hits) in Dictionary(grouping: notes, by: \.pitch) {
                    var r = Capture.rhythm(taps: hits, name: DrumKit.slots.first { $0.0 == pitch }?.1 ?? "Pad", length: len, grid: grid)
                    if let i = p.lanes.firstIndex(where: { $0.steps.first?.notes.first?.pitch == pitch }) {
                        // Recording more drums adds to what's there.
                        if let old = s.rhythm(p.lanes[i].rhythm) {
                            for h in NoteEdit.repeated(old, to: len).hits where !r.hits.contains(where: { abs($0.time - h.time) < 0.12 }) {
                                r.hits.append(h)
                            }
                            r.hits.sort { $0.time < $1.time }
                        }
                        s.rhythms.append(r)
                        p.lanes[i].rhythm = r.id
                    } else {
                        s.rhythms.append(r)
                        p.lanes.append(
                            Lane(name: r.name, steps: [NoteStep([pitch])], rhythm: r.id, articulation: Articulation(.ring), follow: .off))
                    }
                }
            } else if keep, case let old = NoteEdit.solid(p, in: cx, rhythms: s.rhythms, feels: s.feels), !old.isEmpty {
                // A line of its own beside the ones that are there, or more on the one that was played before.
                let k = p.lanes.lastIndex { $0.name == "Played" && $0.source == .written }
                let line = k.map { p.lanes[$0] } ?? Lane(name: "Played", rhythm: "", articulation: Articulation(.played), follow: .off)
                let new = notes.map {
                    GridNote(lane: line.id, time: $0.start, pitch: $0.pitch - cx.transpose, velocity: $0.velocity, held: $0.length)
                }.filter { n in !old.contains { $0.pitch == n.pitch && abs($0.time - n.time) < 0.12 } }
                let (l, r) = NoteEdit.write(old.filter { $0.lane == line.id } + new, to: line, in: cx, grid: grid, name: "Played")
                s.rhythms.append(r)
                if let k { p.lanes[k] = l } else { p.lanes.append(l) }
                return
            } else {
                let hands: [(String, [PlayedNote])] =
                    Capture.hands(notes).map { [("Left hand", $0.low), ("Right hand", $0.high)] } ?? [("Played", notes)]
                p.lanes = hands.map { name, ns in
                    let l = Lane(name: name, rhythm: "", articulation: Articulation(.played), follow: .off)
                    let (l2, r) = NoteEdit.write(
                        ns.map {
                            GridNote(lane: l.id, time: $0.start, pitch: $0.pitch - cx.transpose, velocity: $0.velocity, held: $0.length)
                        }, to: l, in: cx, grid: grid, name: name)
                    s.rhythms.append(r)
                    return l2
                }
            }
            if p.feel == nil || p.feel == "straight" || p.feel == s.feels.first?.id { p.feel = triplet ? "triplet" : "straight" }
        }
        snap = grid
        laneID = nil
        if !said.isEmpty { notice = "Heard you playing " + said.joined(separator: ", ") + "." }
    }

    // MARK: Notes on the grid

    var gridNotes: [GridNote] {
        guard let p = part, let cx = context else { return [] }
        return NoteEdit.notes(p, in: cx, rhythms: song.rhythms)
    }
    /// Where each note is drawn: tightened, but without swing and drift, so the grid stays readable.
    func spans(_ notes: [GridNote]) -> [NoteKey: Span] {
        guard let p = part, let cx = context else { return [:] }
        return NoteEdit.spans(notes, p, in: cx, rhythms: song.rhythms, feels: song.feels).mapValues {
            Span(start: $0.start, length: $0.length)
        }
    }
    /// The notes with the lengths you see. Editing starts from these, so touching one note never changes another.
    var solidNotes: [GridNote] {
        let n = gridNotes
        let s = spans(n)
        return n.map {
            var x = $0
            if x.length == nil { x.length = s[NoteKey(x)]?.length }
            return x
        }
    }
    /// Notes of the other channels in this pattern.
    var ghostNotes: [GridNote] {
        guard let x = section, let cx = context else { return [] }
        if isTracked, let p = useID.flatMap({ song.region($0) }) {
            // What the other instruments play at the same time.
            let on = song.placed.filter { q in
                q.use.muted != true && q.start < p.origin + p.natural && q.end > p.origin
                    && song.track(of: q.use).flatMap { song.track($0) }.map { $0.kind == .instrument && $0.id != trackID && !$0.mute }
                        == true
            }
            let others = on.compactMap { q in song.section(q.use.section)?.parts.values.first }
            let used = Set(others.flatMap { $0.lanes.map(\.rhythm) })
            let rs = song.rhythms.filter { used.contains($0.id) }
            if let m = ghostMemo, m.parts == others, m.rhythms == rs, m.chords == cx.chords, m.length == p.origin { return m.notes }
            let n = on.flatMap { q -> [GridNote] in
                guard let y = song.effective(q.use), let t = y.track, let part = y.parts[t], let c = song.regionContext(q.use.id) else {
                    return []
                }
                let up = song.transposes(t) ? q.use.variation.transpose : 0
                let one = Resolver.resolve(part, in: c, rhythms: rs, feels: [])
                return stride(from: q.origin, to: q.end - 0.001, by: max(0.25, q.natural)).flatMap { o in
                    one.compactMap { h -> GridNote? in
                        let b = o + h.start
                        guard b >= q.start - 0.001, b < q.end, b >= p.origin - 0.001, b < p.origin + p.natural else { return nil }
                        return GridNote(lane: "", time: b - p.origin, pitch: h.pitch + up, length: h.length)
                    }
                }
            }
            ghostMemo = (others, rs, cx.chords, p.origin, n)
            return n
        }
        // Worked out again only when the other channels change, never while you drag a note in this one.
        let others = song.parts.filter { $0.kind == .instrument && $0.id != trackID && !$0.mute }.compactMap { x.parts[$0.id] }
        let used = Set(others.flatMap { $0.lanes.map(\.rhythm) })
        let rs = song.rhythms.filter { used.contains($0.id) }
        if let m = ghostMemo, m.parts == others, m.rhythms == rs, m.chords == cx.chords, m.length == cx.length { return m.notes }
        let n = others.flatMap {
            Resolver.resolve($0, in: cx, rhythms: rs, feels: []).map {
                GridNote(lane: "", time: $0.start, pitch: $0.pitch, length: $0.length)
            }
        }
        ghostMemo = (others, rs, cx.chords, cx.length, n)
        return n
    }
    var pickedNotes: [GridNote] { gridNotes.filter { picked.contains(NoteKey($0)) } }
    /// Replaces the part's notes with an edited set.
    func setNotes(_ notes: [GridNote], select: [GridNote]? = nil, key: String? = nil) {
        guard let cx = context else { return }
        let g = song.feel(part?.feel)?.grid ?? 0.25
        let name = track?.name ?? "Line"
        let art = Library.preset(track?.sound?.preset ?? "").articulation
        editPart(nil, key) { p, s in
            if p.lanes.isEmpty, let id = notes.first?.lane {
                p.lanes = [
                    Lane(id: id, name: name, rhythm: "", articulation: art.style == .cut ? Articulation(.legato) : art, follow: .off)
                ]
            }
            for i in p.lanes.indices {
                let (l, r) = NoteEdit.write(notes, to: p.lanes[i], in: cx, grid: g)
                p.lanes[i] = l
                s.rhythms.append(r)
            }
        }
        if let select { picked = Set(select.map(NoteKey.init)) }
    }
    /// A note moved in time. A step finer than the feel's grid is a decision, so the note then stays exactly there instead of being tightened back.
    func moved(_ n: GridNote, by dt: Double, _ span: Span? = nil) -> GridNote {
        guard abs(dt) > 1e-9 else { return n }
        var n = n
        let g = song.feel(part?.feel)?.grid ?? 0.25
        let k = dt / g
        if n.exact || abs(k - k.rounded()) < 0.001 {
            n.time += dt
        } else {
            n.time = (span?.start ?? n.time) + dt
            n.exact = true
        }
        return n
    }
    func addNote(at t: Double, _ pitch: Int) {
        let id = lane?.id ?? newID()
        let n = GridNote(lane: id, time: t, pitch: pitch, length: min(newLength, max(0.0625, sectionLength - t)), exact: true)
        var all = solidNotes.filter { !($0.lane == id && $0.pitch == pitch && abs($0.time - t) < 0.02) }
        all.append(n)
        setNotes(all, select: [n])
        hear([pitch])
    }
    func changePicked(_ key: String? = nil, solid: Bool = true, _ f: (inout GridNote) -> Void) {
        var all = solid ? solidNotes : gridNotes
        var now: [GridNote] = []
        for i in all.indices where picked.contains(NoteKey(all[i])) {
            f(&all[i])
            all[i].time = min(sectionLength - 0.01, max(0, all[i].time))
            all[i].pitch = min(120, max(12, all[i].pitch))
            now.append(all[i])
        }
        setNotes(all, select: now, key: key)
    }
    /// Moves the selected notes with the arrow keys.
    func nudgePicked(_ dt: Double, _ pitch: (Int) -> Int) {
        let s = spans(gridNotes)
        changePicked("nudge") { n in
            n = self.moved(n, by: dt, s[NoteKey(n)])
            n.pitch = pitch(n.pitch)
        }
    }
    /// Puts notes exactly on the grid: the selected ones, or all of them. On drums, every hit of the channel.
    func quantize() {
        let g = snap > 0.03 ? snap : 0.25
        if let v = surface as? TuneCanvas, tuning, track?.kind == .audio { return v.quantize() }
        if track?.kind == .instrument, !gridNotes.isEmpty {
            let k = picked
            let all = solidNotes
            var now: [GridNote] = []
            let new = all.map { n -> GridNote in
                guard k.isEmpty || k.contains(NoteKey(n)) else { return n }
                var n = n
                n.time = min(sectionLength - g, max(0, (n.time / g).rounded() * g))
                n.exact = true
                now.append(n)
                return n
            }
            asOne("Quantize Notes") { setNotes(new, select: k.isEmpty ? [] : now) }
        } else if isDrums, part?.lanes.isEmpty == false {
            editPart(label: "Quantize Notes") { p, s in
                for i in p.lanes.indices {
                    guard var r = s.rhythm(p.lanes[i].rhythm) else { continue }
                    r.id = newID()
                    for h in r.hits.indices {
                        r.hits[h].time = min(r.length - r.grid, max(0, (r.hits[h].time / r.grid).rounded() * r.grid))
                        r.hits[h].exact = true
                    }
                    s.rhythms.append(r)
                    p.lanes[i].rhythm = r.id
                }
            }
        } else {
            NSSound.beep()
        }
    }
    /// Works on the selected notes, or on all of them when none are.
    func use(_ tool: NoteTool) {
        if isDrums, tool.forDrums, let p = part, !p.lanes.isEmpty {
            let n = sectionLength
            editPart(label: tool.title) { p, s in
                for i in p.lanes.indices {
                    guard let r = s.rhythm(p.lanes[i].rhythm) else { continue }
                    let q = tool.apply(NoteEdit.repeated(r, to: n))
                    s.rhythms.append(q)
                    p.lanes[i].rhythm = q.id
                }
            }
            return
        }
        guard track?.kind == .instrument, !gridNotes.isEmpty else {
            NSSound.beep()
            return
        }
        let k = picked
        let all = solidNotes
        let mine = all.filter { k.isEmpty || k.contains(NoteKey($0)) }
        let new = tool.apply(mine, key: keyHere, tempo: section?.tempo ?? song.tempo, length: sectionLength)
        asOne(tool.title) { setNotes(k.isEmpty ? new : all.filter { !k.contains(NoteKey($0)) } + new, select: k.isEmpty ? [] : new) }
        if tool == .half { left(mine.count - new.count) }
    }
    /// Muted when any of the selected notes still sounds, otherwise they all come back.
    func muteNotes() {
        let n = pickedNotes
        guard !n.isEmpty else { return }
        use(n.contains { !$0.muted } ? .mute : .unmute)
    }
    func deletePicked() {
        let k = picked
        guard !k.isEmpty else { return }
        setNotes(solidNotes.filter { !k.contains(NoteKey($0)) }, select: [])
    }
    func pickAll() { if track?.kind == .instrument { picked = Set(gridNotes.map(NoteKey.init)) } }
    var canPaste: Bool { !clipboard.isEmpty && track?.kind == .instrument }
    func copyPicked() {
        let p = solidNotes.filter { picked.contains(NoteKey($0)) }
        if !p.isEmpty {
            clipboard = p
            pasteAt = nil
        }
    }
    func cutPicked() {
        let at = pickedNotes.map(\.time).min()
        copyPicked()
        deletePicked()
        pasteAt = at
    }
    /// Puts copied notes where you last clicked, or right after the ones they came from.
    func pasteNotes() {
        guard canPaste, let first = clipboard.map(\.time).min(), let last = clipboard.map({ $0.time + ($0.length ?? 0.25) }).max() else {
            return
        }
        let bar = song.barLength
        let span = last - first
        let unit = span > bar * 0.75 ? bar : 1
        let base = (first / unit).rounded(.down) * unit
        let at = pasteAt.map { $0 } ?? base + ((last - base) / unit - 0.01).rounded(.up) * unit
        let dt = pasteAt == nil ? at - base : at - first
        let id = lane?.id ?? newID()
        let all = clipboard.map { n -> GridNote in
            var n = n
            n.time += dt
            n.lane = id
            return n
        }
        let new = all.filter { $0.time < sectionLength - 0.01 }
        guard !new.isEmpty else {
            notice = "There's no room there. Click where the notes should start, then paste."
            return
        }
        let k = Set(new.map(NoteKey.init))
        setNotes(solidNotes.filter { !k.contains(NoteKey($0)) } + new, select: new)
        clipboard = all
        pasteAt = nil
        left(all.count - new.count)
    }
    /// Notes past the end of the pattern stay out. Without a word they'd simply be missing.
    private func left(_ n: Int) {
        if n > 0 {
            notice =
                "\(n) note\(n == 1 ? "" : "s") didn't fit into the \(isTracked ? "region" : "pattern"). Undo, make it longer, then try again."
        }
    }
    func duplicatePicked() {
        let p = pickedNotes
        guard let a = p.map(\.time).min(), let b = p.map(\.time).max() else { return }
        let span = max(1, ((b - a) + 0.25).rounded(.up))
        let bar = song.barLength
        let step = span <= 1 ? 1 : span <= 2 ? 2 : (span / bar).rounded(.up) * bar
        let all = p.map {
            var n = $0
            n.time += step
            return n
        }
        let new = all.filter { $0.time < sectionLength - 0.01 }
        guard !new.isEmpty else {
            notice = "There's no room after these notes. Make the \(isTracked ? "region" : "pattern") longer first."
            return
        }
        let k = Set(new.map(NoteKey.init))
        setNotes(solidNotes.filter { !k.contains(NoteKey($0)) } + new, select: new)
        left(all.count - new.count)
    }
    func hear(_ pitches: [Int], _ v: Double = 0.75) {
        guard !playing || pitches.count == 1, let t = trackID else { return }
        let up = context?.transpose ?? 0
        for p in pitches { engine.audition(t, min(127, max(0, p + up)), v, seconds: 0.35) }
    }

    // MARK: Drum patterns

    /// Changes one drum's hits over the whole visible pattern.
    func editDrum(_ lane: ID, _ key: String? = nil, _ f: @escaping (inout Rhythm) -> Void) {
        let n = sectionLength
        editPart(nil, key) { p, s in
            guard let i = p.lanes.firstIndex(where: { $0.id == lane }), let r = s.rhythm(p.lanes[i].rhythm) else { return }
            var q = NoteEdit.repeated(r, to: n)
            f(&q)
            if q == r { return }
            if s.usage(ofRhythm: r.id) <= 1, !editsHere, let k = s.rhythms.firstIndex(where: { $0.id == r.id }) {
                s.rhythms[k] = q
            } else {
                q.id = newID()
                s.rhythms.append(q)
                p.lanes[i].rhythm = q.id
            }
        }
    }

    func stepSound(_ d: Int) {
        guard let t = track, let n = t.sound?.preset else { return }
        let c = t.kind == .drums ? "Drums" : Library.preset(n).category
        let l = Library.presets.filter { $0.category == c }
        guard let i = l.firstIndex(where: { $0.name == n }) else { return }
        choose(l[mod(i + d, l.count)])
    }
}

extension AppModel {
    // MARK: Whole-song helpers

    static let lengths: [(Articulation.Style, String)] = [
        (.legato, "Legato"), (.short, "Staccato"), (.ring, "Sustain"), (.played, "As Played"),
    ]
    /// One length for every note of the channel.
    var lengthStyle: Articulation.Style { lane?.articulation.style == .cut ? .legato : lane?.articulation.style ?? .legato }
    /// Sets every fader from how loud each track really is.
    func balance() {
        guard isOpen, !balancing else { return }
        balancing = true
        let s = song
        let st = engine.store
        Task {
            let v = await Task.detached { Balancer.levels(s, store: st) }.value
            balancing = false
            guard song.tracks.map(\.id) == s.tracks.map(\.id) else { return }
            guard !v.isEmpty else {
                notice = "Nothing plays yet, so there's nothing to balance."
                return
            }
            edit(label: "Balance Levels") { d in for (t, x) in v { if let i = d.trackIndex(t) { d.tracks[i].volume = x } } }
            notice = "Levels balanced. Trust your ears from here."
            Memory.giveBack()
        }
    }
    /// Works out the key from everything that's played.
    func findKey() {
        guard let k = Balancer.key(song) else {
            notice = "There aren't enough different notes yet to tell the key."
            return
        }
        if k == song.key {
            notice = "The key is \(k.name), as set."
        } else {
            edit(label: "Change Key") { $0.key = k }
            notice = "It sounds like \(k.name)."
        }
    }
    /// The lines the length and feel controls act on: the chosen one, or all of them.
    private func eachLane(_ key: String? = nil, _ f: @escaping (inout Lane) -> Void) {
        let only = laneID
        editPart(nil, key) { p, _ in for i in p.lanes.indices where only == nil || p.lanes[i].id == only { f(&p.lanes[i]) } }
    }
    func setLength(_ s: Articulation.Style) {
        eachLane { l in
            l.articulation.style = s
            for i in l.steps.indices {
                l.steps[i].articulation = nil
                for k in l.steps[i].notes.indices { l.steps[i].notes[k].length = nil }
            }
        }
    }
    func setShort(_ v: Double) { eachLane("short") { $0.articulation.amount = min(0.95, max(0.05, v)) } }
    func stretchPicked(_ k: Double) {
        guard var p = part, let cx = context else { return }
        p.muted = false
        let r = Resolver.resolve(p, in: cx, rhythms: song.rhythms, feels: song.feels)
        changePicked { n in
            let now =
                r.isEmpty
                ? 0.5
                : n.length ?? r.filter { $0.lane == n.lane && $0.pitch == n.pitch + cx.transpose }.min {
                    abs($0.raw - n.time) < abs($1.raw - n.time)
                }?.length ?? 0.5
            n.length = min(self.sectionLength, max(0.0625, now * k))
        }
    }
    func readChords() {
        guard let s = section else { return }
        let n = gridNotes.map { PlayedNote(pitch: $0.pitch, start: $0.time, length: $0.held ?? $0.length ?? 1, velocity: $0.velocity) }
        let c = Listen.chords(n, length: song.length(of: s), bar: song.barLength, key: song.key)
        guard !c.isEmpty else {
            notice = "There are no clear chords in this track."
            return
        }
        setChords(c)
        notice = "Chords: " + c.map { $0.chord.symbol(flats: song.key.prefersFlats) }.joined(separator: ", ") + "."
    }
    func setBars(_ n: Int) {
        guard let id = sectionID else { return }
        sayingCut(id) { edit("bars", label: "Change Length") { $0.setBars(n, section: id) } }
    }
    func doubleSection() {
        guard let id = sectionID else { return }
        sayingCut(id) { edit(label: isTracked ? "Double the Region" : "Double the Pattern") { $0.double(section: id) } }
    }
    /// Says so when a block couldn't grow along, or the new bars would be missed in the song without a word.
    private func sayingCut(_ id: ID, _ f: () -> Void) {
        func whole() -> Set<ID> { Set(song.arrangement.filter { $0.section == id && $0.span == nil }.map(\.id)) }
        let was = whole()
        f()
        let cut = was.subtracting(whole()).count
        if cut > 0, let x = song.section(id) {
            notice =
                "\(x.name) has \(x.bars) bars now. In the playlist \(cut == 1 ? "its block stays" : "\(cut) blocks stay") as long as before, because another one follows. Move that one, then pull the right edge."
        }
    }
}
