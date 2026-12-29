import Foundation

/// Working on regions of a song made of tracks. A region is named by the id of its block.
extension Song {
    public func region(_ id: ID) -> Placed? {
        // One region says itself where it is, so the others needn't be worked out.
        guard let u = arrangement.first(where: { $0.id == id }), let n = section(u.section).map(length) else { return nil }
        guard let at = u.at else { return placed.first { $0.use.id == id } }
        let k = n > 0 ? (u.skip ?? 0).truncatingRemainder(dividingBy: n) : 0
        return Placed(use: u, start: at, length: u.span ?? n - k, natural: n, skip: k)
    }
    private func useIndex(_ id: ID) -> Int? { arrangement.firstIndex { $0.id == id } }
    public func trackKind(of u: ID) -> TrackKind? {
        useIndex(u).flatMap { track(of: arrangement[$0]) }.flatMap { track($0)?.kind }
    }
    /// What a region's notes are read with: its length and the chords under it.
    public func regionContext(_ u: ID) -> SectionContext? {
        guard let p = region(u), let s = effective(p.use) else { return nil }
        var c = SectionContext(song: self, section: s)
        c.key = key(at: p.start)
        c.bar = barLength(at: p.start)
        if c.chords.isEmpty { c.chords = chords(from: p.origin, to: p.origin + p.natural) }
        return c
    }
    /// The recording in a region, when it holds one.
    public func clip(in u: ID) -> AudioClip? {
        guard let i = useIndex(u), let s = section(arrangement[i].section), let t = s.track else { return nil }
        return s.parts[t]?.clips.first
    }

    // MARK: Content of its own

    /// Gives a region content of its own, so editing it leaves its linked copies alone.
    public mutating func unlink(_ u: ID) {
        guard let i = useIndex(u), isLinked(arrangement[i].section), var s = section(arrangement[i].section) else { return }
        s.id = newID()
        renew(&s)
        sections.append(s)
        arrangement[i].section = s.id
    }
    /// Rhythms and recordings of a copied region get names of their own, so nothing is shared by accident.
    private mutating func renew(_ s: inout Section) {
        for (t, var p) in s.parts {
            for k in p.lanes.indices {
                guard var r = rhythm(p.lanes[k].rhythm) else { continue }
                r.id = newID()
                rhythms.append(r)
                p.lanes[k].rhythm = r.id
            }
            for k in p.clips.indices { p.clips[k].id = newID() }
            s.parts[t] = p
        }
    }
    /// Makes a recording exactly as long as its region, so its fades and edges are the region's.
    mutating func bake(_ u: ID) {
        guard let i = useIndex(u), let p = region(u), let c = clip(in: u), p.length <= p.natural - p.skip + 0.001 else { return }
        guard p.skip > 1e-6 || abs(p.length - p.natural) > 1e-6 || isLinked(arrangement[i].section) else { return }
        unlink(u)
        guard let k = sectionIndex(arrangement[i].section), let t = sections[k].track else { return }
        var x = sections[k].parts[t]!.clips[0]
        x.trimEnd(to: p.skip + p.length)
        if p.skip > 1e-6 {
            x.trimStart(by: p.skip)
            x.fadeIn = min(x.fadeIn, 0.005)
            x.fadeInCurve = nil
        }
        if p.skip + p.length < c.length - 1e-6 {
            x.fadeOut = min(x.fadeOut, 0.01)
            x.fadeOutCurve = nil
        }
        x.start = 0
        sections[k].parts[t]!.clips = [x]
        sections[k].beats = x.length
        arrangement[i].skip = nil
        arrangement[i].span = nil
    }
    private mutating func edit(clipOf u: ID, _ f: (inout AudioClip) -> Void) {
        guard let i = useIndex(u), let k = sectionIndex(arrangement[i].section), let t = sections[k].track,
            var c = sections[k].parts[t]?.clips.first
        else { return }
        f(&c)
        c.start = 0
        sections[k].parts[t]!.clips[0] = c
        sections[k].beats = c.length
    }

