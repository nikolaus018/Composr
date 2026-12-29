import Foundation

/// A named part of the song: an intro, a verse, a hook. It lies above the tracks, and what's under it goes with it.
public struct Marker: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    public var name: String
    public var at: Double, length: Double
    public var color: Int
    public var end: Double { at + length }
    public init(id: ID = newID(), name: String, at: Double, length: Double, color: Int = 0) {
        self.id = id
        self.name = name
        self.at = at
        self.length = length
        self.color = color
    }
}
/// The tempo from a beat on. With `glide` it changes evenly until the next one.
public struct TempoChange: Codable, Hashable, Sendable {
    public var beat: Double, bpm: Double
    public var glide: Bool?
    public init(beat: Double, bpm: Double, glide: Bool = false) {
        self.beat = beat
        self.bpm = bpm
        self.glide = glide ? true : nil
    }
}

public struct KeyChange: Codable, Hashable, Sendable {
    public var beat: Double, key: Key
    public init(beat: Double, key: Key) {
        self.beat = beat
        self.key = key
    }
}
extension Track {
    /// The same track as one of its own: its effects and layers have names of their own, and its curves know them. What's kept beside the music, other versions and the lock, stays with the first one.
    public func copied() -> Track {
        var t = self
        t.id = newID()
        t.alternatives = nil
        t.alternative = nil
        t.locked = nil
        // A copy of a voice is there to be played back. With two of them listening to the microphone, you'd hear yourself three times.
        t.monitor = false
        for i in t.effects.indices {
            let n = newID()
            let was = "fx.\(t.effects[i].id)."
            for k in (t.automation ?? []).indices where t.automation![k].target.hasPrefix(was) {
                t.automation![k].target = "fx.\(n)." + t.automation![k].target.dropFirst(was.count)
            }
            t.effects[i].id = n
        }
        for i in (t.layers ?? []).indices { t.layers![i].id = newID() }
        for i in (t.automation ?? []).indices { t.automation![i].id = newID() }
        return t
    }
}
extension Song {
    /// The key at a beat of the song.
    public func key(at b: Double) -> Key { keyTrack?.last { $0.beat <= b + 0.01 }?.key ?? key }
    public mutating func setKey(_ k: Key, from b: Double) {
        if b < 0.01 {
            key = k
            return
        }
        var t = (keyTrack ?? []).filter { abs($0.beat - b) > 0.01 }
        t.append(KeyChange(beat: b, key: k))
        t.sort { $0.beat < $1.beat }
        keyTrack = t
        tidyKeys()
    }
    /// A change to the key that's there already is none.
    mutating func tidyKeys() {
        var now = key
        let t = (keyTrack ?? []).filter { c in
            defer { now = c.key }
            return c.beat > 0.01 && c.key != now
        }
        keyTrack = t.isEmpty ? nil : t
    }
    /// Key changes go along when time is put in or taken out. With a negative number the stretch before `a` disappears.
    mutating func moveKeys(from a: Double, by d: Double) {
        guard keyTrack != nil else { return }
        let there = key(at: a)
        var t: [KeyChange] = []
        for c in keyTrack! {
            if c.beat < (d < 0 ? a + d : a) - 0.01 {
                t.append(c)
            } else if c.beat >= a - 0.01 {
                t.append(KeyChange(beat: c.beat + d, key: c.key))
            }
        }
        // What begins after a cut is in the key it was in.
        if d < 0, a + d < 0.01 { key = there } else if d < 0 { t.append(KeyChange(beat: a + d, key: there)) }
        keyTrack = t.sorted { $0.beat < $1.beat }
        tidyKeys()
    }
}

