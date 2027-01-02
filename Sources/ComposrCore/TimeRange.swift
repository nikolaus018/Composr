import Foundation

/// A stretch of a song, taken from some of its tracks, with everything that happens there. It can be put back anywhere, also in another song.
public struct Excerpt: Codable, Sendable, Hashable {
    public var length: Double
    /// The tracks it was taken from, in their order.
    public var tracks: [ID]
    public var kinds: [TrackKind]
    /// Places count from the start of the stretch.
    public var regions: [SectionUse]
    public var sections: [Section]
    public var rhythms: [Rhythm]
    public var feels: [Feel]
    public var files: [AudioFile]
    public var automation: [ID: [AutomationLane]]
    /// Only when all tracks were taken.
    public var harmony: [ChordEvent]?, markers: [Marker]?, tempo: [TempoChange]?, keys: [KeyChange]?, meters: [MeterChange]?
    /// Where it was.
    public var from: Double
}

extension AutomationLane {
    /// What the curve is at a beat, as a point of its own that goes on the way the curve does there: a step stays a step, a bend a bend.
    /// - Parameter p: the points in order.
    private static func state(_ x: Double, in p: [AutomationPoint], at y: Double? = nil) -> AutomationPoint? {
        guard let first = p.first else { return nil }
        guard var q = p.last(where: { $0.beat <= x + 1e-6 }) else { return AutomationPoint(y ?? x, first.value) }
        if abs(q.beat - x) > 1e-6 { q.curve = 0 }
        // Exactly on a point, it's that point, not the last moment before it.
        q.value = AutomationLane(target: "", points: p).value(at: max(x, q.beat)) ?? q.value
        if q.off == true { q.hold = true }
        q.beat = y ?? x
        return q
    }
    /// How the curve goes on from a beat to its next point. From the middle of a bend that's a few smaller bends: a straight line there was up to a fifth of the range off, which is heard in a fade.
    /// - Parameter y: where that beat lies afterwards.
    private static func rest(_ x: Double, in p: [AutomationPoint], at y: Double? = nil) -> [AutomationPoint] {
        guard let q = state(x, in: p, at: y) else { return [] }
        guard let i = p.lastIndex(where: { $0.beat <= x + 1e-6 }), p.indices.contains(i + 1), x - p[i].beat > 1e-6,
            p[i + 1].beat - x > 1e-3,
            !p[i].hold, p[i].off != true, p[i].curve != 0
        else { return [q] }
        let (a, b) = (p[i], p[i + 1])
        func f(_ u: Double) -> Double { shape(u, a.curve) }
        /// The bend that goes through the ends and the middle of a piece.
        func bend(_ u: Double, _ v: Double) -> Double {
            let g = (f((u + v) / 2) - f(u)) / (f(v) - f(u))
            guard g > 0.001, g < 0.999 else { return 0 }
            return max(-1, min(1, -log(log(g) / log(0.5)) / log(4)))
        }
        let u = (x - a.beat) / (b.beat - a.beat)
        // A bend that's steepest at its beginning needs its pieces there. Evenly spaced, they were up to 4% off; now it's about 1%.
        let n = 6
        let edge = (0...n).map { k in a.curve > 0 ? u * pow(1 / u, Double(k) / Double(n)) : u + (1 - u) * Double(k) / Double(n) }
        return (0..<n).map { k in
            var h = q
            h.beat = (y ?? x) + (edge[k] - u) * (b.beat - a.beat)
            h.value = a.value + (b.value - a.value) * f(edge[k])
            h.curve = bend(edge[k], edge[k + 1])
            return h
        }
    }
    /// Between two beats, counted from the first. Its ends hold what the curve had there.
    func slice(_ a: Double, _ b: Double) -> AutomationLane? {
        let p = points.sorted { $0.beat < $1.beat }
        guard !p.isEmpty else { return nil }
        var o =
            Self.rest(a, in: p).filter { $0.beat < b - 1e-3 } + p.filter { $0.beat > a + 1e-6 && $0.beat < b - 1e-6 }
            + [Self.state(b - 1e-4, in: p)!]
        if o.count == 1 { o.insert(Self.state(a, in: p)!, at: 0) }
        for i in o.indices { o[i].beat -= a }
        return AutomationLane(target: target, points: o)
    }
    /// Cuts a stretch out of the curve, or puts another one there. What's outside keeps its values.
    mutating func replace(_ a: Double, _ b: Double, with new: AutomationLane?) {
        let p = points.sorted { $0.beat < $1.beat }
        var o = p.filter { $0.beat < a - 1e-6 }
        // Before its first point a curve holds that point's value. Without one here, everything before would take on what comes after the cut.
        if a > 1e-3, let e = Self.state(a - 1e-4, in: p) { o.append(e) }
        if let new {
            o += new.points.map {
                var q = $0
                q.beat += a
                return q
            }
        }
        o += Self.rest(b, in: p) + p.filter { $0.beat > b + 1e-6 }
        points = o
    }
    /// Writes points between two beats of the song. What's outside keeps its values.
    public mutating func overwrite(_ pts: [AutomationPoint], from a: Double, to b: Double) {
        guard let f = pts.first else { return }
        var n = AutomationLane(target: target, points: pts)
        for i in n.points.indices { n.points[i].beat -= a }
        // Nothing lies before the beginning of the song.
        if a < 0.001 { points.removeAll { $0.beat < 0.001 } }
        let open = b >= 1e6
        replace(a, b, with: n)
        if open { points.removeAll { $0.beat >= b - 1e-6 } }
        if a < 0.001, points.first?.beat ?? 0 > 0.001 { points.insert(AutomationPoint(0, f.value), at: 0) }
    }
    /// Moves everything from a beat on. With a negative number the stretch before it disappears.
    mutating func shift(from a: Double, by d: Double) {
        if d < 0 {
            var keep = points.filter { $0.beat < a + d - 1e-6 }
            let p = points.sorted { $0.beat < $1.beat }
            // Also when the curve only begins later: a fade at the end once pulled down everything before it.
            if a + d > 1e-3, let e = Self.state(a + d, in: p, at: a + d - 1e-4) { keep.append(e) }
            keep += Self.rest(a, in: p, at: a + d)
            points =
                keep
                + p.filter { $0.beat > a + 1e-6 }.map {
                    var q = $0
                    q.beat += d
                    return q
                }
        } else {
            let p = points.sorted { $0.beat < $1.beat }
            guard !p.isEmpty else { return }
            let me = AutomationLane(target: target, points: p)
            var o = p.filter { $0.beat < a - 1e-6 }
            // In the new room the curve stays where it was when time was put in.
            if !o.isEmpty, let v = me.value(at: a) {
                let off = o.last?.off == true
                o.append(AutomationPoint(a, v, hold: true, off: off))
                if !p.contains(where: { abs($0.beat - a) < 1e-6 }) { o += Self.rest(a, in: p, at: a + d) }
            }
            points =
                o
                + p.filter { $0.beat >= a - 1e-6 }.map {
                    var q = $0
                    q.beat += d
                    return q
                }
        }
    }
}

