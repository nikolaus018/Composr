import Foundation

/// A moment of a recording that was moved in time by hand. Both in seconds from where the recording begins, at the tempo it was made at.
public struct TimeEdit: Codable, Hashable, Sendable {
    /// Where it was sung.
    public var at: Double
    /// Where it's heard.
    public var to: Double
    /// Whose moment it is. Nil belongs to every take.
    public var take: ID?
    public init(at: Double, to: Double, take: ID? = nil) {
        self.at = at
        self.to = to
        self.take = take
    }
}

/// A stretch of a recording that is louder, quieter or silent. In seconds from where the recording begins, as it was sung.
public struct LevelEdit: Codable, Hashable, Sendable {
    public var from: Double, to: Double
    /// Decibels. `silent` and below is nothing at all.
    public var gain: Double
    public var take: ID?
    /// Not a level: what sticks out here, a bump or a cough, is taken down to what's around it.
    public var mend: Bool?
    /// Not a level of the whole voice either: above this frequency, `gain` turns down what stings, an S or a shrill moment.
    public var soften: Double?
    public static let silent = -60.0
    public init(from: Double, to: Double, gain: Double, take: ID? = nil, mend: Bool? = nil, soften: Double? = nil) {
        self.from = from
        self.to = to
        self.gain = gain
        self.take = take
        self.mend = mend
        self.soften = soften
    }
    /// A plain level of the whole voice, not a repair or a softening.
    public var isLevel: Bool { mend != true && soften == nil }
    /// The same edit, somewhere else.
    public func at(_ from: Double, _ to: Double, take: ID?) -> LevelEdit {
        LevelEdit(from: from, to: to, gain: gain, take: take, mend: mend, soften: soften)
    }
}

/// One sung note, or a word, as something to take hold of. In seconds from where the recording begins, as it was sung.
public struct SungSpan: Hashable, Sendable {
    /// Where the consonant before the note begins. It moves with the note.
    public var entry: Double
    public var start: Double, end: Double
    public init(entry: Double, start: Double, end: Double) {
        self.entry = min(entry, start)
        self.start = start
        self.end = end
    }
}

/// How the time of a recording was bent by hand.
public struct Bend: Hashable, Sendable {
    /// In order, never going back.
    public let points: [TimeEdit]
    public let length: Double
    public init(_ edits: [TimeEdit], length: Double) {
        var p: [TimeEdit] = []
        for e in edits.sorted(by: { ($0.at, $0.to) < ($1.at, $1.to) }) {
            if let l = p.last, e.at < l.at + 0.001 || e.to < l.to + 0.001 { continue }
            p.append(e)
        }
        points = p
        self.length = length
    }
    public var isStraight: Bool { points.allSatisfy { abs($0.at - $0.to) < 1e-6 } }
    /// The bend with its ends: a recording begins and ends where it did, unless something was moved there.
    public var ends: [(at: Double, to: Double)] {
        var p = points.map { (at: $0.at, to: $0.to) }
        if p.isEmpty { return [(0, 0), (length, length)] }
        if p[0].at > 0.001, p[0].to > 0.001 { p.insert((0, 0), at: 0) }
        let l = p[p.count - 1]
        if l.at < length - 0.001, l.to < length - 0.001 { p.append((length, length)) }
        return p
    }
    private func map(_ x: Double, _ a: ((at: Double, to: Double)) -> Double, _ b: ((at: Double, to: Double)) -> Double) -> Double {
        let p = ends
        if x <= a(p[0]) { return b(p[0]) + x - a(p[0]) }
        for i in 1..<max(1, p.count) where x <= a(p[i]) {
            let d = a(p[i]) - a(p[i - 1])
            return b(p[i - 1]) + (d > 0 ? (x - a(p[i - 1])) / d : 0) * (b(p[i]) - b(p[i - 1]))
        }
        return b(p[p.count - 1]) + x - a(p[p.count - 1])
    }
    /// Where a moment that was sung is heard.
    public func heard(_ s: Double) -> Double { map(s, { $0.at }, { $0.to }) }
    /// What was sung at a moment that's heard.
    public func sung(_ h: Double) -> Double { map(h, { $0.to }, { $0.at }) }
}

