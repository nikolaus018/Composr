import Foundation
import Testing

@testable import ComposrCore

@Suite struct TakesTests {
    /// A beat over 16 bars, and an empty pattern for the voice under it, like someone about to sing.
    private func song(vocalBars: Int = 16, placed: Bool = true) -> (Song, Track) {
        var s = Song(name: "t", tempo: 120)
        let r = Rhythm(name: "r", pattern: "x...x...x...x...")!
        s.rhythms = [r]
        let v = Track(id: "v", name: "Vocals", kind: .audio)
        s.tracks = [Track(id: "d", name: "Drums", kind: .drums, sound: Sound(preset: "x")), v]
        var beat = Section(id: "beat", name: "Beat", bars: 4)
        beat.parts["d"] = Part(lanes: [Lane(steps: [NoteStep([36])], rhythm: r.id, follow: .off)])
        s.sections = [beat, Section(id: "voc", name: "Vocals", bars: vocalBars)]
        s.arrangement =
            [SectionUse(id: "b", section: "beat", at: 0, row: 0, span: 64)]
            + (placed ? [SectionUse(id: "u", section: "voc", at: 0, row: 1)] : [])
        return (s, v)
    }
    private func file(_ n: String) -> AudioFile { AudioFile(id: n, name: n, seconds: 60, channels: 1) }
    @Test func singingInAPatternStaysInThatPattern() {
        var (s, v) = song()
        let a = s.keep(take: file("a"), on: v, offset: 0.1, start: 8, beats: 24, tempo: 120, open: "voc", block: "u")
        #expect(a.section == "voc" && a.use == "u" && a.take == 1 && s.sections.count == 2 && s.arrangement.count == 2)
        var c = s.section("voc")!.parts["v"]!.clips[0]
        #expect(c.start == 8 && c.length == 24)
        // Again, from the top this time: a second take in the same place, and still one pattern.
        let b = s.keep(take: file("b"), on: v, offset: 0.1, start: 0, beats: 40, tempo: 120, open: "voc", block: "u")
        c = s.section("voc")!.parts["v"]!.clips[0]
        #expect(
            b.section == "voc" && b.take == 2 && s.sections.count == 2 && s.arrangement.count == 2
                && s.section("voc")!.parts["v"]!.clips.count == 1)
        #expect(c.start == 0 && c.length == 40 && c.takes.map(\.offset) == [0.1 - 4, 0.1] && c.compRegions.map(\.take.file) == ["b"])
        // Then only one line of it: the rest of the take before stays.
        _ = s.keep(take: file("c"), on: v, offset: 0, start: 16, beats: 8, tempo: 120, open: "voc", block: "u")
        c = s.section("voc")!.parts["v"]!.clips[0]
        #expect(
            c.compRegions.map { [$0.start, $0.end] } == [[0, 16], [16, 24], [24, 40]] && c.compRegions.map(\.take.file) == ["b", "c", "b"])
        #expect(c.takes[2].offset == -8)
    }
    @Test func severalVoicesShareAPattern() {
        var (s, v) = song()
        let bar = 4.0
        s.arrangement[1].at = 16
        _ = s.keep(take: file("a"), on: v, offset: 0, start: 16, beats: 24, tempo: 120, open: "voc", block: "u")
        let w = s.voice(like: s.tracks[1])
        s.tracks.append(w)
        #expect(w.name == "Vocals 2" && s.voice(like: w).name == "Vocals 3" && s.isVoice(w) && s.forVoices(s.section("voc")!))
        let b = s.keep(take: file("b"), on: w, offset: 0, start: 20, beats: 8, tempo: 120, open: "voc", block: "u")
        #expect(b.section == "voc" && s.sections.count == 2 && s.section("voc")!.parts[w.id]!.clips[0].start == 4)
        // With the beat open instead, it still finds the pattern the voices are in.
        let x = s.voice(like: w)
        s.tracks.append(x)
        let c = s.keep(take: file("c"), on: x, offset: 0, start: 24, beats: 8, tempo: 120, open: "beat", block: "b")
        #expect(c.section == "voc" && s.sections.count == 2)
        // Earlier than everything: the pattern grows to the front and the others stay where they are in the song.
        _ = s.keep(take: file("d"), on: w, offset: 0, start: 16 - bar, beats: 12, tempo: 120, open: "voc", block: "u")
        let p = s.placed.first { $0.use.id == "u" }!
        #expect(
            p.start == 12 && p.start + s.section("voc")!.parts["v"]!.clips[0].start == 16
                && p.start + s.section("voc")!.parts[x.id]!.clips[0].start == 24)
        // A new voice that comes in before everyone else.
        let y = s.voice(like: v)
        s.tracks.append(y)
        let e = s.keep(take: file("e"), on: y, offset: 0, start: 4, beats: 16, tempo: 120, open: "voc", block: "u")
        let q = s.placed.first { $0.use.id == "u" }!
        #expect(
            e.section == "voc" && s.sections.count == 2 && q.start == 4 && q.start + s.section("voc")!.parts["v"]!.clips[0].start == 16
                && s.section("voc")!.parts[y.id]!.clips[0].start == 0)
        // A beat is never a place for a take across the song.
        #expect(!s.forVoices(s.section("beat")!) && s.section("beat")!.parts["v"] == nil)
    }
    @Test func aVoiceIsSetUpOnce() {
        var (s, v) = song()
        _ = s.keep(take: file("a"), on: v, offset: 0, start: 0, beats: 16, tempo: 120, open: "voc", block: "u")
        s.sections[1].parts["v"]!.clips[0].gain = 10
        s.sections[1].parts["v"]!.clips[0].tuning.on = true
        s.sections[1].parts["v"]!.clips[0].tuning.strength = 0.6
        s.sections[1].parts["v"]!.clips[0].tuning.edits = [PitchEdit(time: 1, pitch: 60)]
        // In a pattern of its own, and on another voice made from this one: same level, same tuning, but no single notes pinned.
        s.sections.append(Section(id: "two", name: "Vocals 2", bars: 8))
        let k = s.keep(take: file("b"), on: v, offset: 0, start: 32, beats: 16, tempo: 120, open: "two")
        let c = s.section(k.section)!.parts["v"]!.clips[0]
        #expect(k.section == "two" && c.gain == 10 && c.tuning.on && c.tuning.strength == 0.6 && c.tuning.edits.isEmpty)
        let w = s.voice(like: s.track("v"))
        s.tracks.append(w)
        let q = s.keep(take: file("c"), on: w, offset: 0, start: 32, beats: 8, tempo: 120, open: "two")
        let d = s.section(q.section)!.parts[w.id]!.clips[0]
        #expect(d.gain == 10 && d.tuning.on)
        // The newest one counts.
        s.sections[2].parts[w.id]!.clips[0].gain = 3
        let e = s.voice(like: w)
        #expect(e.takes?.gain == 3 && s.takeStyle(of: "v")?.gain == 10)
    }
    @Test func aDeletedTakeLeavesItsSetup() {
        var (s, v) = song()
        let k = s.keep(take: file("a"), on: v, offset: 0, start: 0, beats: 16, tempo: 120, open: "voc", block: "u")
        let i = s.sectionIndex(k.section)!
        s.sections[i].parts["v"]!.clips[0].gain = -5.5
        s.sections[i].parts["v"]!.clips[0].tuning = PitchCorrection()
        s.sections[i].parts["v"]!.clips[0].tuning.on = true
        s.sections[i].parts["v"]!.clips[0].tuning.strength = 0.9
        s.sections[i].parts["v"]!.clips[0].tuning.edits = [PitchEdit(time: 1, pitch: 47)]
        // Changing it while it's there writes nothing down: the recording itself is what the next one follows.
        var same = s
        same.keepSetups(from: s)
        #expect(same == s)
        let old = s
        s.sections[i].parts["v"]!.clips = []
        #expect(s.takeStyle(of: "v") == nil)
        s.keepSetups(from: old)
        let q = s.keep(take: file("b"), on: s.track("v")!, offset: 0, start: 16, beats: 16, tempo: 120, open: "voc", block: "u")
        let c = s.section(q.section)!.parts["v"]!.clips[0]
        #expect(c.gain == -5.5 && c.tuning.on && c.tuning.strength == 0.9 && c.tuning.edits.isEmpty)
    }
    @Test func twoTakesCanPlayTogether() {
        var (s, v) = song()
        _ = s.keep(take: file("a"), on: v, offset: 0, start: 0, beats: 40, tempo: 120, open: "voc", block: "u")
        let was = s.section("voc")!.parts["v"]!.clips[0].comp
        let k = s.keep(take: file("b"), on: v, offset: 1, start: 24, beats: 24, tempo: 120, open: "voc", block: "u")
        var c = s.section("voc")!.parts["v"]!.clips[0]
        let id = c.takes[1].id
        #expect(c.compRegions.count == 2 && c.length == 48)
        var q = s
        let n = q.layer(take: id, of: k.clip, on: "v", in: "voc", was: was, length: 40)
        c = q.section("voc")!.parts["v"]!.clips[0]
        let o = q.section("voc")!.parts[n ?? ""]?.clips.first
        #expect(
            n != nil && c.takes.count == 1 && c.length == 40 && c.compRegions.map(\.take.file) == ["a"]
                && q.tracks.map(\.name) == ["Drums", "Vocals", "Vocals 2"])
        #expect(o?.start == 24 && o?.length == 24 && o?.takes[0].offset == 1 && o?.compRegions.count == 1 && q.sections.count == 2)
        // Later on, without knowing what it covered: the takes that have something there fill the hole.
        _ = s.keep(take: file("c"), on: v, offset: 0, start: 8, beats: 8, tempo: 120, open: "voc", block: "u")
        c = s.section("voc")!.parts["v"]!.clips[0]
        let m = s.layer(take: c.takes[2].id, of: c.id, on: "v", in: "voc")
        c = s.section("voc")!.parts["v"]!.clips[0]
        #expect(
            m != nil && c.compRegions.map { [$0.start, $0.end] } == [[0, 24], [24, 48]] && c.compRegions.map(\.take.file) == ["a", "b"]
                && s.section("voc")!.parts[m!]!.clips[0].start == 8)
        #expect(s.layer(take: "nothing", of: c.id, on: "v", in: "voc") == nil)
    }
    @Test func aSeparatedTakeCanGoBack() {
        var (s, v) = song()
        _ = s.keep(take: file("a"), on: v, offset: 0, start: 0, beats: 40, tempo: 120, open: "voc", block: "u")
        let k = s.keep(take: file("b"), on: v, offset: 1, start: 24, beats: 24, tempo: 120, open: "voc", block: "u")
        let old = s.section("voc")!.parts["v"]!.clips[0].takes[0].id
        let w = s.layer(take: old, of: k.clip, on: "v", in: "voc")!
        let own = s.section("voc")!.parts[w]!.clips[0]
        let moved = s.join(clip: own.id, of: w, into: "v", in: "voc")
        let c = s.section("voc")!.parts["v"]!.clips[0]
        #expect(moved && s.track(w) == nil && c.takes.count == 2 && Set(c.takes.map(\.name)).count == 2)
        // Heard where it was on its own channel, the other take after it, each at the same place in its file.
        #expect(
            c.compRegions.map(\.take.file) == ["a", "b"] && abs(c.compRegions[0].end - own.length) < 1e-9
                && c.takes.first { $0.file == "a" }!.offset == 0)
        let none = s.join(clip: "nothing", of: "v", into: "v", in: "voc")
        #expect(!none)
    }
    @Test func noTwoTakesShareAName() {
        var (s, v) = song()
        var k = s.keep(take: file("a"), on: v, offset: 0, start: 0, beats: 16, tempo: 120, open: "voc", block: "u")
        for f in ["b", "c"] { k = s.keep(take: file(f), on: v, offset: 0, start: 0, beats: 16, tempo: 120, open: "voc", block: "u") }
        var c = s.section("voc")!.parts["v"]!.clips[0]
        _ = s.layer(take: c.takes[1].id, of: k.clip, on: "v", in: "voc")
        _ = s.keep(take: file("d"), on: v, offset: 0, start: 0, beats: 16, tempo: 120, open: "voc", block: "u")
        #expect(s.section("voc")!.parts["v"]!.clips[0].takes.map(\.name) == ["Take 1", "Take 3", "Take 4"])
        // A song already saved with two of one name is put right when it's opened.
        c.takes[1].name = "Take 3"
        c.numberTakes()  // they come out in order
        #expect(c.takes.map(\.name) == ["Take 1", "Take 3", "Take 4"])
    }
    @Test func aLongTakeMakesThePatternLonger() {
        var (s, v) = song(vocalBars: 4)
        _ = s.keep(take: file("a"), on: v, offset: 0, start: 0, beats: 62, tempo: 120, open: "voc", block: "u")
        #expect(s.section("voc")!.bars == 16 && s.placed.first { $0.use.id == "u" }!.length == 64)
    }
    @Test func anOpenPatternThatIsntPlacedIsPutWhereYouSang() {
        var (s, v) = song(placed: false)
        let k = s.keep(take: file("a"), on: v, offset: 0, start: 17, beats: 12, tempo: 120, open: "voc")
        #expect(k.section == "voc" && s.sections.count == 2)
        let p = s.placed.first { $0.use.section == "voc" }!
        #expect(p.start == 16 && p.use.row == 1 && s.section("voc")!.parts["v"]!.clips[0].start == 1)
    }
    @Test func neverMixesWithTheBeat() {
        // Singing while a pattern with music is open: that one repeats, so the voice gets its own, once. After that, retakes stack there.
        var (s, v) = song(placed: false)
        s.sections.removeLast()
        let a = s.keep(take: file("a"), on: v, offset: 0, start: 4, beats: 20, tempo: 120, open: "beat", block: "b")
        #expect(a.section != "beat" && s.sections.count == 2 && s.sections[1].name == "Vocals" && s.section("beat")!.parts["v"] == nil)
        for i in 0..<5 {
            let k = s.keep(take: file("r\(i)"), on: v, offset: 0, start: Double(i * 4), beats: 12, tempo: 120, open: "beat", block: "b")
            #expect(k.section == a.section)
        }
        #expect(s.sections.count == 2 && s.section(a.section)!.parts["v"]!.clips[0].takes.count == 6)
        // Somewhere else entirely is something else.
        s.arrangement[0].span = 400
        _ = s.keep(take: file("z"), on: v, offset: 0, start: 200, beats: 12, tempo: 120, open: "beat", block: "b")
        #expect(s.sections.count == 3 && s.sections[2].name == "Vocals 2")
    }
    @Test func aSilentTakeIsKeptButDoesntReplaceAnything() {
        var (s, v) = song()
        _ = s.keep(take: file("a"), on: v, offset: 0, start: 0, beats: 32, tempo: 120, open: "voc", block: "u")
        let k = s.keep(take: file("b"), on: v, offset: 0, start: 0, beats: 32, tempo: 120, open: "voc", block: "u", use: false)
        let c = s.section("voc")!.parts["v"]!.clips[0]
        #expect(k.take == 2 && c.takes.count == 2 && c.compRegions.map(\.take.file) == ["a"])
        // Several rounds of a loop share one file.
        _ = s.keep(take: file("c"), on: v, offset: 0, start: 8, beats: 8, tempo: 120, open: "voc", block: "u")
        _ = s.keep(take: file("c"), on: v, offset: 4, start: 8, beats: 8, tempo: 120, open: "voc", block: "u")
        #expect(s.files.filter { $0.id == "c" }.count == 1 && s.section("voc")!.parts["v"]!.clips[0].takes.count == 4)
    }
    @Test func correctingTheTempoMovesEverythingCountedInBeats() {
        var c = AudioClip(
            name: "V", start: 4, length: 16,
            takes: [Take(name: "Take 1", file: "a", offset: 0), Take(name: "Take 2", file: "b", offset: 0)], tempo: 120, stretch: .voice)
        c.comp = [CompSpan(start: 0, take: c.takes[0].id), CompSpan(start: 8, take: c.takes[1].id)]
        var h = Harmonies([HarmonyVoice(steps: 2)])
        h.only = [.init(4, 8)]
        c.harmonies = h
        c.madeAt(60)
        #expect(c.start == 4 && c.length == 8 && c.comp[1].start == 4 && c.harmonies?.only == [.init(2, 4)] && c.tempo == 60)
    }
    @Test func roundsNeverPushOutWhatWasSungBefore() {
        func round(_ f: String, _ n: Int = 1, beats: Double, tempo: Double = 120) -> AudioClip {
            AudioClip(
                name: "Vocals", start: 0, length: beats,
                takes: (0..<n).map { Take(name: "Take \($0 + 1)", file: f, offset: Double($0) * beats / 2) }, tempo: tempo, stretch: .voice)
        }
        var p = Part()
        p.keep(rounds: round("a", beats: 16), length: 16)
        #expect(p.clips.count == 1 && p.clips[0].takes.map(\.name) == ["Take 1"])
        // The pattern got twice as long, then shorter than at first. Every take stays, and the newest is heard as far as the pattern goes.
        p.keep(rounds: round("b", 2, beats: 32), length: 32)
        #expect(
            p.clips.count == 1 && p.clips[0].length == 32 && p.clips[0].takes.map(\.name) == ["Take 1", "Take 2", "Take 3"]
                && p.clips[0].compRegions.map(\.take.name) == ["Take 3"])
        p.keep(rounds: round("c", beats: 8), length: 8)
        #expect(p.clips[0].length == 32 && p.clips[0].compRegions.map(\.take.file) == ["c", "b"] && p.clips[0].compRegions[1].start == 8)
        // One that began later in the pattern is still where it was sung.
        var q = Part()
        var late = round("a", beats: 8)
        late.start = 8
        q.clips = [late]
        let was = late.takes[0].offset
        q.keep(rounds: round("b", beats: 16), length: 16)
        #expect(
            q.clips.count == 1 && q.clips[0].start == 0 && q.clips[0].length == 16 && q.clips[0].takes.count == 2
                && q.clips[0].takes[0].offset == was - 4 && q.clips[0].heard.map(\.take.file) == ["b"])
        // A loop from a file isn't a take and plays on. What was sung at another tempo is kept, but quiet.
        var r = Part()
        let loop = AudioClip(name: "Loop", start: 0, length: 16, takes: [Take(name: "Loop", file: "l", offset: 0)], tempo: 120)
        r.clips = [loop, round("a", beats: 16, tempo: 90)]
        r.keep(rounds: round("b", beats: 16), length: 16)
        #expect(r.clips.count == 3 && r.clips.flatMap(\.heard).map(\.take.file) == ["l", "b"])
        // Two recordings lying side by side become takes of one, each at its own place.
        var u = Part()
        var two = round("b", beats: 8)
        two.start = 8
        two.takes[0].name = "Take 1"
        two.takes[0].offset = 1
        u.clips = [round("a", beats: 8), two]
        u.keep(rounds: round("c", beats: 16), length: 16)
        #expect(
            u.clips.count == 1 && u.clips[0].takes.map(\.name) == ["Take 1", "Take 2", "Take 3"] && u.clips[0].takes[1].offset == -3
                && u.clips[0].reach(of: u.clips[0].takes[1]) == 8...16)
    }
    @Test func singingIntoATrimmedBlockLandsWhereItWasSung() {
        // The voice pattern's first four bars are cut off in the playlist.
        var (s, v) = song()
        _ = s.keep(take: file("a"), on: v, offset: 0, start: 0, beats: 48, tempo: 120, open: "voc", block: "u")
        s.pullFront(of: "u", to: 16)
        func clip() -> Double { s.section("voc")!.parts["v"]!.clips[0].start + s.placed.first { $0.use.id == "u" }!.origin }
        #expect(s.placed.first { $0.use.id == "u" }!.start == 16 && clip() == 0)
        _ = s.keep(take: file("b"), on: v, offset: 0, start: 24, beats: 8, tempo: 120, open: "voc", block: "u")
        var c = s.section("voc")!.parts["v"]!.clips[0]
        #expect(
            c.compRegions[1].take.file == "b" && c.compRegions[1].start + clip() == 24 && s.placed.first { $0.use.id == "u" }!.start == 16)
        // Sung in the part that was cut off: that much of it comes back.
        _ = s.keep(take: file("d"), on: v, offset: 0, start: 8, beats: 8, tempo: 120, open: "voc", block: "u")
        c = s.section("voc")!.parts["v"]!.clips[0]
        #expect(s.placed.first { $0.use.id == "u" }!.start == 8 && clip() == 0 && s.placed.first { $0.use.id == "u" }!.end == 64)
    }
    @Test func linesKnowWhenTheyreSung() {
        let old = "[Chorus]\n▸ bar 17 · 0:29\nfirst line (echo)\n▸ bar 19, beat 3 · 0:34\nsecond line\nno place"
        let c = Lyrics.cues(old, BarLines(bar: 4))
        #expect(c == [.init(line: 2, beat: 64), .init(line: 4, beat: 74)])
        let new = Lyrics.setting([5: 80.5], in: old, BarLines(bar: 4))
        #expect(new == "[Chorus]\n▸17.1 first line (echo)\n▸19.3 second line\n▸21.1.5 no place")
        #expect(Lyrics.cues(new, BarLines(bar: 4)).map(\.beat) == [64, 74, 80.5])
        #expect(
            Lyrics.setting([1: Double?.none, 2: Double?.none, 3: Double?.none], in: new, BarLines(bar: 4))
                == "[Chorus]\nfirst line (echo)\nsecond line\nno place")
        #expect(
            Lyrics.syllables("▸17.3 walking home") == 3 && Lyrics.words("▸17.3 walking home") == "walking home"
                && Lyrics.words("21 questions") == "21 questions")
        #expect(Lyrics.rhymes(["▸1.1 at night", "▸ bar 3", "feeling light"]).map { $0 != nil } == [true, false, true])
    }
    /// A softened S named no take, and stayed behind when its take was moved.
    @Test func editsWithoutATakeGoAlong() {
        var c = AudioClip(
            name: "v", start: 0, length: 16,
            takes: [Take(id: "a", name: "Take 1", file: "f", offset: 1), Take(id: "b", name: "Take 2", file: "g", offset: 1)], tempo: 120, stretch: .voice)
        c.comp = [CompSpan(start: 0, take: "a"), CompSpan(start: 8, take: "b")]
        c.soften(-6, above: 4200, from: 2, to: 2.1, take: nil)
        c.level(-3, from: 5, to: 5.5, take: nil)
        c.nudge("a", by: -0.045)
        let l = c.levels ?? []
        #expect(abs(l.first { $0.soften != nil }!.from - 1.955) < 1e-9)
        #expect(l.first { $0.soften == nil }!.from == 5)
    }
}