/// Working on stretches of time, across tracks and through the middle of regions.
extension Song {
    /// Everything that has notes, steps, recordings or automation.
    public var everything: Set<ID> { Set(tracks.map(\.id)) }

    public func excerpt(_ a: Double, _ b: Double, tracks ts: Set<ID>) -> Excerpt {
        var s = self
        s.split(tracks: ts, at: a)
        s.split(tracks: ts, at: b)
        let mine = s.placed.filter { $0.start >= a - 0.005 && $0.end <= b + 0.005 && s.track(of: $0.use).map(ts.contains) == true }
        let used = Set(mine.map(\.use.section))
        let parts = s.sections.filter { used.contains($0.id) }
        let lanes = parts.flatMap { $0.parts.values }
        let r = Set(lanes.flatMap { $0.lanes.map(\.rhythm) })
        let f = Set(lanes.compactMap(\.feel))
        let audio = Set(lanes.flatMap { $0.clips.flatMap { $0.takes.map(\.file) } })
        var auto: [ID: [AutomationLane]] = [:]
        for t in tracks where ts.contains(t.id) {
            let l = (t.automation ?? []).compactMap { $0.slice(a, b) }
            if !l.isEmpty { auto[t.id] = l }
        }
        let order = tracks.filter { ts.contains($0.id) }
        let whole = tracks.allSatisfy { ts.contains($0.id) || $0.kind == .bus || $0.kind == .master }
        return Excerpt(
            length: b - a, tracks: order.map(\.id), kinds: order.map(\.kind),
            regions: mine.map {
                var u = $0.use
                u.at = $0.start - a
                return u
            }, sections: parts, rhythms: s.rhythms.filter { r.contains($0.id) }, feels: s.feels.filter { f.contains($0.id) },
            files: files.filter { audio.contains($0.id) }, automation: auto, harmony: whole ? chords(from: a, to: b) : nil,
            markers: whole
                ? markers?.filter { $0.at < b - 0.01 && $0.end > a + 0.01 }.map {
                    Marker(name: $0.name, at: max(0, $0.at - a), length: min(b, $0.end) - max(a, $0.at), color: $0.color)
                } : nil,
            tempo: whole
                ? tempoTrack.map { t in
                    [TempoChange(beat: 0, bpm: bpm(at: a), glide: t.last { $0.beat <= a + 1e-6 }?.glide == true)]
                        + t.filter { $0.beat > a + 1e-6 && $0.beat < b - 1e-6 }.map {
                            TempoChange(beat: $0.beat - a, bpm: $0.bpm, glide: $0.glide == true)
                        }
                } : nil,
            keys: whole && keyTrack != nil
                ? [KeyChange(beat: 0, key: key(at: a))]
                    + keyTrack!.filter { $0.beat > a + 0.01 && $0.beat < b - 0.01 }.map { KeyChange(beat: $0.beat - a, key: $0.key) }
                : nil,
            meters: whole && meterTrack != nil
                ? [MeterChange(beat: 0, top: barLines.run(at: a).top, bottom: barLines.run(at: a).bottom)]
                    + meterTrack!.filter { $0.beat > a + 0.01 && $0.beat < b - 0.01 }.map {
                        MeterChange(beat: $0.beat - a, top: $0.top, bottom: $0.bottom)
                    } : nil, from: a)
    }
    /// Takes everything out between two beats. What comes after stays where it is.
    public mutating func clear(_ a: Double, _ b: Double, tracks ts: Set<ID>, automation: Bool = true) {
        split(tracks: ts, at: a)
        split(tracks: ts, at: b)
        delete(
            regions: placed.filter { $0.start >= a - 0.005 && $0.end <= b + 0.005 && track(of: $0.use).map(ts.contains) == true }.map(
                \.use.id))
        guard automation else { return }
        for i in tracks.indices where ts.contains(tracks[i].id) {
            for k in (tracks[i].automation ?? []).indices { tracks[i].automation![k].replace(a, b, with: nil) }
        }
    }
    /// Puts a stretch at a beat, over what's there. Each track goes back to its own, or with `onto` to tracks further down, as far as they fit.
    /// - Returns: the new regions.
    @discardableResult public mutating func paste(
        _ e: Excerpt, at b: Double, onto first: ID? = nil, linked: Bool = false, whole: Bool = false
    ) -> [ID] {
        var goes: [ID: ID] = [:]
        if let first, let k = trackIndex(first) {
            // The first of them goes to the chosen track, the others to the next ones of their kind.
            var free = Array(tracks[k...])
            for (t, kind) in zip(e.tracks, e.kinds) {
                guard let i = free.firstIndex(where: { ($0.kind == .audio) == (kind == .audio) && $0.kind != .bus && $0.kind != .master })
                else { continue }
                goes[t] = free[i].id
                free.removeSubrange(...i)
            }
        } else {
            for (t, kind) in zip(e.tracks, e.kinds) where track(t).map({ ($0.kind == .audio) == (kind == .audio) }) == true { goes[t] = t }
        }
        for f in e.files where !files.contains(where: { $0.id == f.id }) { files.append(f) }
        for f in e.feels where !feels.contains(where: { $0.id == f.id }) { feels.append(f) }
        var ids: [ID: ID] = [:]
        for x in e.sections {
            guard let from = x.track, let to = goes[from] else { continue }
            if linked, from == to, let there = section(x.id), there == x {
                ids[x.id] = x.id
                continue
            }
            var x = x
            let was = x.id
            x.id = newID()
            for (t, var p) in x.parts {
                for k in p.lanes.indices {
                    guard var r = e.rhythms.first(where: { $0.id == p.lanes[k].rhythm }) else { continue }
                    r.id = newID()
                    rhythms.append(r)
                    p.lanes[k].rhythm = r.id
                }
                for k in p.clips.indices { p.clips[k].id = newID() }
                x.parts[t] = p
            }
            if from != to {
                x.parts = x.parts[from].map { [to: $0] } ?? [:]
                x.track = to
                x.color = track(to)?.color ?? x.color
            }
            sections.append(x)
            ids[was] = x.id
        }
        var new: [ID] = []
        for u in e.regions {
            guard let s = ids[u.section] else { continue }
            var u = u
            u.id = newID()
            u.section = s
            u.at = b + (u.at ?? 0)
            arrangement.append(u)
            new.append(u.id)
        }
        makeRoom(for: new)
        for (t, lanes) in e.automation {
            guard let to = goes[t], let i = trackIndex(to) else { continue }
            // Curves of effects belong to the track they're on.
            for l in lanes
            where to == t || !l.target.hasPrefix("fx.") || tracks[i].effects.contains(where: { l.target.hasPrefix("fx.\($0.id).") }) {
                lay(l, on: to, b, b + e.length)
            }
        }
        if whole {
            if let h = e.harmony {
                let after = chords(from: b + e.length, to: b + e.length + 0.01).first
                var all = (harmony ?? []).filter { $0.beat < b - 1e-6 || $0.beat > b + e.length + 1e-6 }
                all += h.map { ChordEvent(beat: $0.beat + b, chord: $0.chord) }
                if let after, !h.isEmpty { all.append(ChordEvent(beat: b + e.length, chord: after.chord)) }
                all.sort { $0.beat < $1.beat }
                harmony = all.isEmpty ? nil : all.reduce(into: []) { if $0.last?.chord != $1.chord { $0.append($1) } }
            }
            if let k = e.meters {
                // All at once: one after the other, each would throw out later ones that only seem to change nothing for a moment.
                let z = b + e.length
                let was = barLines
                let after = was.run(at: z)
                var t = (meterTrack ?? []).filter { $0.beat < b - 0.01 || $0.beat > z + 0.01 }
                t += k.map { MeterChange(beat: b + $0.beat, top: $0.top, bottom: $0.bottom) }
                t.append(MeterChange(beat: z, top: after.top, bottom: after.bottom))
                if b < 0.01, let f = k.first { begin(in: f.top, f.bottom) }
                meterTrack = t.filter { $0.beat > 0.01 }.sorted { $0.beat < $1.beat }
                tidyMeters()
                keepWords(from: was)
            }
            if let k = e.tempo {
                // As fast as it was there, and what follows keeps its own.
                let z = b + e.length
                let after = TempoChange(beat: z, bpm: bpm(at: z), glide: tempoTrack?.last { $0.beat <= z + 1e-6 }?.glide == true)
                var t = (tempoTrack ?? [TempoChange(beat: 0, bpm: tempo)]).filter { $0.beat < b - 0.01 || $0.beat > z + 0.01 }
                t += k.map { TempoChange(beat: b + $0.beat, bpm: $0.bpm, glide: $0.glide == true) } + [after]
                if !t.contains(where: { $0.beat < 0.01 }) { t.append(TempoChange(beat: 0, bpm: tempo)) }
                t.sort { $0.beat < $1.beat }
                t = t.reduce(into: []) { o, c in
                    if o.last.map({ $0.bpm == c.bpm && $0.glide != true && c.glide != true }) != true { o.append(c) }
                }
                if b < 0.01 { tempo = t[0].bpm }
                tempoTrack = t.count > 1 ? t : nil
            }
            if let k = e.keys {
                // The copy is in the key it was in, and what follows stays in its own.
                let z = b + e.length
                let after = key(at: z)
                var t = (keyTrack ?? []).filter { $0.beat < b - 0.01 || $0.beat > z + 0.01 }
                t += k.map { KeyChange(beat: b + $0.beat, key: $0.key) } + [KeyChange(beat: z, key: after)]
                if b < 0.01, let f = k.first { key = f.key }
                keyTrack = t.filter { $0.beat > 0.01 }.sorted { $0.beat < $1.beat }
                tidyKeys()
            }
            if let m = e.markers, !m.isEmpty {
                place(m.map { Marker(name: $0.name, at: $0.at + b, length: $0.length, color: $0.color) })
            }
        }
        return new
    }
    /// Puts a piece of a curve on a track between two beats. Before and after, a track without one goes by its own setting.
    mutating func lay(_ l: AutomationLane, on t: ID, _ a: Double, _ b: Double) {
        guard let i = trackIndex(t) else { return }
        if let k = tracks[i].automation?.firstIndex(where: { $0.target == l.target }) {
            tracks[i].automation![k].replace(a, b, with: l)
        } else {
            var n = AutomationLane(target: l.target, points: [AutomationPoint(0, l.points.first?.value ?? 0, hold: true, off: true)])
            n.replace(a, b, with: l)
            tracks[i].automation = (tracks[i].automation ?? []) + [n]
        }
    }
    /// The words are written down in bars. When only the bar lines moved, they're counted anew, so each is sung where it was.
    mutating func keepWords(from was: BarLines) {
        guard let l = lyrics, was != barLines else { return }
        let c = Lyrics.cues(l, was)
        if !c.isEmpty { lyrics = Lyrics.setting(Dictionary(c.map { ($0.line, $0.beat) }) { x, _ in x }, in: l, barLines) }
    }
    /// Puts parts of the song on the marker track. What they cover gives way.
    public mutating func place(_ new: [Marker]) {
        var o = markers ?? []
        for n in new where n.length > 0.01 {
            o = o.flatMap { m -> [Marker] in
                guard m.id != n.id else { return [] }
                guard m.at < n.end - 1e-6, m.end > n.at + 1e-6 else { return [m] }
                var left = m
                left.length = n.at - m.at
                var right = m
                right.at = n.end
                right.length = m.end - n.end
                if left.length > 0.01 { right.id = newID() }
                return [left, right].filter { $0.length > 0.01 }
            }
            o.append(n)
        }
        markers = o.isEmpty ? nil : o.sorted { $0.at < $1.at }
    }