extension AudioClip {
    /// How long it lasts, in seconds at its own tempo.
    public var seconds: Double { length * 60 / tempo }
    /// How time was bent for what one voice sings.
    public func bend(in v: [Region]) -> Bend {
        guard let timing, !timing.isEmpty else { return Bend([], length: seconds) }
        let spb = 60 / tempo
        return Bend(
            timing.filter { e in
                e.take == nil || v.contains { $0.take.id == e.take && e.at >= $0.start * spb - 0.06 && e.at <= $0.end * spb + 0.06 }
                    || (v.last?.take.id == e.take && e.at > seconds)
            }, length: seconds)
    }
    /// The same for the takes that are heard one after the other.
    public var bend: Bend { bend(in: voices.first ?? []) }
    /// How much of the recording is needed, in beats. More than its length when something was pulled forward at the end.
    public var material: Double { max(length, (timing?.map(\.at).max() ?? 0) * tempo / 60) }

    /// Everything edited by hand on the takes, moved by so many seconds because the recording now begins earlier or later.
    mutating func shiftEdits(by d: Double) {
        for i in tuning.edits.indices { tuning.edits[i].shift(d) }
        timing = timing?.map { TimeEdit(at: $0.at + d, to: $0.to + d, take: $0.take) }
        levels = levels?.map { $0.at($0.from + d, $0.to + d, take: $0.take) }
    }
    /// What was edited by hand on one take goes with it.
    mutating func dropEdits(of id: ID) { keepEdits { $0 != id } }
    /// Keeps the edits that belong to nobody or to a take that passes.
    mutating func keepEdits(_ mine: (ID) -> Bool) {
        tuning.edits.removeAll { $0.take.map(mine) == false }
        timing?.removeAll { $0.take.map(mine) == false }
        levels?.removeAll { $0.take.map(mine) == false }
        tidyEdits()
    }
    /// Takes over what was edited by hand on takes of another recording, which begins `at` seconds into this one.
    /// - Parameter sung: how much further on in the recording that is, when time was bent before it.
    mutating func addEdits(from o: AudioClip, at: Double, sung: Double? = nil, _ name: (ID?) -> ID??) {
        let s = sung ?? at
        for e in o.tuning.edits {
            guard let t = name(e.take) else { continue }
            var n = e
            n.shift(s)
            n.take = t
            // The other half of a note that was cut brings the same correction.
            if !tuning.edits.contains(where: { $0.kind == n.kind && $0.take == n.take && abs($0.time - n.time) < 0.01 }) {
                tuning.edits.append(n)
            }
        }
        tuning.edits.sort { $0.time < $1.time }
        for e in o.timing ?? [] { if let t = name(e.take) { timing = (timing ?? []) + [TimeEdit(at: e.at + s, to: e.to + at, take: t)] } }
        for e in o.levels ?? [] {
            guard let t = name(e.take) else { continue }
            let n = e.at(e.from + s, e.to + s, take: t)
            // The two halves of a stretch that was cut are one again. Side by side they'd both count, and it would get twice as loud.
            if let k = levels?.firstIndex(where: { $0.at(0, 0, take: $0.take) == n.at(0, 0, take: t) && $0.from <= n.to + 0.002 && $0.to >= n.from - 0.002 }) {
                levels![k] = levels![k].at(min(levels![k].from, n.from), max(levels![k].to, n.to), take: t)
            } else {
                levels = (levels ?? []) + [n]
            }
        }
        tidyEdits()
    }
    mutating func tidyEdits() {
        timing?.sort { $0.at < $1.at }
        levels?.sort { $0.from < $1.from }
        if timing?.isEmpty == true { timing = nil }
        if levels?.isEmpty == true { levels = nil }
    }

