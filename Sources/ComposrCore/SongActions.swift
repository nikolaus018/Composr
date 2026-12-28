import Foundation

/// Changes that touch many places at once. Shared by the app and by assistants.
extension Song {
    /// A new length. Chords repeat to fill a longer section and are cut from a shorter one.
    public mutating func setBars(_ n: Int, section id: ID) {
        guard let i = sectionIndex(id), n >= 1 else { return }
        let old = length(of: sections[i])
        // Counted in the bars of the place it's played at first.
        let bar = barLength(at: placed.first { $0.use.section == id }?.start ?? 0)
        let new = Double(n) * bar
        func fit(_ base: [ChordEvent]) -> [ChordEvent] {
            guard !base.isEmpty else { return base }
            var c = base
            var k = 1.0
            while k * old < new - 0.01 {
                c += base.map { ChordEvent(beat: $0.beat + k * old, chord: $0.chord) }
                k += 1
            }
            return c.filter { $0.beat < new - 0.01 }
        }
        // A block grows with its pattern as far as there's room in its row. It never slides over the next one, where both would play at once and one be hidden.
        let blocks = placed
        for u in arrangement.indices where arrangement[u].section == id && arrangement[u].span == nil {
            guard new > old, let at = arrangement[u].at, let me = blocks.first(where: { $0.use.id == arrangement[u].id }) else { continue }
            let row = arrangement[u].row ?? 0
            // Only what's cut off the front beyond whole rounds of the pattern counts.
            let grown = at + new - (arrangement[u].skip ?? 0).truncatingRemainder(dividingBy: new)
            if let next = blocks.filter({
                $0.use.id != me.use.id && ($0.use.row ?? 0) == row && $0.start >= me.end - 0.01 && $0.start < grown - 0.01
            }).map(\.start).min(), next > at + 0.01 {
                arrangement[u].span = next - at
            }
        }
        sections[i].bars = n
        sections[i].beats = abs(bar - barLength) < 1e-9 ? nil : new
        sections[i].chords = fit(sections[i].chords)
        for u in arrangement.indices where arrangement[u].section == id {
            if let s = arrangement[u].span, abs(s - (new - (arrangement[u].skip ?? 0))) < 0.01 { arrangement[u].span = nil }
        }
        for u in arrangement.indices where arrangement[u].section == id {
            if let c = arrangement[u].variation.chords { arrangement[u].variation.chords = fit(c) }
        }
    }
    /// A new time signature. Blocks and chords stay in the bars they were in, and notes keep their timing: only the bar lines move.
    public mutating func setMeter(_ top: Int, _ bottom: Int) {
        inAlternatives { $0.remeter(top, bottom) }
        remeter(top, bottom)
    }
    private mutating func remeter(_ top: Int, _ bottom: Int) {
        guard (1...32).contains(top), [1, 2, 4, 8, 16, 32].contains(bottom), top != meterTop || bottom != meterBottom else { return }
        let old = barLength
        pin()
        let was = sections.map(length(of:))
        meterTop = top
        meterBottom = bottom
        let new = barLength
        guard abs(new - old) > 1e-9 else { return }
        func bars(_ b: Double) -> Double {
            let k = (b / old + 1e-6).rounded(.down)
            let rest = max(0, b - k * old)
            return k * new + (rest < 1e-6 ? 0 : min(rest, max(0, new - 0.25)))
        }
        // What belongs to the whole song stays in its bars as well: chords, parts, changes of tempo and key, automation.
        harmony = harmony.map { fit($0, .infinity) }
        markers = markers?.compactMap { m in
            let a = bars(m.at)
            let l = bars(m.end) - a
            return l > 0.01 ? Marker(id: m.id, name: m.name, at: a, length: l, color: m.color) : nil
        }
        tempoTrack = tempoTrack?.map { TempoChange(beat: bars($0.beat), bpm: $0.bpm, glide: $0.glide == true) }
        keyTrack = keyTrack?.map { KeyChange(beat: bars($0.beat), key: $0.key) }
        end = end.map(bars)
        for i in tracks.indices {
            for k in (tracks[i].automation ?? []).indices {
                tracks[i].automation![k].points = tracks[i].automation![k].points.map {
                    var q = $0
                    q.beat = bars(q.beat)
                    return q
                }
            }
        }
        func fit(_ c: [ChordEvent], _ end: Double) -> [ChordEvent] {
            var o: [ChordEvent] = []
            for e in c.sorted(by: { $0.beat < $1.beat }) {
                let b = bars(e.beat)
                if b < end - 0.01, o.last.map({ abs($0.beat - b) > 0.01 }) != false { o.append(ChordEvent(beat: b, chord: e.chord)) }
            }
            return o
        }
        for i in arrangement.indices {
            if let a = arrangement[i].at { arrangement[i].at = bars(a) }
            if let n = arrangement[i].span { arrangement[i].span = max(0.25, n / old * new) }
            if let k = arrangement[i].skip { arrangement[i].skip = bars(k) }
            if let c = arrangement[i].variation.chords, let k = sectionIndex(arrangement[i].section) {
                arrangement[i].variation.chords = fit(c, length(of: sections[k]))
            }
        }
        for i in sections.indices {
            sections[i].chords = fit(sections[i].chords, length(of: sections[i]))
            for (t, var p) in sections[i].parts {
                for l in p.lanes.indices {
                    guard let r = rhythm(p.lanes[l].rhythm), r.length < was[i] - 0.01 || r.hits.isEmpty,
                        p.lanes[l].restart == .flow || p.lanes[l].steps.count <= 1
                    else { continue }
                    // A short rhythm that went round and round is written out, or it would drift against the new bars.
                    var q = r.hits.isEmpty ? Rhythm(name: r.name, length: new, grid: r.grid) : NoteEdit.repeated(r, to: was[i])
                    q.id = newID()
                    rhythms.append(q)
                    p.lanes[l].rhythm = q.id
                }
                sections[i].parts[t] = p
            }
        }
    }
    /// Moves chords, written notes and the key together. Drums and sliced recordings stay where they are.
    public mutating func transpose(_ n: Int) {
        func lanes(_ l: inout [Lane]) {
            for i in l.indices {
                l[i].center += l[i].source == .written ? 0 : n
                for k in l[i].steps.indices {
                    l[i].steps[k].over = l[i].steps[k].over?.transposed(n)
                    for q in l[i].steps[k].notes.indices { l[i].steps[k].notes[q].pitch += n }
                }
            }
        }
        let fixed = Set(tracks.filter { $0.kind == .drums || $0.sound?.sampler?.slices.isEmpty == false }.map(\.id))
        key = Key(key.tonic + n, key.scale)
        keyTrack = keyTrack?.map { KeyChange(beat: $0.beat, key: Key($0.key.tonic + n, $0.key.scale)) }
        harmony = harmony?.map { ChordEvent(beat: $0.beat, chord: $0.chord.transposed(n)) }
        func all(_ x: inout [Section]) {
            for i in x.indices {
                x[i].chords = x[i].chords.map { ChordEvent(beat: $0.beat, chord: $0.chord.transposed(n)) }
                for (t, var p) in x[i].parts where !fixed.contains(t) {
                    lanes(&p.lanes)
                    x[i].parts[t] = p
                }
            }
        }
        all(&sections)
        // Other versions of a track wait in the same key, or switching to one would sound wrong.
        for i in tracks.indices { for k in (tracks[i].alternatives ?? []).indices { all(&tracks[i].alternatives![k].sections) } }
        for i in arrangement.indices {
            arrangement[i].variation.chords = arrangement[i].variation.chords?.map {
                ChordEvent(beat: $0.beat, chord: $0.chord.transposed(n))
            }
            for (t, var p) in arrangement[i].variation.parts where !fixed.contains(t) {
                lanes(&p.added)
                for (l, var q) in p.lanes {
                    if var st = q.steps {
                        for k in st.indices {
                            st[k].over = st[k].over?.transposed(n)
                            for z in st[k].notes.indices { st[k].notes[z].pitch += n }
                        }
                        q.steps = st
                    }
                    if let c = q.center { q.center = c + n }
                    p.lanes[l] = q
                }
                arrangement[i].variation.parts[t] = p
            }
        }
    }
    /// Whether moving a block up or down moves this track. On drums and sliced recordings, a key picks a sound.
    public func transposes(_ t: ID) -> Bool { track(t).map { $0.kind != .drums && $0.sound?.sampler?.slices.isEmpty != false } ?? true }
    /// Names the harmony of a pattern, or of one block. Chords are a label: not one note moves.
    public mutating func setChords(_ c: [ChordEvent]?, section id: ID, use: ID? = nil) {
        settle(section: id)
        if let use {
            if let i = arrangement.firstIndex(where: { $0.id == use }) { arrangement[i].variation.chords = c }
        } else if let i = sectionIndex(id) {
            sections[i].chords = c ?? []
        }
    }
    /// Songs from before could hold notes that moved with the chords. Writes them down as they sound now, so naming chords can't change them any more.
    public mutating func settle(section id: ID) {
        guard let i = sectionIndex(id) else { return }
        func written(_ p: Part, _ cx: SectionContext, _ made: inout [Rhythm]) -> Part {
            var p = p
            for k in p.lanes.indices where p.lanes[k].source == .written && p.lanes[k].follow != .off {
                var still = p.lanes[k]
                still.follow = .off
                guard let r = rhythm(still.rhythm) else { continue }
                let now = NoteEdit.notes(Part(lanes: [p.lanes[k]]), in: cx, rhythms: [r])
                if now.map(\.pitch) == NoteEdit.notes(Part(lanes: [still]), in: cx, rhythms: [r]).map(\.pitch) {
                    p.lanes[k] = still
                } else {
                    let (l, q) = NoteEdit.write(now, to: p.lanes[k], in: cx, grid: r.grid)
                    p.lanes[k] = l
                    made.append(q)
                }
            }
            return p
        }
        var made: [Rhythm] = []
        let uses = arrangement.indices.filter {
            arrangement[$0].section == id && (!arrangement[$0].variation.parts.isEmpty || arrangement[$0].variation.chords != nil)
        }
        let seen = uses.map { effective(arrangement[$0]) }
        let cx = SectionContext(song: self, section: sections[i])
        for (t, p) in sections[i].parts { sections[i].parts[t] = written(p, cx, &made) }
        // A block that differs keeps sounding the way it did.
        for (u, s) in zip(uses, seen) {
            guard let s else { continue }
            let cx = SectionContext(song: self, section: s)
            for (t, p) in s.parts { arrangement[u].variation.setPart(t, base: sections[i].parts[t], edited: written(p, cx, &made)) }
        }
        rhythms += made
    }
    /// Regions of a track that's gone go too. Empty and out of sight, they'd make the song longer than it is.
    mutating func dropLostRegions() {
        let there = Set(tracks.map(\.id))
        let lost = Set(sections.filter { $0.track.map { !there.contains($0) } == true }.map(\.id))
        guard !lost.isEmpty else { return }
        sections.removeAll { lost.contains($0.id) }
        arrangement.removeAll { lost.contains($0.section) }
    }
    /// Takes a track out everywhere, including what listens or sends to it.
    public mutating func remove(track id: ID) {
        guard track(id)?.kind != .master else { return }
        tracks.removeAll { $0.id == id }
        dropLostRegions()
        for i in sections.indices { sections[i].parts[id] = nil }
        for i in arrangement.indices { arrangement[i].variation.parts[id] = nil }
        for i in tracks.indices {
            tracks[i].sends[id] = nil
            tracks[i].preSends?.remove(id)
            if tracks[i].output == id { tracks[i].output = nil }
            for k in tracks[i].effects.indices where tracks[i].effects[k].sidechain == id { tracks[i].effects[k].sidechain = nil }
        }
    }