    /// Changes a recording through its region. Linked copies change with it.
    public mutating func change(clipIn u: ID, _ f: (inout AudioClip) -> Void) { edit(clipOf: u, f) }
    /// The files that were split out of the same recording as this one, itself included. Moments in them belong together.
    public func splitTogether(with f: ID) -> [ID] {
        guard let x = files.first(where: { $0.id == f }) else { return [f] }
        // Before files said so themselves, their length did: to the very sample it's only ever the same for the parts of one recording.
        return files.filter { y in
            y.id == f || (x.split != nil ? y.split == x.split : y.split == nil && x.seconds > 4 && y.seconds == x.seconds)
        }.map(\.id)
    }
    /// Its recording was set to another tempo, so it lasts more or fewer beats. The regions go along and show the same stretch of it.
    /// - Parameter k: the new tempo over the one before.
    public mutating func refit(_ section: ID, by k: Double) {
        guard k > 0, abs(k - 1) > 1e-9, let i = sectionIndex(section), let t = sections[i].track, let c = sections[i].parts[t]?.clips,
            c.count == 1
        else { return }
        let was = length(of: sections[i])
        sections[i].beats = c[0].start + c[0].length
        var grown: [ID] = []
        for u in arrangement.indices where arrangement[u].section == section {
            if let s = arrangement[u].skip { arrangement[u].skip = s * k }
            // One that goes round stays as long as it is.
            if let s = arrangement[u].span, s <= was + 0.001 { arrangement[u].span = s * k }
            grown.append(arrangement[u].id)
        }
        if k > 1 { makeRoom(for: grown) }
    }
    /// Moves a region by as little as possible so the bars of its recording fall on the song's.
    /// - Parameters:
    ///   - at: how many beats after a bar line of its own the recording begins.
    ///   - every: how many beats apart those lines are, or 1 when only the beats should meet.
    /// - Returns: how far it moved, in beats.
    @discardableResult public mutating func lineUp(_ u: ID, at: Double, every: Double) -> Double? {
        guard let p = region(u), every > 0 else { return nil }
        // Bars of different lengths never meet for long, but beats do.
        let L = barLength(at: max(0, p.origin))
        func whole(_ x: Double) -> Bool { x > 0.99 && abs(x - x.rounded()) < 0.01 }
        let step = whole(every / L) ? L : whole(L / every) ? every : 1
        var d = (at - (p.origin - barStart(p.origin))).truncatingRemainder(dividingBy: step)
        if d > step / 2 { d -= step }
        if d <= -step / 2 { d += step }
        while p.start + d < -1e-6 { d += step }
        guard move([u], by: d) else { return nil }
        return d
    }
    /// Puts a new recording on a track. What it covers gives way.
    @discardableResult public mutating func newRecording(_ c: AudioClip, on t: ID, at b: Double, name: String) -> ID {
        var c = c
        c.start = 0
        var s = Section(name: name, bars: max(1, Int((c.length / barLength).rounded(.up))), color: track(t)?.color ?? 0)
        s.track = t
        s.beats = c.length
        s.parts = [t: Part(clips: [c])]
        sections.append(s)
        let u = SectionUse(section: s.id, at: max(0, b))
        arrangement.append(u)
        makeRoom(for: [u.id])
        return u.id
    }
    /// The same regions on another track of their kind.
    public mutating func copyRegions(_ ids: [ID], to t: ID) {
        for u in duplicate(ids, linked: false) {
            guard let i = arrangement.firstIndex(where: { $0.id == u }), let k = sectionIndex(arrangement[i].section),
                let from = sections[k].track
            else { continue }
            if from != t {
                sections[k].parts = sections[k].parts[from].map { [t: $0] } ?? [:]
                sections[k].track = t
            }
        }
    }

    // MARK: Moving and copying

