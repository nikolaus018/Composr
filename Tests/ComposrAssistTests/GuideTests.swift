import ComposrCore
import ComposrEngine
import Foundation
import Testing

@testable import ComposrAssist

@Suite struct GuideOpTests {
    func song() -> Song {
        var s = Song(name: "x", tempo: 90, key: Key(4, .minor))
        s.tracked = true
        s.feels = FeelLibrary.all
        s.tracks = [
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano")), Track(id: "v", name: "Voice", kind: .audio),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        _ = try? Changes.apply([["op": "notes", "track": "Keys", "bar": 1, "bars": 4, "notes": "1:1 E3 4, 4:1 G3 4"]], to: &s, Focus())
        s.lyrics = "[Hook]\nwalking home\nall alone, my friend"
        return s
    }
    func said(_ o: [JSON], _ s: inout Song) -> String {
        do { return try Changes.apply(o, to: &s, Focus()).joined(separator: "\n") } catch { return "ERROR " + ((error as? AssistError)?.message ?? "\(error)") }
    }
    @Test func claudeWritesAMelodyForLines() {
        var s = song()
        let r = said([["op": "guide", "lines": ["2": "1:3 E3 0.5, 1:3.5 G3 0.5, 1:4 A3 1", "3": "2:3 A3 0.5, 2:3.5 G3 0.5, 2:4 E3 0.5, 2:4.5 E3 0.5, 3:1 D3 2"]]], &s)
        #expect(r.contains("New track Guide Melody: 2 lines from 1:3 to 3:3, D3 to A3"), "\(r)")
        let g = s.guide!
        #expect(s.melody(on: g.id).compactMap(\.lyric) == ["walk-", "ing", "home", "all", "a-", "lone,", "my", "friend"])
        #expect(s.lyrics == "[Hook]\n▸1.3 walking home\n▸2.3 all alone, my friend")
        // What's read can be written back.
        let look = Describe.regions(s, track: g, from: 0, to: 16)
        #expect(look.contains("1:3 E3 0.5 \"walk-\"") && look.contains("\"lone,\""), "\(look)")
        #expect(Describe.overview(s, Focus()).contains("guide melody to sing along to"))
        var t = s
        #expect(said([["op": "notes", "track": "Guide Melody", "bar": 1, "notes": "1:3 E3 0.5 \"walk-\", 1:3.5 G3 0.5 “ing”, 1:4 A3 1 \"home, now\" v90"]], &t).hasPrefix("Guide Melody"))
        #expect(t.melody(on: g.id).prefix(3).map(\.lyric) == ["walk-", "ing", "home, now"] && abs(t.melody(on: g.id)[2].velocity * 127 - 90) < 0.01, "\(t.melody(on: g.id))")
        // It's nothing Claude added to the song, and the critic has no say in it.
        #expect(Additions.find(from: song(), to: s).isEmpty)
        #expect(said([["op": "guide", "lines": ["2": ""]]], &s).contains("line 2 has no melody any more") && s.melody(on: g.id).count == 5)
    }
    @Test func whatCantBeSungIsSentBack() {
        var s = song()
        let was = s
        #expect(said([["op": "guide", "lines": ["2": "1:1 E3 1, 1:2 G3 1"]]], &s).contains("Line 2 has 3 syllables, walk-ing home, and only 2 notes"))
        #expect(said([["op": "guide", "lines": ["1": "1:1 E3 1"]]], &s).contains("Line 1 has no words to sing"))
        #expect(said([["op": "guide", "lines": ["2": "1:1 [E3 G3] 1, 1:2 G3 1, 1:3 G3 1"]]], &s).contains("one at a time"))
        #expect(said([["op": "guide", "lines": ["2": "1:1 E3 1 \"walk"]]], &s).contains("closing quote"))
        #expect(said([["op": "guide"]], &s).contains("one note for each syllable") && s == was)
        // Fewer notes are fine when the words are on them.
        #expect(said([["op": "guide", "lines": ["2": "1:1 E3 1 \"walkin'\", 1:2 G3 1 \"home\""]]], &s).contains("1 line"))
        #expect(said([["op": "guide", "lines": ["2": "1:1 E3 1, 1:2 G3 1, 1:3 G3 1, 1:4 D#3 1"]]], &s).contains("holds \"home\" over 2 notes; Eb") || said([["op": "guide", "lines": ["2": "1:1 E3 1, 1:2 G3 1, 1:3 G3 1, 1:4 D#3 1"]]], &s).contains("D# isn't in E minor"))
        #expect(said([["op": "guide", "track": "Keys", "lines": ["2": "1:1 E3 1"]]], &s).contains("part of the song, not a guide"))
    }
    @Test func everythingElseAPersonCanDoWithIt() {
        var s = song()
        #expect(said([["op": "add_track", "kind": "guide"]], &s).contains("New guide track Guide Melody"))
        #expect(said([["op": "guide", "put_words": true]], &s).contains("no notes there"))
        _ = said([["op": "notes", "track": "Guide Melody", "bar": 1, "bars": 2, "notes": "1:1 E3 1, 1:2 G3 1, 1:3 A3 1, 2:1 A3 1"]], &s)
        #expect(said([["op": "guide", "put_words": true]], &s).contains("sings line 2 to 3 now") && s.guide.map { s.melody(on: $0.id).compactMap(\.lyric).count } == 4)
        #expect(said([["op": "guide", "track": "Second Voice", "lines": ["2": "1:1 G3 1, 1:2 B3 1, 1:3 C4 1"]]], &s).contains("New track Second Voice") && s.guides.count == 2)
        #expect(said([["op": "edit_track", "track": "Second Voice", "mute": true]], &s).contains("muted"))
        #expect(said([["op": "edit_track", "track": "Keys", "guide": true]], &s).contains("left out of exports") && s.guides.count == 3)
        #expect(said([["op": "edit_track", "track": "Keys", "guide": false]], &s).contains("no guide any more") && s.guides.count == 2)
        #expect(said([["op": "edit_track", "track": "Voice", "guide": true]], &s).contains("Only an instrument"))
        for t in s.guides.map(\.name) { _ = said([["op": "delete_track", "track": .string(t)]], &s) }
        #expect(s.guides.isEmpty && s.regions(on: "k").count == 1)
    }
    @Test func nobodyElseHearsTheGuide() {
        var s = song()
        let st = AudioStore()
        let before = Exporter.render(s, store: st, tail: 0)
        _ = said([["op": "guide", "lines": ["2": "1:1 E4 1, 1:2 G4 1, 6:1 A4 4"]]], &s)
        #expect(Exporter.render(s, store: st, tail: 0) == before)
        #expect(Exporter.measure(Exporter.render(s, store: st, stem: s.guide!.id, tail: 0)).integrated > -40)
        #expect(!Ear.listen(s, store: st, scope: .song, title: "x").contains("Guide"))
        #expect(Balancer.levels(s, store: st)[s.guide!.id] == nil)
    }
    @Test func aCopiedTrackHasRegionsOfItsOwn() throws {
        var s = song()
        _ = said([["op": "duplicate_track", "track": "Keys", "name": "Keys B"]], &s)
        let b = try s.find(track: "Keys B", Focus()).id
        #expect(s.regions(on: b).count == 1 && s.regions(on: "k").count == 1 && s.sections.allSatisfy { $0.parts.count == 1 })
    }
    @Test func aChordThatStaysCountsAsABar() {
        var s = song()
        _ = said([["op": "chords", "bar": 1, "bars": 8, "chords": "Em | % | C | %"]], &s)
        #expect(s.harmony?.map(\.beat) == [0, 8, 16, 24], "\(s.harmony?.map(\.beat) ?? [])")
    }
    @Test func listenFindsClashesBetweenTracks() {
        var s = song()
        _ = said([["op": "add_track", "name": "Pad", "sound": "Warm Sine Pad"], ["op": "notes", "track": "Pad", "bar": 1, "bars": 4, "notes": "4:1 G#3 4"]], &s)
        #expect(Ear.listen(s, store: AudioStore(), scope: .song, title: "x").contains("clash by a semitone"))
    }
    @Test func aDoubleFollowsTheLeadOnAnotherTrack() throws {
        var s = song()
        s.tracks.insert(Track(id: "w", name: "Double", kind: .audio), at: 2)
        s.files = [AudioFile(id: "f", name: "f", seconds: 20, channels: 1)]
        for t in ["v", "w"] {
            s.newRecording(AudioClip(name: t, start: 0, length: 8, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 90, stretch: .voice), on: t, at: 4, name: t)
        }
        #expect(said([["op": "recording", "track": "Double", "bar": 2, "align_to": "Voice"]], &s).contains("timing follows Voice"))
        #expect(s.clip(in: s.regions(on: "w")[0].use.id)?.align?.to == "v")
        s.move([s.regions(on: "v")[0].use.id], by: 32)
        #expect(said([["op": "recording", "track": "Double", "bar": 2, "align_to": "Voice"]], &s).contains("nothing to follow"))
    }
    @Test func anotherWordingKeepsItsPlace() {
        var s = song()
        s.lyrics = "▸3.1 walking home"
        _ = said([["op": "lyrics", "mode": "replace", "line": 1, "text": "running home"]], &s)
        #expect(s.lyrics == "▸3.1 running home")
    }
}