/// Songs made of tracks. Every region is one block (`SectionUse`) whose content (`Section`) belongs to a single track; linked copies share their content.
/// Automation, chords, tempo and the parts of the song run through the whole song and belong to no region.
extension Song {
    public var isTracked: Bool { tracked == true }
    /// The track a region lies on.
    public func track(of u: SectionUse) -> ID? { section(u.section)?.track }
    /// The first locked track of a song whose regions would be different afterwards. Unlocking and changing it at once is allowed.
    public static func broken(lock old: Song, _ new: Song) -> String? {
        for t in old.tracks where t.locked == true {
            guard let n = new.track(t.id) else { return t.name }
            guard n.locked == true else { continue }
            func mine(_ s: Song) -> [Section] { s.sections.filter { $0.track == t.id } }
            func uses(_ s: Song, _ x: [Section]) -> [SectionUse] {
                let ids = Set(x.map(\.id))
                return s.arrangement.filter { ids.contains($0.section) }
            }
            let x = mine(old)
            let y = mine(new)
            // The steps of a drum row are kept beside the regions.
            let r = Set(x.flatMap { $0.parts.values.flatMap { $0.lanes.map(\.rhythm) } })
            let steps = { (s: Song) in s.rhythms.filter { r.contains($0.id) } }
            if x != y || uses(old, x) != uses(new, y) || t.automation != n.automation || steps(old) != steps(new) { return t.name }
        }
        return nil
    }
    /// The regions of a track, in order.
    public func regions(on t: ID) -> [Placed] {
        let mine = Set(sections.filter { $0.track == t }.map(\.id))
        return placed.filter { mine.contains($0.use.section) }.sorted { $0.start < $1.start }
    }
    public func isLinked(_ s: ID) -> Bool { arrangement.reduce(0) { $0 + ($1.section == s ? 1 : 0) } > 1 }

