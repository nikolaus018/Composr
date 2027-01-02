import ComposrCore
import Foundation

/// How high and low somebody sings, and where a whole song is comfortable. Found in what they sang, not asked for.
public struct VoiceRange: Codable, Equatable, Sendable {
    public var low: Int, high: Int
    /// Where the voice carries by itself: notes that come out within 6 dB of its strongest.
    public var strongLow: Int, strongHigh: Int
    public init(low: Int, high: Int, strongLow: Int, strongHigh: Int) {
        self.low = low
        self.high = high
        self.strongLow = strongLow
        self.strongHigh = strongHigh
    }
    /// - Parameter x: recordings of one voice from the same place, as they came in.
    public init?(_ x: [[Float]]) { self.init(tracks: x.map(VoiceAnalysis.track)) }
    public init?(tracks: [PitchTrack]) {
        let h = Double(PitchTrack.hop) / engineRate
        var time: [Int: Double] = [:]
        var loud: [Int: [Double]] = [:]
        for t in tracks {
            for n in VoiceAnalysis.notes(t) where n.end - n.start >= 0.12 {
                let a = max(0, Int(n.start / h))
                let b = min(t.level.count, Int(n.end / h))
                guard b > a else { continue }
                let p = Int(n.pitch.rounded())
                time[p, default: 0] += n.end - n.start
                let s = t.level[a..<b].sorted()
                loud[p, default: []].append(20 * log10(Double(max(1e-6, s[s.count * 3 / 4]))))
            }
        }
        // A single blip, or an octave heard wrongly, isn't a note of somebody's range.
        let sung = time.keys.filter { p in time[p]! >= 0.25 && time.keys.contains { $0 != p && abs($0 - p) <= 3 && time[$0]! >= 0.2 } }.sorted()
        guard let a = sung.first, let b = sung.last, b - a >= 4 else { return nil }
        func level(_ p: Int) -> Double? {
            let v = (-1...1).flatMap { loud[p + $0] ?? [] }.sorted()
            return v.isEmpty ? nil : v[v.count / 2]
        }
        let l = Dictionary(uniqueKeysWithValues: (a...b).compactMap { p in level(p).map { (p, $0) } })
        guard let top = l.max(by: { $0.value < $1.value }) else { return nil }
        var (lo, hi) = (top.key, top.key)
        while lo > a, l[lo - 1] ?? l[lo - 2] ?? -200 >= top.value - 6 { lo -= 1 }
        while hi < b, l[hi + 1] ?? l[hi + 2] ?? -200 >= top.value - 6 { hi += 1 }
        self.init(low: a, high: b, strongLow: lo, strongHigh: hi)
    }
    /// Everything sung on a track, as it was recorded.
    public static func sung(on t: ID, in s: Song, store: AudioStore) -> VoiceRange? {
        var seen = Set<ID>()
        let c = s.sections.flatMap { $0.parts[t]?.clips ?? [] }.filter { q in q.stretch == .voice && q.heard.contains { seen.insert($0.take.file).inserted } }
        return VoiceRange(tracks: c.map { store.pitch($0) })
    }
    public func said(flats: Bool) -> String {
        "\(Pitch.name(low, flats: flats)) to \(Pitch.name(high, flats: flats))"
    }

    /// Where somebody can sing a whole song. The loudest notes aren't that: a voice gets louder as it strains, and a song was once moved half an octave because of it.
    /// The outer notes of a scale are reached once, not held for three minutes, and the upper ones cost more than the lower.
    public var comfort: ClosedRange<Int> {
        let span = Double(high - low)
        let a = Int((Double(low) + span * 0.2).rounded())
        return a...max(a + 3, Int((Double(high) - span * 0.35).rounded()))
    }
    /// What somebody has noted about their voice, like "Comfortable range is A2–F3". It was found out by singing songs, so it counts more than one scale.
    public static func noted(in text: String) -> ClosedRange<Int>? {
        let note = "([A-Ga-g][#b♯♭]?)(-?[0-9])"
        guard let r = try? NSRegularExpression(pattern: note + "\\s*(?:–|—|-|to|bis)\\s*" + note) else { return nil }
        for l in text.split(separator: "\n").map(String.init) where l.lowercased().contains("comfortable") {
            guard let m = r.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) else { continue }
            func pitch(_ k: Int) -> Int? {
                guard let n = Range(m.range(at: k), in: l), let o = Range(m.range(at: k + 1), in: l), let oct = Int(l[o]) else { return nil }
                let c = Array(String(l[n]).replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b"))
                return Pitch.parseClass([Character(c[0].uppercased())] + c.dropFirst()).map { $0.pc + 12 * (oct + 1) }
            }
            if let a = pitch(1), let b = pitch(3), b - a >= 3 { return a...b }
        }
        return nil
    }