    /// Moves a sung note, holds it longer or makes it shorter. Its neighbours stay where they are, and give way only where it reaches into them.
    /// - Parameters: `start` and `end` are where it's heard afterwards, in seconds. Leave one out and it stays.
    /// - Returns: where it really went.
    @discardableResult public mutating func place(
        _ n: SungSpan, start: Double? = nil, end: Double? = nil, among all: [SungSpan], take: ID?, voice v: [Region]
    ) -> (start: Double, end: Double) {
        let was = bend(in: v)
        let least = 0.05
        let before = all.last { $0.start < n.start - 0.001 }
        let after = all.first { $0.start > n.start + 0.001 }
        let lead = was.heard(n.start) - was.heard(n.entry)
        var a = start ?? was.heard(n.start)
        var b = end ?? (start == nil ? was.heard(n.end) : a + was.heard(n.end) - was.heard(n.start))
        if start != nil, end != nil { b = max(b, a + least) }
        // Never past the middle of what's beside it: a neighbour gets shorter, but it doesn't disappear.
        let low = before.map { was.heard($0.start) + least } ?? 0
        let high = after.map { was.heard($0.end) - least } ?? .infinity
        let long = b - a
        if a - lead < low {
            a = low + lead
            if end == nil { b = a + long }
        }
        if b > high {
            b = high
            if end == nil { a = max(low + lead, b - long) }
        }
        b = max(b, a + least)
        var p = (timing ?? []).filter { e in
            (e.take != nil && e.take != take) || e.at < n.entry - 0.0005 || e.at > n.end + 0.0005
        }
        func pin(_ at: Double, _ to: Double, _ whose: ID?) {
            p.removeAll { ($0.take == nil || $0.take == whose) && abs($0.at - at) < 0.0005 }
            p.append(TimeEdit(at: at, to: to, take: whose))
        }
        func pin(_ at: Double, _ to: Double) { pin(at, to, take) }
        // The neighbours are held where they are. Notes sung in one breath share the moment between them, so there the one before is held longer.
        // Where two takes meet, the neighbour belongs to the other one. Held as part of this one it wasn't held at all, and everything after it moved.
        if let q = before {
            let own = owner(at: q.start, take, v)
            pin(q.start, was.heard(q.start), own)
            if q.end - q.start > 0.2 { pin(q.start + 0.06, was.heard(q.start + 0.06), own) }
            if n.entry - q.end > 0.03 {
                pin(q.end, min(was.heard(q.end), a - lead), own)
            } else {
                p.removeAll { $0.at > q.start + 0.07 && $0.at < n.entry - 0.0005 && $0.take == own }
            }
        }
        if let q = after {
            let own = owner(at: q.start, take, v)
            if q.entry - n.end > 0.03 { pin(q.entry, max(was.heard(q.entry), b + 0.001), own) }
            pin(q.end, was.heard(q.end), own)
            if q.start - q.entry > 0.005, q.entry - n.end > 0.03 {
                pin(q.start, max(was.heard(q.start), max(was.heard(q.entry), b) + (q.start - q.entry) * 0.5), own)
            }
        }
        if n.start - n.entry > 0.005 { pin(n.entry, a - lead) }
        pin(n.start, a)
        // Only the steady middle of a note is stretched. How it begins and ends stays as it was sung.
        if n.end - n.start > 0.2, b - a > 0.2 {
            pin(n.start + 0.06, a + 0.06)
            pin(n.end - 0.05, b - 0.05)
        }
        pin(n.end, b)
        timing = p
        tidyEdits()
        // The last note held past the end takes the end with it.
        if b > seconds { length = b * tempo / 60 }
        if stretch == .off { stretch = .voice }
        return (a, b)
    }
    /// The take that's heard at a moment. Where there's only one, edits belong to nobody.
    private func owner(at s: Double, _ take: ID?, _ v: [Region]) -> ID? {
        guard take != nil else { return nil }
        let b = s * tempo / 60
        return (v.last { $0.start <= b + 0.02 } ?? v.first)?.take.id ?? take
    }
    /// Puts a note back where it was sung. A neighbour that had given way to it gets its room back.
    public mutating func unplace(_ n: SungSpan, among all: [SungSpan], take: ID?, voice v: [Region]) {
        guard timing != nil else { return }
        let was = bend(in: v)
        let old = self
        let before = all.last { $0.start < n.start - 0.001 }
        let after = all.first { $0.start > n.start + 0.001 }
        func mine(_ e: TimeEdit) -> Bool { e.take == nil || e.take == take || e.take == old.owner(at: e.at, take, v) }
        timing?.removeAll { mine($0) && $0.at > n.entry - 0.0005 && $0.at < n.end + 0.0005 }
        func pin(_ at: Double, _ to: Double) {
            timing?.removeAll { mine($0) && abs($0.at - at) < 0.0005 }
            timing?.append(TimeEdit(at: at, to: to, take: at < n.entry - 0.0005 || at > n.end + 0.0005 ? old.owner(at: at, take, v) : take))
        }
        for t in Set([n.entry, n.start, n.end]) { pin(t, t) }
        if let q = before, n.entry - q.end > 0.03, was.heard(n.entry) - was.heard(q.end) < 0.012 {
            timing?.removeAll { mine($0) && $0.at > q.start + 0.0005 && $0.at < q.end - 0.0005 }
            pin(q.end, min(n.entry, was.heard(q.start) + q.end - q.start))
        }
        if let q = after, q.entry - n.end > 0.03, was.heard(q.entry) - was.heard(n.end) < 0.012 {
            timing?.removeAll { mine($0) && $0.at > q.entry - 0.0005 && $0.at < q.end - 0.0005 }
            pin(q.start, max(n.end, was.heard(q.end) - (q.end - q.start)))
        }
        // Moments that are where they were sung, between others like them, say nothing.
        func still(_ e: TimeEdit) -> Bool { abs(e.at - e.to) < 0.0005 }
        tidyEdits()
        if let t = timing {
            let mine = t.filter(mine)
            let idle = mine.indices.filter { i in
                still(mine[i]) && (i == 0 || still(mine[i - 1])) && (i == mine.count - 1 || still(mine[i + 1]))
            }.map { mine[$0] }
            timing?.removeAll { idle.contains($0) }
        }
        tidyEdits()
    }
    /// Makes a stretch louder, quieter or silent. Nil takes away what was set there.
    public mutating func level(_ gain: Double?, from a: Double, to b: Double, take: ID?) {
        guard b > a else { return }
        var out: [LevelEdit] = []
        for e in levels ?? [] {
            guard e.isLevel, e.take == nil || take == nil || e.take == take, e.to > a, e.from < b else {
                out.append(e)
                continue
            }
            if e.from < a - 0.002 { out.append(LevelEdit(from: e.from, to: a, gain: e.gain, take: e.take)) }
            if e.to > b + 0.002 { out.append(LevelEdit(from: b, to: e.to, gain: e.gain, take: e.take)) }
        }
        if let gain, abs(gain) > 0.05 { out.append(LevelEdit(from: a, to: b, gain: max(LevelEdit.silent, min(24, gain)), take: take)) }
        levels = out
        tidyEdits()
    }
    /// Repairs a spot, or takes the repairs that touch it away again.
    public mutating func mend(_ on: Bool, from a: Double, to b: Double, take: ID?) {
        guard b > a else { return }
        levels = (levels ?? []).filter {
            $0.mend != true || $0.to <= a || $0.from >= b || !($0.take == nil || take == nil || $0.take == take)
        }
        if on { levels?.append(LevelEdit(from: a, to: b, gain: 0, take: take, mend: true)) }
        tidyEdits()
    }
    /// Turns down what stings in a stretch, or with nil gives it back as it was sung.
    public mutating func soften(_ gain: Double?, above hz: Double, from a: Double, to b: Double, take: ID?) {
        guard b > a else { return }
        levels = (levels ?? []).filter {
            $0.soften == nil || (gain != nil && $0.soften != hz) || $0.to <= a || $0.from >= b
                || !($0.take == nil || take == nil || $0.take == take)
        }
        if let gain { levels?.append(LevelEdit(from: a, to: b, gain: max(-18, min(-1, gain)), take: take, soften: hz)) }
        tidyEdits()
    }
    /// The level set by hand at a moment of a take, in decibels.
    public func level(at s: Double, take: ID?) -> Double {
        (levels ?? []).reduce(0) {
            $1.isLevel && $1.from <= s && $1.to > s && ($1.take == nil || take == nil || $1.take == take) ? $0 + $1.gain : $0
        }
    }
}