    /// How finely the drums' steps divide the bar. Steps that already hold something stay where they are.
    public mutating func setGrid(_ g: Double, section id: ID) {
        guard let i = sectionIndex(id) else { return }
        for t in tracks where t.kind == .drums {
            guard var p = sections[i].parts[t.id] else { continue }
            for k in p.lanes.indices {
                if var r = rhythm(p.lanes[k].rhythm) {
                    r.id = newID()
                    r.grid = g
                    rhythms.append(r)
                    p.lanes[k].rhythm = r.id
                }
            }
            sections[i].parts[t.id] = p
        }
    }
    /// One swing for everything in the pattern. Feels used elsewhere, and the ones every song comes with, are copied first.
    public mutating func setSwing(_ v: Double, section id: ID) {
        guard let i = sectionIndex(id) else { return }
        var made: [ID: ID] = [:]
        for t in sections[i].parts.keys.sorted() {
            let old = sections[i].parts[t]?.feel ?? "straight"
            if made[old] == nil {
                var f = feel(old) ?? FeelLibrary.all[0]
                f.swing = v
                if FeelLibrary.all.contains(where: { $0.id == f.id }) || f.id == "straight12"
                    || sections.contains(where: { $0.id != id && $0.parts.values.contains { $0.feel == old } })
                    || arrangement.contains(where: { $0.variation.parts.values.contains { $0.feel == old } })
                {
                    f.id = newID()
                    f.name = "Pattern feel"
                    feels.append(f)
                } else if let k = feels.firstIndex(where: { $0.id == f.id }) {
                    feels[k] = f
                }
                made[old] = f.id
            }
            sections[i].parts[t]?.feel = made[old]
        }
    }
    /// The groove a new part starts with: the one the pattern has as a whole. A straight guitar over swung drums sounds like a mistake.
    public func groove(of sec: Section) -> ID {
        let ids = sec.parts.filter { !$0.value.lanes.isEmpty }.compactMap { $0.value.feel }
        let top = Dictionary(grouping: ids) { $0 }.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }
        guard let top, top.value.count * 2 >= ids.count, let f = feel(top.key),
            top.value.count > 1 || ["Pattern feel", "Shared groove"].contains(f.name)
        else { return "straight" }
        return top.key
    }
    /// Twice as long. Notes and steps go on by themselves; recordings and curves are written out again.
    public mutating func double(section id: ID) {
        guard let i = sectionIndex(id), sections[i].bars <= 128 else { return }
        let l = length(of: sections[i])
        setBars(sections[i].bars * 2, section: id)
        for (t, var p) in sections[i].parts {
            p.clips += p.clips.map {
                var c = $0
                c.id = newID()
                c.start += l
                return c
            }
            for k in (p.controls ?? []).indices {
                p.controls![k].points += p.controls![k].points.map {
                    var q = $0
                    q.beat += l
                    return q
                }
            }
            for k in p.automation.indices {
                p.automation[k].points += p.automation[k].points.map {
                    var q = $0
                    q.beat += l
                    return q
                }
            }
            sections[i].parts[t] = p
        }
    }
    /// Takes out everything that's played, but leaves the drum rows ready for new steps.
    public mutating func clear(section id: ID) {
        guard let i = sectionIndex(id) else { return }
        for (t, var p) in sections[i].parts {
            if track(t)?.kind == .drums {
                for k in p.lanes.indices {
                    let r = Rhythm(name: p.lanes[k].name, length: barLength, grid: rhythm(p.lanes[k].rhythm)?.grid ?? 0.25)
                    rhythms.append(r)
                    p.lanes[k].rhythm = r.id
                }
                p.automation = []
            } else {
                p = Part(feel: p.feel)
            }
            sections[i].parts[t] = p.isEmpty ? nil : p
        }
    }
}

