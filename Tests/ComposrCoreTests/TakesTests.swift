import Foundation
import Testing
@testable import ComposrCore

@Suite struct TakesTests {
    /// A beat over 16 bars, and an empty pattern for the voice under it, like someone about to sing.
    private func song(vocalBars: Int = 16, placed: Bool = true) -> (Song, Track) {
        var s = Song(name: "t", tempo: 120); let r = Rhythm(name: "r", pattern: "x...x...x...x...")!; s.rhythms = [r]; let v = Track(id: "v", name: "Vocals", kind: .audio); s.tracks = [Track(id: "d", name: "Drums", kind: .drums, sound: Sound(preset: "x")), v]
        var beat = Section(id: "beat", name: "Beat", bars: 4); beat.parts["d"] = Part(lanes: [Lane(steps: [NoteStep([36])], rhythm: r.id, follow: .off)]); s.sections = [beat, Section(id: "voc", name: "Vocals", bars: vocalBars)]
        s.arrangement = [SectionUse(id: "b", section: "beat", at: 0, row: 0, span: 64)] + (placed ? [SectionUse(id: "u", section: "voc", at: 0, row: 1)] : []); return (s, v)
    }
    private func file(_ n: String) -> AudioFile { AudioFile(id: n, name: n, seconds: 60, channels: 1) }
    @Test func singingInAPatternStaysInThatPattern() {
        var (s, v) = song(); let a = s.keep(take: file("a"), on: v, offset: 0.1, start: 8, beats: 24, tempo: 120, open: "voc", block: "u")
        #expect(a.section == "voc" && a.use == "u" && a.take == 1 && s.sections.count == 2 && s.arrangement.count == 2); var c = s.section("voc")!.parts["v"]!.clips[0]; #expect(c.start == 8 && c.length == 24)
        // Again, from the top this time: a second take in the same place, and still one pattern.
        let b = s.keep(take: file("b"), on: v, offset: 0.1, start: 0, beats: 40, tempo: 120, open: "voc", block: "u"); c = s.section("voc")!.parts["v"]!.clips[0]
        #expect(b.section == "voc" && b.take == 2 && s.sections.count == 2 && s.arrangement.count == 2 && s.section("voc")!.parts["v"]!.clips.count == 1); #expect(c.start == 0 && c.length == 40 && c.takes.map(\.offset) == [0.1 - 4, 0.1] && c.compRegions.map(\.take.file) == ["b"])
        // Then only one line of it: the rest of the take before stays.
        _ = s.keep(take: file("c"), on: v, offset: 0, start: 16, beats: 8, tempo: 120, open: "voc", block: "u"); c = s.section("voc")!.parts["v"]!.clips[0]; #expect(c.compRegions.map { [$0.start, $0.end] } == [[0, 16], [16, 24], [24, 40]] && c.compRegions.map(\.take.file) == ["b", "c", "b"]); #expect(c.takes[2].offset == -8)
    }
    @Test func aLongTakeMakesThePatternLonger() { var (s, v) = song(vocalBars: 4); _ = s.keep(take: file("a"), on: v, offset: 0, start: 0, beats: 62, tempo: 120, open: "voc", block: "u"); #expect(s.section("voc")!.bars == 16 && s.placed.first { $0.use.id == "u" }!.length == 64) }
    @Test func anOpenPatternThatIsntPlacedIsPutWhereYouSang() { var (s, v) = song(placed: false); let k = s.keep(take: file("a"), on: v, offset: 0, start: 17, beats: 12, tempo: 120, open: "voc"); #expect(k.section == "voc" && s.sections.count == 2); let p = s.placed.first { $0.use.section == "voc" }!; #expect(p.start == 16 && p.use.row == 1 && s.section("voc")!.parts["v"]!.clips[0].start == 1) }
    @Test func neverMixesWithTheBeat() {
        // Singing while a pattern with music is open: that one repeats, so the voice gets its own, once. After that, retakes stack there.
        var (s, v) = song(placed: false); s.sections.removeLast(); let a = s.keep(take: file("a"), on: v, offset: 0, start: 4, beats: 20, tempo: 120, open: "beat", block: "b"); #expect(a.section != "beat" && s.sections.count == 2 && s.sections[1].name == "Vocals" && s.section("beat")!.parts["v"] == nil)
        for i in 0..<5 { let k = s.keep(take: file("r\(i)"), on: v, offset: 0, start: Double(i * 4), beats: 12, tempo: 120, open: "beat", block: "b"); #expect(k.section == a.section) }; #expect(s.sections.count == 2 && s.section(a.section)!.parts["v"]!.clips[0].takes.count == 6)
        // Somewhere else entirely is something else.
        s.arrangement[0].span = 400; _ = s.keep(take: file("z"), on: v, offset: 0, start: 200, beats: 12, tempo: 120, open: "beat", block: "b"); #expect(s.sections.count == 3 && s.sections[2].name == "Vocals 2")
    }
    @Test func linesKnowWhenTheyreSung() {
        let old = "[Chorus]\n▸ bar 17 · 0:29\nfirst line (echo)\n▸ bar 19, beat 3 · 0:34\nsecond line\nno place", c = Lyrics.cues(old, bar: 4); #expect(c == [.init(line: 2, beat: 64), .init(line: 4, beat: 74)])
        let new = Lyrics.setting([5: 80.5], in: old, bar: 4); #expect(new == "[Chorus]\n▸17.1 first line (echo)\n▸19.3 second line\n▸21.1.5 no place"); #expect(Lyrics.cues(new, bar: 4).map(\.beat) == [64, 74, 80.5]); #expect(Lyrics.setting([1: Double?.none, 2: Double?.none, 3: Double?.none], in: new, bar: 4) == "[Chorus]\nfirst line (echo)\nsecond line\nno place")
        #expect(Lyrics.syllables("▸17.3 walking home") == 3 && Lyrics.words("▸17.3 walking home") == "walking home" && Lyrics.words("21 questions") == "21 questions"); #expect(Lyrics.rhymes(["▸1.1 at night", "▸ bar 3", "feeling light"]).map { $0 != nil } == [true, false, true])
    }
}
