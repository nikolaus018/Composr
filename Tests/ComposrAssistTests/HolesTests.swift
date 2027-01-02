import ComposrCore
@testable import ComposrEngine
import Foundation
import Testing

@testable import ComposrAssist

/// What went wrong with one song on 2 January 2027: a loop that's silent nearly half the time carried it, and nothing in Composr said so.
@Suite struct HolesTests {
    /// Strikes that ring for a beat, at the given beats, at 120 bpm.
    static func strikes(_ at: [Double], beats: Int) -> [Float] {
        var x = [Float](repeating: 0, count: beats * 24000)
        for b in at {
            let a = Int(b * 24000)
            for i in a..<min(x.count, a + 36000) { x[i] += Float(sin(Double(i - a) * 440 * 2 * .pi / 48000) * exp(-Double(i - a) / 9000) * 0.5) }
        }
        return x
    }
    /// 32 bars: drums all through, and a recorded loop of 8 bars four times.
    static func song(_ loop: [Float], store: AudioStore, times: Int = 4) throws -> Song {
        var s = Song(name: "t", tempo: 120, key: Key(9, .minor))
        s.tracked = true
        store.insert("f", [loop, loop])
        s.files = [AudioFile(id: "f", name: "Loop", seconds: 16, channels: 2)]
        s.tracks = [Track(id: "g", name: "Guitar", kind: .audio), Track(id: Song.masterID, name: "Master", kind: .master)]
        for k in 0..<times {
            _ = s.newRecording(
                AudioClip(name: "Loop", start: 0, length: 32, takes: [Take(name: "Loop", file: "f", offset: 0)], tempo: 120, stretch: .instrument),
                on: "g", at: Double(k * 32), name: "Loop")
        }
        try Changes.apply(
            [
                ["op": "add_track", "name": "Drums", "sound": "Trap Kit"],
                ["op": "drums", "track": "Drums", "bar": 1, "bars": .number(Double(times * 8)), "lines": ["Kick": "X... .... X... ....", "Snare": ".... X... .... X..."]],
            ], to: &s, Focus())
        return s
    }
    @Test func silentBarsAreFound() {
        let x = Self.strikes([0, 14, 16], beats: 32)
        let q = Gaps.quiet([x], each: 2, count: 8)
        #expect(q == [false, true, true, false, false, true, true, true], "\(q)")
        #expect(Gaps.told([3, 6, 7, 8]) == "3, 6–8")
        #expect(Gaps.quiet([[Float](repeating: 0, count: 48000)], each: 0.25, count: 4) == [true, true, true, true])
        let full = Self.strikes((0..<32).map(Double.init), beats: 32)
        #expect(!Gaps.quiet([full], each: 2, count: 8).contains(true))
    }
    @Test func listeningTellsOfHoles() throws {
        let st = AudioStore()
        let bad = try Self.song(Self.strikes([0, 14, 16], beats: 32), store: st)
        let a = Ear.listen(bad, store: st, scope: .song, title: "it")
        #expect(a.contains("Guitar can't be heard in") && a.contains("nothing carries a tune"), "\(a)")
        #expect(ReleaseCheck.run(bad, store: st).contains { $0.title.hasPrefix("Guitar is silent in") })
        let st2 = AudioStore()
        let good = try Self.song(Self.strikes((0..<32).map(Double.init), beats: 32), store: st2)
        let b = Ear.listen(good, store: st2, scope: .song, title: "it")
        #expect(!b.contains("can't be heard") && !b.contains("nothing carries"), "\(b)")
        #expect(b.contains("Guitar plays the same 8 bars 4 times") == false, "four rounds are ordinary: \(b)")
    }
    @Test func copiedPartsAreNamed() throws {
        let st = AudioStore()
        var s = try Self.song(Self.strikes((0..<32).map(Double.init), beats: 32), store: st)
        s.markers = ["Intro", "Hook 1", "Verse", "Hook 2"].enumerated().map { Marker(name: $1, at: Double($0 * 32), length: 32) }
        #expect(Sameness.copies(s).first?.contains("Intro, Hook 1, Verse and Hook 2") == true)
        try Changes.apply([["op": "hits", "track": "Drums", "bar": 1, "drum": "Snare", "hits": "10:2.5 v90", "mode": "add"]], to: &s, Focus())
        #expect(Sameness.copies(s).first?.contains("Intro, Verse and Hook 2") == true || Sameness.copies(s).isEmpty, "\(Sameness.copies(s))")
    }
    /// Moving a piano down three semitones turned pitch correction on, which bends its chords.
    @Test func transposingDoesNotCorrect() throws {
        let st = AudioStore()
        var s = try Self.song(Self.strikes([0], beats: 32), store: st, times: 1)
        func tuning() -> PitchCorrection { s.sections.compactMap { $0.parts["g"]?.clips.first }.first!.tuning }
        let said = try Changes.apply([["op": "recording", "track": "Guitar", "bar": 1, "stretch": "tape", "tune": ["transpose": -3]]], to: &s, Focus(), store: st)
        #expect(!tuning().on && tuning().transpose == -3 && said.joined().contains("3 semitones down"), "\(said)")
        try Changes.apply([["op": "recording", "track": "Guitar", "bar": 1, "tune": ["amount": 70]]], to: &s, Focus(), store: st)
        #expect(tuning().on && tuning().strength == 0.7)
        try Changes.apply([["op": "recording", "track": "Guitar", "bar": 1, "tune": ["transpose": 0]]], to: &s, Focus(), store: st)
        #expect(tuning().on, "what was on stays on")
    }
    @Test func grooveGoesThroughTheWholeTrack() throws {
        let st = AudioStore()
        var s = try Self.song(Self.strikes([0], beats: 32), store: st)
        try Changes.apply([["op": "add_track", "name": "Keys", "sound": "Grand Piano"]], to: &s, Focus())
        for b in [1, 9, 17] {
            try Changes.apply([["op": "notes", "track": "Keys", "bar": .number(Double(b)), "bars": 4, "notes": .string("\(b):1 C4 1, \(b):3 E4 1")]], to: &s, Focus())
        }
        try Changes.apply([["op": "groove", "track": "Keys", "bar": "all", "humanize": 9]], to: &s, Focus())
        let k = s.tracks.first { $0.name == "Keys" }!.id
        let feels = s.regions(on: k).compactMap { s.section($0.use.section)?.parts[k]?.feel }
        #expect(feels.count == 3 && feels.allSatisfy { s.feel($0)?.human == 9 }, "\(feels.map { s.feel($0)?.human ?? -1 })")
    }
    /// A guitar song has its guitar level with the drums. A second and third part don't push it down.
    @Test func theStarStaysInFront() throws {
        var s = Song(name: "t", tempo: 90, key: Key(9, .minor))
        s.tracked = true
        func put(_ n: String, _ p: String, _ notes: String, _ bars: Int = 8) throws {
            try Changes.apply(
                [["op": "add_track", "name": .string(n), "sound": .string(p)], ["op": "notes", "track": .string(n), "bar": 1, "bars": .number(Double(bars)), "notes": .string(notes)]],
                to: &s, Focus())
        }
        try Changes.apply([["op": "add_track", "name": "Drums", "sound": "Trap Kit"], ["op": "drums", "track": "Drums", "bar": 1, "bars": 8, "lines": ["Kick": "X... .... X... ....", "Snare": ".... X... .... X..."]]], to: &s, Focus())
        try put("Guitar", "Clean Electric", (1...8).map { "\($0):1 A2 2, \($0):1.5 C4 1, \($0):2.5 E4 1, \($0):3.5 C4 1" }.joined(separator: ", "))
        func gap(_ like: Target? = nil) -> Double {
            let v = Balancer.levels(s, store: AudioStore(), like: like)
            var t = s
            for (k, x) in v { t.tracks[t.trackIndex(k)!].volume = x }
            func loud(_ n: String) -> Double {
                Exporter.measure(Exporter.render(t, store: AudioStore(), scope: .song, stem: t.tracks.first { $0.name == n }!.id, tail: 0)).integrated
            }
            return loud("Guitar") - loud("Drums")
        }
        let alone = gap()
        #expect((-4.5...0).contains(alone), "\(alone)")
        try put("Strings", "Soft Strings", "1:1 [A3 C4 E4] 16, 5:1 [F3 A3 C4] 16")
        try put("Lead", "Lead Guitar", "5:1 E5 4, 6:1 C5 4", 8)
        let more = gap()
        #expect(alone - more < 2.6, "alone \(alone), with two more \(more)")
        let dance = Target(name: "x", loud: -9, bands: [0, 0, 0, 0, 0], width: 0.2, drums: -4, bass: -5, tunes: -13)
        #expect(gap(dance) < more - 3, "a song that's heard decides")
    }
    /// The pattern behind "this sounds like a medieval video game", and the riff that replaced it.
    @Test func musicBoxesAreNamed() {
        func line(_ bars: Int, _ one: [(Double, Int)]) -> [GridNote] {
            (0..<bars).flatMap { b in one.map { GridNote(lane: "", time: Double(b) * 4 + $0.0, pitch: $0.1, velocity: 0.7, length: 0.5) } }
        }
        let castle = line(4, [(0, 50), (0.5, 57), (1, 62), (1.5, 65), (2, 69), (2.5, 65), (3, 62), (3.5, 57)])
        #expect(Habits.climbs(castle, bars: 4, bar: 4) != nil)
        let riff = line(4, [(0, 46), (0.5, 53), (0.75, 60), (1.25, 62), (1.75, 60), (2, 53), (2.5, 62), (3, 60), (3.5, 57)])
        #expect(Habits.climbs(riff, bars: 4, bar: 4) == nil)
        // Star Shopping's figure is even, but one note rings through it.
        let drone = line(4, [(0, 55), (0.5, 66), (1, 55), (1.5, 66), (2, 59), (2.5, 66), (3, 55), (3.5, 66)])
        #expect(Habits.climbs(drone, bars: 4, bar: 4) == nil)
        let scale = line(4, [(0, 60), (0.5, 62), (1, 64), (1.5, 65), (2, 67), (2.5, 69), (3, 71), (3.5, 72)])
        #expect(Habits.climbs(scale, bars: 4, bar: 4) == nil)
    }
    /// What people really wrote, and what they meant by it.
    @Test func aSongIsNotEightBars() {
        for t in [
            "make a new song, inspire yourself from lilpeep, tlow, ufo361, juicewrld, title: Self-Fulfilling Prophecy", "make an entier song, an entire song thats good",
            "maek an acutally good full song also listen to bad and boujee", "mach mir einen neuen song", "write me a sad song", "i want a full track",
        ] { #expect(Additions.wantsSong(t), "\(t)") }
        for t in [
            "Can you make a beat very similar to leider nicht sagen von capre", "make a beat like this song", "ok now add a vocal track with correct effects", "make me a vocal track now",
            "fix timing of the song", "why does this song sound bad", "make a beat from a song by RAF Camora", "you gotta make this song better",
        ] { #expect(!Additions.wantsSong(t), "\(t)") }
    }
    @Test func aDoubleIsNotASecondBusyPart() throws {
        var s = Song(name: "t", tempo: 90, key: Key(9, .minor))
        s.tracked = true
        let riff = (1...4).map { b in (0..<8).map { "\(b):\(Double($0) / 2 + 1) \($0 % 2 == 0 ? "A2" : "E4") 0.5 v\(70 + $0 * 4)" }.joined(separator: ", ") }.joined(separator: ", ")
        func part(_ n: String, _ p: String, _ notes: String) -> [JSON] {
            [["op": "add_track", "name": .string(n), "sound": .string(p)], ["op": "notes", "track": .string(n), "bar": 1, "bars": 4, "notes": .string(notes)]]
        }
        let two = part("Guitar", "Clean Electric", riff) + part("Guitar right", "Clean Electric", riff)
        let old = s
        try Changes.apply(two, to: &s, Focus())
        #expect(!Critic.review(two, from: old, to: s).minor.contains { $0.contains("both busy") })
        let other = part("Keys", "Grand Piano", riff)
        let was = s
        try Changes.apply(other, to: &s, Focus())
        #expect(Critic.review(two + other, from: old, to: s).minor.contains { $0.contains("both busy") }, "\(was.tracks.count)")
    }
    /// "ok fix the vocals" ended with one EQ band turned by hand.
    @Test func anUntreatedVoiceIsNamed() {
        var t = Track(name: "Vocals", kind: .audio, effects: Song.vocalChain)
        #expect(Ear.untreated(t))
        t.effects.append(EffectSlot("drive"))
        #expect(!Ear.untreated(t))
        t.effects = []
        #expect(Ear.untreated(t))
    }
    /// The effects lifted every S by 4 dB, and the control that was turned twice never touched that.
    @Test func whereAnSGetsLoudIsTold() {
        func l(_ heard: Float) -> [Hurts.Stage] {
            [("as sung", -9.7), ("mended", -9.6), ("as heard", heard)].map { Hurts.Stage(name: $0.0, count: 600, middle: Float($0.1), most: -5, top: -11, low: -20) }
        }
        #expect(Stinging.level("V", l(-5.8))?.contains("bring them up by 4 dB") == true)
        #expect(Stinging.level("V", l(-9.5))?.contains("De-esser") == false)
        #expect(Stinging.level("V", []) == nil)
    }
}