    /// Which track is so many places further down, among those that can hold the same kind of region.
    public func track(_ t: ID, down n: Int) -> ID? {
        guard let i = trackIndex(t), n != 0 else { return n == 0 ? t : nil }
        let k = i + n
        guard tracks.indices.contains(k) else { return nil }
        let a = tracks[i].kind
        let b = tracks[k].kind
        return (a == .audio) == (b == .audio) && b != .bus && b != .master ? tracks[k].id : nil
    }
    /// Moves regions in time and across tracks. Nothing goes before the start of the song, and all keep their distance.
    /// - Returns: false when a track further down can't hold one of them, and nothing was moved.
    /// - Parameter curves: whether the automation drawn over them goes along.
    @discardableResult public mutating func move(_ ids: [ID], by d: Double, tracks n: Int = 0, curves: Bool = true) -> Bool {
        move(ids, by: d, tracks: n, words: true, curves: curves)
    }
    /// - Parameter words: whether lines of the lyrics go along. They do when what they're sung in moves, but a copy leaves them with the original.
    private mutating func move(_ ids: [ID], by d: Double, tracks n: Int, words: Bool, curves: Bool) -> Bool {
        let all = placed.filter { ids.contains($0.use.id) }
        guard let first = all.map(\.start).min() else { return false }
        let d = max(-first, d)
        var goes: [ID: ID] = [:]
        for p in all {
            guard let t = track(of: p.use), let to = track(t, down: n) else { return false }
            goes[p.use.id] = to
        }
        if curves { carry(all, goes, by: d, copy: !words) }
        for p in all {
            guard let i = useIndex(p.use.id) else { continue }
            arrangement[i].at = p.start + d
            if n != 0, let to = goes[p.use.id] { put(p.use.id, on: to) }
        }
        makeRoom(for: ids)
        if words, abs(d) > 1e-6 { moveWords(all, by: d) }
        return true
    }
    /// Lines of the lyrics that are sung in recordings that were moved go along, or they'd light up at the old place.
    private mutating func moveWords(_ from: [Placed], by d: Double) {
        guard let l = lyrics, !l.isEmpty else { return }
        let sung = from.filter { p in track(of: p.use).flatMap { track($0) }.map { isVoice($0) || $0.guide == true } == true }
        guard !sung.isEmpty else { return }
        let old = Lyrics.cues(l, barLines)
        // A line can begin with a breath just before the recording does.
        let mine = old.filter { c in sung.contains { c.beat >= $0.start - 0.5 && c.beat < $0.end - 0.01 } }
        guard !mine.isEmpty else { return }
        lyrics = Lyrics.setting(Dictionary(mine.map { ($0.line, Optional(max(0, $0.beat + d))) }) { a, _ in a }, in: l, barLines)
    }
    /// Takes the automation that was drawn over regions along with them, or a copy of it. Curves without a point under a region belong to the song and stay.
    /// On another track only level, pan and sends mean the same thing.
    private mutating func carry(_ from: [Placed], _ goes: [ID: ID], by d: Double, copy: Bool) {
        var pieces: [(to: ID, at: Double, end: Double, lane: AutomationLane)] = []
        for (t, l) in Dictionary(grouping: from, by: { track(of: $0.use) ?? "" }) {
            guard let i = trackIndex(t), let lanes = tracks[i].automation, let to = goes[l[0].use.id], abs(d) > 1e-6 || to != t else {
                continue
            }
            // Regions that touch are one stretch, or each would cut the curve anew.
            var spans: [(a: Double, b: Double)] = []
            for p in l.sorted(by: { $0.start < $1.start }) {
                if let z = spans.last, p.start <= z.b + 1e-3 {
                    spans[spans.count - 1].b = max(z.b, p.end)
                } else {
                    spans.append((p.start, p.end))
                }
            }
            for k in lanes.indices where to == t || ["volume", "pan"].contains(lanes[k].target) || lanes[k].target.hasPrefix("send.") {
                for s in spans where lanes[k].points.contains(where: { $0.beat >= s.a - 1e-3 && $0.beat < s.b - 1e-3 }) {
                    guard let c = lanes[k].slice(s.a, s.b) else { continue }
                    pieces.append((to, s.a + d, s.b + d, c))
                    if !copy { tracks[i].automation![k].replace(s.a, s.b, with: nil) }
                }
            }
        }
        for p in pieces { lay(p.lane, on: p.to, p.at, p.end) }
    }
    private mutating func put(_ u: ID, on to: ID) {
        unlink(u)
        guard let i = useIndex(u), let k = sectionIndex(arrangement[i].section), let from = sections[k].track, from != to else { return }
        sections[k].parts = sections[k].parts[from].map { [to: $0] } ?? [:]
        sections[k].track = to
        if let c = track(to)?.color, sections[k].color == track(from)?.color { sections[k].color = c }
    }
    /// Copies regions to another place. Linked copies share what's in them; others are free.
    /// - Returns: the new ones.
    @discardableResult public mutating func copy(
        _ ids: [ID], by d: Double, tracks n: Int = 0, linked: Bool = false, curves: Bool = true
    ) -> [ID] {
        let new = duplicate(ids, linked: linked)
        guard move(new, by: d, tracks: n, words: false, curves: curves) else {
            arrangement.removeAll { new.contains($0.id) }
            return []
        }
        return new
    }
    private mutating func duplicate(_ ids: [ID], linked: Bool) -> [ID] {
        var out: [ID] = []
        var made: [ID: ID] = [:]
        for u in ids {
            guard let i = useIndex(u), var s = section(arrangement[i].section) else { continue }
            var c = arrangement[i]
            c.id = newID()
            if !linked {
                // Copies made together that shared something go on sharing it with each other.
                if let k = made[s.id] {
                    c.section = k
                } else {
                    let was = s.id
                    s.id = newID()
                    renew(&s)
                    sections.append(s)
                    made[was] = s.id
                    c.section = s.id
                }
            }
            arrangement.append(c)
            out.append(c.id)
        }
        return out
    }
    /// So many more of these regions, one after the other. They follow each other in bars where the music does.
    @discardableResult public mutating func repeated(_ ids: [ID], times n: Int, linked: Bool = false, curves: Bool = true) -> [ID] {
        let all = placed.filter { ids.contains($0.use.id) }
        guard let a = all.map(\.start).min(), let b = all.map(\.end).max(), n > 0 else { return [] }
        let step = roundedLength(b - a, from: a)
        return (1...n).flatMap { copy(ids, by: step * Double($0), linked: linked, curves: curves) }
    }
    /// How far apart repeats lie: as long as the music, up to the next beat, or bar when it's longer than one.
    public func roundedLength(_ l: Double, from a: Double) -> Double {
        let bar = barLength(at: a)
        let g = l > bar * 0.75 ? bar : barLines.run(at: a).unit
        return max(g, ((l / g) - 0.02).rounded(.up) * g)
    }
    /// Recordings that reach into each other crossfade for a beat at most. Longer, a line would fade in under the end of another one, and nobody would know why it's so quiet.
    static let meet = 1.0
    /// What lies under regions that were just put there gives way: it's cut back, or goes when it's covered. Recordings that only meet at an edge crossfade.
    public mutating func makeRoom(for ids: [ID]) {
        let top = Set(ids)
        for u in ids {
            guard let me = region(u), let t = track(of: me.use) else { continue }
            for q in regions(on: t) where !top.contains(q.use.id) && q.end > me.start + 1e-6 && q.start < me.end - 1e-6 {
                let sound = track(t)?.kind == .audio
                if q.start < me.start - 1e-6, q.end > me.end + 1e-6 {
                    _ = split(q.use.id, at: me.end)
                    trim(q.use.id, end: me.start)
                } else if q.start < me.start - 1e-6 {
                    if sound {
                        // What was just put there is what counts. The other one goes out under its first moment.
                        if q.end - me.start > Self.meet { trim(q.use.id, end: me.start + Self.meet) }
                        crossfade(q.use.id, u)
                    } else {
                        trim(q.use.id, end: me.start)
                    }
                } else if q.end > me.end + 1e-6 {
                    if sound {
                        if me.end - q.start > Self.meet { trim(q.use.id, start: me.end - Self.meet) }
                        crossfade(u, q.use.id)
                    } else {
                        trim(q.use.id, start: me.end)
                    }
                } else {
                    arrangement.removeAll { $0.id == q.use.id }
                }
            }
        }
        tidyFades(on: Set(ids.compactMap { u in region(u).flatMap { track(of: $0.use) } }))
    }
    private mutating func crossfade(_ a: ID, _ b: ID) {
        bake(a)
        bake(b)
        guard let x = region(a), let y = region(b), x.end > y.start else { return }
        let over = x.end - y.start
        edit(clipOf: a) {
            $0.fadeOut = over * 60 / $0.tempo
            $0.fadeOutCurve = .cross
        }
        edit(clipOf: b) {
            $0.fadeIn = over * 60 / $0.tempo
            $0.fadeInCurve = .cross
        }
    }
    /// Crossfades are as long as the overlap, and gone when there's none any more.
    mutating func tidyFades(on ts: Set<ID>) {
        for t in ts where track(t)?.kind == .audio {
            let r = regions(on: t)
            for p in r {
                guard let c = clip(in: p.use.id), c.fadeInCurve == .cross || c.fadeOutCurve == .cross else { continue }
                let before = r.filter {
                    $0.use.id != p.use.id && $0.start < p.start - 1e-6 && $0.end > p.start + 1e-6 && $0.end < p.end + 1e-6
                }.map(\.end).max()
                let after = r.filter {
                    $0.use.id != p.use.id && $0.start > p.start + 1e-6 && $0.start < p.end - 1e-6 && $0.end > p.end - 1e-6
                }.map(\.start).min()
                edit(clipOf: p.use.id) {
                    if $0.fadeInCurve == .cross {
                        $0.fadeIn = before.map { ($0 - p.start) * 60 / c.tempo } ?? 0.005
                        if before == nil { $0.fadeInCurve = nil }
                    }
                    if $0.fadeOutCurve == .cross {
                        $0.fadeOut = after.map { (p.end - $0) * 60 / c.tempo } ?? 0.01
                        if after == nil { $0.fadeOutCurve = nil }
                    }
                }
            }
        }
    }

