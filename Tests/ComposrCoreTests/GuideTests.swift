import Foundation
import Testing

@testable import ComposrCore

@Suite struct GuideTests {
    /// A beat of four bars, and a voice to sing on.
    func song(_ words: String) -> Song {
        var s = Song(name: "x", tempo: 120, key: Key(4, .minor))
        s.tracked = true
        s.tracks = [
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano")), Track(id: "v", name: "Voice", kind: .audio),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        _ = s.newRegion(on: "k", at: 0, length: 16)
        s.write([GridNote(lane: "", time: 0, pitch: 60, length: 4, exact: true), GridNote(lane: "", time: 12, pitch: 60, length: 4, exact: true)], on: "k", from: 0, to: 16)
        s.lyrics = words
        return s
    }
    func line(_ at: Double, _ p: [Int], step: Double = 0.5) -> [GridNote] {
        p.enumerated().map { GridNote(lane: "", time: at + Double($0) * step, pitch: $1, length: step, exact: true) }
    }

    @Test func wordsAreCutIntoAsManySyllablesAsAreCounted() {
        for (w, want) in [
            ("walking", "walk-ing"), ("running", "run-ning"), ("making", "mak-ing"), ("Frühling", "Früh-ling"), ("thinking", "think-ing"), ("home", "home"), ("alone", "a-lone"), ("tonight", "to-night"), ("yesterday", "yes-ter-day"), ("Straße", "Stra-ße"),
            ("wieder", "wie-der"), ("machen", "ma-chen"), ("Schmetterling", "Schmet-ter-ling"), ("don't", "don't"), ("moved", "moved"),
        ] { #expect(Lyrics.typed(Lyrics.split(w)) == want, "\(w): \(Lyrics.typed(Lyrics.split(w)))") }
        for l in ["▸17.3 I’m walking home (alone), 2 AM uh-huh", "Ich lauf' allein durch die Straßen – ohne dich!", "you and I / every-thing", "8 Uhr, müde Augen", "[Hook]", ""] {
            let s = Lyrics.split(l)
            #expect(s.count == Lyrics.syllables(l), "\(l): \(s)")
            // Every letter is still there, in its order.
            #expect((Lyrics.joined(s) ?? "").filter(\.isLetter) == (Lyrics.isHeading(l) ? "" : Lyrics.words(l).filter(\.isLetter)))
        }
    }
    @Test func whatIsTypedGoesOnToTheNextNote() {
        #expect(Lyrics.typed("walk-ing home _ now") == ["walk-", "ing", "home", nil, "now"])
        #expect(Lyrics.typed(["walk-", "ing", "home", nil, "now"]) == "walk-ing home _ now")
        #expect(Lyrics.typed("  ").isEmpty && Lyrics.typed("__") == [nil, nil] && Lyrics.typed("-") == [])
        #expect(Lyrics.joined(["walk-", "ing", "home"]) == "walking home" && Lyrics.joined([]) == nil)
        let l = "Walking, walking home"
        let p = Lyrics.places(of: ["walk-", "ing", "walk-", "ing", nil, "home", "gone"], in: l)
        #expect(p.map { $0.map { String(l[$0]) } } == ["Walk", "ing", "walk", "ing", nil, "home", nil])
        #expect(p[0]!.lowerBound < p[2]!.lowerBound)
    }
    /// In quick lines the last syllable is as near to the next line as a place is exact. It stays in its own.
    @Test func quickLinesKeepTheirLastSyllable() {
        var s = song("one two three four\nfive six")
        let g = s.addGuide()
        s.setMelody([0: line(4, [60, 60, 60, 60], step: 0.25), 1: line(5, [62, 62], step: 0.25)], on: g)
        #expect(s.melody(byLine: s.melody(on: g)).mapValues { $0.map(\.pitch) } == [0: [60, 60, 60, 60], 1: [62, 62]])
    }
    /// Rows to sing from: whole lines, together where they fit, and always every note once.
    @Test func aMelodyIsReadInRows() {
        func sung(_ at: Double, _ n: Int, word: Bool = false) -> [GridNote] {
            line(at, Array(repeating: 60, count: n), step: 0.25).enumerated().map { var x = $1; x.lyric = word && $0 % 2 == 0 ? "la-" : "la"; return x }
        }
        let l = [0: sung(0, 10), 1: sung(3, 5), 2: sung(5.5, 10), 3: sung(8.5, 5), 5: sung(12, 10)]
        let all = l.values.flatMap { $0 }
        func rows(_ w: Double) -> [Song.Phrase] { Song.phrases(all, byLine: l, width: w) { _ in 25 } }
        // Beats of 100 points: a line alone needs 250, two lines 425, and no row is longer than eight beats or goes over a gap in the lyrics.
        #expect(rows(300).map(\.start) == [0, 3, 5.5, 8.5, 12])
        #expect(rows(450).map(\.start) == [0, 5.5, 12])
        #expect(rows(2000).map(\.start) == [0, 8.5, 12])
        for w in [40.0, 160, 300, 450, 2000] { #expect(rows(w).flatMap(\.notes) == all.sorted { $0.time < $1.time }) }
        // One that's too long is cut, but not inside a word.
        let long = Song.phrases(sung(0, 16, word: true), byLine: [0: sung(0, 16, word: true)], width: 220) { _ in 25 }
        #expect(long.count == 2 && long.allSatisfy { $0.notes.count % 2 == 0 && $0.beat * ($0.end - $0.start) <= 220.01 })
        // A long word on a short note moves the next ones on a little, and they never touch.
        let wide = Song.phrases(sung(0, 6), byLine: [0: sung(0, 6)], width: 200) { $0.time == 0.5 ? 40 : 25 }
        #expect(wide.count == 1 && zip(wide[0].words, wide[0].words.dropFirst()).enumerated().allSatisfy { $1.1 - $1.0 >= ($0 == 2 ? 40 : 25) - 0.01 })
        // Without lyrics a melody still has rows, and without notes there are none.
        #expect(Song.phrases(line(0, [60, 62]) + line(6, [60]), byLine: [:], width: 300) { _ in 0 }.map(\.start) == [0, 6])
        #expect(Song.phrases([], byLine: [:], width: 300) { _ in 0 }.isEmpty)
    }
    @Test func aLineGetsItsMelodyItsPlaceAndItsRegion() {
        var s = song("[Verse]\nwalking home\nall alone")
        let g = s.addGuide()
        #expect(s.track(g)?.guide == true && s.trackIndex(g)! < s.trackIndex("v")!)
        var a = line(5, [52, 55, 57])
        for (i, w) in ["walk-", "ing", "home"].enumerated() { a[i].lyric = w }
        s.setMelody([1: a], on: g)
        #expect(s.regions(on: g).map { [$0.start, $0.end] } == [[4, 8]])
        #expect(s.melody(on: g).map(\.lyric) == ["walk-", "ing", "home"] && s.melody(on: g).map(\.time) == [5, 5.5, 6])
        #expect(s.lyrics == "[Verse]\n▸2.2 walking home\nall alone")
        #expect(s.section(s.regions(on: g)[0].use.section)?.name == "walking home")
        // A second line right behind it grows the region, and the first stays as it is.
        s.setMelody([2: line(7, [57, 55, 52])], on: g)
        #expect(s.regions(on: g).map { [$0.start, $0.end] } == [[4, 12]] && s.melody(on: g).count == 6)
        #expect(s.melody(on: g).prefix(3).map(\.lyric) == ["walk-", "ing", "home"])
        // Given another place, it's gone from the old one.
        s.setMelody([2: line(13, [60, 60, 60])], on: g)
        #expect(s.melody(on: g).map(\.time) == [5, 5.5, 6, 13, 13.5, 14])
        #expect(Lyrics.cues(s.lyrics!, s.barLines).map(\.beat) == [5, 13])
        #expect(s.melody(byLine: s.melody(on: g)).mapValues(\.count) == [1: 3, 2: 3])
        // And taken away, so is its place.
        s.setMelody([1: []], on: g)
        #expect(s.melody(on: g).count == 3 && s.lyrics == "[Verse]\nwalking home\n▸4.2 all alone")
        #expect(s.regions(on: "k").count == 1 && s.written(in: s.regions(on: "k")[0]).count == 2)
    }
    @Test func wordsGoOntoNotesThatWerePlayed() {
        var s = song("walking home\n\nall alone now")
        let g = s.addGuide()
        s.write(line(0, [52, 55, 57, 55, 52]), on: g, from: 0, to: 4)
        let u = s.regions(on: g).map(\.use.id)
        #expect(s.nextLine(on: g, before: 0) == 0)
        let r = s.putWords(on: g, in: u, from: 0)
        #expect(r == Song.Worded(lines: [0, 2], left: ["lone", "now"], spare: 0))
        #expect(s.melody(on: g).map(\.lyric) == ["walk-", "ing", "home", "all", "a-"])
        #expect(Lyrics.cues(s.lyrics!, s.barLines).map(\.beat) == [0, 1.5])
        // The notes themselves are what they were.
        #expect(s.melody(on: g).map(\.pitch) == [52, 55, 57, 55, 52] && s.regions(on: g).map(\.use.id) == u)
        // More notes than words: they hold the last one.
        s.write(line(8, [52, 52, 52, 52, 52, 52, 52]), on: g, from: 8, to: 12)
        let n = s.regions(on: g).filter { $0.start >= 8 }.map(\.use.id)
        #expect(s.putWords(on: g, in: n, from: 2) == Song.Worded(lines: [2], left: [], spare: 3))
    }
    @Test func aGuideIsNoPartOfTheSong() {
        var s = song("walking home")
        let g = s.addGuide()
        s.setMelody([0: line(30, [52, 55, 57])], on: g)
        #expect(s.totalBeats == 32)
        let w = s.withoutGuides()
        #expect(w.totalBeats == 16 && w.track(g) == nil && w.regions(on: "k").count == 1 && w.guides.isEmpty)
        #expect(w.sections.allSatisfy { $0.track != g } && w.arrangement.count == 1)
        // The beat of four bars goes on under it for as long as it takes, and only while it's heard.
        let c = s.carryingGuide()
        #expect(c.regions(on: "k").map(\.start) == [0, 16] && c.melody(on: g).count == 3)
        s.tracks[s.trackIndex(g)!].mute = true
        #expect(s.carryingGuide() == s)
        let plain = song("a")
        #expect(plain.carryingGuide() == plain && plain.withoutGuides() == plain)
    }
    @Test func syllablesStayWithTheirNotes() throws {
        var s = song("walking home")
        let g = s.addGuide()
        var a = line(4, [52, 55, 57])
        for (i, w) in ["walk-", "ing", "höme"].enumerated() { a[i].lyric = w }
        s.write(a, on: g, from: 4, to: 6)
        let u = s.regions(on: g)[0].use.id
        // Moved, copied, split, joined and saved.
        s.move([u], by: 4)
        let two = s.repeated([u], times: 1)
        #expect(s.melody(on: g).map(\.lyric) == ["walk-", "ing", "höme", "walk-", "ing", "höme"])
        s.split(u, at: 8.75)
        #expect(s.join(s.regions(on: g).map(\.use.id)) != nil && two.count == 1)
        #expect(s.melody(on: g).map(\.lyric) == ["walk-", "ing", "höme", "walk-", "ing", "höme"])
        #expect(try JSONDecoder().decode(Song.self, from: JSONEncoder().encode(s)) == s)
        // Out as MIDI and in again.
        let m = MIDIFile.read(MIDIFile.data(s))!.parts.first { $0.name == "Guide Melody" }!
        #expect(m.notes.map(\.lyric) == ["walk-", "ing", "höme", "walk-", "ing", "höme"])
        // Under the staff, once for each note, also when it's tied over.
        let e = s.score(of: g)!.bars.flatMap { $0.staves[0] }
        #expect(e.compactMap(\.lyric) == ["walk-", "ing", "höme", "walk-", "ing", "höme"])
    }
    @Test func songsFromBeforeStayAsTheyWere() throws {
        let j = String(decoding: try JSONEncoder().encode(song("x")), as: UTF8.self)
        #expect(!j.contains("lyric\"") && !j.contains("\"guide\""))
    }
    @Test func barsOfAProgressionAreCountedAsWritten() {
        #expect(Progression.bars("Am | % | F | %") == 4 && Progression.bars("| C | G |") == 2 && Progression.bars("C G Am") == 3 && Progression.bars("") == 1)
    }
}