    /// Makes room: everything from a beat on goes later, on every track, with automation, chords, tempo, parts and the places of the lyrics.
    public mutating func insertTime(at a: Double, _ l: Double) {
        inAlternatives { $0.insert(at: a, l) }
        insert(at: a, l)
    }
    private mutating func insert(at a: Double, _ l: Double) {
        guard l > 0 else { return }
        pin()
        split(tracks: everything, at: a)
        slide(from: a, by: l)
    }
    /// Takes a stretch of time out of the song. What comes after moves up.
    public mutating func deleteTime(_ a: Double, _ b: Double) {
        inAlternatives { $0.cut(a, b) }
        cut(a, b)
    }
    private mutating func cut(_ a: Double, _ b: Double) {
        guard b > a else { return }
        pin()
        clear(a, b, tracks: everything, automation: false)
        slide(from: b, by: a - b)
    }
    private mutating func slide(from a: Double, by d: Double) {
        for p in placed where p.start >= a - 0.005 {
            if let i = arrangement.firstIndex(where: { $0.id == p.use.id }) { arrangement[i].at = max(0, p.start + d) }
        }
        for i in tracks.indices { for k in (tracks[i].automation ?? []).indices { tracks[i].automation![k].shift(from: a, by: d) } }
        let gap = a + min(0, d)
        if let h = harmony {
            let now = d < 0 ? chords(from: a, to: a + 0.01).first : nil
            var o =
                h.filter { $0.beat < gap - 1e-6 } + h.filter { $0.beat >= a - 1e-6 }.map { ChordEvent(beat: $0.beat + d, chord: $0.chord) }
            if let now, !o.contains(where: { abs($0.beat - gap) < 1e-6 }) { o.append(ChordEvent(beat: gap, chord: now.chord)) }
            harmony = o.sorted { $0.beat < $1.beat }.reduce(into: []) { if $0.last?.chord != $1.chord { $0.append($1) } }
        }
        let was = barLines
        moveKeys(from: a, by: d)
        moveMeters(from: a, by: d)
        if let t = tempoTrack {
            // In the middle of a change that glides, it goes on gliding.
            let now = d < 0 ? TempoChange(beat: gap, bpm: bpm(at: a), glide: t.last { $0.beat <= a + 1e-6 }?.glide == true) : nil
            var o =
                t.filter { $0.beat < gap - 1e-6 }
                + t.filter { $0.beat >= a - 1e-6 && $0.beat > 1e-6 || $0.beat >= a - 1e-6 && d < 0 }.map {
                    TempoChange(beat: $0.beat + d, bpm: $0.bpm, glide: $0.glide == true)
                }
            if a < 1e-6, d > 0, let f = t.first, f.beat < 1e-6 { o.insert(f, at: 0) }
            if let now, !o.contains(where: { abs($0.beat - gap) < 1e-6 }) { o.append(now) }
            tempoTrack = o.sorted { $0.beat < $1.beat }
        }
        markers = markers?.compactMap { m in
            var m = m
            if m.at >= a - 1e-6 {
                m.at += d
            } else if m.end > a + 1e-6 {
                m.length += d
                if d < 0, m.at > gap { m = Marker(id: m.id, name: m.name, at: gap, length: m.end - gap, color: m.color) }
            } else if d < 0, m.end > gap {
                m.length = gap - m.at
            }
            return m.length > 0.01 ? m : nil
        }
        if let e = end { end = e >= a ? max(0, e + d) : e }
        if let l = lyrics {
            let c = Lyrics.cues(l, was).filter { $0.beat >= gap - 1e-6 }
            if !c.isEmpty {
                lyrics = Lyrics.setting(
                    Dictionary(c.map { ($0.line, $0.beat >= a - 1e-6 ? $0.beat + d : nil) }) { x, _ in x },
                    in: Lyrics.setting(Dictionary(Lyrics.cues(l, was).map { ($0.line, $0.beat) }) { x, _ in x }, in: l, barLines), barLines)
            }
        }
    }
    /// The same stretch again, right after itself, so many times.
    /// - Parameters: `moving` makes room for it, so what follows comes later. Otherwise it goes over what's there.
    @discardableResult public mutating func repeatTime(
        _ a: Double, _ b: Double, tracks ts: Set<ID>, times n: Int, moving: Bool, linked: Bool = false
    ) -> [ID] {
        // Without making room it's an edit of the music that plays, and of nothing else.
        if moving { inAlternatives { _ = $0.again(a, b, tracks: ts, times: n, moving: true, linked: linked) } }
        return again(a, b, tracks: ts, times: n, moving: moving, linked: linked)
    }
    private mutating func again(_ a: Double, _ b: Double, tracks ts: Set<ID>, times n: Int, moving: Bool, linked: Bool) -> [ID] {
        guard b > a, n > 0 else { return [] }
        let e = excerpt(a, b, tracks: ts)
        if moving { insert(at: b, (b - a) * Double(n)) }
        let all = tracks.allSatisfy { ts.contains($0.id) || $0.kind == .bus || $0.kind == .master }
        return (0..<n).flatMap { paste(e, at: b + (b - a) * Double($0), linked: linked, whole: all) }
    }