    // MARK: Edges

    /// Pulls the front edge to a beat. The music stays where it is.
    public mutating func trim(_ u: ID, start b: Double) {
        guard let p = region(u), let i = useIndex(u), b < p.end - 0.02 else { return }
        if clip(in: u) != nil, p.length <= p.natural - p.skip + 0.001 {
            bake(u)
            unlink(u)
            guard var c = clip(in: u) else { return }
            c.start = p.start
            c.trimStart(by: max(0, b) - p.start)
            let at = c.start
            edit(clipOf: u) { $0 = c }
            arrangement[i].at = at
            tidyFades(on: Set([track(of: arrangement[i])].compactMap { $0 }))
            return
        }
        // Notes can't begin before their region did, unless it goes round.
        let least = p.length > p.natural + 0.001 ? 0 : p.origin
        let at = min(max(0, least, b), p.end - 0.02)
        pullFront(of: u, to: at)
    }
    /// Pulls the end to a beat. Shorter cuts off, longer shows what was cut off or gives notes more room. It never repeats: that's `loop`.
    /// - Parameter seconds: how much each file holds, so a recording can't be longer than it is.
    public mutating func trim(_ u: ID, end b: Double, seconds: [ID: Double] = [:]) {
        guard let p = region(u), let i = useIndex(u), b > p.start + 0.02 else { return }
        let l = b - p.start
        if clip(in: u) != nil, p.length <= p.natural - p.skip + 0.001 {
            bake(u)
            unlink(u)
            edit(clipOf: u) { $0.trimEnd(to: l, seconds: seconds) }
            tidyFades(on: Set([track(of: arrangement[i])].compactMap { $0 }))
            return
        }
        let whole = p.natural - p.skip
        if l <= whole + 1e-6 || p.skip + p.length > p.natural + 0.001 {
            arrangement[i].span = abs(l - whole) < 1e-6 ? nil : l
        } else {
            lengthen(u, to: p.skip + l)
            arrangement[i].span = nil
        }
    }
    /// More room at the end of a region with notes. Drum steps go on, notes that were written stay as they are.
    private mutating func lengthen(_ u: ID, to n: Double) {
        unlink(u)
        guard let i = useIndex(u), let k = sectionIndex(arrangement[i].section), let t = sections[k].track else { return }
        let was = length(of: sections[k])
        sections[k].beats = n
        guard track(t)?.kind != .drums, let lanes = sections[k].parts[t]?.lanes else { return }
        for (q, l) in lanes.enumerated() {
            guard var r = rhythm(l.rhythm), l.source == .written, r.length < n - 0.001 else { continue }
            if r.length < was - 0.001 { r = NoteEdit.repeated(r, to: was) }
            r.length = n
            r.id = newID()
            // Written out going round, the steps have to go round with it.
            if !l.steps.isEmpty, r.hits.count > l.steps.count {
                sections[k].parts[t]!.lanes[q].steps = r.hits.indices.map { l.steps[$0 % l.steps.count] }
            }
            rhythms.append(r)
            sections[k].parts[t]!.lanes[q].rhythm = r.id
        }
    }
    /// Repeats a region until a beat, as one. Shorter than itself, it's cut off.
    public mutating func loop(_ u: ID, until b: Double) {
        guard let p = region(u), let i = useIndex(u) else { return }
        let l = max(0.05, b - p.start)
        // What goes round is what's heard: a region that was cut gets content of its own first.
        if l > p.length + 0.001, p.length < p.natural - 0.001 { crop(u) }
        guard let q = region(u) else { return }
        arrangement[i].span = abs(l - (q.natural - q.skip)) < 1e-6 ? nil : l
    }
    /// Makes the content of a region exactly what's heard of it.
    public mutating func crop(_ u: ID) {
        guard let p = region(u), let i = useIndex(u) else { return }
        guard clip(in: u) == nil || p.length > p.natural + 0.001 else { return bake(u) }
        guard let s = effective(arrangement[i]), let t = s.track, let part = s.parts[t], p.skip > 1e-6 || p.length < p.natural - 1e-6 else {
            return
        }
        let cx = SectionContext(song: self, section: s)
        // It can begin in the middle of its content and come round to the front again. Then what's heard is in more than one round.
        let rounds = stride(from: 0, to: max(p.natural, p.skip + p.length) - 0.001, by: p.natural)
        let once = NoteEdit.solid(part, in: cx, rhythms: rhythms, feels: feels)
        let all = rounds.flatMap { k in
            once.map {
                var n = $0
                n.time += k
                return n
            }
        }
        var new = s
        new.id = newID()
        new.beats = p.length
        var q = part
        for k in q.lanes.indices {
            let mine = all.filter { $0.lane == q.lanes[k].id && $0.time >= p.skip - 0.001 && $0.time < p.skip + p.length - 0.001 }.map {
                var n = $0
                n.time = max(0, n.time - p.skip)
                return n
            }
            var c = cx
            c.length = p.length
            let was = rhythm(q.lanes[k].rhythm)
            if track(t)?.kind == .drums, let was {
                // Rolls and probabilities belong to steps, so a drum row is cut as it is.
                var r = NoteEdit.repeated(NoteEdit.repeated(was, to: length(of: s)), to: max(p.natural, p.skip + p.length))
                r.id = newID()
                r.hits = r.hits.filter { $0.time >= p.skip - 0.001 && $0.time < p.skip + p.length - 0.001 }.map {
                    var h = $0
                    h.time = max(0, h.time - p.skip)
                    return h
                }
                r.length = p.length
                rhythms.append(r)
                q.lanes[k].rhythm = r.id
            } else {
                let (l, r) = NoteEdit.write(mine, to: q.lanes[k], in: c, grid: was?.grid ?? 0.25)
                q.lanes[k] = l
                rhythms.append(r)
            }
        }
        q.controls = q.controls?.map { c in
            var o = ControlLane(c.kind)
            for k in rounds {
                let from = max(0, p.skip - k)
                let to = min(p.natural, p.skip + p.length - k)
                guard to > from + 0.001 else { continue }
                o.points += c.cut(from: from, to: to).points.map {
                    var x = $0
                    x.beat += max(0, k - p.skip)
                    return x
                }
            }
            return o
        }
        new.parts = [t: q]
        sections.append(new)
        arrangement[i].section = new.id
        arrangement[i].variation.parts = [:]
        arrangement[i].skip = nil
        arrangement[i].span = nil
    }

