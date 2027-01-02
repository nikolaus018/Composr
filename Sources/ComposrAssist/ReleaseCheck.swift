import Accelerate
import ComposrCore
import ComposrEngine
import Foundation

/// What to look at before a song goes out: things that can be measured, each with where it is and what helps.
public enum ReleaseCheck {
    public enum Mark: Int, Sendable { case bad, look, good }
    public struct Item: Sendable, Identifiable {
        public var mark: Mark, title: String, detail: String
        public var id: String { title + detail }
    }
    private static func f(_ v: Double, _ d: Int = 1) -> String { String(format: "%.\(d)f", v).replacingOccurrences(of: "-", with: "−") }
    /// Renders the song, so call it off the main thread.
    public static func run(_ song: Song, store: AudioStore) -> [Item] {
        let s = song.withoutGuides()
        var o: [Item] = []
        func add(_ m: Mark, _ t: String, _ d: String) { o.append(Item(mark: m, title: t, detail: d)) }
        let x = Exporter.render(s, store: store, tail: 12)
        let m = Exporter.measure(x)
        guard m.integrated > -70 else { return [Item(mark: .bad, title: "The song is silent", detail: "Nothing plays in it.")] }
        // Loudness and peaks.
        if m.integrated < -16 {
            add(.look, "Quiet: \(f(m.integrated)) LUFS", "Streaming services play songs at about −14. Mastering brings it there.")
        } else if m.integrated > -7 {
            add(
                .look, "Very loud: \(f(m.integrated)) LUFS",
                "It's turned down on streaming services anyway, and has lost its punch by then.")
        } else {
            add(.good, "Loudness: \(f(m.integrated)) LUFS", "Fine for release.")
        }
        let tp = Double(20 * log10(max(1e-6, x.map(LoudnessMeter.truePeak).max() ?? 0)))
        if tp > -0.75 {
            add(
                .bad, "Peaks reach \(f(tp)) dB",
                "Above −1 dB the song can crackle once it's streamed. Turn on True Peak in the master's limiter, with the ceiling at −1.")
        } else {
            add(.good, "Peaks stay at \(f(tp)) dB", "Nothing distorts when it's streamed.")
        }
        // In mono, as on a phone or in a club.
        let mono = vDSP.multiply(0.5, vDSP.add(x[0], x[1]))
        let lost = m.integrated - Exporter.measure([mono, mono]).integrated
        if lost > 2.5 {
            add(
                .look, "\(f(lost)) dB disappear in mono",
                "Phones and clubs play mono. Something is very wide: try Width 100% or less in its Stereo width.")
        } else {
            add(.good, "Works in mono", "Only \(f(max(0, lost))) dB are lost on a single speaker.")
        }
        // Beginning and end.
        let top = max(vDSP.maximumMagnitude(x[0]), vDSP.maximumMagnitude(x[1]))
        let first = x[0].indices.first { abs(x[0][$0]) > top * 0.003 || abs(x[1][$0]) > top * 0.003 } ?? 0
        if Double(first) / engineRate > 1.5 {
            add(.look, "It begins with \(f(Double(first) / engineRate)) seconds of silence", "Listeners may skip it.")
        }
        // Tracks left in a state for working.
        let solo = s.tracks.filter(\.solo).map(\.name)
        if !solo.isEmpty {
            add(
                .bad, "\(solo.joined(separator: ", ")) \(solo.count == 1 ? "is" : "are") soloed",
                "Everything else is missing from the song.")
        }
        let heard = s.heardSections
        let quiet = s.parts.filter { t in t.mute && s.sections.contains { heard.contains($0.id) && $0.parts[t.id]?.isEmpty == false } }.map(\.name)
        if !quiet.isEmpty {
            add(.look, "\(quiet.joined(separator: ", ")) \(quiet.count == 1 ? "is" : "are") muted", "Is that how it should be?")
        }
        // Does the bass survive small speakers?
        if let b = s.parts.first(where: { !$0.mute && Library.preset($0.sound?.preset ?? "").category == "Bass" && $0.kind == .instrument })
        {
            let y = Exporter.render(s, store: store, stem: b.id, tail: 0)
            func small(_ v: [[Float]]) -> Double {
                Exporter.measure(Exporter.run([EffectSlot("eq", ["lowCut": 200, "lowSlope": 2])], on: v)).integrated
            }
            let far = small(x) - small(y)
            if far > 24 {
                add(
                    .look, "\(b.name) can't be heard on a phone",
                    "Everything in it lies below 200 Hz. A little Drive or Sub bass warmth adds what small speakers can play.")
            }
        }
        // Recordings that stop in the middle. On screen the region looks as if it played.
        if s.isTracked {
            for t in s.parts where t.kind == .audio && !s.isVoice(t) && !t.mute {
                let y = Exporter.render(s, store: store, stem: t.id, tail: 0)
                let power = stride(from: 0, to: y[0].count, by: 9600).map { a in
                    Double(vDSP.sumOfSquares(y[0][a..<min(y[0].count, a + 9600)]) + vDSP.sumOfSquares(y[1][a..<min(y[1].count, a + 9600)]))
                }
                if let (gone, all) = Sameness.silent(s, t, power: power, step: 9600 / engineRate) {
                    add(
                        .look, "\(t.name) is silent in \(gone.count) of \(all) bars",
                        "The recording itself has nothing there: bars \(Gaps.told(Array(gone.prefix(16))))\(gone.count > 16 ? " and more" : "").")
                }
            }
        }
        for t in s.parts where s.isVoice(t) && !t.mute { voice(t, s, store, add) }
        return o.sorted { $0.mark.rawValue < $1.mark.rawValue }
    }
    private static func voice(_ t: Track, _ s: Song, _ store: AudioStore, _ add: (Mark, String, String) -> Void) {
        var seen = Set<ID>()
        var broken: [String] = []
        var hiss: [String] = []
        for c in s.heardClips(of: t.id) {
            for r in c.heard where seen.insert(r.take.id).inserted {
                guard let x = store.channels(r.take.file)?.first else { continue }
                let a = max(0, Int((r.take.offset + r.start * 60 / c.tempo) * engineRate))
                let b = min(x.count, Int((r.take.offset + r.end * 60 / c.tempo) * engineRate))
                guard b - a > 24000 else { continue }
                // Flat tops: several samples in a row at the very end of the scale.
                var run = 0
                var cuts = 0
                for i in a..<b {
                    if abs(x[i]) > 0.985 { run += 1 } else { run = 0 }
                    if run == 4 { cuts += 1 }
                }
                if cuts > 3 { broken.append(r.take.name) }
                // Between the words: the quietest tenth against the loud moments.
                // Perfect silence counts as well: it's as quiet as it gets.
                let l = stride(from: a, to: b - 2400, by: 2400).map { i in max(1e-6, vDSP.rootMeanSquare(x[i..<i + 2400])) }.sorted()
                if l.count > 20, (c.denoise ?? 0) < 0.05, (c.repair?.isolate ?? 0) < 0.05 {
                    let d = 20 * log10(Double(l[l.count / 10] / l[l.count * 9 / 10]))
                    if d > -34 { hiss.append("\(r.take.name) (\(f(d, 0)) dB)") }
                }
            }
        }
        if !broken.isEmpty {
            add(
                .bad, "\(t.name): \(broken.joined(separator: ", ")) \(broken.count == 1 ? "is" : "are") distorted",
                "It was too loud for the microphone's input. That can't be mended: sing it again, with the level lower.")
        }
        if !hiss.isEmpty {
            add(
                .look, "\(t.name): noise between the words",
                "In \(hiss.prefix(4).joined(separator: ", ")). Noise Reduction or Voice Isolation takes it out.")
        }
        if broken.isEmpty, hiss.isEmpty, !seen.isEmpty {
            add(.good, "\(t.name) is recorded cleanly", "No distortion, quiet between the words.")
        }
        // Pitch, as it's heard after tuning.
        let r = s.heardClips(of: t.id).filter { !$0.tuning.on && !$0.takes.isEmpty }
        let off = r.reduce(into: (0, 0)) { n, c in
            for k in store.sung(c).notes {
                n.1 += 1
                if abs(k.pitch - k.pitch.rounded()) > 0.35 { n.0 += 1 }
            }
        }
        if off.1 > 8, Double(off.0) / Double(off.1) > 0.3 {
            add(.look, "\(t.name): \(off.0) of \(off.1) notes lie between the keys", "Pitch correction, or singing those lines again.")
        }
    }
    public static func text(_ l: [Item]) -> String {
        (["READY FOR RELEASE?"] + l.map { "\(["PROBLEM", "LOOK AT", "fine"][$0.mark.rawValue]): \($0.title). \($0.detail)" }).joined(
            separator: "\n")
    }
}
