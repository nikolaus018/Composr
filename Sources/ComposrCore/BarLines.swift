import Foundation

/// Another time signature from a bar on.
public struct MeterChange: Codable, Hashable, Sendable {
    public var beat: Double, top: Int, bottom: Int
    public init(beat: Double, top: Int, bottom: Int) {
        self.beat = beat
        self.top = top
        self.bottom = bottom
    }
}
/// Where the bars of a song lie, also when the time signature changes on the way. Everything that turns bars into beats and back asks this.
public struct BarLines: Equatable, Sendable {
    /// A run of bars in one time signature.
    public struct Run: Equatable, Sendable {
        public let beat: Double, first: Int, top: Int, bottom: Int
        /// A bar, in quarter notes.
        public var length: Double { Double(top) * 4 / Double(bottom) }
        /// A beat of the time signature, in quarter notes.
        public var unit: Double { 4 / Double(bottom) }
        public var name: String { "\(top)/\(bottom)" }
    }
    public let runs: [Run]
    public init(top: Int, bottom: Int, changes: [MeterChange] = []) {
        var o = [Run(beat: 0, first: 0, top: top, bottom: bottom)]
        for c in changes.sorted(by: { $0.beat < $1.beat }) where c.beat > 0.01 {
            let l = o.last!
            // A bar that's cut short by the change is a bar all the same.
            o.append(
                Run(
                    beat: c.beat, first: l.first + max(1, Int(((c.beat - l.beat) / l.length - 1e-6).rounded(.up))), top: c.top,
                    bottom: c.bottom))
        }
        runs = o
    }
    /// Bars of one length all through, in quarter notes.
    public init(bar: Double) { self.init(top: max(1, Int((bar * 4).rounded())), bottom: 16) }
    public var isOne: Bool { runs.count == 1 }
    public func run(at b: Double) -> Run { runs.last { $0.beat <= b + 1e-6 } ?? runs[0] }
    /// Bars before a beat, with the part of the bar it's in: 2.5 is the middle of the third.
    public func number(_ b: Double) -> Double {
        let i = runs.lastIndex { $0.beat <= b + 1e-6 } ?? 0
        let n = Double(runs[i].first) + (b - runs[i].beat) / runs[i].length
        return i + 1 < runs.count ? min(n, Double(runs[i + 1].first)) : n
    }
    /// The beat so many bars from the beginning.
    public func beat(_ n: Double) -> Double {
        let i = runs.lastIndex { Double($0.first) <= n + 1e-9 } ?? 0
        let b = runs[i].beat + (n - Double(runs[i].first)) * runs[i].length
        return i + 1 < runs.count ? min(b, runs[i + 1].beat) : b
    }
    /// The bar line at or before a beat, the one at or after it, and the closest.
    public func down(_ b: Double) -> Double { beat((number(b) + 1e-6).rounded(.down)) }
    public func up(_ b: Double) -> Double { beat((number(b) - 1e-6).rounded(.up)) }
    public func nearest(_ b: Double) -> Double {
        let x = down(b)
        let y = beat((number(x) + 1e-6).rounded(.down) + 1)
        return b - x < y - b ? x : y
    }
    /// So many bars further on.
    public func moved(_ b: Double, by n: Double) -> Double { beat(number(b) + n) }
    /// Whether a bar begins here.
    public func isLine(_ b: Double) -> Bool { abs(down(b + 0.001) - b) < 0.002 }
}
extension Song {
    public var barLines: BarLines { BarLines(top: meterTop, bottom: meterBottom, changes: meterTrack ?? []) }
    /// The number of the bar a beat is in, counted from 1, with its part: 3.5 is the middle of bar 3.
    public func bar(_ b: Double) -> Double { meterTrack == nil ? b / barLength + 1 : barLines.number(b) + 1 }
    /// Where a bar begins, counted from 1.
    public func beat(bar n: Double) -> Double { meterTrack == nil ? (n - 1) * barLength : barLines.beat(n - 1) }
    /// How long a bar is at a beat, in quarter notes.
    public func barLength(at b: Double) -> Double { meterTrack == nil ? barLength : barLines.run(at: b).length }
    /// The bar line at or before a beat. A little early counts as on it.
    public func barStart(_ b: Double, early: Double = 0) -> Double { barLines.down(max(0, b) + early) }
    /// Another time signature from a bar on, until the next change. Nothing moves: only the bar lines do.
    public mutating func setMeter(_ top: Int, _ bottom: Int, from b: Double) {
        guard (1...32).contains(top), [1, 2, 4, 8, 16, 32].contains(bottom) else { return }
        let was = barLines
        if b < 0.01 {
            if meterTrack == nil {
                setMeter(top, bottom)
            } else {
                defer { keepWords(from: was) }
                begin(in: top, bottom)
                tidyMeters()
            }
            return
        }
        defer { keepWords(from: was) }
        var t = (meterTrack ?? []).filter { abs($0.beat - b) > 0.01 }
        t.append(MeterChange(beat: b, top: top, bottom: bottom))
        meterTrack = t.sorted { $0.beat < $1.beat }
        tidyMeters()
    }
    /// Another time signature at the very beginning, while the music stays. Regions that are so many bars long count by it, so from here on they say themselves how long they are:
    /// moving a part in three to the front once made every region of a song in four a quarter shorter.
    mutating func begin(in top: Int, _ bottom: Int) {
        inAlternatives { $0.begin(in: top, bottom) }
        let was = sections.map { length(of: $0) }
        meterTop = top
        meterBottom = bottom
        for i in sections.indices where abs(length(of: sections[i]) - was[i]) > 1e-6 { sections[i].beats = was[i] }
    }
    mutating func tidyMeters() {
        var now = (meterTop, meterBottom)
        let t = (meterTrack ?? []).filter { c in
            defer { now = (c.top, c.bottom) }
            return c.beat > 0.01 && (c.top, c.bottom) != now
        }
        meterTrack = t.isEmpty ? nil : t
    }
    /// Time signatures go along when time is put in or taken out.
    mutating func moveMeters(from a: Double, by d: Double) {
        guard let all = meterTrack else { return }
        let there = barLines.run(at: a)
        var t: [MeterChange] = []
        for c in all {
            if c.beat < (d < 0 ? a + d : a) - 0.01 {
                t.append(c)
            } else if c.beat >= a - 0.01 {
                t.append(MeterChange(beat: c.beat + d, top: c.top, bottom: c.bottom))
            }
        }
        if d < 0, a + d < 0.01 {
            begin(in: there.top, there.bottom)
        } else if d < 0 {
            t.removeAll { abs($0.beat - (a + d)) < 0.01 }
            t.append(MeterChange(beat: a + d, top: there.top, bottom: there.bottom))
        }
        meterTrack = t.sorted { $0.beat < $1.beat }
        tidyMeters()
    }
}

extension Song {
    /// Where "17", "17.3", "17:3" or the name of a part is. Nil when there's no such place, like a ninth beat in a bar of four.
    public func position(_ t: String) -> Double? {
        let t = t.trimmingCharacters(in: .whitespaces)
        if let m = markers?.first(where: { $0.name.localizedCaseInsensitiveCompare(t) == .orderedSame }) { return m.at }
        let p = t.split(whereSeparator: { ".:,".contains($0) }).map { Int($0) }
        guard let n = p.first ?? nil, n >= 1, p.count < 3 else { return nil }
        let l = barLines
        let a = l.beat(Double(n - 1))
        guard p.count == 2 else { return a }
        guard let q = p[1], q >= 1, case let b = a + Double(q - 1) * l.run(at: a).unit, b < l.beat(Double(n)) - 0.01 else { return nil }
        return b
    }
}