    // MARK: Cutting and joining

    /// Every round of a region that goes round becomes a region of its own, to be changed alone.
    /// - Returns: all of them, or just the one when it plays only once.
    @discardableResult public mutating func unloop(_ u: ID) -> [ID] {
        guard let p = region(u), p.natural > 0.01 else { return [u] }
        var all = [u]
        var x = p.start - p.skip + p.natural
        while x < p.end - 0.01 {
            if let n = split(all.last!, at: x) { all.append(n) }
            x += p.natural
        }
        guard all.count > 1 else { return all }
        for i in all {
            unlink(i)
            crop(i)
        }
        return all
    }
    /// Cuts a region in two. Together they sound like the one before. Returns the second.
    @discardableResult public mutating func split(_ u: ID, at b: Double) -> ID? {
        guard let p = region(u) else { return nil }
        let sound = clip(in: u) != nil && p.length <= p.natural - p.skip + 0.001
        // No recording is shorter than a twentieth of a beat.
        let least = sound ? 0.05 : 0.01
        guard b > p.start + least, b < p.end - least else { return nil }
        if sound { bake(u) }
        guard let n = split(block: u, at: b) else { return nil }
        if sound {
            bake(u)
            bake(n)
            edit(clipOf: u) { $0.fadeOut = 0.002 }
            edit(clipOf: n) { $0.fadeIn = 0.002 }
        }
        return n
    }
    /// Cuts everything on some tracks at a beat.
    public mutating func split(tracks ts: Set<ID>, at b: Double) {
        for p in placed where p.start < b - 0.01 && p.end > b + 0.01 && track(of: p.use).map(ts.contains) == true { split(p.use.id, at: b) }
    }
    /// Several regions of one track become one. Notes are written together; pieces of one recording grow together where they fit.
    /// - Returns: nil when they can't be joined without making a new recording.
    @discardableResult public mutating func join(_ ids: [ID]) -> ID? {
        let all = placed.filter { ids.contains($0.use.id) }.sorted { $0.start < $1.start }
        guard all.count > 1, let t = track(of: all[0].use), all.allSatisfy({ track(of: $0.use) == t }), let i = useIndex(all[0].use.id)
        else {
            return nil
        }
        let a = all[0].start
        let b = all.map(\.end).max()!
        // What was muted stays unheard: it isn't taken in, unless all of it was.
        let quiet = all.allSatisfy { $0.use.muted == true }
        if track(t)?.kind == .audio {
            guard quiet || all.allSatisfy({ $0.use.muted != true }) else { return nil }
            for p in all { bake(p.use.id) }
            guard var c = clip(in: all[0].use.id) else { return nil }
            for p in all.dropFirst() {
                guard let d = clip(in: p.use.id), d.tempo == c.tempo, d.gain == c.gain, d.takes.count == c.takes.count,
                    d.backwards == c.backwards, let c0 = c.takes.first, let d0 = d.takes.first
                else { return nil }
                let gap = (p.start - a) * 60 / c.tempo
                // Where time was bent by hand, the second piece goes on where the first one stopped in the recording.
                let on = d0.offset - c0.offset
                let bent = c.timing != nil || d.timing != nil
                guard abs((bent ? c.bend.sung(gap) : gap) - on) < (bent ? 0.004 : 0.0005),
                    zip(c.takes, d.takes).allSatisfy({ $0.file == $1.file && abs($1.offset - $0.offset - on) < 0.0005 })
                else { return nil }
                if bent, abs(on - gap) > 0.001, c.timing?.contains(where: { abs($0.at - on) < 0.002 }) != true {
                    c.timing = (c.timing ?? []) + [TimeEdit(at: on, to: gap)]
                }
                c.length = p.start - a + d.length
                c.fadeOut = d.fadeOut
                c.fadeOutCurve = d.fadeOutCurve
                let names = Dictionary(zip(d.takes.map(\.id), c.takes.map(\.id))) { a, _ in a }
                // The takes chosen in this piece go on being the ones that are heard there.
                for x in d.compRegions {
                    guard let t = names[x.take.id], c.comp.last?.take != t else { continue }
                    c.comp.append(CompSpan(start: on * c.tempo / 60 + max(0, x.start), take: t))
                }
                c.addEdits(from: d, at: gap, sung: on) { .some($0.flatMap { names[$0] }) }
            }
            unlink(all[0].use.id)
            edit(clipOf: all[0].use.id) { $0 = c }
        } else {
            guard var x = effective(arrangement[i]), x.parts[t] != nil else { return nil }
            var rows: [(lane: Lane, notes: [GridNote], hits: [Hit], grid: Double)] = []
            for p in all where quiet || p.use.muted != true {
                guard let s = effective(p.use), let part = s.parts[t] else { continue }
                let cx = SectionContext(song: self, section: s, transpose: 0)
                let up = transposes(t) ? p.use.variation.transpose : 0
                let notes = NoteEdit.solid(part, in: cx, rhythms: rhythms, feels: feels)
                for k in stride(from: 0, to: p.end - p.origin - 0.001, by: p.natural) {
                    let at = p.origin + k
                    func here(_ time: Double) -> Double? {
                        at + time >= p.start - 0.001 && at + time < p.end - 0.001 ? max(0, at + time - a) : nil
                    }
                    for l in part.lanes {
                        guard let r = rhythm(l.rhythm) else { continue }
                        // The same drum goes on in its row; written lines go into one.
                        let same = rows.firstIndex {
                            track(t)?.kind == .drums ? $0.lane.steps.first?.notes.first?.pitch == l.steps.first?.notes.first?.pitch : true
                        }
                        let row = same ?? rows.count
                        if same == nil {
                            var l = l
                            // Copies share the names of their rows, also when a row plays another drum by now.
                            if rows.contains(where: { $0.lane.id == l.id }) { l.id = newID() }
                            rows.append((l, [], [], r.grid))
                        }
                        // Muted first and heard later: the row is heard, and what was muted in it is left out.
                        if rows[row].lane.muted, !l.muted {
                            rows[row].lane.muted = false
                            rows[row].hits = []
                            rows[row].notes = []
                        }
                        // As loud as before, also where the lines had volumes of their own. What was muted isn't brought back.
                        guard !l.muted || rows[row].lane.muted else { continue }
                        let k = l.velocity / max(0.01, rows[row].lane.velocity)
                        rows[row].hits += NoteEdit.repeated(r, to: p.natural).hits.compactMap { h in
                            here(h.time).map {
                                var h = h
                                h.time = $0
                                h.velocity *= k
                                return h
                            }
                        }
                        rows[row].notes += notes.filter { $0.lane == l.id }.compactMap { n in
                            here(n.time).map {
                                var n = n
                                n.time = $0
                                n.pitch += up
                                n.velocity *= k
                                n.lane = rows[row].lane.id
                                return n
                            }
                        }
                    }
                }
            }
            x.id = newID()
            x.beats = b - a
            var cx = SectionContext(song: self, section: x)
            cx.length = b - a
            var part = x.parts[t]!
            // Wheels and pedal go on from one piece to the next.
            for k in ControlLane.Kind.allCases {
                var l = ControlLane(k)
                for p in all where quiet || p.use.muted != true {
                    guard let c = effective(p.use)?.parts[t]?.control(k) else { continue }
                    for z in stride(from: 0, to: p.end - p.origin - 0.001, by: p.natural) {
                        let from = max(0, p.start - p.origin - z)
                        let to = min(p.natural, p.end - p.origin - z)
                        guard to > from + 0.001 else { continue }
                        l.points += c.cut(from: from, to: to).points.map {
                            var q = $0
                            q.beat += p.origin + z + from - a
                            return q
                        }
                        // As it sounded: at the end of each round it lets go.
                        if abs(c.value(at: to) - k.rest) > 0.004 {
                            l.points.append(AutomationPoint(p.origin + z + to - a - 0.002, c.value(at: to), hold: true))
                            l.points.append(AutomationPoint(p.origin + z + to - a - 0.001, k.rest, hold: true))
                        } else if let last = l.points.indices.last {
                            l.points[last].hold = true
                        }
                    }
                }
                part.setControl(l)
            }
            part.lanes = rows.map { q in
                if track(t)?.kind == .drums {
                    let r = Rhythm(name: q.lane.name, length: b - a, grid: q.grid, hits: q.hits.sorted { $0.time < $1.time })
                    rhythms.append(r)
                    var l = q.lane
                    l.rhythm = r.id
                    return l
                }
                let (l, r) = NoteEdit.write(q.notes, to: q.lane, in: cx, grid: q.grid)
                rhythms.append(r)
                return l
            }
            x.parts = [t: part]
            sections.append(x)
            arrangement[i].section = x.id
            arrangement[i].variation = Variation()
            arrangement[i].skip = nil
            arrangement[i].span = nil
        }
        arrangement[i].muted = quiet ? true : nil
        let gone = Set(all.dropFirst().map(\.use.id))
        arrangement.removeAll { gone.contains($0.id) }
        return all[0].use.id
    }
    public mutating func delete(regions ids: [ID]) {
        let ts = Set(ids.compactMap { u in region(u).flatMap { track(of: $0.use) } })
        let gone = Set(ids)
        let content = Set(arrangement.filter { gone.contains($0.id) }.map(\.section))
        arrangement.removeAll { gone.contains($0.id) }
        // What isn't anywhere in the song any more goes with its last region.
        let left = Set(arrangement.map(\.section))
        sections.removeAll { content.contains($0.id) && !left.contains($0.id) }
        tidyFades(on: ts)
    }
    /// An empty region for notes or steps. Drums get the rows their track plays elsewhere.
    @discardableResult public mutating func newRegion(on t: ID, at a: Double, length l: Double, name: String? = nil) -> ID? {
        guard let k = track(t), k.kind == .instrument || k.kind == .drums else { return nil }
        var s = Section(name: name ?? k.name, bars: max(1, Int((l / barLength).rounded(.up))), color: k.color)
        s.track = t
        s.beats = abs(l - Double(s.bars) * barLength) < 1e-6 ? nil : l
        var p = Part(feel: regions(on: t).last.flatMap { section($0.use.section)?.parts[t]?.feel } ?? "straight")
        if k.kind == .drums {
            let rows =
                regions(on: t).max { ($0.start < a ? $0.start : -$0.start) < ($1.start < a ? $1.start : -$1.start) }.flatMap {
                    section($0.use.section)?.parts[t]?.lanes
                } ?? []
            p.lanes = rows.map { l in
                let r = Rhythm(name: l.name, length: barLength(at: a), grid: rhythm(l.rhythm)?.grid ?? 0.25)
                rhythms.append(r)
                var l = l
                l.id = newID()
                l.rhythm = r.id
                l.muted = false
                l.tweaks = [:]
                return l
            }
        }
        s.parts = [t: p]
        sections.append(s)
        let u = SectionUse(section: s.id, at: max(0, a))
        arrangement.append(u)
        makeRoom(for: [u.id])
        return u.id
    }
}