    /// How long the song lasts in seconds, with all of its tempo changes.
    public var duration: Double { seconds(until: totalBeats) }
    /// How long it takes from the beginning to a beat, over all tempo changes.
    public func seconds(until end: Double) -> Double {
        guard isTracked, let t = tempoTrack, !t.isEmpty else { return end * 60 / max(1, tempo) }
        var s = min(end, t[0].beat) * 60 / max(1, tempo)
        for (i, c) in t.enumerated() where c.beat < end {
            let to = min(end, i + 1 < t.count ? t[i + 1].beat : end)
            let a = max(1, c.bpm)
            let b = c.glide == true ? max(1, bpm(at: to - 1e-6)) : a
            // Even change: the time is the area under one over the tempo.
            s += (to - c.beat) * 60 * (abs(b - a) < 0.01 ? 1 / a : log(b / a) / (b - a))
        }
        return s
    }
    /// The tempo at a beat of a song made of tracks.
    public func bpm(at beat: Double) -> Double {
        guard let t = tempoTrack, !t.isEmpty else { return tempo }
        guard let i = t.lastIndex(where: { $0.beat <= beat + 1e-6 }) else { return tempo }
        guard t[i].glide == true, i + 1 < t.count, t[i + 1].beat > t[i].beat else { return t[i].bpm }
        return t[i].bpm + (t[i + 1].bpm - t[i].bpm) * (beat - t[i].beat) / (t[i + 1].beat - t[i].beat)
    }
    /// Another tempo from a beat on, until the next change.
    public mutating func setTempo(_ v: Double, from b: Double) {
        var t = tempoTrack ?? [TempoChange(beat: 0, bpm: tempo)]
        if let i = t.firstIndex(where: { abs($0.beat - b) < 0.01 }) { t[i].bpm = v } else { t.append(TempoChange(beat: max(0, b), bpm: v)) }
        t.sort { $0.beat < $1.beat }
        if b < 0.01 { tempo = v }
        tempoTrack = t.count > 1 ? t : nil
    }
    /// The same song faster or slower. The notes, the beats and what's recorded all go along; only sounds that never follow the tempo don't.
    public func played(at pace: Double) -> Song {
        guard abs(pace - 1) > 0.001 else { return self }
        var s = self
        s.tempo *= pace
        s.tempoTrack = tempoTrack?.map { TempoChange(beat: $0.beat, bpm: $0.bpm * pace, glide: $0.glide == true) }
        for i in s.sections.indices { s.sections[i].tempo = s.sections[i].tempo.map { $0 * pace } }
        for i in s.arrangement.indices { s.arrangement[i].variation.tempo = s.arrangement[i].variation.tempo.map { $0 * pace } }
        for i in s.sections.indices {
            for k in s.sections[i].parts.keys {
                for c in s.sections[i].parts[k]!.clips.indices where s.sections[i].parts[k]!.clips[c].stretch == .off {
                    if abs(s.sections[i].parts[k]!.clips[c].tempo - tempo) < 0.01 { s.sections[i].parts[k]!.clips[c].stretch = .instrument }
                }
            }
        }
        return s
    }
    /// What can change along the ruler.
    public enum Sign: String, Sendable {
        case tempo = "Tempo"
        case key = "Key"
        case meter = "Time Signature"
    }
    /// Moves a change of tempo, key or time signature to the bar nearest to a beat. One that's there already gives way. The beginning of the song keeps its own.
    public mutating func move(_ s: Sign, from a: Double, to b: Double) {
        guard a > 0.01 else { return }
        // Bars are counted without the time signature that moves.
        var bare = self
        if s == .meter { bare.meterTrack?.removeAll { abs($0.beat - a) < 0.01 } }
        let l = bare.barLines
        let b = max(l.beat(1), l.nearest(b))
        func put<T>(_ t: [T]?, _ at: WritableKeyPath<T, Double>) -> [T]? {
            guard var t, let i = t.firstIndex(where: { abs($0[keyPath: at] - a) < 0.01 }) else { return t }
            var c = t.remove(at: i)
            t.removeAll { abs($0[keyPath: at] - b) < 0.01 }
            c[keyPath: at] = b
            return (t + [c]).sorted { $0[keyPath: at] < $1[keyPath: at] }
        }
        switch s {
        case .tempo: tempoTrack = put(tempoTrack, \.beat)
        case .key:
            keyTrack = put(keyTrack, \.beat)
            tidyKeys()
        case .meter:
            let was = barLines
            meterTrack = put(meterTrack, \.beat)
            tidyMeters()
            keepWords(from: was)
        }
    }
    /// Takes a change away: what was before goes on.
    public mutating func remove(_ s: Sign, at b: Double) {
        guard b > 0.01 else { return }
        switch s {
        case .tempo:
            let t = (tempoTrack ?? []).filter { abs($0.beat - b) > 0.01 }
            tempoTrack = t.count > 1 || t.first.map({ $0.bpm != tempo }) == true ? t : nil
        case .key:
            keyTrack?.removeAll { abs($0.beat - b) < 0.01 }
            tidyKeys()
        case .meter:
            let was = barLines
            meterTrack?.removeAll { abs($0.beat - b) < 0.01 }
            tidyMeters()
            keepWords(from: was)
        }
    }
    /// The chords between two beats, counted from the first of them. What already sounds there counts from the start.
    public func chords(from a: Double, to b: Double) -> [ChordEvent] {
        guard let h = harmony, !h.isEmpty else { return [] }
        var o = h.filter { $0.beat > a + 1e-6 && $0.beat < b - 1e-6 }.map { ChordEvent(beat: $0.beat - a, chord: $0.chord) }
        if let c = h.last(where: { $0.beat <= a + 1e-6 }) { o.insert(ChordEvent(beat: 0, chord: c.chord), at: 0) }
        return o
    }

    // MARK: From patterns to tracks

    /// The same name every time, so two versions of a song that are converted can still be compared.
    static func name(_ key: String) -> ID { "t" + String(stableHash(key), radix: 36) }

