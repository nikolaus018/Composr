import Foundation

/// What a track plays, written as sheet music: which note values, tied and beamed how, spelled for the key.
public struct Score: Sendable, Equatable {
    public enum Clef: Sendable { case treble, bass, drums }
    public struct Head: Sendable, Equatable {
        /// Lines and spaces counted from C-1, whatever the accidental.
        public var step: Int, pitch: Int
        /// The sign in front: -1 flat, 0 natural, 1 sharp, nil when the key or an earlier note in the bar says it already.
        public var sign: Int?
        /// Goes on into the next note.
        public var tied = false
        /// Cymbals and hats have a cross.
        public var cross = false
    }
    public struct Event: Sendable, Equatable {
        /// Beats from the start of the bar, and how long.
        public var at: Double, long: Double
        /// 0 whole, 1 half, 2 quarter, 3 eighth, 4 sixteenth, 5 thirty-second.
        public var value: Int, dots = 0, triplet = false
        /// Empty is a rest.
        public var heads: [Head] = []
        /// The syllable written under it.
        public var lyric: String?
        public var isRest: Bool { heads.isEmpty }
    }
    public struct Bar: Sendable, Equatable {
        /// Counted from 1, and where it is in the song.
        public var number: Int, at: Double, length: Double, group: Double
        /// Only where they change.
        public var key: Key?, meter: (top: Int, bottom: Int)?
        public var chords: [ChordEvent] = []
        /// One row of events for each staff.
        public var staves: [[Event]]
        public static func == (a: Bar, b: Bar) -> Bool {
            a.number == b.number && a.at == b.at && a.length == b.length && a.key == b.key && a.meter?.top == b.meter?.top
                && a.meter?.bottom == b.meter?.bottom && a.chords == b.chords && a.staves == b.staves
        }
    }
    public var name: String, clefs: [Clef], bars: [Bar]

    // MARK: Spelling

    static let letters = [0, 2, 4, 5, 7, 9, 11]
    /// How many sharps, or flats when negative, a key has.
    public static func fifths(_ k: Key) -> Int {
        let minor = k.scale.steps.contains(3) && !k.scale.steps.contains(4)
        var n = (k.tonic + (minor ? 3 : 0)) * 7 % 12
        if n > 6 || n == 6 && k.prefersFlats { n -= 12 }
        return n
    }
    /// Which letters the key's signature raises or lowers.
    public static func signature(_ k: Key) -> [Int: Int] {
        let n = fifths(k)
        let order = [3, 0, 4, 1, 5, 2, 6]
        return n >= 0
            ? Dictionary(uniqueKeysWithValues: order.prefix(n).map { ($0, 1) })
            : Dictionary(uniqueKeysWithValues: order.reversed().prefix(-n).map { ($0, -1) })
    }
    /// The letter a pitch is written with, and its accidental.
    static func spell(_ p: Int, _ k: Key) -> (step: Int, alter: Int) {
        let sig = signature(k)
        let pc = ((p % 12) + 12) % 12
        let oct = (p - pc) / 12
        // In the key it has the key's letter.
        for (i, l) in letters.enumerated() where (l + (sig[i] ?? 0) + 12) % 12 == pc {
            let real = l + (sig[i] ?? 0)
            return ((oct + (real < 0 ? 1 : real > 11 ? -1 : 0)) * 7 + i, sig[i] ?? 0)
        }
        if let i = letters.firstIndex(of: pc) { return (oct * 7 + i, 0) }
        // Outside of it: flats where the key has them, and in minor the raised seventh leads up.
        let minor = k.scale.steps.contains(3) && !k.scale.steps.contains(4)
        let up = minor && pc == (k.tonic + 11) % 12 || minor && pc == (k.tonic + 9) % 12
        let flat = !up && (fifths(k) < 0 || fifths(k) == 0 && [3, 10].contains(((pc - k.tonic) % 12 + 12) % 12))
        let i = letters.firstIndex(of: (pc + (flat ? 1 : 11)) % 12)!
        return (oct * 7 + i, flat ? -1 : 1)
    }

    // MARK: Rhythm

