import ComposrCore
import ComposrEngine
import Foundation

/// What a search for samples found, short enough to read and with what's needed to choose.
public enum SampleWords {
    /// What a loop is, and how far it has to bend.
    public static func fit(_ e: SampleIndex.Entry, tempo: Double?, key: Key?) -> String {
        let f = LoopFit(e.tags, tempo: tempo ?? e.tags.bpm ?? 120, key: key)
        let bend = [
            abs(f.speed - 1) > 0.02 ? "plays at \(Int((f.speed * 100).rounded()))%" : "",
            f.semitones == 0 ? "" : "\(f.semitones > 0 ? "+" : "")\(f.semitones) semitones",
        ].filter { !$0.isEmpty }.joined(separator: ", ")
        return [
            e.tags.instrument, e.tags.line, e.tags.genre,
            e.tags.moods.filter { !["Single", "Part", "Electric", "Ensemble"].contains($0) }.joined(separator: " ").lowercased(),
            bend.isEmpty ? "fits as it is" : bend,
        ].filter { !$0.isEmpty }.joined(separator: "; ")
    }
    /// What a loop with holes in it is good for.
    public static func holes(_ n: Int, of bars: Int) -> String {
        n * 4 >= bars ? ", so it can't carry a song: use its strikes as accents, or take another loop" : ""
    }
    public static func list(
        _ hit: [SampleIndex.Entry], _ q: String, _ kind: SampleIndex.Kind?, tempo: Double?, key: Key?, all: [SampleIndex.Entry],
        like: String? = nil, silent: [URL: Double] = [:]
    ) -> String {
        func count(_ k: SampleIndex.Kind, _ f: (SampleIndex.Entry) -> String) -> String {
            var n: [String: Int] = [:]
            for e in all where e.kind == k {
                let v = f(e)
                if !v.isEmpty { n[v, default: 0] += 1 }
            }
            return n.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(26).map(\.key).joined(separator: ", ")
        }
        if hit.isEmpty {
            return
                "Nothing matches \"\(q)\". Every word has to match, so use one or two. Loops are tagged with instruments (\(count(.loop) { $0.tags.instrument })), genres (\(count(.loop) { $0.tags.genre })) and Dark, Relaxed, Intense, Cheerful, Melodic, Grooving, Clean, Distorted, Acoustic, Processed. Kits: \(all.filter { $0.kind == .kit }.map(\.name).joined(separator: ", "))."
        }
        var o: [String] = []
        for k in SampleIndex.Kind.allCases {
            let l = hit.filter { $0.kind == k }
            if l.isEmpty { continue }
            let most = k == .kit ? 90 : hit.count == l.count ? 40 : 24
            switch k {
            case .kit: o.append("Drum kits (real recordings, use as: kit): " + l.prefix(most).map(\.name).joined(separator: ", "))
            case .loop:
                o.append(
                    "Loops, those \(like.map { "closest in sound to what carries \($0)" } ?? "that bend least") to fit \(tempo.map { "\(Notation.short($0)) bpm" } ?? "")\(key.map { " in \($0.name)" } ?? "") first:"
                )
                // Those with holes go last. They're good for accents, never to carry a song.
                let (full, holed) = (l.prefix(most).filter { silent[$0.url] ?? 0 < 0.25 }, l.prefix(most).filter { silent[$0.url] ?? 0 >= 0.25 })
                o += full.map { e in "- \(e.name): " + fit(e, tempo: tempo, key: key) }
                o += holed.map { e in
                    "- \(e.name): SILENT for \(Int((silent[e.url]! * 100).rounded()))% of its length, only for accents; " + fit(e, tempo: tempo, key: key)
                }
            case .hit: o.append("Single sounds: " + l.prefix(most).map(\.name).joined(separator: "; "))
            }
            if l.count > most { o.append("and \(l.count - most) more. Add a word to narrow it down.") }
        }
        return o.joined(separator: "\n")
    }
}
