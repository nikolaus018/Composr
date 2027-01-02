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
    /// The region it was heard in. Linked regions share a recording; a moment is told once, in the first of them.
    public var region: ID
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
        let heard: [Stinging] = Hurts.find(x).compactMap { q in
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
                    let line = cues.last { $0.beat <= a + 0.5 && a - $0.beat < song.barLength(at: a) * 2 }.map {
                        Lyrics.words(lines[$0.line])
                    }
                    return Stinging(
                        kind: q.kind, over: q.over, cut: q.cut, from: a, to: b, clip: c.id, region: p.use.id, sung: lo...hi, line: line)
                }
            }
            return nil
        }
        var once: [Stinging] = []
        for q in heard.sorted(by: { $0.from < $1.from }) {
            guard let i = once.firstIndex(where: { $0.clip == q.clip && $0.sung.overlaps(q.sung) }) else {
                once.append(q)
                continue
            }
            if q.over > once[i].over { (once[i].over, once[i].cut, once[i].kind) = (q.over, q.cut, q.kind) }
        }
        return once.sorted { $0.over > $1.over }
    }
    /// Turns down only these moments.
    public static func soften(_ spots: [Stinging], in clip: inout AudioClip) {
        for q in spots where q.clip == clip.id {
            var (cut, from, to) = (q.cut, q.sung.lowerBound, q.sung.upperBound)
            // Asked again, what's already turned down never comes back up.
            for e in clip.levels ?? [] where e.soften == q.kind.above && e.from < to && e.to > from {
                (cut, from, to) = (min(cut, e.gain), min(from, e.from), max(to, e.to))
            }
            clip.soften(cut, above: q.kind.above, from: from, to: to, take: nil)
        }
    }
    /// Where the S sounds get loud. Twice they were said to be turned down by a control that left them as they were, because the effects had lifted them.
    static func level(_ name: String, _ l: [Hurts.Stage]) -> String? {
        guard l.count == 3 else { return nil }
        let up = l[2].middle - l[1].middle
        return String(
            format: "S sounds of %@: %.1f dB against its loud notes as it's heard, %.1f as it was sung, %.1f after s_sounds.", name, l[2].middle, l[0].middle,
            l[1].middle)
            + (up > 2
                ? String(
                    format:
                        " Its effects bring them up by %.0f dB. If they say an S hurts, that's what to take back: De-esser Amount up, behind Compressor and Drive, then listen again and compare this number. s_sounds only evens out the sharpest ones as sung. Say they're quieter only if this number fell.",
                    up) : "")
    }
    /// How they're told to an assistant, with what takes away exactly them.
    static func report(_ t: Track, _ spots: [Stinging], _ song: Song) -> [String] {
        guard !spots.isEmpty else {
            return [
                "\(t.name): no moment stands out as sharp, held against released songs. If they say it hurts, take back a voice over about -3 dB against the beat, a boost or drive above 2 kHz or a pushed master."
            ]
        }
        func at(_ b: Double) -> String { Notation.position(b, bar: song.barLength(at: b)) }
        let some = Array(spots.prefix(12))
        var o = ["Moments of \(t.name) that sting, as it comes out of its effects (\(spots.count), sharpest first):"]
        o += some.map {
            "- \(at($0.from)) \($0.kind.title), \(Int($0.over.rounded())) dB over" + ($0.line.map { ", in the line \"\($0)\"" } ?? "")
        }
        // Dozens of them, a few at a time, took an evening. Then it's the voice and the microphone, and every S needs the same.
        let hiss = spots.filter { $0.kind == .hiss }.count
        let now = song.sections.flatMap { $0.parts[t.id]?.clips ?? [] }.map { $0.repair?.sibilance ?? 0 }.max() ?? 0
        if hiss > 6 {
            o.append(
                now < 0.75
                    ? "That's many. If they say an S hurts, all at once is quicker: change do [{op: \"recording\", track: \"\(t.name)\", bar: \"all\", s_sounds: \(now < 0.05 ? 50 : 80)}]. If they didn't complain, leave them. Never stack it on harder de-essing, EQ cuts and softened spots: too little S sounds like a lisp, which is worse than a sharp one."
                    : "S sounds are turned down as far as they should be. If it still hurts it's something else: a shrill vowel, an EQ or exciter boost above 3 kHz, or the whole voice being too loud."
            )
            return o
        }
        // One change for every recording, since a moment can only be turned down in the one it's in.
        var told: Set<ID> = []
        let changes = some.compactMap { first -> String? in
            guard told.insert(first.region).inserted else { return nil }
            let spots = some.filter { $0.region == first.region }.map {
                "{\"from\": \"\(at($0.from))\", \"to\": \"\(at($0.to))\", \"level\": \"soften\", \"above\": \(Int($0.kind.above)), \"cut\": \(Int(-$0.cut))}"
            }
            // The bar as the ruler counts it, with its fraction, so it falls inside this recording and no other.
            let b = first.from + Notation.before
            let bar = (Notation.lines.map { $0.number(b) } ?? b / song.barLength(at: first.from)) + 1
            return
                "{op: \"recording\", track: \"\(t.name)\", bar: \(Notation.short((bar * 1000).rounded(.down) / 1000, 3)), level_at: [\(spots.joined(separator: ", "))]}"
        }
        o.append(
            "If something stings or an S or breath hurts, turn down only these, and leave the voice otherwise as it is: change do [\(changes.joined(separator: ", "))]. Measuring can't tell whether it still hurts them, so say what you turned down and ask."
        )
        return o
    }
}