    /// A beat with triplets in it, or straight ones.
    static func isTriplet(_ starts: [Double]) -> Bool {
        let s = starts.map { $0 - $0.rounded(.down) }
        func off(_ g: Double) -> Double { s.reduce(0) { $0 + abs($1 - ($1 / g).rounded() * g) } }
        return s.contains { abs($0 - ($0 * 4).rounded() / 4) > 0.05 } && off(1.0 / 6) < off(0.25) * 0.6
    }
    /// Cuts a stretch inside a bar into values that can be written, so the beats stay easy to see.
    static func values(_ from: Double, _ to: Double, group g: Double, rest: Bool) -> [(at: Double, long: Double, value: Int, dots: Int)] {
        let all: [(long: Double, value: Int, dots: Int)] = [
            (4, 0, 0), (3, 1, 1), (2, 1, 0), (1.5, 2, 1), (1, 2, 0), (0.75, 3, 1), (0.5, 3, 0), (0.25, 4, 0), (0.125, 5, 0),
        ]
        func on(_ x: Double, _ g: Double) -> Bool { abs(x / g - (x / g).rounded()) < 1e-6 }
        var out: [(at: Double, long: Double, value: Int, dots: Int)] = []
        var s = from
        let compound = abs(g - 1.5) < 0.01
        while to - s > 0.06 {
            var pick = all.last!
            for v in all where v.long <= to - s + 1e-6 {
                let ok: Bool
                if compound {
                    // Three eighths belong together: nothing but whole groups crosses from one to the next.
                    ok =
                        on(s, 1.5) && on(v.long, 1.5)
                        || ((s / 1.5 + 1e-6).rounded(.down) + 1) * 1.5 >= s + v.long - 1e-6 && v.long < 1.4 && on(s, 0.25)
                } else if rest {
                    ok = v.dots == 0 && on(s, v.long)
                } else {
                    switch v.long {
                    case 4: ok = on(s, 4)
                    case 3, 2: ok = on(s, 1)
                    case 1.5: ok = on(s, 0.5)
                    case 1: ok = on(s, 0.5)
                    case 0.75: ok = on(s, 1) || on(s + 0.75, 1)
                    case 0.5: ok = on(s, 0.5) || on(s, 0.25) && (s + 1e-6).rounded(.down) == (s + 0.5 - 1e-6).rounded(.down)
                    case 0.25: ok = on(s, 0.25)
                    default: ok = true
                    }
                }
                if ok {
                    pick = v
                    break
                }
            }
            out.append((s, min(pick.long, to - s), pick.value, pick.dots))
            s += pick.long
        }
        return out
    }
}

extension Song {
    /// Every note a track plays, in beats of the song.
    public func played(on t: ID, from a: Double = 0, to b: Double = .infinity) -> [PlayedNote] {
        var out: [PlayedNote] = []
        for p in regions(on: t) where p.use.muted != true && p.end > a && p.start < b && p.natural > 0 {
            guard let s = effective(p.use), let part = s.parts[t], !part.muted else { continue }
            let cx = SectionContext(song: self, section: s, transpose: transposes(t) ? p.use.variation.transpose : 0)
            let l = Resolver.resolve(part, in: cx, rhythms: rhythms, feels: feels)
            for k in stride(from: p.origin, to: p.end - 0.001, by: p.natural) {
                for n in l {
                    let at = k + n.start
                    guard at >= p.start - 0.02, at < p.end - 0.01, at >= a - 0.02, at < b - 0.01 else { continue }
                    out.append(PlayedNote(pitch: n.pitch, start: at, length: min(k + n.end, p.end) - at, velocity: n.velocity, lyric: n.lyric))
                }
            }
        }
        return out.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
    }