    // MARK: Parts of the song

    /// Moves a part of the song with everything in it. The parts between close up and make room.
    public mutating func move(part id: ID, to beat: Double) {
        inAlternatives { $0.shift(part: id, to: beat) }
        shift(part: id, to: beat)
    }
    private mutating func shift(part id: ID, to beat: Double) {
        guard let m = markers?.first(where: { $0.id == id }) else { return }
        let to = max(0, beat)
        guard to < m.at - 1e-6 || to > m.end + 1e-6 else { return }
        let e = excerpt(m.at, m.end, tracks: everything)
        // Its words would lose their places with the time that's taken out.
        lyrics = lyrics.map { Lyrics.setting([:], in: $0, barLines) }
        let sung = lyrics.map { Lyrics.cues($0, barLines).filter { $0.beat >= m.at - 1e-6 && $0.beat < m.end - 1e-6 } } ?? []
        cut(m.at, m.end)
        let at = to > m.at ? to - m.length : to
        insert(at: at, m.length)
        paste(e, at: at, linked: true, whole: true)
        // It's still the same part, for whoever chose it.
        if let k = markers?.firstIndex(where: { abs($0.at - at) < 1e-6 && $0.name == m.name }) { markers![k].id = m.id }
        if let l = lyrics, !sung.isEmpty {
            lyrics = Lyrics.setting(Dictionary(sung.map { ($0.line, $0.beat - m.at + at) }) { x, _ in x }, in: l, barLines)
        }
    }
    /// Copies a part of the song with everything in it, and makes room for it.
    public mutating func copy(part id: ID, to beat: Double, linked: Bool = true) {
        inAlternatives { $0.double(part: id, to: beat, linked: linked) }
        double(part: id, to: beat, linked: linked)
    }
    private mutating func double(part id: ID, to beat: Double, linked: Bool) {
        guard let m = markers?.first(where: { $0.id == id }) else { return }
        let e = excerpt(m.at, m.end, tracks: everything)
        insert(at: max(0, beat), m.length)
        paste(e, at: max(0, beat), linked: linked, whole: true)
    }
}