    /// The same song as tracks. It sounds the same: patterns become regions on the tracks they play on, still linked where they were repeated.
    public func toTracks() -> Song {
        guard !isTracked else { return self }
        var s = self
        s.pin()
        var o = s
        o.tracked = true
        o.sections = []
        o.arrangement = []
        var made: [String: ID] = [:]
        var lanes: [ID: [String: [AutomationPoint]]] = [:]
        var chords: [ChordEvent] = []
        var speeds: [(from: Double, to: Double, bpm: Double)] = []
        let own = Set(s.arrangement.map(\.section))
        let total = s.totalBeats

        /// Puts one track's part of a pattern on its track, and returns what it's called there. `key` is the same for linked copies.
        func content(_ x: Section, _ t: ID, _ key: String, _ part: Part, beats: Double?) -> ID {
            if let id = made[key] { return id }
            let id = Song.name(key)
            made[key] = id
            var p = part
            p.automation = []
            // Lines that are made from the chords, or follow them, keep the ones they were written for.
            let derived = p.lanes.contains { $0.source != .written || $0.follow != .off }
            var n = Section(
                id: id, name: x.name, bars: x.bars, chords: derived ? x.chords : [], parts: [t: p], color: s.track(t)?.color ?? x.color)
            n.track = t
            n.beats = beats
            o.sections.append(n)
            return id
        }
        func parts(_ x: Section) -> [(ID, Part)] {
            s.tracks.compactMap { t in x.parts[t.id].map { (t.id, $0) } }.filter { t, p in !s.silent(p) }
        }
        for p in s.placed {
            guard let x = s.effective(p.use), p.natural > 0 else { continue }
            let v = p.use.variation
            for (t, part) in parts(x) {
                let changed = v.parts[t] != nil || v.chords != nil
                let key = "\(x.id)|\(t)" + (changed ? "|\(p.use.id)" : "")
                if !part.lanes.isEmpty {
                    var notes = part
                    notes.clips = []
                    let id = content(x, t, key, notes, beats: nil)
                    var u = SectionUse(
                        id: Song.name("\(p.use.id)|\(t)"), section: id, at: p.start,
                        span: abs(p.length - (p.natural - p.skip)) < 1e-6 ? nil : p.length)
                    u.skip = p.skip > 1e-6 ? p.skip : nil
                    u.variation.transpose = v.transpose
                    u.muted = p.use.muted == true || part.muted ? true : nil
                    if part.muted, let i = o.sectionIndex(id) { o.sections[i].parts[t]?.muted = false }
                    o.arrangement.append(u)
                }
                for c in part.clips where !c.takes.isEmpty {
                    var one = c
                    one.start = 0
                    // Without chords in its pattern, tuning to the chords went by the key.
                    if one.tuning.target == .chords, x.chords.isEmpty { one.tuning.target = .key }
                    let id = content(
                        x, t, key + "|" + c.id, Part(feel: part.feel, push: part.push, clips: [one]), beats: c.length)
                    for k in stride(from: 0, to: p.end - p.origin - 0.001, by: p.natural) {
                        let at = p.origin + k
                        // A block that ends with its pattern lets a recording ring on over its end, a shorter one cuts it off.
                        let limit = p.end - at < p.natural - 0.001 ? p.end : total
                        let a = max(p.start, at + c.start)
                        let b = min(limit, at + c.end)
                        guard b > a + 0.001 else { continue }
                        var u = SectionUse(
                            id: Song.name("\(p.use.id)|\(t)|\(c.id)|\(Int(k * 100))"), section: id, at: a,
                            span: abs(b - a - c.length) < 1e-6 ? nil : b - a)
                        u.skip = a - at - c.start > 1e-6 ? a - at - c.start : nil
                        u.variation.transpose = v.transpose
                        u.muted = p.use.muted == true || part.muted ? true : nil
                        o.arrangement.append(u)
                    }
                }
            }
            guard p.use.muted != true else { continue }
            for k in stride(from: 0, to: p.end - p.origin - 0.001, by: p.natural) {
                let at = p.origin + k
                let from = max(p.start, at)
                let to = min(p.end, at + p.natural)
                for c in x.chords.sorted(by: { $0.beat < $1.beat }) where at + c.beat < to - 0.001 {
                    chords.append(ChordEvent(beat: max(from, at + c.beat), chord: c.chord.transposed(v.transpose)))
                }
                if let bpm = x.tempo { speeds.append((from, to, bpm)) }
                for (t, part) in x.parts {
                    for l in part.automation where !l.points.isEmpty {
                        let q = l.points.sorted { $0.beat < $1.beat }
                        let skip = from - at
                        let first = skip > 0 ? AutomationLane(target: l.target, points: q).value(at: skip) ?? q[0].value : q[0].value
                        let limit = to < at + p.natural - 0.001 ? to - at : Double.infinity
                        let w =
                            [AutomationPoint(from, first)]
                            + q.filter { ($0.beat <= limit || $0.beat == q[0].beat) && $0.beat >= skip }.map {
                                var r = $0
                                r.beat = min(to - 0.001, at + $0.beat)
                                return r
                            }
                        var last = w[w.count - 1]
                        last.beat = to - 0.0005
                        last.hold = true
                        var off = last
                        off.beat = to
                        off.off = true
                        lanes[t, default: [:]][l.target, default: []] += w + [last, off]
                    }
                }
            }
        }
        // Patterns that aren't in the song are kept, one for each track, to be placed later.
        for x in s.sections where !own.contains(x.id) {
            for (t, part) in parts(x) {
                var p = part
                p.clips = []
                if !p.lanes.isEmpty { _ = content(x, t, "\(x.id)|\(t)", p, beats: nil) }
                for c in part.clips where !c.takes.isEmpty {
                    var one = c
                    one.start = 0
                    _ = content(x, t, "\(x.id)|\(t)|\(c.id)", Part(feel: part.feel, push: part.push, clips: [one]), beats: c.length)
                }
            }
        }
        for i in o.tracks.indices {
            guard let l = lanes[o.tracks[i].id] else { continue }
            o.tracks[i].automation = l.keys.sorted().map { target in
                var p = l[target]!.enumerated().sorted { ($0.element.beat, $0.offset) < ($1.element.beat, $1.offset) }.map(\.element)
                // Where one stretch ends and the next begins, nothing is free in between.
                p = p.indices.filter { j in !(p[j].off == true && j + 1 < p.count && p[j + 1].beat <= p[j].beat + 1e-6) }.map { p[$0] }
                if p[0].beat > 1e-6 { p.insert(AutomationPoint(0, p[0].value, hold: true, off: true), at: 0) }
                return AutomationLane(target: target, points: p)
            }
        }
        var h: [ChordEvent] = []
        for c in chords.enumerated().sorted(by: { ($0.element.beat, $0.offset) < ($1.element.beat, $1.offset) }).map(\.element) {
            if let l = h.last, abs(l.beat - c.beat) < 1e-6 { h.removeLast() }
            if h.last?.chord != c.chord { h.append(c) }
        }
        o.harmony = h.isEmpty ? nil : h
        if !speeds.isEmpty {
            var t: [TempoChange] = []
            for b in Set([0] + speeds.map(\.from) + speeds.map(\.to)).sorted() {
                let v = speeds.first { $0.from <= b + 1e-6 && $0.to > b + 1e-6 }?.bpm ?? tempo
                if t.last?.bpm != v { t.append(TempoChange(beat: b, bpm: v)) }
            }
            o.tempoTrack = t.count > 1 || t.first.map({ $0.bpm != tempo }) == true ? t : nil
        }
        o.markers = s.partsFromPatterns()
        if o.totalBeats < s.totalBeats - 0.01 { o.end = s.totalBeats }
        o.prune()
        return o
    }
    /// The parts of the song, read from the patterns: whichever has the most tracks in it names its stretch.
    private func partsFromPatterns() -> [Marker]? {
        let p = placed.filter { $0.use.muted != true }.compactMap { q -> (Placed, Section, Int)? in
            guard let x = effective(q.use) else { return nil }
            let n = x.parts.filter { !silent($0.value) && !$0.value.lanes.isEmpty }.count
            return n > 0 ? (q, x, n) : nil
        }
        guard !p.isEmpty else { return nil }
        var o: [Marker] = []
        for b in Set(p.map { $0.0.start }).sorted() {
            guard let (q, x, _) = p.filter({ $0.0.start <= b + 1e-6 && $0.0.end > b + 1e-6 }).max(by: { $0.2 < $1.2 }) else { continue }
            let to = q.end
            if let l = o.indices.last, o[l].name == x.name, o[l].end >= b - 1e-6 {
                o[l].length = max(o[l].length, to - o[l].at)
            } else if o.last.map({ $0.end > b + 1e-6 && $0.end >= to - 1e-6 }) != true || o.last?.name == x.name {
                if let l = o.indices.last, o[l].end > b { o[l].length = b - o[l].at }
                o.append(Marker(id: Song.name("\(x.id)|\(q.use.id)"), name: x.name, at: b, length: to - b, color: x.color))
            }
        }
        return o.filter { $0.length > 0.01 }
    }
}