    /// The sheet music of one track, for all of the song or some bars of it.
    public func score(of t: ID, from a: Double = 0, to b: Double? = nil) -> Score? {
        guard let track = track(t), track.kind == .instrument || track.kind == .drums else { return nil }
        let lines = barLines
        let first = lines.down(a + 0.01)
        let last = max(first + barLength(at: first), lines.up((b ?? totalBeats) - 0.02))
        let notes = played(on: t, from: first, to: last)
        let drums = track.kind == .drums
        // Two staves when it needs both hands.
        let high = notes.filter { $0.pitch >= 60 }.count
        let low = notes.count - high
        let both = !drums && notes.contains { $0.pitch < 53 } && notes.contains { $0.pitch > 67 } && min(high, low) * 6 > notes.count
        let mid = notes.isEmpty ? 60 : notes.map(\.pitch).sorted()[notes.count / 2]
        var clefs: [Score.Clef] = drums ? [.drums] : both ? [.treble, .bass] : [mid < 57 ? .bass : .treble]
        if notes.isEmpty, !drums { clefs = [.treble] }
        var bars: [Score.Bar] = []
        var ats: [Double] = []
        var x = first
        while x < last - 0.01, ats.count < 2000 {
            ats.append(x)
            x += barLength(at: x + 0.001)
        }
        var staves = clefs.map { _ in [[Score.Event]]() }
        for (si, clef) in clefs.enumerated() {
            let mine = notes.filter { !both || (clef == .treble) == ($0.pitch >= 60) }
            staves[si] = staff(mine, ats, last, drums: drums)
        }
        var key: Key?
        var meter: BarLines.Run?
        for (i, at) in ats.enumerated() {
            let run = lines.run(at: at + 0.001)
            let k = self.key(at: at + 0.001)
            var bar = Score.Bar(
                number: Int((lines.number(at) + 0.001).rounded(.down)) + 1, at: at, length: run.length,
                group: run.bottom == 8 && run.top % 3 == 0 && run.top > 3 ? 1.5 : 1, staves: staves.map { $0[i] })
            if k != key { bar.key = k }
            if run.top != meter?.top || run.bottom != meter?.bottom { bar.meter = (run.top, run.bottom) }
            key = k
            meter = run
            if !drums {
                bar.chords = (harmony ?? []).filter { $0.beat >= at - 0.01 && $0.beat < at + run.length - 0.01 }.map {
                    ChordEvent(beat: $0.beat - at, chord: $0.chord)
                }
            }
            bars.append(bar)
        }
        return Score(name: track.name, clefs: clefs, bars: bars)
    }

