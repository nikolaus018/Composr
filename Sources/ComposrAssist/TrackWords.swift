import ComposrCore
import ComposrEngine
import Foundation

/// Telling an assistant about a song made of tracks.
extension Describe {
    static func tracks(_ s: Song, _ f: Focus) -> String {
        let L = s.barLength
        func bar(_ b: Double) -> String { Notation.short(s.bar(b), 2) }
        var o = [
            "Song \"\(s.name)\": \(Notation.short(s.tempo)) bpm, \(s.key.name), \(s.meterTop)/\(s.meterBottom), \(Notation.short(s.bar(s.totalBeats) - 1, 1)) bars, \(time(s.duration)). It's made of tracks with regions; every place is a bar of the song"
        ]
        var see: [String] = []
        if let t = f.track.flatMap({ s.track($0) }) { see.append("track \(t.name)") }
        if let u = f.use, let p = s.region(u) { see.append("its region at bars \(Changes.span(p, s))") }
        if !f.picked.isEmpty { see.append("\(f.picked.count) selected notes") }
        if let r = f.range {
            see.append(
                "selected bars \(bar(r.lowerBound))–\(bar(r.upperBound)) on \(f.rangeTracks.count == s.parts.count ? "all tracks" : f.rangeTracks.compactMap { s.track($0)?.name }.joined(separator: ", "))"
            )
        }
        if f.regions.count > 1 { see.append("\(f.regions.count) selected regions") }
        see.append(f.playing ? "playing, at bar \(bar(f.beat))" : "stopped at bar \(bar(f.beat))")
        o.append("The musician has open: " + see.joined(separator: "; "))
        o.append(
            "Parts (bars, the end is where the next begins): "
                + ((s.markers ?? []).isEmpty
                    ? "not named yet" : s.markers!.map { "\($0.name) \(bar($0.at))–\(bar($0.end))" }.joined(separator: ", ")))
        if let t = s.keyTrack {
            o.append("Key changes: " + t.map { "\($0.key.name) from bar \(bar($0.beat))" }.joined(separator: ", "))
        }
        if s.meterTrack != nil {
            o.append(
                "Time signature changes: "
                    + s.barLines.runs.dropFirst().map { "\($0.name) from bar \($0.first + 1)" }.joined(separator: ", "))
        }
        if let t = s.tempoTrack {
            o.append(
                "Tempo changes: "
                    + t.map { "\(Notation.short($0.bpm)) from bar \(bar($0.beat))\($0.glide == true ? " gliding" : "")" }.joined(
                        separator: ", "))
        }
        o.append(
            "Chords: "
                + ((s.harmony ?? []).isEmpty
                    ? "none named yet"
                    : brief(Progression.format(s.harmony!, s.barLines, from: 0, length: max(L, s.totalBeats), flats: s.key.prefersFlats))))
        if let l = s.lyrics, !l.isEmpty { o.append("Lyrics: \(l.split(separator: "\n").count) lines, read them with the lyrics tool") }
        o.append("")
        o.append(s.parts.isEmpty ? "No tracks yet. Buses and master:" : "Tracks:")
        for t in s.tracks {
            o.append("- " + track(t, s))
            let r = s.regions(on: t.id)
            guard !r.isEmpty else { continue }
            var same: [ID: Int] = [:]
            for p in r { same[p.use.section, default: 0] += 1 }
            o.append(
                "    regions: "
                    + r.map { p in
                        let x = s.section(p.use.section)
                        return "\(Changes.span(p, s)) \(x?.name ?? "")"
                            + (same[p.use.section]! > 1 ? " [linked \(letter(p.use.section, r))]" : "")
                            + (p.length > p.natural - p.skip + 0.001
                                ? " (goes round every \(Notation.short(p.natural / L, 2)) bar\(p.natural == L ? "" : "s"))" : "")
                            + (p.use.variation.transpose != 0
                                ? " \(p.use.variation.transpose > 0 ? "+" : "")\(p.use.variation.transpose) semitones" : "")
                            + (p.use.muted == true ? " MUTED" : "")
                    }.joined(separator: ", "))
            for a in t.automation ?? [] where a.points.contains(where: { $0.off != true }) {
                if let g = Controls.title(a.target, t, s) {
                    let p = a.points.filter { $0.off != true }.sorted { $0.beat < $1.beat }
                    let at = Notation.$lines.withValue(s.meterTrack == nil ? nil : s.barLines) {
                        p.prefix(12).map { "\(Notation.position($0.beat, bar: L)) \(g.show($0.value))" }
                    }
                    o.append(
                        "    \(g.name) changes: "
                            + at.joined(separator: ", ")
                            + (p.count > 12 ? " … (\(p.count) points)" : ""))
                }
            }
        }
        if !s.notes.isEmpty { o += ["", "Notes: \(s.notes)"] }
        return o.joined(separator: "\n")
    }
    private static func letter(_ x: ID, _ r: [Song.Placed]) -> String {
        var l: [ID] = []
        for p in r where !l.contains(p.use.section) { l.append(p.use.section) }
        let i = l.firstIndex(of: x) ?? 0
        return i < 26 ? String(UnicodeScalar(UInt8(65 + i))) : "\(i + 1)"
    }
    /// What the next recording on an empty voice track starts out with, so nobody has to guess or promise.
    static func next(_ t: Track, _ s: Song) -> String {
        guard t.kind == .audio, s.regions(on: t.id).isEmpty, let x = s.takeStyle(of: t.id) else { return "" }
        var o = ["\(Notation.short(x.gain, 1)) dB"]
        o.append(
            x.tuning.on && x.tuning.strength > 0.005
                ? "pitch corrected \(Int((x.tuning.strength * 100).rounded()))% to the \(x.tuning.target.rawValue)" : "no pitch correction")
        if let n = x.denoise, n > 0.005 { o.append("noise reduced \(Int((n * 100).rounded()))%") }
        if x.repair != nil { o.append("the same repairs") }
        return " The next recording on it starts with \(o.joined(separator: ", "))."
    }
    /// What some regions play, note for note, in bars of the song.
    public static func regions(_ s: Song, track t: Track, from a: Double, to b: Double) -> String {
        let r = s.regions(on: t.id).filter { $0.start < b - 0.01 && $0.end > a + 0.01 }
        guard !r.isEmpty else { return "\(t.name): nothing there. " + Changes.list(t, s) + next(t, s) }
        var told: [ID: String] = [:]
        var alike: [String: String] = [:]
        return r.map { p in
            let head = "\(t.name), bars \(Changes.span(p, s))"
            if let was = told[p.use.section], p.use.variation.parts.isEmpty { return "\(head): the same as at bars \(was), linked" }
            told[p.use.section] = Changes.span(p, s)
            // A loop that was copied through a song was once written out twelve times, note by note, and filled the chat.
            let whole = p.skip < 0.01 && p.length > p.natural - 0.01
            let seen = whole || p.length > p.natural - p.skip + 0.01 ? nil : p.skip...p.skip + p.length
            let inside = Notation.$before.withValue(0) {
                part(t, Place(p.use.section, use: p.use.variation.parts.isEmpty ? nil : p.use.id), s, seen: seen)
            }.split(separator: "\n").dropFirst().joined(separator: "\n")
            let same = "\(inside)|\(Notation.short(p.start - p.origin))|\(Notation.short(p.length))|\(p.use.muted == true)"
            if let was = alike[same], inside.count > 80 { return "\(head): the same as at bars \(was), not linked" }
            alike[same] = Changes.span(p, s)
            let text = Notation.$lines.withValue(s.meterTrack == nil ? nil : s.barLines) {
                Notation.$before.withValue(p.origin) {
                    part(t, Place(p.use.section, use: p.use.variation.parts.isEmpty ? nil : p.use.id), s, seen: seen)
                }
            }
            return head + (p.use.muted == true ? " MUTED" : "") + ":\n"
                + text.split(separator: "\n", omittingEmptySubsequences: false).dropFirst().joined(separator: "\n")
        }.joined(separator: "\n")
    }
}
extension Describe {
    /// A bus or the master: its level and effects.
    public static func sound(_ t: Track, _ s: Song) -> String { track(t, s) }
}