    /// How far to move a song so that all of it can be sung.
    public struct Fit: Equatable, Sendable {
        /// Semitones, the key that gives, and the lowest and highest note of the song then.
        public var shift: Int, key: Key, low: Int, high: Int
        /// Whether there was a melody to go by, or only the key.
        public var known: Bool
        /// How many semitones of it still lie above and below what's comfortable.
        public var over: Int, under: Int
        /// "2 semitones up". A key by its name alone was once reached downwards, an octave away from where it was meant.
        public var move: String { shift == 0 ? "stays where it is" : "\(abs(shift)) semitone\(abs(shift) == 1 ? "" : "s") \(shift > 0 ? "up" : "down")" }
    }
    /// - Parameter melody: every note of the song as it's sung now, each with its length. Without any, a melody from the root up to the seventh is taken, which is what most hooks cover.
    public static func fit(_ melody: [(pitch: Int, length: Double)], key: Key, comfort: ClosedRange<Int>) -> Fit {
        // The outermost notes decide, however seldom they come: a top note that's sung three times still has to be reached.
        // One that comes once and short is a slide, or was heard wrongly.
        let notes = Dictionary(grouping: melody.filter { $0.length > 0 }, by: \.pitch)
        let held = notes.filter { _, n in
            let all = n.reduce(0) { $0 + $1.length }
            return n.contains { $0.length >= 0.5 } && (n.count > 1 || all >= 2)
        }.keys
        let known = melody.count > 3 && held.count > 1
        var best: (c: Double, f: Fit)?
        // The smallest move first, so of two that are as good the smaller one is taken.
        for d in (-6...6).sorted(by: { abs($0) < abs($1) }) {
            let k = Key(key.tonic + d, key.scale)
            let spans: [(Int, Int)] = known ? [(held.min()! + d, held.max()! + d)] : (2...5).map { (k.tonic + 12 * $0, k.tonic + 12 * $0 + 10) }
            for (lo, hi) in spans {
                let over = max(0, hi - comfort.upperBound)
                let under = max(0, comfort.lowerBound - lo)
                // Too high can't be sung. Too low is only weak. And every semitone changes how the beat sounds.
                let c = 3 * Double(over) + 1.5 * Double(under) + 0.4 * Double(abs(d))
                if c < best?.c ?? .infinity { best = (c, Fit(shift: d, key: k, low: lo, high: hi, known: known, over: over, under: under)) }
            }
        }
        return best!.f
    }
}
extension Song {
    /// The melody of a part as it's sung, each note with its length in beats: the guide where there is one, otherwise the lead after its tuning.
    public func sungMelody(of lead: ID?, from a: Double, to b: Double, store: AudioStore) -> [GridNote] {
        if let g = guide {
            let m = melody(on: g.id).filter { $0.time >= a - 0.01 && $0.time < b }
            if m.count > 3 { return m }
        }
        guard let lead else { return [] }
        return leadMelody(of: lead, from: a, to: b, store: store)
    }
    public func leadMelody(of lead: ID, from a: Double, to b: Double, store: AudioStore) -> [GridNote] {
        var out: [GridNote] = []
        for p in regions(on: lead) where p.use.muted != true && p.start < b && p.end > a {
            guard let c = clip(in: p.use.id) else { continue }
            let key = key(at: p.start)
            let track = store.pitch(c)
            let bend = c.bend
            for n in Tuner.goals(track, tuning: c.tuning, key: key, chords: harmony ?? [], beat: { p.origin + c.start + bend.heard($0) * c.tempo / 60 }) {
                let x = p.origin + c.start + bend.heard(n.note.start) * c.tempo / 60
                let y = p.origin + c.start + bend.heard(n.note.end) * c.tempo / 60
                guard y - x > 0.1, x >= max(a, p.start) - 0.05, x < min(b, p.end) - 0.05 else { continue }
                let goal = Int((c.tuning.on ? n.goal : Tuner.target(n.note.pitch, .key, key, nil)).rounded()) + Int(c.tuning.transpose)
                // One held note that wavered is still one note.
                if let l = out.last, l.pitch == goal, x - l.time - (l.length ?? 0) < 0.06 {
                    out[out.count - 1].length = y - l.time
                } else {
                    out.append(GridNote(lane: "", time: x, pitch: goal, velocity: 0.8, length: y - x))
                }
            }
        }
        return out
    }
}