    /// One staff: its notes on a grid people read, cut at bars and beats, with rests between.
    private func staff(_ notes: [PlayedNote], _ ats: [Double], _ last: Double, drums: Bool) -> [[Score.Event]] {
        // Beats with triplets are found first, since they decide where a start belongs.
        var by: [Int: [Double]] = [:]
        for n in notes { by[Int((n.start + 0.06).rounded(.down)), default: []].append(max(n.start, (n.start + 0.06).rounded(.down))) }
        let three = Set(by.filter { Score.isTriplet($0.value) }.keys)
        func snap(_ b: Double) -> Double {
            let beat = Int((b + 0.06).rounded(.down))
            let g = three.contains(beat) ? 1.0 / 6 : 0.25
            return (b / g).rounded() * g
        }
        var chords: [(at: Double, end: Double, pitches: [Int], lyric: String?)] = []
        for n in notes {
            let s = snap(n.start)
            let e = max(s + 0.125, n.start + n.length)
            if let i = chords.indices.last, abs(chords[i].at - s) < 1e-6 {
                if !chords[i].pitches.contains(n.pitch) { chords[i].pitches.append(n.pitch) }
                chords[i].end = max(chords[i].end, e)
                chords[i].lyric = chords[i].lyric ?? n.lyric
            } else {
                chords.append((s, e, [n.pitch], n.lyric))
            }
        }
        // How long a note is written: up to the next one when that's near, so short playing doesn't fill the page with rests.
        for i in chords.indices {
            let next = i + 1 < chords.count ? chords[i + 1].at : last
            let beat = (chords[i].at + 1e-6).rounded(.down) + 1
            var end = min(next, snap(chords[i].end))
            if next - chords[i].at <= 1.001 { end = next } else if drums { end = min(next, beat) } else { end = max(end, min(next, beat)) }
            // A small gap before the next note is how it's played, not a rest.
            if next - end < 0.3 { end = next }
            chords[i].end = max(end, chords[i].at + 1.0 / 6)
        }
        return ats.map { at in
            let run = barLines.run(at: at + 0.001)
            let group = run.bottom == 8 && run.top % 3 == 0 && run.top > 3 ? 1.5 : 1.0
            let end = at + run.length
            let k = key(at: at + 0.001)
            let sig = Score.signature(k)
            var said: [Int: Int] = [:]
            var out: [Score.Event] = []
            /// A note or rest from one place to another, as many written values as it takes.
            func put(_ a: Double, _ b: Double, _ pitches: [Int], goesOn: Bool, lyric: String? = nil) {
                var pieces: [(at: Double, long: Double, value: Int, dots: Int, three: Bool)] = []
                var s = a
                while b - s > 0.04 {
                    // Beats of triplets are written by themselves.
                    let beat = Int((s + 1e-6).rounded(.down))
                    if three.contains(beat), group == 1 {
                        let to = min(b, Double(beat) + 1)
                        if to - s > 0.99 {
                            pieces.append((s - at, 1, 2, 0, false))
                        } else {
                            var r = s
                            while to - r > 0.04 {
                                let left = to - r
                                let (l, v) = left > 0.6 ? (2.0 / 3, 2) : left > 0.3 ? (1.0 / 3, 3) : (1.0 / 6, 4)
                                pieces.append((r - at, l, v, 0, true))
                                r += l
                            }
                        }
                        s = to
                    } else {
                        var to = s
                        while to < b - 1e-6, !(three.contains(Int((to + 1e-6).rounded(.down))) && group == 1) {
                            to = min(b, (to + 1e-6).rounded(.down) + 1)
                        }
                        for v in Score.values(s - at, to - at, group: group, rest: pitches.isEmpty) {
                            pieces.append((v.at, v.long, v.value, v.dots, false))
                        }
                        s = to
                    }
                }
                for (i, p) in pieces.enumerated() {
                    var e = Score.Event(at: p.at, long: p.long, value: p.value, dots: p.dots, triplet: p.three)
                    if i == 0 { e.lyric = lyric }
                    for q in pitches.sorted() {
                        let tie = i < pieces.count - 1 || goesOn
                        if drums {
                            let d = Song.drumStep(q)
                            if e.heads.contains(where: { $0.step == d.step && $0.cross == d.cross }) { continue }
                            e.heads.append(Score.Head(step: d.step, pitch: q, tied: false, cross: d.cross))
                            continue
                        }
                        let w = Score.spell(q, k)
                        let now = said[w.step] ?? sig[w.step % 7] ?? 0
                        // What's tied over from before needs no sign again.
                        let show = now != w.alter && (i == 0 && a >= at)
                        said[w.step] = w.alter
                        e.heads.append(Score.Head(step: w.step, pitch: q, sign: show ? w.alter : nil, tied: tie))
                    }
                    out.append(e)
                }
            }
            var now = at
            for c in chords where c.end > at + 0.01 && c.at < end - 0.01 {
                let a = max(at, c.at)
                let b = min(end, c.end)
                if a - now > 0.04 { put(now, a, [], goesOn: false) }
                // A drum is a stroke: it isn't held over a bar line.
                if !drums || c.at >= at - 0.01 {
                    put(a, b, c.pitches, goesOn: c.end > end + 0.01, lyric: c.at >= at - 0.01 ? c.lyric : nil)
                } else { put(a, b, [], goesOn: false) }
                now = max(now, b)
            }
            if end - now > 0.04, now > at + 0.01 { put(now, end, [], goesOn: false) }
            return out
        }
    }
    /// Where drums are written on the staff, as most drum books do: kick low, snare in the middle, cymbals on top with crosses.
    static func drumStep(_ p: Int) -> (step: Int, cross: Bool) {
        switch p {
        case 35, 36: (5 * 7 + 3, false)
        case 38, 40, 39: (6 * 7 + 0, p == 39)
        case 37: (6 * 7 + 0, true)
        case 42, 46: (6 * 7 + 4, true)
        case 44: (5 * 7 + 1, true)
        case 49, 55, 57, 52: (6 * 7 + 5, true)
        case 51, 59: (6 * 7 + 3, true)
        case 41, 43: (5 * 7 + 5, false)
        case 45, 47: (6 * 7 + 1, false)
        case 48, 50: (6 * 7 + 2, false)
        default: (6 * 7 + 6, true)
        }
    }
}
