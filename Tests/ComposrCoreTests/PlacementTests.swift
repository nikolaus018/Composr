import Foundation
import Testing

@testable import ComposrCore

/// What you place is what you hear: a feel may tighten playing, never undo a decision.
@Suite struct PlacementTests {
    let cx = SectionContext(chords: [], length: 4, bar: 4, tempo: 100, key: Key(0, .major))
    let straight = FeelLibrary.all.first { $0.id == "straight" }!

    @Test func fineAndTripletStepsStayWhereTheyAre() {
        for (grid, cells) in [(0.125, "xx..............x..............."), (1.0 / 3, "xxxx.x.x.xxx")] {
            let r = Rhythm(name: "r", pattern: cells, grid: grid)!
            let p = Part(
                lanes: [Lane(steps: [NoteStep([36])], rhythm: r.id, articulation: Articulation(.ring), follow: .off)], feel: straight.id)
            let out = Resolver.resolve(p, in: cx, rhythms: [r], feels: [straight]).map(\.start)
            #expect(zip(out, r.hits.map(\.time)).allSatisfy { abs($0 - $1) < 0.001 }, "grid \(grid): \(out)")
        }
    }
    @Test func aNotePlacedOffTheGridStaysThere() {
        let lane = Lane(id: "l", rhythm: "", follow: .off)
        let at = [0.0, 0.125, 1.0 / 3, 1.61, 2.9]
        let (l, r) = NoteEdit.write(
            at.map { GridNote(lane: "l", time: $0, pitch: 60, length: 0.1, exact: true) }, to: lane, in: cx, grid: 0.25)
        let out = Resolver.resolve(Part(lanes: [l], feel: straight.id), in: cx, rhythms: [r], feels: [straight]).map(\.start)
        #expect(zip(out, at).allSatisfy { abs($0 - $1) < 0.001 }, "\(out)")
        // Reading them back keeps the decision.
        #expect(NoteEdit.notes(Part(lanes: [l], feel: straight.id), in: cx, rhythms: [r]).allSatisfy { $0.exact })
    }
    @Test func playedNotesStillTighten() {
        let lane = Lane(id: "l", rhythm: "", follow: .off)
        let (l, r) = NoteEdit.write(
            [0.04, 0.97, 2.06].map { GridNote(lane: "l", time: $0, pitch: 60, held: 0.4) }, to: lane, in: cx, grid: 0.25)
        let out = Resolver.resolve(Part(lanes: [l], feel: straight.id), in: cx, rhythms: [r], feels: [straight]).map(\.start)
        #expect(zip(out, [0.0, 1, 2]).allSatisfy { abs($0 - $1) < 0.001 }, "\(out)")
    }
    @Test func keysAreNamedTheWayPlayersSayThem() {
        #expect(Key(3, .minor).name == "Eb minor")
        #expect(Key(6, .major).name == "F# major")
        #expect(Key(6, .minor).name == "F# minor")
    }
    @Test func olderSongsStillOpen() throws {
        let h = try JSONDecoder().decode(Hit.self, from: Data(#"{"time":1,"velocity":0.8,"chance":1,"roll":1}"#.utf8))
        #expect(h.time == 1 && h.exact == nil)
    }
    @Test func damagedVersionsDontLoseTheSong() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("t\(newID()).composr")
        defer { try? FileManager.default.removeItem(at: u) }
        var s = Song(name: "x")
        s.tempo = 77
        var h = History()
        try h.commit(s, message: "one")
        try ProjectStore(url: u).save(s, h)
        try Data("{broken".utf8).write(to: u.appendingPathComponent("history.json"))
        let (b, g) = try ProjectStore(url: u).load()
        #expect(
            b.tempo == 77 && g.commits.isEmpty
                && FileManager.default.fileExists(atPath: u.appendingPathComponent("history-damaged.json").path))
    }
    @Test func comparingNoticesWordsAndNames() {
        var a = Song(name: "x")
        a.sections = [Section(id: "s", name: "A", bars: 1)]
        var b = a
        b.lyrics = "hello"
        b.sections[0].name = "B"
        b.sections[0].tempo = 90
        let d = SongDiff.changes(from: a, to: b)
        #expect(d.map(\.what) == ["Lyrics", "B", "B"] && d[1].detail == "renamed from A" && d[2].detail == "tempo as the song → 90")
        b = a
        b.lyrics = ""
        #expect(SongDiff.changes(from: a, to: b).isEmpty)
    }
    @Test func aNewTimeSignatureKeepsTheBars() {
        var s = Song(name: "m")
        let r = Rhythm(name: "k", length: 4, hits: [Hit(0), Hit(2)])
        let e = Rhythm(name: "e", length: 4)
        s.rhythms = [r, e]
        s.tracks = [Track(id: "d", name: "d", kind: .drums)]
        var x = Section(id: "a", name: "a", bars: 2, chords: Progression.parse("Am F | C", barLength: 4)!)
        x.parts["d"] = Part(lanes: [
            Lane(id: "l", steps: [NoteStep([36])], rhythm: r.id), Lane(id: "m", steps: [NoteStep([38])], rhythm: e.id),
        ])
        s.sections = [x]
        s.arrangement = [SectionUse(section: "a"), SectionUse(section: "a", at: 16, row: 1, span: 12)]
        let was = s
        s.setMeter(3, 4)
        #expect(s.placed.map { $0.start / 3 } == [0, 4] && s.placed.map { $0.length / 3 } == [2, 3])
        #expect(s.sections[0].chords.map(\.beat) == [0, 2, 3])
        #expect(s.rhythm(s.sections[0].parts["d"]!.lanes[0].rhythm)!.hits.map(\.time) == [0, 2, 4, 6])
        #expect(s.rhythm(s.sections[0].parts["d"]!.lanes[1].rhythm)!.length == 3)
        s.setMeter(4, 4)
        #expect(
            s.placed.map(\.start) == was.placed.map(\.start) && s.placed.map(\.length) == was.placed.map(\.length)
                && s.sections[0].chords.map(\.beat) == [0, 2, 4])
        let n = s
        s.setMeter(0, 4)
        s.setMeter(4, 3)
        #expect(s == n, "nonsense changes nothing")
    }
    @Test func sendsReadTheWayTheySound() {
        for p in [2.0, 5, 10, 25, 50, 75, 100] { #expect(abs(Send.percent(Send.db(p)) - p) < 0.01) }
        #expect(Send.db(0) == -60 && Send.text(Send.db(1)) == "Off" && Send.percent(-60) == 0 && Send.db(100) == 6)
        #expect((-5 ... -2).contains(Send.db(50)) && (-15 ... -12).contains(Send.db(25)) && (-28 ... -25).contains(Send.db(10)))
    }
    @Test func aLongerPatternNeverCoversTheNextBlock() {
        var s = Song(name: "t")
        s.sections = [Section(id: "a", name: "a", bars: 1), Section(id: "b", name: "b", bars: 1)]
        s.arrangement = [
            SectionUse(id: "1", section: "a", at: 0, row: 0), SectionUse(id: "2", section: "b", at: 8, row: 0),
            SectionUse(id: "3", section: "a", at: 0, row: 1), SectionUse(id: "4", section: "a", at: 20, row: 0),
        ]
        s.setBars(4, section: "a")
        #expect(s.placed.map(\.length) == [8, 4, 16, 16], "\(s.placed.map(\.length))")
        #expect(s.placed.map(\.start) == [0, 8, 0, 20])
        s.setBars(2, section: "a")
        #expect(s.arrangement.allSatisfy { $0.span == nil } && s.placed[0].length == 8)
        s.setBars(1, section: "a")
        #expect(s.placed[0].length == 4)
        // One that was laid over another on purpose stays as it is.
        s.arrangement[1].at = 2
        s.setBars(4, section: "a")
        #expect(s.placed[0].length == 16)
    }
    @Test func twoBusesNeverGoIntoEachOther() {
        var s = Song(name: "s", tempo: 120)
        s.tracks = [
            Track(id: "v", name: "v", kind: .audio), Track(id: "r", name: "Reverb", kind: .bus), Track(id: "e", name: "Echo", kind: .bus),
            Track(id: "g", name: "Group", kind: .bus), Track(id: Song.masterID, name: "M", kind: .master),
        ]
        #expect(s.canSend("v", to: "r") && s.canSend("r", to: "e") && s.canSend("e", to: "r"))
        #expect(!s.canSend("r", to: "r") && !s.canSend("r", to: "v") && !s.canSend("v", to: Song.masterID))
        s.tracks[1].sends["e"] = -12
        #expect(s.canSend("r", to: "e") && !s.canSend("e", to: "r") && s.canSend("v", to: "e"))
        // Also round a corner: Reverb into Echo, Echo out through Group.
        s.tracks[2].output = "g"
        #expect(!s.canSend("g", to: "r") && !s.canSend("g", to: "e") && s.canSend("r", to: "g"))
        s.tracks[3].sends["r"] = -6
        #expect(!s.canSend("g", to: "r"), "a circle from an old song is seen, and doesn't hang")
    }
    @Test func aTrimmedBlockNeverEndsUpWithoutLength() {
        // Its front is cut off by more than the pattern is long, and another block starts at the same place in its row.
        for skip in [0.0, 3, 4, 6, 9, 16] {
            for other in [0.0, 1, 2, 4, 8] {
                var s = Song(name: "s", tempo: 120)
                s.sections = [Section(id: "a", name: "a", bars: 1), Section(id: "b", name: "b", bars: 1)]
                s.arrangement = [
                    SectionUse(id: "1", section: "a", at: 0, row: 0, skip: skip == 0 ? nil : skip),
                    SectionUse(id: "2", section: "b", at: other, row: 0),
                ]
                let was = s.placed[0]
                s.setBars(4, section: "a")
                let now = s.placed[0]
                #expect(now.length > 0.01 && (now.use.span ?? 1) > 0.01, "skip \(skip), next at \(other): \(now.length)")
                if other >= was.end - 0.01 { #expect(now.end <= other + 0.01, "skip \(skip), next at \(other): it reaches to \(now.end)") }
            }
        }
    }

    /// The quick ways to the end of a song and to the region that's playing find what the slow one does.
    @Test func quickLookupsAgreeWithAllRegions() {
        var s = Song(name: "t", tempo: 120)
        s.sections = (1...4).map { Section(id: "s\($0)", name: "s", bars: $0) }
        var at = 0.0
        for i in 0..<40 {
            at += Double((i * 7) % 5)
            s.arrangement.append(
                SectionUse(section: "s\(i % 4 + 1)", at: at, span: i % 3 == 0 ? Double(i % 9 + 1) : nil, skip: i % 4 == 1 ? 1.5 : nil))
        }
        #expect(s.totalBeats == s.placed.map(\.end).max())
        for b in stride(from: 0.0, to: at + 10, by: 0.75) {
            for x in s.sections {
                #expect(s.playing(x.id, at: b)?.use.id == s.placed.first { $0.use.section == x.id && b >= $0.start && b < $0.end }?.use.id)
            }
        }
        s.arrangement[5].at = nil
        #expect(s.totalBeats == s.placed.map(\.end).max())
    }

    @Test func theLengthOfASongKnowsItsTempoChanges() {
        var s = Song(name: "t", tempo: 120)
        s.tracked = true
        s.end = 64
        #expect(abs(s.duration - 32) < 1e-9)
        s.tempoTrack = [TempoChange(beat: 0, bpm: 120), TempoChange(beat: 32, bpm: 60)]
        #expect(abs(s.duration - 48) < 1e-9)
        s.tempoTrack = [TempoChange(beat: 0, bpm: 60, glide: true), TempoChange(beat: 32, bpm: 120)]
        // Evenly from 60 to 120 over 32 beats, then 32 more at 120.
        #expect(abs(s.duration - (32 * log(2.0) + 16)) < 0.01, "\(s.duration)")
    }
}
