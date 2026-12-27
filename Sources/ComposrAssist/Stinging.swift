import ComposrCore
import ComposrEngine
import Foundation

/// The moments of a voice that sting, placed in the song and in the recording they come from.
public struct Stinging: Sendable {
    public var kind: Hurts.Kind
    public var over: Double, cut: Double
    /// In beats of the song.
    public var from: Double, to: Double
    public var clip: ID
    /// The same stretch in seconds of the recording, as it was sung.
    public var sung: ClosedRange<Double>
    /// The line of the lyrics being sung there, if the lyrics say where they are.
    public var line: String?

    /// The sharpest first. Renders the voice, so call it off the main thread.
    public static func find(_ t: Track, in song: Song, store: AudioStore) -> [Stinging] {
        guard let x = Hurts.heard(t.id, in: song, store: store) else { return [] }
        let map = Compiler.tempoMap(song, .song)
        func beat(_ seconds: Double) -> Double {
            let want = seconds * engineRate
            var lo = 0.0
            var hi = song.totalBeats + 8
            for _ in 0..<40 {
                let m = (lo + hi) / 2
                if Double(map.sample(m)) < want { lo = m } else { hi = m }
            }
            return lo
        }
        let lines = (song.lyrics ?? "").components(separatedBy: "\n")
        let cues = Lyrics.cues(song.lyrics ?? "", song.barLines)
        let placed = song.placed
        return Hurts.find(x).compactMap { q in
            let a = beat(q.from)
            let b = beat(q.to)
            for p in placed where a >= p.start - 0.01 && a < p.end {
                for c in song.section(p.use.section)?.parts[t.id]?.clips ?? [] where c.backwards != true {
                    let at = p.origin + c.start
                    guard a >= at - 0.01, a < at + c.length else { continue }
                    let bend = c.bend
                    let lo = max(0, bend.sung((a - at) * 60 / c.tempo))
                    let hi = bend.sung(min(c.length, b - at) * 60 / c.tempo)
                    guard hi > lo else { continue }
                    let line = cues.last { $0.beat <= a + 0.5 && a - $0.beat < song.barLength(at: a) * 2 }.map { Lyrics.words(lines[$0.line]) }
                    return Stinging(kind: q.kind, over: q.over, cut: q.cut, from: a, to: b, clip: c.id, sung: lo...hi, line: line)
                }
            }
            return nil
        }
    }
    /// Turns down only these moments.
    public static func soften(_ spots: [Stinging], in clip: inout AudioClip) {
        for q in spots where q.clip == clip.id {
            clip.soften(q.cut, above: q.kind.above, from: q.sung.lowerBound, to: q.sung.upperBound, take: nil)
        }
    }
    /// How they're told to an assistant, with what takes away exactly them.
    static func report(_ t: Track, _ spots: [Stinging], _ song: Song) -> [String] {
        guard !spots.isEmpty else {
            return ["\(t.name): no single moment stands out as sharp. That's a measurement, not their ears."]
        }
        func at(_ b: Double) -> String { Notation.position(b, bar: song.barLength(at: b)) }
        let some = Array(spots.prefix(12))
        var o = ["Moments of \(t.name) that sting, as it comes out of its effects (\(spots.count), sharpest first):"]
        o += some.map {
            "- \(at($0.from)) \($0.kind.title), \(Int($0.over.rounded())) dB over" + ($0.line.map { ", in the line \"\($0)\"" } ?? "")
        }
        let fix = some.map {
            "{\"from\": \"\(at($0.from))\", \"to\": \"\(at($0.to))\", \"level\": \"soften\", \"above\": \(Int($0.kind.above)), \"cut\": \(Int(-$0.cut))}"
        }
        let bar = Int(song.bar(some[0].from) + 0.001)
        o.append(
            "If something stings or an S or breath hurts, turn down only these, and leave the voice otherwise as it is: change recording {track: \"\(t.name)\", bar: \(bar), level_at: [\(fix.joined(separator: ", "))]}. Measuring can't tell whether it still hurts them, so say what you turned down and ask."
        )
        return o
    }
}