extension Song {
    /// Patterns that were put into a song made of tracks, by importing a file or by an assistant, become regions on their tracks.
    public mutating func absorb() {
        guard isTracked else { return }
        spread()
        let loose = Set(sections.filter { $0.track == nil }.map(\.id))
        guard !loose.isEmpty else { return }
        var p = self
        p.tracked = nil
        p.sections = sections.filter { loose.contains($0.id) }
        p.arrangement = arrangement.filter { loose.contains($0.section) }
        p.markers = nil
        p.end = nil
        for i in p.tracks.indices { p.tracks[i].automation = nil }
        let n = p.toTracks()
        sections = sections.filter { !loose.contains($0.id) }
        arrangement = arrangement.filter { !loose.contains($0.section) }
        let used = Set(n.arrangement.map(\.section))
        sections += n.sections.filter { used.contains($0.id) }
        rhythms = n.rhythms.reduce(into: rhythms) { o, r in if !o.contains(where: { $0.id == r.id }) { o.append(r) } }
        arrangement += n.arrangement
        makeRoom(for: n.arrangement.map(\.id))
        for t in n.tracks {
            guard let l = t.automation, let i = trackIndex(t.id) else { continue }
            for a in l {
                let on = a.points.filter { $0.off != true }
                guard let from = on.first?.beat, let to = on.last?.beat else { continue }
                var x = a
                for k in x.points.indices { x.points[k].beat -= from }
                x.points.removeAll { $0.beat < -1e-6 || $0.beat > to - from + 1e-6 }
                if let k = tracks[i].automation?.firstIndex(where: { $0.target == a.target }) {
                    tracks[i].automation![k].replace(from, to + 0.0005, with: x)
                } else {
                    tracks[i].automation = (tracks[i].automation ?? []) + [a]
                }
            }
        }
        for q in n.arrangement.compactMap({ u in n.placed.first { $0.use.id == u.id } }) where n.harmony != nil {
            setHarmony(n.chords(from: q.start, to: q.end), from: q.start, to: q.end)
        }
        if let m = n.markers { place(m) }
    }
    /// Every recording is a region of its own, as long as it is. After cutting one up in the editor there are several, and after deleting it none.
    private mutating func spread() {
        for x in sections where x.track != nil {
            guard let t = x.track, track(t)?.kind == .audio, let part = x.parts[t] else { continue }
            if part.clips.count == 1, part.clips[0].start == 0, abs(part.clips[0].length - length(of: x)) < 1e-6 { continue }
            guard let k = sectionIndex(x.id) else { continue }
            var ids: [ID] = []
            for (n, c) in part.clips.sorted(by: { $0.start < $1.start }).enumerated() {
                var y = x
                var one = c
                one.start = 0
                y.parts = [t: Part(feel: part.feel, push: part.push, muted: part.muted, clips: [one])]
                y.beats = c.length
                if n == 0 {
                    sections[k] = y
                } else {
                    y.id = newID()
                    sections.append(y)
                }
                ids.append(y.id)
            }
            let at = part.clips.map(\.start).sorted()
            for u in arrangement where u.section == x.id {
                guard let i = arrangement.firstIndex(where: { $0.id == u.id }) else { continue }
                if ids.isEmpty {
                    arrangement.remove(at: i)
                    continue
                }
                let from = (u.at ?? 0) - (u.skip ?? 0)
                for (n, id) in ids.enumerated() {
                    var v = u
                    v.section = id
                    v.at = max(0, from + at[n])
                    v.skip = nil
                    v.span = nil
                    if n == 0 {
                        arrangement[i] = v
                    } else {
                        v.id = newID()
                        arrangement.append(v)
                    }
                }
            }
            if ids.isEmpty { sections.removeAll { $0.id == x.id } }
        }
    }
    /// The chords between two beats, counted from the first of them. What comes after keeps its own.
    public mutating func setHarmony(_ c: [ChordEvent], from a: Double, to b: Double) {
        let after = chords(from: b, to: b + 0.01).first
        var o = (harmony ?? []).filter { $0.beat < a - 1e-6 || $0.beat > b + 1e-6 }
        o += c.filter { $0.beat < b - a - 1e-6 }.map { ChordEvent(beat: $0.beat + a, chord: $0.chord) }
        if let after, b < totalBeats - 0.01, !o.contains(where: { abs($0.beat - b) < 1e-6 }) {
            o.append(ChordEvent(beat: b, chord: after.chord))
        }
        o.sort { $0.beat < $1.beat }
        harmony = o.isEmpty ? nil : o.reduce(into: []) { if $0.last?.chord != $1.chord { $0.append($1) } }
    }
    /// A stretch of the song by itself, with everything that happens in it, starting at its first beat.
    public func excerptForBounce(_ a: Double, _ b: Double) -> Song {
        var s = self
        s.deleteTime(b, max(b + 1, s.totalBeats + 1))
        if a > 0 { s.deleteTime(0, a) }
        s.end = b - a
        return s
    }
}