// MARK: Listening to a piece of a song

extension Song {
    /// Only what plays between two beats, moved to the start.
    public func excerpt(_ a: Double, _ b: Double) -> Song {
        var s = self
        s.pin()
        let keep = Set(s.placed.filter { $0.use.muted != true && $0.start < b - 0.01 && $0.end > a + 0.01 }.map(\.use.id))
        s.arrangement.removeAll { !keep.contains($0.id) }
        for id in s.arrangement.map(\.id) {
            if let p = s.placed.first(where: { $0.use.id == id }), p.start < a { s.pullFront(of: id, to: a) }
        }
        for p in s.placed {
            guard let i = s.arrangement.firstIndex(where: { $0.id == p.use.id }) else { continue }
            s.arrangement[i].span = min(p.end, b) - p.start
            s.arrangement[i].at = p.start - a
        }
        for i in s.tracks.indices { s.tracks[i].automation = s.tracks[i].automation?.compactMap { $0.slice(a, b) } }
        return s
    }
    /// Where the stretch of this many beats begins in which the most channels play. The earliest, if several are as full.
    public func fullest(_ beats: Double) -> Double {
        let p = placed.filter { $0.use.muted != true }
        let end = p.map(\.end).max() ?? 0
        guard end > beats else { return 0 }
        let busy = p.map { q in
            (
                q.start, q.end,
                Set(effective(q.use)?.parts.filter { t, x in !x.muted && track(t)?.mute != true && !silent(x) }.keys.map { $0 } ?? [])
            )
        }
        var best = (0.0, -1.0)
        for a in stride(from: 0, through: end - beats, by: barLength * 2) {
            var n = 0.0
            for k in 0..<4 {
                let at = a + (Double(k) + 0.5) * beats / 4
                n += Double(busy.filter { $0.0 <= at && $0.1 > at }.reduce(into: Set<ID>()) { $0.formUnion($1.2) }.count)
            }
            if n > best.1 + 0.01 { best = (a, n) }
        }
        return best.0
    }
}
