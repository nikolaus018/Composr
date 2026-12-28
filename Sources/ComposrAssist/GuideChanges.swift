import ComposrCore
import Foundation

/// A melody for somebody's lyrics, to sing along to: when each syllable comes and how high it is.
extension Changes {
    private static let guideHelp =
        "\"lines\" says what each line of the lyrics is sung to, by its number: {\"5\": \"9:1 E3 0.5, 9:1.5 G3 0.5, 9:2 A3 1\"}, one note for each syllable. Or put_words: true lays the words over notes that are there."

    static let forGuides: [String: Op] = [
        "guide": Op(keys: ["lines", "track", "put_words", "line", "bar", "part"]) { c in
            guard c.song.isTracked else { throw AssistError("Only songs made of tracks have a guide melody.") }
            var t = c.song.guide
            if let q = c.text("track") {
                // A name nobody has yet is another voice's guide.
                if let k = c.song.tracks.first(where: { $0.name.lowercased() == q.lowercased() || $0.id == q }) {
                    guard k.guide == true else {
                        throw AssistError(
                            "\(k.name) is part of the song, not a guide. edit_track with guide: true makes it one, or leave track out for the guide melody."
                        )
                    }
                    t = k
                } else {
                    t = nil
                }
            }
            let text = (c.song.lyrics ?? "").components(separatedBy: "\n")
            if c.o["put_words"].bool == true { return try put(&c, t, text) }
            guard let list = c.o["lines"].object, !list.isEmpty else { throw AssistError(guideHelp) }
            var new: [Int: [GridNote]] = [:]
            var spare: [String] = []
            for (k, j) in list.sorted(by: { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }) {
                guard let n = Int(k), text.indices.contains(n - 1), Lyrics.isSung(text[n - 1]) else {
                    throw AssistError("Line \(k) has no words to sing. Read the lyrics for their numbers.")
                }
                let written = (j.list ?? []).compactMap(\.text).joined(separator: ", ")
                if written.trimmingCharacters(in: .whitespaces).isEmpty {
                    new[n - 1] = []
                    continue
                }
                var notes: [GridNote]
                do { notes = try Notation.notes(written, lane: "", bar: c.bar, length: 1e6) } catch let e as AssistError {
                    throw AssistError("Line \(n): \(e.message)")
                }
                notes.sort { $0.time < $1.time }
                for (a, b) in zip(notes, notes.dropFirst()) where b.time - a.time < 0.03 {
                    throw AssistError(
                        "Line \(n) has two notes at \(Notation.position(b.time, bar: c.bar)). A voice sings one at a time. For a second voice, name another guide with track."
                    )
                }
                // Sung in one breath, a note lasts until the next one at most.
                for i in notes.indices.dropLast() { notes[i].length = min(notes[i].length ?? 0.25, notes[i + 1].time - notes[i].time) }
                if notes.allSatisfy({ $0.lyric == nil }) {
                    let w = Lyrics.split(text[n - 1])
                    guard notes.count >= w.count else {
                        throw AssistError(
                            "Line \(n) has \(w.count) syllables, \(Lyrics.typed(w)), and only \(notes.count) notes. Give each its own. If it's sung in fewer, write the words on the notes yourself: 9:1 E3 0.5 \"walkin'\"."
                        )
                    }
                    for i in w.indices { notes[i].lyric = w[i] }
                    if notes.count > w.count { spare.append("line \(n) holds \"\(w.last ?? "")\" over \(notes.count - w.count + 1) notes") }
                }
                new[n - 1] = notes
            }
            let made = t == nil
            let id = t?.id ?? c.song.addGuide(named: c.text("track"))
            c.song.setMelody(new, on: id)
            let g = c.song.track(id)!
            let all = new.values.flatMap { $0 }
            guard let a = all.map(\.time).min(), let z = all.map({ $0.time + ($0.length ?? 0) }).max() else {
                c.said = "\(g.name): line \(new.keys.sorted().map { "\($0 + 1)" }.joined(separator: ", ")) has no melody any more"
                return
            }
            let flats = c.song.key(at: a).prefersFlats
            let lo = all.map(\.pitch).min()!
            let hi = all.map(\.pitch).max()!
            c.notes += spare + (g.mute ? ["the guide is muted, so they don't hear it"] : []) + doubts(all, c.song)
            c.said =
                "\(made ? "New track " : "")\(g.name): \(new.count) line\(new.count == 1 ? "" : "s") from \(Notation.position(a, bar: c.bar)) to \(Notation.position(z, bar: c.bar)), \(Pitch.name(lo, flats: flats)) to \(Pitch.name(hi, flats: flats)). It plays along while they sing, the Sing view shows it word by word, and exports leave it out"
        }
    ]
    private static func put(_ c: inout Call, _ t: Track?, _ text: [String]) throws {
        guard let t else { throw AssistError("There's no guide melody yet. Write one with lines, or add_track with kind guide for them to play.") }
        guard text.contains(where: Lyrics.isSung) else { throw AssistError("There are no lyrics yet.") }
        var all = c.song.regions(on: t.id).filter { $0.use.muted != true }
        if !c.o["bar"].isNull || c.text("part") != nil {
            guard let r = try stretch(part: c.text("part"), bars: c.text("bar"), c.song) else { return }
            all = all.filter { $0.start < r.to - 0.01 && $0.end > r.from + 0.01 }
        }
        guard let first = all.first else { throw AssistError("There are no notes there to put words on. " + Changes.list(t, c.song)) }
        var from = c.song.nextLine(on: t.id, before: first.start) ?? text.firstIndex(where: Lyrics.isSung)!
        if let n = try c.number("line", 1...Double(text.count)) { from = Int(n) - 1 }
        let r = c.song.putWords(on: t.id, in: all.map(\.use.id), from: from)
        guard let a = r.lines.first, let z = r.lines.last else { throw AssistError("No line from \(from + 1) on has words to sing.") }
        if !r.left.isEmpty { c.notes.append("\"\(Lyrics.typed(r.left))\" of line \(z + 1) found no note") }
        if r.spare > 0 { c.notes.append("\(r.spare) note\(r.spare == 1 ? "" : "s") had no words left") }
        c.said = "\(t.name) sings line \(a + 1)\(z > a ? " to \(z + 1)" : "") now, a syllable for each note"
    }
    /// What makes a melody hard to sing or wrong over the chords. It's said, never forbidden.
    private static func doubts(_ n: [GridNote], _ s: Song) -> [String] {
        var o: [String] = []
        let out = n.filter { x in
            !s.key(at: x.time).contains(x.pitch) && s.chords(from: x.time, to: x.time + 0.01).first?.chord.pitchClasses.contains(mod(x.pitch, 12)) != true
        }
        if !out.isEmpty {
            let k = s.key(at: out[0].time)
            let names = Set(out.map { mod($0.pitch, 12) }).sorted().map { Pitch.className($0, flats: k.prefersFlats) }
            o.append("\(names.joined(separator: ", ")) \(names.count == 1 ? "isn't" : "aren't") in \(k.name) or the chord there")
        }
        let p = n.map(\.pitch)
        if let a = p.min(), let b = p.max(), b - a > 19 { o.append("it spans \(b - a) semitones, more than most people sing comfortably") }
        let t = n.map(\.time).sorted()
        if zip(t, t.dropFirst()).contains(where: { ($1 - $0) * 60 / s.bpm(at: $0) < 0.1 }) {
            o.append("some syllables come faster than ten in a second, which hardly anybody can sing")
        }
        return o
    }
}
