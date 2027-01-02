import ComposrCore
import Foundation

/// How high and low somebody sings, and where their voice is strongest. Found in what they sang, not asked for.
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
        "\(Pitch.name(low, flats: flats)) to \(Pitch.name(high, flats: flats)), strongest from \(Pitch.name(strongLow, flats: flats)) to \(Pitch.name(strongHigh, flats: flats))"
    }

    /// How far to move a song so that a melody lies where the voice is strong.
    public struct Fit: Equatable, Sendable {
        /// Semitones, the key that gives, and where the melody lies then.
        public var shift: Int, key: Key, low: Int, high: Int
        /// Whether there was a melody to go by, or only the key.
        public var known: Bool
    }
    /// - Parameter melody: the notes as they're sung now, each with its length. Without any, a hook from the root up to the seventh is taken, which is what most of them cover.
    public func fit(_ melody: [(pitch: Int, length: Double)], key: Key) -> Fit {
        let w = melody.filter { $0.length > 0 }.sorted { $0.pitch < $1.pitch }
        let all = w.reduce(0) { $0 + $1.length }
        func at(_ q: Double) -> Int {
            var s = 0.0
            for n in w {
                s += n.length
                if s >= all * q { return n.pitch }
            }
            return w.last!.pitch
        }
        /// The highest notes carry a hook. They belong near the top of what's strong, without leaving it.
        func cost(_ lo: Int, _ hi: Int) -> Double {
            Double(abs(hi - (strongHigh - 1))) + 2 * Double(max(0, hi - strongHigh)) + 3 * Double(max(0, low + 1 - lo)) + 0.5 * Double(max(0, strongLow - lo))
        }
        var best: (c: Double, f: Fit)?
        for d in -6...6 {
            let k = Key(key.tonic + d, key.scale)
            let spans: [(Int, Int)] =
                w.count > 3 ? [(at(0.08) + d, at(0.95) + d)] : (2...5).map { o in (k.tonic + 12 * o, k.tonic + 12 * o + 10) }
            for (lo, hi) in spans {
                let c = cost(lo, hi) + 0.25 * Double(abs(d))
                if c < best?.c ?? .infinity { best = (c, Fit(shift: d, key: k, low: lo, high: hi, known: w.count > 3)) }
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
