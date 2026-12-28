import Foundation
import Testing

@testable import ComposrCore

/// What the review of 5.12 found: things that belong to the whole song were forgotten when it was changed as a whole.
@Suite struct ReviewTests {
    func song() -> Song {
        var s = Song(name: "x", tempo: 120, key: Key(0, .major))
        s.tracked = true
        s.tracks = [
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano"), effects: [EffectSlot(id: "e1", "eq")]),
            Track(id: "d", name: "Drums", kind: .drums, sound: Sound(preset: "808 Kit")),
            Track(id: "b", name: "Bass", kind: .instrument, effects: [EffectSlot(id: "e2", "comp", sidechain: "d", sidechainPad: 36)]),
            Track(id: "v", name: "Voice", kind: .audio, effects: [EffectSlot(id: "e3", "eq")]), Track(id: Song.masterID, name: "M", kind: .master),
        ]
        for (t, at) in [("k", 0.0), ("k", 16), ("b", 0)] {
            _ = s.newRegion(on: t, at: at, length: 16)
            s.write([GridNote(lane: "", time: at, pitch: 60, length: 4, exact: true)], on: t, from: at, to: at + 4)
        }
        s.harmony = [ChordEvent(beat: 0, chord: .parse("C")!), ChordEvent(beat: 16, chord: .parse("F")!)]
        s.markers = [Marker(name: "Verse", at: 0, length: 16), Marker(name: "Hook", at: 16, length: 16)]
        return s
    }
    @Test func transposingMovesTheChordsOfTheSong() {
        var s = song()
        s.transpose(2)
        #expect(s.harmony?.map { $0.chord.symbol() } == ["D", "G"] && s.key.tonic == 2)
    }
    @Test func aDeletedTrackTakesItsRegionsAlong() {
        var s = song()
        let u = s.newRegion(on: "b", at: 64, length: 16)
        #expect(s.totalBeats == 80 && u != nil)
        s.remove(track: "b")
        s.prune()
        #expect(s.totalBeats == 32 && s.sections.allSatisfy { $0.track != "b" } && s.arrangement.count == 2)
    }
    @Test func versionsKnowWhatBelongsToTheWholeSong() {
        let a = song()
        func what(_ f: (inout Song) -> Void) -> [String] {
            var b = a
            f(&b)
            return SongDiff.changes(from: a, to: b).map { "\($0.what)|\($0.detail)" }
        }
        #expect(what { $0.harmony = nil } == ["Chords|"])
        #expect(what { $0.markers![0].name = "Intro" } == ["Parts|Verse, Hook → Intro, Hook"])
        #expect(what { $0.tracks[0].automation = [AutomationLane(target: "volume", points: [AutomationPoint(0, 1)])] } == ["Keys|automation"])
        #expect(what { $0.tracks[0].layers = [Layer(Sound(preset: "x"))] } == ["Keys|sound"])
        #expect(what { $0.tuning = SongTuning(a4: 432) } == ["Concert Pitch|"])
        #expect(what { _ in }.isEmpty)
    }
    @Test func whatIsBroughtBackIsHeardAgain() {
        let a = song()
        var b = a
        let u = b.regions(on: "k")[1]
        b.delete(regions: [u.use.id])
        // One region, put back where it was.
        let c = SongDiff.changes(from: b, to: a).first { $0.section == u.use.section }
        #expect(c?.detail == "region")
        let one = SongDiff.take(section: u.use.section, from: a, into: b)
        #expect(one.regions(on: "k").map(\.start) == [0, 16] && one.regions(on: "k").allSatisfy { !one.written(in: $0).isEmpty })
        // A whole track that was deleted.
        var d = a
        d.remove(track: "k")
        d.prune()
        let two = SongDiff.take(track: "k", from: a, into: d)
        #expect(two.regions(on: "k").map(\.start) == [0, 16] && two.regions(on: "k").allSatisfy { !two.written(in: $0).isEmpty })
        // A track that was changed is as it was, and nothing plays twice.
        var e = a
        e.move([u.use.id], by: 32)
        let three = SongDiff.take(track: "k", from: a, into: e)
        #expect(three.regions(on: "k").map(\.start) == [0, 16] && three.regions(on: "b").count == 1)
    }
    @Test func aDrumOnItsOwnTrackIsStillDuckedTo() {
        var s = song()
        let r = Rhythm(name: "Kick", pattern: "x...x...")!
        s.rhythms.append(r)
        let u = s.newRegion(on: "d", at: 0, length: 16)!
        let k = s.sectionIndex(s.region(u)!.use.section)!
        s.sections[k].parts["d"] = Part(lanes: [Lane(name: "Kick", steps: [NoteStep([36])], rhythm: r.id, follow: .off)])
        s.tracks[1].effects = [EffectSlot(id: "e4", "filter")]
        s.tracks[1].automation = [AutomationLane(target: "fx.e4.cutoff", points: [AutomationPoint(0, 0.5)])]
        let n = s.ownTrack(forDrum: 36, of: "d", name: "Kick")!
        #expect(s.track("b")?.effects[0].sidechain == n && s.track("b")?.effects[0].sidechainPad == nil)
        let t = s.track(n)!
        #expect(t.automation?.first?.target == "fx.\(t.effects[0].id).cutoff" && t.effects[0].id != "e4")
    }
    @Test func anotherVoiceIsFreeOfWhatBelongsToTheFirst() {
        var s = song()
        let i = s.trackIndex("v")!
        s.tracks[i].locked = true
        s.tracks[i].hidden = true
        s.tracks[i].automation = [AutomationLane(target: "fx.e3.midG", points: [AutomationPoint(0, 0.5)])]
        s.addAlternative(to: "v", copy: true)
        let v = s.voice(like: s.track("v"))
        #expect(v.locked == nil && v.hidden == nil && v.automation == nil && v.alternatives == nil && v.alternative == nil)
        #expect(v.effects.map(\.type) == ["eq"] && v.effects[0].id != "e3")
        let c = s.track("v")!.copied()
        #expect(c.id != "v" && c.automation?.first?.target == "fx.\(c.effects[0].id).midG" && c.effects[0].id != "e3" && c.locked == nil && c.alternatives == nil)
    }
    @Test func aCopiedPartBringsItsTempo() {
        var s = song()
        s.tempoTrack = [TempoChange(beat: 0, bpm: 120), TempoChange(beat: 8, bpm: 90), TempoChange(beat: 16, bpm: 120)]
        s.repeatTime(0, 16, tracks: s.everything, times: 1, moving: true)
        #expect([4, 12, 20, 28, 36].map { s.bpm(at: $0) } == [120, 90, 120, 90, 120], "\(s.tempoTrack!)")
        // Without changes there's nothing to bring.
        var p = song()
        p.repeatTime(0, 16, tracks: p.everything, times: 1, moving: true)
        #expect(p.tempoTrack == nil)
    }
    @Test func aNewTimeSignatureTakesTheWholeSongAlong() {
        var s = song()
        s.tempoTrack = [TempoChange(beat: 0, bpm: 120), TempoChange(beat: 16, bpm: 90)]
        s.keyTrack = [KeyChange(beat: 16, key: Key(2, .major))]
        s.tracks[0].automation = [AutomationLane(target: "volume", points: [AutomationPoint(0, 0), AutomationPoint(16, 1)])]
        s.lyrics = "▸5.1 hook"
        s.setMeter(3, 4)
        #expect(s.regions(on: "k").map(\.start) == [0, 12])
        #expect(s.markers?.map { [$0.at, $0.length] } == [[0, 12], [12, 12]] && s.harmony?.map(\.beat) == [0, 12])
        #expect(s.tempoTrack?.map(\.beat) == [0, 12] && s.keyTrack?.map(\.beat) == [12] && s.tracks[0].automation?[0].points.map(\.beat) == [0, 12])
        #expect(Lyrics.cues(s.lyrics!, s.barLines).map(\.beat) == [12])
    }
}
