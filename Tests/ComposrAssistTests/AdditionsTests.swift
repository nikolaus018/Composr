import ComposrCore
import Foundation
import Testing

@testable import ComposrAssist

@Suite struct AdditionsTests {
    static func beat(_ bars: Int = 8, _ sounds: [(String, String)] = [("Lead", "Dark Pluck"), ("Bass", "808 Sub")]) throws -> Song {
        var s = Song(name: "Test")
        s.tracked = true
        try Changes.apply(sounds.flatMap { n, p -> [JSON] in write(n, p, bars) }, to: &s, Focus())
        return s
    }
    static func write(_ n: String, _ p: String, _ bars: Int = 8) -> [JSON] {
        [
            ["op": "add_track", "name": .string(n), "sound": .string(p)],
            ["op": "notes", "track": .string(n), "bar": 1, "bars": .number(Double(bars)), "notes": "1:1 C3 1, 1:3 Eb3 1"],
        ]
    }
    static func after(_ s: Song, _ ops: [JSON]) throws -> Song {
        var n = s
        try Changes.apply(ops, to: &n, Focus())
        return n
    }
    @Test func onlyWhatIsNewCounts() throws {
        let s = try Self.beat()
        let more = try Self.after(s, Self.write("Keys", "Grand Piano"))
        #expect(Additions.find(from: s, to: more).map(\.name) == ["Keys (Grand Piano)"])
        // A copy for width, a mix, and a track to sing on aren't new ideas.
        let same = try Self.after(
            s,
            Self.write("Lead R", "Dark Pluck") + [
                ["op": "edit_track", "track": "Lead", "volume": -9], ["op": "effect", "track": "Lead", "effect": "EQ"],
                ["op": "effect", "track": "Lead", "effect": "Compressor"], ["op": "add_track", "name": "Vocals", "kind": "voice"],
            ])
        #expect(Additions.find(from: s, to: same).isEmpty, "\(Additions.find(from: s, to: same))")
        let tape = try Self.after(
            s, [["op": "effect", "track": "Lead", "effect": "Lo-fi tape"], ["op": "effect", "track": "Bass", "effect": "Lo-fi tape"]])
        let two = Additions.find(from: s, to: tape)
        #expect(two.count == 2 && Additions.ideas(two, tape) == ["Lo-fi tape"])
    }
    /// Somebody who turns the tuning down by hand has said what they think of it.
    @Test func tuningChangedByHandIsTold() throws {
        var s = Song(name: "t")
        s.tracked = true
        s.files = [AudioFile(id: "f", name: "f", seconds: 4, channels: 1)]
        s.tracks = [Track(id: "v", name: "Lead", kind: .audio), Track(id: Song.masterID, name: "Master", kind: .master)]
        let u = s.newRecording(
            AudioClip(name: "Take", start: 0, length: 8, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120, stretch: .voice),
            on: "v", at: 0,
            name: "Take")
        var b = s
        b.change(clipIn: u) { $0.tuning.on = true }
        #expect(HandEdits.text(from: s, to: b) == ["changed the pitch correction of Lead"])
        b = s
        b.change(clipIn: u) { $0.repair = VoiceRepair(sibilance: 0.5) }
        #expect(HandEdits.text(from: s, to: b) == ["changed the repairs of Lead"])
    }
    /// What people really wrote when they wanted a song as it is, and what they wrote when they didn't.
    @Test func copiesAreRecognised() {
        for t in [
            "actually try to 1:1 it", "make a new song where you clone ghost girl by lilpeep", "this isnt 1:1 can you try harder",
            "kannst du das nachbauen", "remake this beat", "note for note bitte",
        ] {
            #expect(Additions.copies(t), "\(t)")
        }
        for t in [
            "make this beat more raf camora", "copy my vocals to finish the hook", "make a beat like gucci tom ford", "duplicate the track",
            "its at 11:15", "start it at 1:1 please", "vocals from 1:1 to 9:1", "kopier die vocals",
        ] {
            #expect(!Additions.copies(t), "\(t)")
        }
    }
    /// Nine places counted from the start of their region once took nine rounds. Now they're understood, and other mistakes are told all at once.
    @Test func placesAndMistakesTakeOneRound() throws {
        var s = Song(name: "t", tempo: 120, key: Key(9, .minor))
        s.tracked = true
        s.tracks = [
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano")),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        _ = s.newRegion(on: "k", at: 32, length: 16)
        let said = try Changes.apply(
            [["op": "notes", "track": "Keys", "bar": 9, "notes": "1:1 A3 1, 2:3 C4 1, 4:4 E4 1"]], to: &s, Focus())
        let r = s.regions(on: "k")
        #expect(r.count == 1 && s.written(in: r[0]).map { $0.time } == [32, 38, 47], "\(s.written(in: r[0]).map { $0.time }) \(said)")
        // Counted from the song they mean what they say.
        _ = try Changes.apply([["op": "notes", "track": "Keys", "bar": 9, "notes": "10:1 A3 1"]], to: &s, Focus())
        #expect(s.written(in: s.regions(on: "k")[0]).map { $0.time } == [36])
        let before = s
        do {
            _ = try Changes.apply(
                [
                    ["op": "notes", "track": "Keys", "bar": 9, "notes": "30:1 A3 1"], ["op": "edit_track", "track": "Keys", "volume": -5],
                    ["op": "edit_track", "track": "Nobody", "volume": -5],
                ], to: &s, Focus())
            Issue.record("both are wrong")
        } catch let e as AssistError {
            #expect(e.at == 0 && e.more == [2] && e.message.contains("2 changes") && e.message.contains("Nobody"), "\(e.message) \(e.more)")
        }
        #expect(s == before)
    }
    /// "Without effects" once took the last voice's tuning along, and a new microphone sounded robotic.
    @Test func aDryVoiceHasNothingOnIt() throws {
        var s = try Self.after(try Self.beat(), [["op": "add_track", "name": "N", "kind": "voice"]])
        let i = s.tracks.firstIndex { $0.name == "N" }!
        var c = AudioClip(name: "v", start: 0, length: 4, takes: [], tempo: 120, stretch: .voice)
        c.gain = 12
        c.useFeel = true
        c.tuning.on = true
        s.tracks[i].takes = TakeStyle(c)
        let like = try Self.after(s, [["op": "add_track", "name": "Same", "kind": "voice"]])
        #expect(like.tracks.first { $0.name == "Same" }?.takes?.tuning.on == true)
        let dry = try Self.after(s, [["op": "add_track", "name": "Mic", "kind": "voice", "dry": true]]).tracks.first { $0.name == "Mic" }
        #expect(dry != nil && dry?.takes == nil && dry?.effects.isEmpty == true && dry?.sends.isEmpty == true && dry?.volume == 0)
    }
    @Test func somethingNewNeedsTheirWords() throws {
        let s = try Self.beat()
        let more = try Self.after(s, Self.write("Keys", "Grand Piano"))
        let said = "the lead is extremely weak and sloppy, idk you\u{2019}re the Producer"
        #expect(Additions.unasked(from: s, to: more, quotes: [], said: said)?.contains("Keys (Grand Piano)") == true)
        #expect(Additions.unasked(from: s, to: more, quotes: ["add some keys"], said: said) != nil, "words nobody said")
        #expect(
            Additions.unasked(
                from: s, to: more, quotes: ["you're the producer"], said: said.replacingOccurrences(of: "\u{2019}", with: "'")) == nil)
        // One quote covers one thing, and saying it twice doesn't make two.
        let both = try Self.after(more, [["op": "effect", "track": "Lead", "effect": "Lo-fi tape"]])
        #expect(Additions.unasked(from: s, to: both, quotes: ["the producer", "The producer"], said: said) != nil)
        // One out, one in is a swap.
        let swap = try Self.after(more, [["op": "delete_track", "track": "Lead"]])
        #expect(Additions.unasked(from: s, to: swap, quotes: [], said: said) == nil)
        #expect(
            Additions.unasked(
                from: s, to: try Self.after(s, [["op": "edit_track", "track": "Lead", "volume": -12]]), quotes: [], said: said) == nil)
    }
    @Test func aNewBeatStartsSmall() throws {
        #expect(Additions.tooMuch(try Self.beat(), quotes: [], said: "make a beat like pashanim") == nil)
        let long = try Self.beat(48)
        #expect(Additions.tooMuch(long, quotes: [], said: "make a beat like pashanim")?.contains("48 bars") == true)
        #expect(Additions.tooMuch(long, quotes: ["an entire song"], said: "make an entire song in this style") == nil)
        let full = try Self.beat(
            8,
            [("A", "Dark Pluck"), ("B", "808 Sub"), ("C", "Grand Piano"), ("D", "Night Pad"), ("E", "Nylon Guitar"), ("F", "Analog Pluck")])
        #expect(Additions.tooMuch(full, quotes: [], said: "make a beat like pashanim") != nil)
    }
    @Test func aBeatMayBeAsLongAsTheVoiceItsMadeFor() throws {
        func sung(over s: Song, bars: Double) -> Song {
            var s = s
            let v = Track(name: "Voice", kind: .audio)
            s.tracks.insert(v, at: 0)
            let beats = bars * s.barLength
            let c = AudioClip(
                name: "v", start: 0, length: beats, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: s.tempo, stretch: .voice)
            _ = s.newRecording(c, on: v.id, at: 0, name: "Voice")
            return s
        }
        let words = "can i rap lyrics and you build a beat around that"
        #expect(Additions.tooMuch(sung(over: try Self.beat(), bars: 9.1), quotes: [], said: words) == nil, "the voice is no beat")
        #expect(Additions.tooMuch(sung(over: try Self.beat(12), bars: 9.1), quotes: [], said: words) == nil)
        #expect(Additions.tooMuch(sung(over: try Self.beat(48), bars: 9.1), quotes: [], said: words)?.contains("48 bars") == true)
    }
    @Test func theSwitchTurnsOneThingOff() throws {
        let s = try Self.beat()
        var more = try Self.after(s, Self.write("Keys", "Grand Piano") + [["op": "effect", "track": "Lead", "effect": "Lo-fi tape"]])
        let new = Additions.find(from: s, to: more)
        #expect(new.count == 2 && new.allSatisfy { $0.plays(in: more) == true })
        let was = more
        for x in new { x.turn(false, in: &more) }
        #expect(new.allSatisfy { $0.plays(in: more) == false } && more.tracks.filter(\.mute).map(\.name) == ["Keys"])
        #expect(HandEdits.text(from: was, to: more).sorted() == ["muted Keys", "switched Lo-fi tape on Lead off"])
        for x in new { x.turn(true, in: &more) }
        #expect(more == was)
        let gone = try Self.after(more, [["op": "delete_track", "track": "Keys"]])
        #expect(new.first { $0.effect == nil }?.plays(in: gone) == nil)
    }
    @Test func changesByHandAreTold() throws {
        let s = try Self.beat()
        #expect(HandEdits.text(from: s, to: s).isEmpty)
        let t = try Self.after(
            s,
            [
                ["op": "edit_track", "track": "Lead", "volume": -20], ["op": "delete_track", "track": "Bass"],
                ["op": "notes", "track": "Lead", "bar": 1, "notes": "1:1 G3 2"], ["op": "song", "tempo": 99],
            ])
        let l = HandEdits.text(from: s, to: t).joined(separator: "; ")
        #expect(
            l.contains("deleted the track Bass (808 Sub)") && l.contains("turned Lead down") && l.contains("changed what plays on Lead")
                && l.contains("99 bpm"), "\(l)")
    }
}