extension Song {
    /// A new song as tracks. Its first region is there although it's empty, so there's something to click straight away.
    public func asNewTracks() -> Song {
        var o = self
        o.tracked = true
        o.pin()
        var made: [Section] = []
        var uses: [SectionUse] = []
        for u in o.arrangement {
            guard let x = o.section(u.section) else { continue }
            for (t, p) in x.parts.sorted(by: { $0.key < $1.key }) {
                var n = Section(name: o.track(t)?.name ?? x.name, bars: x.bars, parts: [t: p], color: o.track(t)?.color ?? 0)
                n.track = t
                made.append(n)
                uses.append(SectionUse(section: n.id, at: u.at ?? 0))
            }
        }
        o.sections = made
        o.arrangement = uses
        return o
    }
}

extension Song {
    /// Nothing written in it yet, like the region a new song begins with.
    public func isEmptyRegion(_ u: SectionUse) -> Bool {
        guard let s = effective(u), let t = s.track else { return false }
        return s.parts[t].map(silent) ?? true
    }
    /// The song read as patterns, to look at everything that plays together: one for each part of the song, or only those that lie loose in it.
    public func asPatterns(loose: Bool) -> Song {
        var o = self
        o.tracked = nil
        if loose {
            let keep = Set(sections.filter { $0.track == nil }.map(\.id))
            o.sections = sections.filter { keep.contains($0.id) }
            o.arrangement = arrangement.filter { keep.contains($0.section) }
            return o
        }
        let all = placed.filter { $0.use.muted != true }
        let long = 8 * barLength
        let m =
            markers
            ?? stride(from: 0, to: max(totalBeats, 0.1), by: long).map {
                Marker(
                    id: "bars\(Int($0 / long))", name: "Bars \(Int(bar($0) + 0.001))–\(Int(bar($0 + long) - 0.999))", at: $0,
                    length: long)
            }
        var seen = Set<String>()
        o.sections = m.filter { seen.insert($0.name).inserted }.map { k in
            var x = Section(
                id: k.id, name: k.name, bars: max(1, Int((k.length / barLength).rounded())), chords: chords(from: k.at, to: k.end))
            for p in all where abs(p.origin - k.at) < 0.01 && p.end > k.at + 0.01 {
                guard let s = effective(p.use), let t = s.track, let part = s.parts[t], x.parts[t] == nil else { continue }
                x.parts[t] = part
            }
            return x
        }
        o.arrangement = m.compactMap { k in o.sections.first { $0.name == k.name }.map { SectionUse(section: $0.id, at: k.at) } }
        return o
    }
}
