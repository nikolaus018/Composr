import ComposrCore
import ComposrEngine
import Foundation
import Testing

@testable import ComposrAssist

private func beat() -> Song {
    var s = Library.song(Starter.all[0])
    var f = Focus()
    s.key = Key(0, .minor)
    f.section = s.sections[0].id
    _ = try! Changes.apply(
        [
            ["op": "chords", "chords": "Cm7 | Abmaj7 | Eb | Bb"], ["op": "add_track", "name": "Drums", "sound": "Trap Kit"],
            ["op": "add_track", "name": "Bass", "sound": "808 Sub"], ["op": "add_track", "name": "Keys", "sound": "Grand Piano"],
            [
                "op": "drums", "track": "Drums",
                "lines": ["Kick": "X..x..X.|..x.....", "Snare": "....X.......X...", "Hats": "x.x.x.x3x.x.x.4."],
            ], ["op": "notes", "track": "Bass", "notes": "1:1 C2 1.5, 1:2.5 C2 1, 2:1 Ab1 3, 3:1 Eb2 1.5, 4:1 Bb1 2"],
            ["op": "notes", "track": "Keys", "notes": "1:1 [C4 Eb4 G4] 2, 1:3.5 Bb4 0.5 v76"],
        ], to: &s, f)
    return s
}
private func fails(_ op: JSON, _ says: String, in s: Song = beat()) {
    var x = s
    do {
        _ = try Changes.apply([op], to: &x, Focus())
        Issue.record("worked: \(op)")
    } catch let e as AssistError {
        #expect(e.message.contains(says), "\(e.message)")
        #expect(x == s)
    } catch { Issue.record("\(error)") }
}

@Suite struct AssistTests {
    @Test func makesABeatFromNothing() throws {
        let s = beat()
        let d = try s.find(track: "drums", Focus())
        let at = Place(s.sections[0].id)
        #expect(s.part(d.id, at)!.lanes.map(\.name) == ["Kick", "Snare", "Closed hat"])
        #expect(s.part(d.id, at)!.lanes.compactMap { s.rhythm($0.rhythm)?.pattern }[0] == "X..x ..X. ..x. ....")
        let k = try s.find(track: "keys", Focus())
        let n = NoteEdit.solid(s.part(k.id, at)!, in: s.context(at)!, rhythms: s.rhythms, feels: s.feels)
        #expect(n.map(\.pitch) == [60, 63, 67, 70])
        #expect(n[3].time == 2.5 && abs(n[3].velocity - 0.6) < 0.01 && n[3].length == 0.5)
        #expect(s.rhythms.allSatisfy { s.usage(ofRhythm: $0.id) > 0 })
        #expect(Exporter.measure(Exporter.render(s, store: AudioStore(), tail: 0)).integrated > -40)
    }
    @Test func groupsAndEarlySends() throws {
        var s = beat()
        _ = try Changes.apply(
            [
                ["op": "edit_track", "track": "Drums", "group": "Rhythm"], ["op": "edit_track", "track": "Bass", "group": "rhythm"],
                ["op": "edit_track", "track": "Keys", "reverb": 30, "sends_before_fader": ["Reverb"]],
            ], to: &s, Focus())
        let d = try s.find(track: "drums", Focus())
        let b = try s.find(track: "bass", Focus())
        #expect(s.groups == ["Rhythm"] && s.linked(to: d.id) == [b.id])
        #expect(try s.find(track: "keys", Focus()).preSends?.count == 1)
        #expect(Describe.overview(s, Focus()).contains("group Rhythm") && Describe.overview(s, Focus()).contains("before the fader"))
        // The rest of the group goes along, keeps its distance even past the end of the scale, and nothing else moves.
        let base = s
        let i = s.trackIndex(d.id)!
        s.tracks[i].volume = -59
        s.follow(d.id, from: base)
        s.tracks[i].volume = d.volume + 3
        s.tracks[i].mute = true
        s.follow(d.id, from: base)
        #expect(
            abs(s.track(b.id)!.volume - b.volume - 3) < 1e-9 && s.track(b.id)!.mute && !s.tracks.contains { $0.name == "Keys" && $0.mute })
        _ = try Changes.apply([["op": "edit_track", "track": "Bass", "group": "none"]], to: &s, Focus())
        #expect(s.linked(to: d.id).isEmpty)
    }
    @Test func notesAreQuantizedPartWayAndHumanized() throws {
        var s = beat().toTracks()
        let k = try s.find(track: "keys", Focus()).id
        for id in s.regions(on: k).map(\.use.id) { s.delete(regions: [id]) }
        _ = try Changes.apply(
            [["op": "notes", "track": "Keys", "bar": 1, "bars": 1, "notes": "1:1.2 C4 0.5, 1:2.8 E4 0.5, 1:4 G4 0.5"]], to: &s, Focus())
        func times() -> [Double] {
            MIDIFile.read(MIDIFile.data(s))!.parts.first { $0.name.lowercased().hasPrefix("keys") }!.notes.map {
                ($0.start * 100).rounded() / 100
            }
        }
        _ = try Changes.apply([["op": "quantize", "track": "Keys", "bar": 1, "grid": "1/4", "strength": 50]], to: &s, Focus())
        #expect(times() == [0.1, 1.9, 3], "\(times())")
        _ = try Changes.apply([["op": "quantize", "track": "Keys", "bar": 1, "grid": "1/4"]], to: &s, Focus())
        #expect(times() == [0, 2, 3])
        // It's chance how far a note moves, and now and then it's hardly at all.
        for _ in 0..<6 where times() == [0, 2, 3] {
            _ = try Changes.apply([["op": "edit_notes", "track": "Keys", "bar": 1, "do": "humanize"]], to: &s, Focus())
        }
        #expect(times() != [0, 2, 3] && zip(times(), [0.0, 2, 3]).allSatisfy { abs($0 - $1) < 0.3 }, "\(times())")
    }
    @Test func theTimeSignatureChangesInsideASong() throws {
        var s = beat().toTracks()
        let k = try s.find(track: "keys", Focus()).id
        for id in s.arrangement.map(\.id) { s.delete(regions: [id]) }
        // Two bars of 4/4, two of 6/8, then 4/4 again: bar 5 begins at beat 8 + 6.
        _ = try Changes.apply(
            [
                ["op": "meter_track", "changes": [["bar": 3, "meter": "6/8"], ["bar": 5, "meter": "4/4"]]],
                ["op": "notes", "track": "Keys", "bar": 1, "bars": 2, "notes": "1:1 C4 1, 2:4 D4 1"],
                ["op": "notes", "track": "Keys", "bar": 3, "bars": 2, "notes": "3:1 E4 1, 4:2.5 F4 1"],
                ["op": "notes", "track": "Keys", "bar": 5, "bars": 1, "notes": "5:1 G4 1, 5:4 A4 1"],
            ], to: &s, Focus())
        #expect(s.barLines.runs.map(\.name) == ["4/4", "6/8", "4/4"] && s.barLines.runs.map(\.beat) == [0, 8, 14])
        #expect(s.regions(on: k).map(\.start) == [0, 8, 14] && s.regions(on: k).map(\.length) == [8, 6, 4])
        let n = MIDIFile.read(MIDIFile.data(s))!.parts.first { $0.name.lowercased().hasPrefix("keys") }!.notes
        #expect(n.map(\.pitch) == [60, 62, 64, 65, 67, 69] && n.map(\.start) == [0, 7, 8, 12.5, 14, 17], "\(n.map(\.start))")
        // Reading it back gives the same places, and an octave higher can be written from them.
        let t = Describe.regions(s, track: try s.find(track: "keys", Focus()), from: 0, to: 18)
        #expect(["1:1 C4", "2:4 D4", "3:1 E4", "4:2.5 F4", "5:1 G4", "5:4 A4"].allSatisfy(t.contains), "\(t)")
        #expect(Describe.overview(s, Focus()).contains("6/8 from bar 3, 4/4 from bar 5"))
        fails(["op": "notes", "track": "Keys", "bar": 3, "bars": 1, "notes": "3:4.5 C4 1"], "3:4.5", in: s)
        // The bars go along when time is put in or taken out, and with a copied part.
        var u = s
        u.insertTime(at: 0, 4)
        #expect(u.barLines.runs.map(\.beat) == [0, 12, 18] && u.bar(18) == 6)
        u = s
        u.deleteTime(8, 14)
        #expect(u.meterTrack == nil && u.regions(on: k).map(\.start) == [0, 8])
        u = s
        u.repeatTime(8, 14, tracks: u.everything, times: 1, moving: true)
        #expect(u.barLines.runs.map(\.beat) == [0, 8, 20] && u.regions(on: k).map(\.start) == [0, 8, 14, 20], "\(u.barLines.runs)")
        // Words keep the moment they're sung at.
        u = s
        u.lyrics = Lyrics.setting([0: 14.0], in: "one line", u.barLines)
        #expect(u.lyrics?.contains("5.1") == true)
        u.insertTime(at: 0, 4)
        #expect(Lyrics.cues(u.lyrics ?? "", u.barLines).map(\.beat) == [18], "\(u.lyrics ?? "")")
        let d = try JSONDecoder().decode(Song.self, from: JSONEncoder().encode(s))
        #expect(d == s)
        fails(["op": "meter_track", "changes": [["bar": 3, "meter": "6/7"]]], "look like", in: s)
    }
    @Test func aBeatGoesOnForItsBars() throws {
        var s = beat().toTracks()
        let d = try s.find(track: "drums", Focus()).id
        for id in s.regions(on: d).map(\.use.id) { s.delete(regions: [id]) }
        _ = try Changes.apply(
            [["op": "drums", "track": "Drums", "bar": 5, "bars": 8, "lines": ["Kick": "X...X...X...X..."]]], to: &s, Focus())
        func kicks() -> [Double] {
            MIDIFile.read(MIDIFile.data(s))!.parts.first { $0.name.lowercased().hasPrefix("drums") }!.notes.filter { $0.pitch == 36 }.map(
                \.start)
        }
        #expect(kicks() == (16..<48).map(Double.init), "\(kicks())")
    }
    @Test func joinedDrumsKeepWhatWasHeard() throws {
        var s = beat().toTracks()
        let d = try s.find(track: "drums", Focus()).id
        for id in s.regions(on: d).map(\.use.id) { s.delete(regions: [id]) }
        _ = try Changes.apply(
            [["op": "drums", "track": "Drums", "bar": 1, "bars": 2, "lines": ["Kick": "X...X...", "Snare": "....X..."]]], to: &s, Focus())
        _ = try Changes.apply([["op": "region", "track": "Drums", "bar": 1, "split_at": 2]], to: &s, Focus())
        let r = s.regions(on: d).map(\.use.id)
        #expect(r.count == 2)
        for u in r { s.unlink(u) }
        // The kick is silent in the first bar only, and in the second the snare's row plays a hat.
        func change(_ u: ID, _ f: (inout Part) -> Void) {
            let x = s.sections.firstIndex { $0.id == s.region(u)!.use.section }!
            f(&s.sections[x].parts[d]!)
        }
        change(r[0]) { p in for i in p.lanes.indices where p.lanes[i].steps[0].notes[0].pitch == 36 { p.lanes[i].muted = true } }
        change(r[1]) { p in
            for i in p.lanes.indices where p.lanes[i].steps[0].notes[0].pitch != 36 { p.lanes[i].steps[0].notes[0].pitch = 42 }
        }
        let one = s.join(r)
        #expect(one != nil)
        let p = s.section(s.region(one!)!.use.section)!.parts[d]!
        #expect(Set(p.lanes.map(\.id)).count == p.lanes.count && p.lanes.count == 3)
        let kick = p.lanes.first { $0.steps[0].notes[0].pitch == 36 }!
        #expect(!kick.muted)
        let hits = s.rhythm(kick.rhythm)!.hits.map(\.time)
        #expect(!hits.isEmpty && hits.allSatisfy { $0 >= 3.99 }, "\(hits)")
    }
    @Test func theKeyChangesInsideASong() throws {
        var s = beat().toTracks()
        let k = try s.find(track: "keys", Focus())
        let end = s.totalBeats
        _ = try Changes.apply(
            [
                ["op": "key_track", "changes": [["bar": 3, "key": "D minor"]]],
                ["op": "note_effect", "track": "Keys", "effect": "Chord Trigger"],
            ], to: &s, Focus())
        #expect(s.key(at: 0).name == "C minor" && s.key(at: 8).name == "D minor" && s.key(at: end + 50).name == "D minor")
        #expect(TrackWordsProbe.says(s, "Key changes: D minor from bar 3"))
        // The same key plays another chord after the change: D minor's own on D, not C minor's.
        for id in s.regions(on: k.id).map(\.use.id) { s.delete(regions: [id]) }
        _ = try Changes.apply(
            [
                ["op": "notes", "track": "Keys", "bar": 1, "bars": 1, "notes": "1:1 D4 1"],
                ["op": "notes", "track": "Keys", "bar": 3, "bars": 1, "notes": "3:1 D4 1"],
            ], to: &s, Focus())
        let m = MIDIFile.read(MIDIFile.data(s))!.parts.first { $0.name.lowercased().hasPrefix("keys") }!.notes
        #expect(m.filter { $0.start < 4 }.map(\.pitch) == [62, 65, 68] && m.filter { $0.start >= 8 }.map(\.pitch) == [62, 65, 69])
        // It goes along when time is put in or taken out, and with a copied part.
        var t = s
        t.insertTime(at: 4, 4)
        #expect(t.key(at: 11.9).name == "C minor" && t.key(at: 12).name == "D minor")
        t = s
        t.deleteTime(6, 10)
        #expect(t.key(at: 5.9).name == "C minor" && t.key(at: 6).name == "D minor")
        t = s
        t.transpose(2)
        #expect(t.key(at: 0).name == "D minor" && t.key(at: 8).name == "E minor")
        _ = try Changes.apply([["op": "key_track", "changes": []]], to: &s, Focus())
        #expect(s.keyTrack == nil)
        fails(["op": "key_track", "changes": [["bar": 3, "key": "H"]]], "look like", in: s)
    }
    @Test func noteEffectsAreSetAndWrittenOut() throws {
        var s = beat().toTracks()
        let k = try s.find(track: "keys", Focus())
        _ = try Changes.apply([["op": "notes", "track": "Keys", "bar": 1, "notes": "1:1 [C4 Eb4 G4] 2"]], to: &s, Focus())
        _ = try Changes.apply(
            [["op": "note_effect", "track": "Keys", "effect": "arpeggiator", "set": ["Rate": "1/8", "Order": "Up & Down"]]], to: &s, Focus()
        )
        #expect(s.track(k.id)!.noteEffects == [NoteEffect(.arp, ["rate": 1, "order": 2])])
        #expect(Describe.overview(s, Focus()).contains("note effects: Arpeggiator"))
        _ = try Changes.apply([["op": "note_effect", "track": "Keys", "write_notes": true]], to: &s, Focus())
        #expect(s.track(k.id)!.noteEffects == nil)
        let x = s.effective(s.regions(on: k.id)[0].use)!
        let n = NoteEdit.solid(x.parts[k.id]!, in: SectionContext(song: s, section: x), rhythms: s.rhythms, feels: s.feels)
        #expect(Notation.text(n, bar: 4, flats: true) == "1:1 C4 0.4, 1:1.5 Eb4 0.4, 1:2 G4 0.4, 1:2.5 Eb4 0.4")
        fails(["op": "note_effect", "track": "Keys", "effect": "Arpeggiator", "set": ["Rate": "1/7"]], "1/16", in: s)
        fails(["op": "note_effect", "track": "Drums", "effect": "Arpeggiator"], "for instruments", in: s)
    }
    @Test func notesAreChangedTogether() throws {
        var s = beat().toTracks()
        let k = try s.find(track: "keys", Focus())
        func now() -> String {
            let u = s.regions(on: k.id)[0].use
            let x = s.effective(u)!
            return Notation.text(
                NoteEdit.solid(x.parts[k.id]!, in: SectionContext(song: s, section: x), rhythms: s.rhythms, feels: s.feels), bar: 4,
                flats: true)
        }
        func run(_ w: String, _ more: [String: JSON] = [:]) throws {
            _ = try Changes.apply(
                [.object(["op": "edit_notes", "track": "Keys", "bar": 1, "do": .string(w)].merging(more) { $1 })], to: &s, Focus())
        }
        _ = try Changes.apply([["op": "notes", "track": "Keys", "bar": 1, "notes": "1:1 C4 0.5, 1:2 Eb4 2, 1:3 G4 0.5"]], to: &s, Focus())
        try run("remove_overlaps")
        #expect(now() == "1:1 C4 0.5, 1:2 Eb4 1, 1:3 G4 0.5")
        try run("legato")
        #expect(now() == "1:1 C4 1, 1:2 Eb4 1, 1:3 G4 0.5")
        try run("half_speed")
        #expect(now() == "1:1 C4 2, 1:3 Eb4 2, 2:1 G4 1")
        try run("double_speed")
        try run("reverse")
        #expect(now() == "1:1 G4 0.5, 1:1.5 Eb4 1, 1:2.5 C4 1")
        try run("flip")
        #expect(now() == "1:1 C4 0.5, 1:1.5 Eb4 1, 1:2.5 G4 1")
        try run("mute", ["from": "1:1.5", "to": "1:2.5"])
        #expect(now() == "1:1 C4 0.5, 1:1.5 Eb4 1 muted, 1:2.5 G4 1")
        // What's muted is seen but not played, and comes back as it was.
        let u = s.regions(on: k.id)[0].use
        let x = s.effective(u)!
        #expect(
            Resolver.resolve(x.parts[k.id]!, in: SectionContext(song: s, section: x), rhythms: s.rhythms, feels: s.feels).map(\.pitch) == [
                60, 67,
            ])
        try run("unmute")
        #expect(now() == "1:1 C4 0.5, 1:1.5 Eb4 1, 1:2.5 G4 1")
        _ = try Changes.apply(
            [["op": "notes", "track": "Keys", "bar": 1, "notes": "1:1 [C4 E4 G4] 2, 2:1 C4 1, 2:2 C4 1"]], to: &s, Focus())
        try run("fit_to_key")
        #expect(now().hasPrefix("1:1 [C4 Eb4 G4] 2"))
        try run("strum_down", ["to": "2:1"])
        let n = NoteEdit.solid(
            s.effective(s.regions(on: k.id)[0].use)!.parts[k.id]!,
            in: SectionContext(song: s, section: s.effective(s.regions(on: k.id)[0].use)!),
            rhythms: s.rhythms, feels: s.feels)
        #expect(n.prefix(3).map(\.pitch) == [67, 63, 60] && n[2].time > n[1].time && n[1].time > n[0].time && n[2].time < 0.2)
        try run("join", ["from": "2:1"])
        #expect(now().hasSuffix("2:1 C4 2"))
        _ = try Changes.apply([["op": "edit_notes", "track": "Drums", "bar": 1, "do": "half_speed"]], to: &s, Focus())
        fails(["op": "edit_notes", "track": "Drums", "bar": 1, "do": "legato"], "On drums", in: s)
        fails(["op": "edit_notes", "track": "Keys", "bar": 1, "do": "shuffle"], "strum_up", in: s)
    }
    @Test func wheelsAndPedal() throws {
        var s = beat().toTracks()
        _ = try Changes.apply(
            [
                [
                    "op": "controllers", "track": "Keys", "bar": 1, "pitch_bend": "1:1 0, 1:3 2, 2:1 0", "sustain": "1:1 down, 1:4 up",
                    "mod_wheel": "1:1 0, 2:1 60",
                ]
            ], to: &s, Focus())
        let k = try s.find(track: "keys", Focus())
        let p = s.effective(s.regions(on: k.id)[0].use)!.parts[k.id]!
        #expect(p.control(.bend)!.value(at: 2) == 1 && p.control(.bend)!.value(at: 1) == 0.75)
        #expect(
            p.control(.sustain)!.value(at: 2.9) == 1 && p.control(.sustain)!.value(at: 3.1) == 0 && p.control(.mod)!.value(at: 4) == 0.6)
        _ = try Changes.apply([["op": "controllers", "track": "Keys", "bar": 1, "pitch_bend": "", "mod_wheel": ""]], to: &s, Focus())
        #expect(s.effective(s.regions(on: k.id)[0].use)!.parts[k.id]!.controls?.map(\.kind) == [.sustain])
        fails(["op": "controllers", "track": "Keys", "bar": 1, "pitch_bend": "1:1 5"], "-2 to 2", in: s)
        fails(["op": "controllers", "track": "Drums", "bar": 1, "sustain": "1:1 down"], "isn't an instrument", in: s)
    }
    @Test func notationRoundTrips() throws {
        for t in ["1:1 [C2 Eb2] 1.5, 1:2.5 G2 0.5 v76, 4:4.75 Bb3 0.25 v127", "2:1.333 C4 0.333", "1:1 C4 16"] {
            let n = try Notation.notes(t, lane: "l", bar: 4, length: 16)
            #expect(Notation.text(n, bar: 4, flats: true) == t)
        }
        let third = try Notation.notes("1:1.333 C4 0.667", lane: "l", bar: 4, length: 4)[0].time
        #expect(third == 1.0 / 3)
        #expect(Notation.beat("2:3", bar: 3) == 5)
        #expect(Notation.beat("2:4", bar: 3) == nil)
        #expect(Notation.pitch("Cb4") == 59)
    }
    @Test func whatItReadsItCanWriteBack() throws {
        var s = beat()
        let at = Place(s.sections[0].id)
        let k = try s.find(track: "Keys", Focus())
        let text = Describe.part(k, at, s)
        let body = text.components(separatedBy: "notes: ")[1]
        let before = NoteEdit.solid(s.part(k.id, at)!, in: s.context(at)!, rhythms: s.rhythms, feels: s.feels)
        _ = try Changes.apply([["op": "notes", "track": "Keys", "notes": .string(body)]], to: &s, Focus(section: at.section))
        let after = NoteEdit.solid(s.part(k.id, at)!, in: s.context(at)!, rhythms: s.rhythms, feels: s.feels)
        #expect(before.map { [$0.time, Double($0.pitch), $0.velocity] } == after.map { [$0.time, Double($0.pitch), $0.velocity] })
    }
    /// Notes sent before their chords used to be moved to other pitches, so what was heard wasn't what was written.
    @Test func playsExactlyWhatWasWritten() throws {
        var s = beat()
        let f = Focus(section: s.sections[0].id)
        let at = Place(s.sections[0].id)
        let bass = "1:1 C2 2.5 v114, 2:1 Ab1 3 v114, 3:1 F1 2.5 v114, 4:1 Db2 1.5 v114"
        _ = try Changes.apply(
            [
                ["op": "notes", "track": "Bass", "notes": .string(bass)], ["op": "chords", "chords": "Cmadd9 | Abmaj7#11 | Fm9 | Dbmaj7"],
                ["op": "add_pattern", "name": "Verse", "copy": .string(s.sections[0].name), "chords": "Gm | Eb | Bb | F"],
            ], to: &s, f)
        let t = try s.find(track: "Bass", f)
        #expect(Describe.part(t, at, s).contains(bass))
        #expect(Describe.part(t, Place(s.sections[1].id), s).contains(bass))
    }
    /// Back-to-back 808 notes used to be slurred into one hit that faded away over the whole line.
    @Test func every808NoteHits() throws {
        var s = beat()
        let f = Focus(section: s.sections[0].id)
        let id = try s.find(track: "Bass", f).id
        _ = try Changes.apply(
            [
                [
                    "op": "notes", "track": "Bass",
                    "notes": "1:1 C2 2.5 v114, 1:3.5 C2 1.5 v114, 2:1 Ab1 4 v114, 3:1 F1 4 v114, 4:1 G1 4 v114",
                ]
            ],
            to: &s, f)
        let x = Exporter.render(s, store: AudioStore(), stem: id, tail: 0)[0]
        let bar = x.count / 4
        func top(_ b: Int) -> Float { x[(b * bar)..<(b * bar + bar / 8)].map(abs).max()! }
        for b in 1..<4 { #expect(top(b) > top(0) * 0.7, "bar \(b + 1)") }
        // Notes that overlap still slide: no new hit, one sound moving in pitch.
        _ = try Changes.apply([["op": "notes", "track": "Bass", "notes": "1:1 C2 4.5 v114, 2:1 G2 3 v114"]], to: &s, f)
        let y = Exporter.render(s, store: AudioStore(), stem: id, tail: 0)[0]
        #expect(y[bar..<(bar + bar / 8)].map(abs).max()! < y[0..<(bar / 8)].map(abs).max()! * 0.7)
    }
    @Test func mistakesExplainThemselvesAndChangeNothing() {
        fails(["op": "dance"], "Ops:")
        fails(["op": "drums", "track": "Drums", "lines": ["Kick": "x..y"]], "isn't a step")
        fails(["op": "drums", "track": "Drums", "lines": ["Banjo": "x"]], "Kick, Snare")
        fails(["op": "notes", "track": "Keys", "notes": "9:1 C4 1"], "after the pattern ends")
        fails(["op": "notes", "track": "Keys", "notes": "1:1 H4 1"], "isn't a pitch")
        fails(["op": "notes", "track": "Drums", "notes": "1:1 C4 1"], "drums op")
        fails(["op": "notes", "track": "Keys", "notes": "1:1 C4"], "no length")
        fails(["op": "edit_track", "track": "Nobody", "volume": 0], "Drums, Bass, Keys")
        fails(["op": "song", "tempo": 9000], "20 to 300")
        fails(["op": "chords", "chords": "Am | Hx"], "Can't read")
        fails(["op": "effect", "track": "Keys", "effect": "Compressor", "set": ["Threshold": "5 dB"]], "takes")
        fails(["op": "drums", "track": "Drums", "lines": ["Kick": "x"], "tempo": 3], "doesn't take")
        var s = beat()
        let was = s
        #expect(throws: AssistError.self) {
            try Changes.apply([["op": "song", "tempo": 90], ["op": "clear", "track": "Nope"]], to: &s, Focus())
        }
        #expect(s == was)
    }
    @Test func everySlipIsNamedAtOnce() throws {
        var s = Song(name: "t")
        let before = s
        do {
            try Changes.apply(
                [
                    ["op": "song", "tempo": 90], ["op": "song", "name": "x"], ["op": "nonsense"],
                    ["op": "song", "tempo": 100, "colour": 2, "bars": 3],
                ], to: &s, Focus())
            Issue.record("it should have been refused")
        } catch let e as AssistError {
            #expect(e.at == 1 && e.more == [2, 3])
            #expect(
                e.message.contains("Change 2 (song) doesn't take \"name\"") && e.message.contains("no op called \"nonsense\"")
                    && e.message.contains("\"bars\" or \"colour\""), "\(e.message)")
        }
        #expect(s == before)
    }
    @Test func patternsTakeChordsAlsoWhenEdited() throws {
        var s = beat()
        let r = try Changes.apply([["op": "edit_pattern", "bars": 2, "chords": "Em | C"]], to: &s, Focus())
        #expect(s.sections[0].chords.map(\.beat) == [0, 4] && s.sections[0].bars == 2, "\(r)")
        #expect(r[0].contains("Em | C"), "\(r)")
    }
    @Test func oneCopyCanDiffer() throws {
        var s = beat()
        let id = s.sections[0].id
        let n = s.sections[0].name
        _ = try Changes.apply(
            [
                ["op": "playlist", "blocks": [["pattern": .string(n), "bar": 1], ["pattern": .string(n), "bar": 5]]],
                ["op": "mute_part", "track": "Drums", "pattern": .string("\(n)@2")],
            ], to: &s, Focus())
        let d = try s.find(track: "Drums", Focus()).id
        #expect(s.effective(s.arrangement[0])!.parts[d]!.muted == false)
        #expect(s.effective(s.arrangement[1])!.parts[d]!.muted == true)
        #expect(s.section(id)!.parts[d]!.muted == false)
        _ = try Changes.apply(
            [["op": "playlist", "add": true, "blocks": [["pattern": .string(n), "bar": 3, "bars": 10, "row": 2, "transpose": 5]]]], to: &s,
            Focus())
        #expect(
            s.effective(s.arrangement[1])!.parts[d]!.muted == true && s.arrangement[2].at == 8 && s.arrangement[2].span == 40
                && s.arrangement[2].row == 1 && s.totalBeats == 48)
    }
    @Test func barsOfABeatCanDiffer() throws {
        var s = beat()
        let f = Focus(section: s.sections[0].id)
        let d = try s.find(track: "Drums", f).id
        _ = try Changes.apply(
            [["op": "drums", "track": "Drums", "bars": [4], "lines": ["Kick": "x.x.x.x.x.x.x.x.", "Snare": "", "Crash": "X"]]], to: &s, f)
        let l = s.part(d, Place(f.section!))!.lanes
        let k = s.rhythm(l[0].rhythm)!
        let sn = s.rhythm(l[1].rhythm)!
        #expect(
            k.length == 16 && k.hits.filter { $0.time < 4 }.map(\.time) == [0, 0.75, 1.5, 2.5] && k.hits.filter { $0.time >= 12 }.count == 8
        )
        #expect(sn.hits.count == 6 && sn.hits.allSatisfy { $0.time < 12 })
        #expect(l.last?.name == "Crash")
    }
    @Test func editsKeepTheRest() throws {
        var s = beat()
        let f = Focus(section: s.sections[0].id)
        let id = try s.find(track: "Keys", f).id
        func notes() -> [String] {
            NoteEdit.solid(s.part(id, Place(f.section!))!, in: s.context(Place(f.section!))!, rhythms: s.rhythms, feels: s.feels).map {
                "\($0.time) \($0.pitch)"
            }
        }
        _ = try Changes.apply([["op": "notes", "track": "Keys", "notes": "3:1 C5 1", "mode": "add"]], to: &s, f)
        #expect(notes() == ["0.0 60", "0.0 63", "0.0 67", "2.5 70", "8.0 72"])
        _ = try Changes.apply([["op": "notes", "track": "Keys", "notes": "3:2 D5 1", "from": "3:1", "to": "4:1"]], to: &s, f)
        #expect(notes().last == "9.0 74" && notes().count == 5)
        _ = try Changes.apply([["op": "notes", "track": "Keys", "notes": "1:1 Eb4 1", "mode": "remove"]], to: &s, f)
        #expect(notes().count == 4 && !notes().contains("0.0 63"))
        _ = try Changes.apply([["op": "drums", "track": "Drums", "lines": ["Snare": "", "Rim": "..x."]]], to: &s, f)
        let dr = try s.find(track: "Drums", f).id
        #expect(s.part(dr, Place(f.section!))!.lanes.map(\.name) == ["Kick", "Closed hat", "Rim"])
    }
    @Test func mixingAndSound() throws {
        var s = beat()
        let f = Focus(section: s.sections[0].id)
        let said = try Changes.apply(
            [
                ["op": "edit_track", "track": "Bass", "volume": -4, "pan": 0, "reverb": 0],
                [
                    "op": "effect", "track": "Bass", "effect": "Compressor", "set": ["Threshold": "-24 dB", "Attack": "5 ms"],
                    "duck_to": "Drums", "add": true,
                ], ["op": "sound", "track": "Keys", "set": ["Brightness": 40]],
                ["op": "effect", "track": "Keys", "effect": "Filter", "set": ["Cutoff": "1.2 kHz"]],
                ["op": "automate", "track": "Keys", "target": "Filter Cutoff", "points": "1:1 300 Hz, end 8 kHz"],
                ["op": "automate", "track": "Keys", "target": "volume", "points": "1:1 -20, 3:1 -6"],
                ["op": "effect", "track": "Master", "effect": "EQ", "set": ["Low": 2]],
            ], to: &s, f)
        #expect(said.count == 7)
        let b = try s.find(track: "Bass", f)
        let k = try s.find(track: "Keys", f)
        let dr = try s.find(track: "Drums", f).id
        #expect(b.volume == -4 && b.effects.last!.sidechain == dr)
        #expect(abs(b.effects.last!.params["attack"]! - 0.005) < 1e-6)
        let a = s.sections[0].parts[k.id]!.automation
        #expect(
            a.count == 2 && a[0].points.last!.beat == 16 && abs(a[0].points[0].value - 0.392) < 0.01
                && abs(a[1].points[0].value - 40.0 / 72) < 0.001)
        #expect(s.master!.effects.last!.type == "limiter")
        #expect(Describe.part(k, Place(f.section!), s).contains("Filter Cutoff changes: 1:1 300 Hz"))
    }
    /// A voice often has two EQs. Only the first one could be automated, and nothing told them apart.
    @Test func eitherOfTwoEQsCanBeAutomated() throws {
        var s = beat()
        let f = Focus(section: s.sections[0].id)
        _ = try Changes.apply(
            [
                ["op": "effect", "track": "Keys", "effect": "EQ", "add": true],
                ["op": "effect", "track": "Keys", "effect": "EQ", "add": true],
                ["op": "automate", "track": "Keys", "target": "EQ Mid 1", "points": "1:1 0, 3:1 -3"],
                ["op": "automate", "track": "Keys", "target": "eq 2 mid 1", "points": "1:1 0, 3:1 -6"],
            ], to: &s, f)
        let k = try s.find(track: "Keys", f)
        let eq = k.effects.filter { $0.type == "eq" }.map(\.id)
        #expect(eq.count == 2)
        #expect(Set(s.sections[0].parts[k.id]!.automation.map(\.target)) == Set(eq.map { "fx.\($0).midG" }))
        let said = Describe.part(k, Place(f.section!), s)
        #expect(said.contains("EQ Mid 1 changes") && said.contains("EQ 2 Mid 1 changes"), "\(said)")
        #expect(throws: AssistError.self) {
            try Changes.apply([["op": "automate", "track": "Keys", "target": "EQ 3 Mid 1", "points": "1:1 0"]], to: &s, f)
        }
    }
    @Test func automationIsHeard() throws {
        var s = beat()
        let f = Focus(section: s.sections[0].id)
        let k = try s.find(track: "Bass", f).id
        func loud(_ b: Int) -> Float {
            let x = Exporter.render(s, store: AudioStore(), stem: k, tail: 0)[0]
            let n = x.count / 4
            return x[(b * n)..<((b + 1) * n)].map(abs).max()!
        }
        let was = loud(3)
        _ = try Changes.apply(
            [["op": "automate", "track": "Bass", "target": "volume", "points": "1:1 -50, 3:1 -50, 3:1.01 -6, end -6"]], to: &s, f)
        #expect(loud(0) < was * 0.1 && loud(3) > was * 0.5)
    }
    @Test func balances() throws {
        var s = beat()
        let v = Balancer.levels(s, store: AudioStore())
        #expect(v.count == 3)
        for (t, x) in v { s.tracks[s.trackIndex(t)!].volume = x }
        let w = Balancer.levels(s, store: AudioStore())
        for (t, x) in v where x > -39 && x < 8.9 { #expect(abs(w[t]! - x) < 1.5) }
    }
    /// Balance Levels and Listen judge a voice by the same measure, so one can't bury what the other then complains about.
    @Test func balancesVoicesTheWayItJudgesThem() throws {
        var s = beat()
        let st = AudioStore()
        let n = 384_000
        func hum(_ hz: Double) -> [Float] {
            (0..<n).map { i in
                let t = Double(i) / 48000
                let on = t.truncatingRemainder(dividingBy: 0.5) < 0.42
                return on ? Float(sin(2 * .pi * hz * t) + 0.5 * sin(4 * .pi * hz * t) + 0.3 * sin(6 * .pi * hz * t)) * 0.2 : 0
            }
        }
        for (i, v) in ["Lead", "Double"].enumerated() {
            st.insert(v, [hum(220 + Double(i) * 1.5)])
            s.files.append(AudioFile(id: v, name: v, seconds: 8, channels: 1))
            s.tracks.insert(Track(id: v, name: v, kind: .audio, volume: i == 0 ? -2 : -9), at: 0)
            s.sections[0].parts[v] = Part(clips: [
                AudioClip(
                    name: v, start: 0, length: 8 * s.tempo / 60, takes: [Take(name: "Take 1", file: v, offset: 0)], tempo: s.tempo,
                    stretch: .voice)
            ])
        }
        let l = Balancer.levels(s, store: st)
        #expect(abs((l["Lead"]! - l["Double"]!) - 7) < 0.2, "a double keeps its distance: \(l)")
        for (t, v) in l { s.tracks[s.trackIndex(t)!].volume = v }
        let said = Ear.listen(s, store: st, scope: .song, title: "it")
        #expect(said.contains("Lead while singing") && said.contains("this is right"), "\(said)")
        #expect(said.contains("Double sings along with Lead"), "\(said)")
    }
    @Test func describesEverything() throws {
        for st in Starter.all {
            let s = Library.song(st)
            let f = Focus(track: s.parts.first?.id, section: s.sections[0].id, use: s.arrangement[0].id)
            #expect(Describe.overview(s, f).contains(s.name))
            for t in s.parts {
                for x in s.sections { _ = Describe.part(t, Place(x.id), s) }
                #expect(!Describe.controls(t, s).isEmpty)
            }
        }
        for k in Catalog.kinds where k != "controls" {
            let r = try Catalog.find(k, nil, track: nil, nil)
            #expect(!r.isEmpty)
        }
        let r = try Catalog.find("sounds", "808", track: nil, nil)
        #expect(r.contains("808 Sub (Bass): clean"))
        let s = beat()
        #expect(Ear.listen(s, store: AudioStore(), scope: .section(s.sections[0].id, use: nil), title: "it").contains("LUFS"))
    }
}

@Suite struct HandworkTests {
    private func ops(_ l: [JSON], _ s: inout Song) throws { _ = try Changes.apply(l, to: &s, Focus(section: s.sections[0].id)) }
    @Test func singleStepsAndRows() throws {
        var s = beat()
        try ops([["op": "hits", "track": "Drums", "drum": "Kick", "hits": "1:1 v127, 1:2.33 v51, 2:4 r3 c50"]], &s)
        let d = try s.find(track: "Drums", Focus()).id
        let k = s.rhythm(s.sections[0].parts[d]!.lanes[0].rhythm)!.hits
        #expect(
            k.count == 3 && abs(k[1].velocity - 0.4) < 0.005 && abs(k[1].time - 4.0 / 3) < 0.001 && k[2].roll == 3 && k[2].chance == 0.5)
        try ops(
            [
                ["op": "hits", "track": "Drums", "drum": "Kick", "hits": "1:1", "mode": "remove"],
                ["op": "drum_row", "track": "Drums", "drum": "Snare", "change_to": "Clap", "muted": true],
            ], &s)
        let l = s.sections[0].parts[d]!.lanes
        #expect(s.rhythm(l[0].rhythm)!.hits.count == 2 && l[1].name == "Clap" && l[1].muted)
        try ops([["op": "edit_pattern", "steps": "1/32", "swing": 60, "color": 3, "double": true]], &s)
        #expect(
            s.sections[0].bars == 8 && s.sections[0].color == 3 && s.sections[0].parts.values.allSatisfy { s.feel($0.feel)?.swing == 60 }
                && s.rhythm(s.sections[0].parts[d]!.lanes[0].rhythm)!.grid == 0.125)
        try ops([["op": "edit_pattern", "clear": true]], &s)
        #expect(s.sections[0].parts[d]!.lanes.count == 3 && s.sections[0].parts.count == 1)
    }
    @Test func singleBlocks() throws {
        var s = beat()
        let n = JSON.string(s.sections[0].name)
        try ops(
            [
                ["op": "playlist", "blocks": [["pattern": n, "bar": 1], ["pattern": n, "bar": 9]]],
                ["op": "edit_block", "pattern": n, "bar": 9, "to_bar": 5, "to_row": 2, "bars": 2, "transpose": -12],
                ["op": "edit_block", "pattern": n, "bar": 1, "copy": true, "to_bar": 20, "muted": true],
                ["op": "edit_block", "pattern": n, "bar": 5, "unique": true],
            ], &s)
        let p = s.placed.sorted { $0.start < $1.start }
        #expect(
            p.map(\.start) == [0, 16, 76] && p[1].length == 8 && p[1].use.row == 1 && p[1].use.variation.transpose == -12
                && p[2].use.muted == true && s.sections.count == 2 && p[1].use.section != p[0].use.section)
        try ops([["op": "edit_block", "pattern": n, "bar": 20, "remove": true]], &s)
        #expect(s.arrangement.count == 2)
    }
    @Test func trimsSplitsSolosAndQuantizes() throws {
        var s = beat()
        let n = JSON.string(s.sections[0].name)
        let d = try s.find(track: "Drums", Focus()).id
        let k = try s.find(track: "Keys", Focus()).id
        try ops(
            [
                ["op": "playlist", "blocks": [["pattern": n, "bar": 1, "bars": 8]]], ["op": "edit_block", "pattern": n, "split_at": 6],
                ["op": "edit_block", "pattern": n, "bar": 6, "front": 7],
            ], &s)
        #expect(s.placed.map(\.start) == [0, 24] && s.placed.map(\.end) == [20, 32] && s.placed[1].skip == 8)
        try ops([["op": "drum_row", "track": "Drums", "drum": "Kick", "solo": true]], &s)
        #expect(s.track(d)!.solo && s.track(d)!.soloPads == [36])
        try ops([["op": "drum_row", "track": "Drums", "drum": "Kick", "solo": false]], &s)
        #expect(!s.track(d)!.solo && s.track(d)!.soloPads == nil)
        try ops(
            [
                ["op": "notes", "track": "Keys", "notes": "1:1.1 C4 1, 1:2.95 E4 1"], ["op": "quantize", "track": "Keys", "grid": "1/8"],
                ["op": "groove", "track": "Keys", "swing": 58, "humanize": 6, "delay": -8],
            ], &s)
        #expect(
            NoteEdit.notes(s.sections[0].parts[k]!, in: s.context(Place(s.sections[0].id))!, rhythms: s.rhythms).map(\.time) == [0, 2]
                && s.feel(s.sections[0].parts[k]!.feel)!.push == -8)
    }
    @Test func notesTunedByHandAreSeen() throws {
        // Setting notes replaces the ones that are there, so an assistant has to know about them. It once wiped them without a word.
        var s = Song(name: "v", tempo: 120, key: Key(0, .major))
        let t = Track(id: "v", name: "Voice", kind: .audio)
        s.tracks = [t, Track(id: Song.masterID, name: "M", kind: .master)]
        var c = AudioClip(name: "Voice", start: 0, length: 16, takes: [Take(id: "1", name: "Take 1", file: "x", offset: 0)], tempo: 120)
        c.tuning.on = true
        c.tuning.edits = [PitchEdit(time: 2, pitch: 64, take: "1"), PitchEdit(time: 0.75, pitch: 57, take: "1")]
        var x = Section(id: "a", name: "a", bars: 4)
        x.parts["v"] = Part(clips: [c])
        s.sections = [x]
        s.arrangement = [SectionUse(section: "a", at: 0, row: 0)]
        let said = Describe.part(t, Place("a"), s)
        #expect(said.contains("notes tuned by hand: 1:2.5 A3, 2:1 E4"), "\(said)")
    }
    @Test func recordingsAndWords() throws {
        var s = beat()
        let t = Track(name: "Voice", kind: .audio)
        s.tracks.insert(t, at: 0)
        s.sections[0].parts[t.id] = Part(clips: [
            AudioClip(
                name: "Take", start: 0, length: 16,
                takes: [Take(name: "Take 1", file: "a", offset: 0), Take(name: "Take 2", file: "a", offset: 8)], tempo: 100)
        ])
        try ops(
            [
                [
                    "op": "recording", "track": "Voice", "level": -3, "fade_in": "200 ms",
                    "use_takes": [["take": "Take 1", "from": "1:1", "to": "3:1"]],
                    "tune": ["to": "chords", "amount": 60, "notes": "2:1 C4"],
                ]
            ], &s)
        let c = s.sections[0].parts[t.id]!.clips[0]
        #expect(
            c.gain == -3 && c.fadeIn == 0.2 && c.comp.count == 2 && c.comp[0].take == c.takes[0].id && c.tuning.on
                && c.tuning.strength == 0.6 && c.tuning.edits[0].pitch == 60)
        try ops(
            [
                ["op": "lyrics", "mode": "all", "text": "one\ntwo"], ["op": "lyrics", "line": 1, "text": "and a half"],
                ["op": "lyrics", "mode": "replace", "line": 3, "text": "three"],
            ], &s)
        #expect(s.lyrics == "one\nand a half\nthree")
        try ops(
            [
                ["op": "note_length", "track": "Keys", "length": "staccato", "amount": 30], ["op": "song", "key": "find"],
                ["op": "chords", "read_from": "Keys"],
            ], &s)
    }
}

/// What an ear catches at once, found from the notes.
@Suite struct CriticTests {
    private func verdict(_ ops: [JSON], bars: Int = 4, key: Key = Key(0, .minor)) throws -> Critic.Verdict {
        var s = Library.song(Starter.all[0])
        s.key = key
        s.tempo = 140
        s.sections[0].bars = bars
        let was = s
        try Changes.apply(ops, to: &s, Focus(section: s.sections[0].id))
        return Critic.review(ops, from: was, to: s)
    }
    private let guitar =
        "1:1 C3 3 v114, 1:1.5 G3 2 v70, 1:2 C4 2 v76, 1:2.5 Eb4 2 v102, 1:3.5 G4 1.5 v89, 2:1 Ab2 3 v112, 2:1.5 Eb3 2 v70, 2:2 C4 2 v76, 2:2.5 Eb4 2 v99, 2:3.5 G4 1.5 v89, 3:1 C3 3 v114, 3:1.5 G3 2 v70, 3:2 C4 2 v76, 3:2.5 Eb4 2 v102, 3:3.5 G4 1.5 v89, 4:1 Ab2 3 v112, 4:1.5 Eb3 2 v70, 4:2 C4 2 v76, 4:2.5 Eb4 2 v99, 4:3.5 C4 1.5 v89"
    private func beat(guitar g: String, bass: String, kick: String = "X.........x.....", snare: String = "........X.......") -> [JSON] {
        [
            ["op": "chords", "chords": "Cm | Ab | Cm | Ab"], ["op": "add_track", "name": "Guitar", "sound": "Clean Electric"],
            ["op": "add_track", "name": "Drums", "sound": "Trap Kit"], ["op": "add_track", "name": "808", "sound": "808 Sub"],
            ["op": "notes", "track": "Guitar", "notes": .string(g)],
            [
                "op": "drums", "track": "Drums",
                "lines": ["Kick": .string(kick), "Snare": .string(snare), "Closed hat": "X.x.X.x.X.x.X.o."],
            ], ["op": "notes", "track": "808", "notes": .string(bass)],
        ]
    }
    /// A plain loop that repeats is how these styles work. It used to be sent back until it was strange.
    @Test func lovesALoop() throws {
        let v = try verdict(beat(guitar: guitar, bass: "1:1 C2 2.5, 1:3.5 C2 1, 2:1 Ab1 2.5, 3:1 C2 2.5, 3:3.5 C2 1, 4:1 Ab1 2.5"))
        #expect(v.serious.isEmpty, "\(v.serious)")
    }
    @Test func hearsWrongNotes() throws {
        // The bass line the old re-pitching bug made out of a good one.
        let v = try verdict(beat(guitar: guitar, bass: "1:1 E2 2.5, 2:1 G1 2.5, 3:1 Db2 2.5, 4:1 D2 2.5"))
        #expect(v.serious.contains { $0.contains("clash by a semitone") })
        #expect(v.serious.contains { $0.contains("aren't in the chord") })
        #expect(v.serious.contains { $0.contains("outside C minor") })
    }
    @Test func hearsAGrooveThatNeverSettles() throws {
        let v = try verdict(
            beat(
                guitar: guitar, bass: "1:1 C2 2, 2:1 Ab1 2, 3:1 C2 2, 4:1 Ab1 2",
                kick: "X..x..X...x.....|.x...x....X..x..|..X.x....x.x....|.....X.x....X.x.",
                snare: "....X...........|...........X....|.X......X.......|......X.......X."))
        #expect(v.serious.contains { $0.contains("kick") } && v.serious.contains { $0.contains("snare") }, "\(v.serious)")
    }
    @Test func wantsSomethingThatComesBack() throws {
        let v = try verdict(
            beat(
                guitar:
                    "1:1 C4 1, 1:2.25 Eb4 0.5, 1:4 G4 1, 2:1.75 C4 0.5, 2:3.5 Ab4 1, 3:2 Eb4 1, 3:3.25 F4 0.5, 3:4.5 G4 0.5, 4:1.25 C4 1, 4:2.75 D4 0.5",
                bass: "1:1 C2 2, 2:1 Ab1 2, 3:1 C2 2, 4:1 Ab1 2"))
        #expect(v.serious.contains { $0.contains("never comes back") }, "\(v.serious)")
    }
    private func drums(_ l: [String: JSON]) -> [JSON] {
        [["op": "add_track", "name": "Drums", "sound": "Trap Kit"], ["op": "drums", "track": "Drums", "lines": .object(l)]]
    }
    /// Every one of these was sent back on Christmas Day 2026, the first one straight from a real record.
    @Test func letsBuildsDropsAndFillsPass() throws {
        for l: [String: JSON] in [
            ["Kick": "X...X...X...X...", "Clap": "................|................|................|.......XX.X....."],
            ["Kick": "................|................|X..x..X.X..x..X.|X..x..X.X..x...."],
            [
                "Snare": "x...x...x...x...|x...x...x...x...|x.x.x.x.x.x.x.x.|xxxxxxxx........",
                "Kick": "X.......X.......|X.......X.......|X...X...X...X...|X...X...........",
            ], ["Kick": "X...X...X...X...|X...X...X...X...|................|................"],
            ["Clap": "...o..o....o..o.|...o..o....o..o.|...o..o....o..o.|...o..o....XX.X."],
            ["Snare": "................|................|................|x...x...4...8..."],
        ] {
            let v = try verdict(drums(l))
            #expect(v.serious.isEmpty, "\(l): \(v.serious)")
        }
    }
    private func tune(_ n: String, chords: String, key: Key, sound: String = "Grand Piano") throws -> [String] {
        try verdict(
            [
                ["op": "chords", "chords": .string(chords)], ["op": "add_track", "name": "Piano", "sound": .string(sound)],
                ["op": "notes", "track": "Piano", "notes": .string(n)],
            ], key: key
        ).serious
    }
    /// The hook that was called a scary video game Halloween theme.
    @Test func hearsHalloween() throws {
        let scary =
            "1:1 F4 1 v108, 1:1 F5 1 v121, 1:2 Db4 0.5 v89, 1:2 Db5 0.5 v102, 1:3 F4 1 v108, 1:3 F5 1 v121, 2:1 Gb4 1.5 v108, 2:1 Gb5 1.5 v121, 2:3 Db4 1 v102, 2:3 Db5 1 v114, 3:1 Eb4 1 v108, 3:1 Eb5 1 v121, 3:3 Gb4 1 v108, 3:3 Gb5 1 v121, 4:1 A4 1.5 v108, 4:1 A5 1.5 v121, 4:3 Eb4 1 v102, 4:3 Eb5 1 v114"
        let s = try tune(scary, chords: "Bbm | Gb | Ebm7 | F7", key: Key(10, .minor))
        #expect(s.contains { $0.contains("Halloween") }, "\(s)")
        #expect(s.contains { $0.contains("octaves") }, "\(s)")
        // The same tune, played once and without the sharpened note, is fine. So is a key that asks for it.
        let calm =
            "1:1 F4 1.5 v102, 1:2.5 Db4 0.5 v76, 2:1 Gb4 1.5 v102, 2:3 Db4 1 v89, 3:1 Eb4 1.5 v102, 3:2.5 Gb4 0.5 v76, 4:1 Ab4 1.5 v102, 4:3 Eb4 1 v89"
        #expect(try tune(calm, chords: "Bbm | Gb | Ebm7 | Fm7", key: Key(10, .minor)).isEmpty)
        #expect(try !tune(scary, chords: "Bbm | Gb | Ebm7 | F7", key: Key(10, .harmonicMinor)).contains { $0.contains("Halloween") })
    }
    @Test func noticesTheSameOldRhythm() throws {
        let crutch = (1...4).flatMap { b in ["1", "1.75", "2.5", "3", "3.75", "4.5"].map { "\(b):\($0) C4 0.5" } }.joined(separator: ", ")
        #expect(try tune(crutch, chords: "Cm", key: Key(0, .minor)).contains { $0.contains("nobody has thought of one") })
        // Eighths belong to everybody.
        let eighths = (1...4).flatMap { b in (0..<8).map { "\(b):\(Double($0) / 2 + 1) C4 0.5" } }.joined(separator: ", ")
        #expect(try !tune(eighths, chords: "Cm", key: Key(0, .minor)).contains { $0.contains("nobody has thought of one") })
    }
    @Test func wantsASongToMove() throws {
        var s = ComposrAssistTests.beat()
        let n = JSON.string(s.sections[0].name)
        let was = s
        let same: [JSON] = [["op": "playlist", "blocks": .array((0..<8).map { ["pattern": n, "bar": .number(Double($0 * 4 + 1))] })]]
        try Changes.apply(same, to: &s, Focus())
        #expect(Critic.review(same, from: was, to: s).serious.contains { $0.contains("Bars 1 to 32") })
        var t = was
        let moves: [JSON] = [
            ["op": "add_pattern", "name": "B", "copy": n], ["op": "clear", "track": "Keys", "pattern": "B"],
            ["op": "playlist", "blocks": .array((0..<8).map { ["pattern": $0 % 4 > 1 ? "B" : n, "bar": .number(Double($0 * 4 + 1))] })],
        ]
        try Changes.apply(moves, to: &t, Focus())
        #expect(Critic.review(moves, from: was, to: t).serious.isEmpty)
    }
    /// A guitar added to swung drums came out straight.
    @Test func newPartsJoinTheGroove() throws {
        var s = ComposrAssistTests.beat()
        let f = Focus(section: s.sections[0].id)
        try Changes.apply(
            [
                ["op": "groove", "track": "all", "swing": 58], ["op": "add_track", "name": "Guitar", "sound": "Nylon Guitar"],
                ["op": "notes", "track": "Guitar", "notes": "1:1 C4 1, 1:2.75 Eb4 1"],
            ], to: &s, f)
        let g = try s.find(track: "Guitar", f).id
        #expect(s.feel(s.sections[0].parts[g]!.feel)!.swing == 58)
        var t = ComposrAssistTests.beat()
        try Changes.apply(
            [
                ["op": "groove", "track": "Bass", "delay": 12], ["op": "add_track", "name": "Guitar", "sound": "Nylon Guitar"],
                ["op": "notes", "track": "Guitar", "notes": "1:1 C4 1"],
            ], to: &t, Focus(section: t.sections[0].id))
        #expect(t.sections[0].parts[try t.find(track: "Guitar", f).id]!.feel == "straight")
    }
    @Test func holdsABeatAgainstARecord() throws {
        let s = ComposrAssistTests.beat()
        let at = PlayScope.section(s.sections[0].id, use: nil)
        func hear(_ t: Target) -> String { Ear.listen(s, store: AudioStore(), scope: at, title: "it", like: t) }
        let bright = hear(Target(name: "Real", loud: -8, bands: [-20, -20, -20, -14, -14], width: 0.3, drums: 0, bass: -20, tunes: -20))
        #expect(
            bright.contains("Against \"Real\"") && bright.contains("Highs") && bright.contains("Bass:") && bright.contains("Width"),
            "\(bright)")
        #expect(!Ear.listen(s, store: AudioStore(), scope: at, title: "it").contains("Against"))
    }
    /// Loudness and balance matched once, and a beat with the wrong sound was called close to the song.
    @Test func holdsTheMelodicSoundAgainstARecord() throws {
        let s = ComposrAssistTests.beat()
        let at = PlayScope.section(s.sections[0].id, use: nil)
        let real = Timbre(tone: (0..<22).map { Double($0) * 2 - 20 }, fade: -1, pace: 9, width: 0.95)
        let t = Target(
            name: "Real", loud: -8, bands: [-20, -20, -20, -14, -14], width: 0.3, drums: 0, bass: -20, tunes: -20, tune: real,
            tempo: s.tempo * 1.25)
        let said = Ear.listen(s, store: AudioStore(), scope: at, title: "it", like: t)
        #expect(said.contains("Melodic parts are") && said.contains("Tempo:") && said.contains("Colour"), "\(said)")
        #expect(real.gaps(to: real).isEmpty)
        var twice = t
        twice.tempo = s.tempo * 2
        #expect(!Ear.listen(s, store: AudioStore(), scope: at, title: "it", like: twice).contains("Tempo:"))
    }
    @Test func chordsMayHoldTheirOwnSemitones() throws {
        let v = try verdict(
            [
                ["op": "chords", "chords": "Abmaj7"], ["op": "add_track", "name": "Keys", "sound": "Suitcase EP"],
                ["op": "add_track", "name": "Bass", "sound": "Finger Bass"],
                ["op": "notes", "track": "Keys", "notes": "1:1 [G3 C4 Eb4] 4"], ["op": "notes", "track": "Bass", "notes": "1:1 Ab1 4"],
            ], bars: 1)
        #expect(v.serious.isEmpty, "\(v.serious)")
    }
    @Test func knowsAboutVoices() throws {
        #expect(Craft.find("vocals recording").contains("VOCALS"))
        var s = ComposrAssistTests.beat()
        let f = Focus(section: s.sections[0].id)
        _ = try Changes.apply(
            [
                ["op": "lyrics", "mode": "all", "text": "[Hook]\nhold on\nlet go"],
                ["op": "lyrics", "mode": "cues", "cues": ["2": "3:1", "3": "4:2.5"]],
                ["op": "add_pattern", "name": "Voice", "bars": 200, "color": 3],
            ], to: &s, f)
        #expect(s.lyrics == "[Hook]\n▸3.1 hold on\n▸4.2.5 let go" && s.sections.last!.bars == 200)
        #expect(throws: AssistError.self) { try Changes.apply([["op": "lyrics", "mode": "cues", "cues": ["1": "3:1"]]], to: &s, f) }
    }
    @Test func leavesTheMusicianAlone() throws {
        #expect(try verdict([["op": "song", "tempo": 90]]).isClean)
        var s = beat_()
        let was = s
        let ops: [JSON] = [["op": "edit_track", "track": "Keys", "volume": -3]]
        try Changes.apply(ops, to: &s, Focus(section: s.sections[0].id))
        #expect(Critic.review(ops, from: was, to: s).isClean)
    }
    private func beat_() -> Song { ComposrAssistTests.beat() }
    @Test func knowsTheStylesPeopleAskFor() {
        for (q, n) in [
            ("Lil Peep", "EMO RAP"), ("sad guitar beat", "EMO RAP"), ("24kGoldn 3, 2, 1", "POP RAP"), ("dancehall", "DANCEHALL"),
            ("all night raf camora", "GERMAN DANCEHALL RAP"), ("like 187 and Bonez MC", "GERMAN DANCEHALL RAP"),
            ("something like Sean Paul", "DANCEHALL"), ("afrobeats", "AFROBEATS"), ("dark trap", "TRAP"), ("uk drill", "DRILL"),
            ("dance", "HOUSE"), ("Pashanim", "BERLIN RAP"), ("pashanim lounge musik type beat", "BERLIN RAP"),
        ] {
            let t = Craft.find(q).components(separatedBy: "\n\n").dropFirst().joined(separator: "\n\n")
            #expect(t.hasPrefix(n), "\(q): \(t.prefix(20))")
        }
        #expect(Craft.find(nil).contains("Trap"))
        #expect(Craft.find("zydeco").contains("No notes"))
        // A country isn't a style: asked only for German rap, both kinds are told.
        #expect(Craft.find("german rap lounge").contains("BERLIN RAP") && Craft.find("german rap lounge").contains("GERMAN DANCEHALL RAP"))
    }
    /// Every sound a note names has to exist, or the advice sends people looking for nothing.
    @Test func notesNameRealSounds() {
        for n in SoundNotes.text.keys { #expect(Library.exists(n), "\(n)") }
        for n in [
            "Clean Electric", "Crunch Guitar", "Tape Strings", "Bell Pluck", "FM Bell", "Sine Lead", "Super Saw", "Saw Lead",
            "808 Distorted", "808 Sub", "Spiccato Strings", "Suitcase EP", "Log Drum", "Tropical Pluck", "Analog Bass", "Reese Bass",
            "Detuned Lead", "G-Funk Whistle", "Trap Kit", "Phonk Kit",
        ] { #expect(Library.exists(n) && (Craft.styles.contains { $0.text.contains(n) }), "\(n)") }
        #expect(SoundNotes.search("bells dark").contains { $0.name == "Frozen Bells" })
        #expect(SoundNotes.search("808 bass keys piano").count > 5)
        #expect(SoundNotes.about(Library.preset("Glockenspiel")).contains("Christmas"))
    }
}

@Suite struct ProtocolTests {
    private func send(_ m: MCP, _ s: String) async -> JSON { await m.handle(Data(s.utf8)).flatMap { JSON.parse($0) } ?? .null }
    @Test func speaksMCP() async {
        let m = MCP { t, a, c in Reply("\(t) \(a["x"].text ?? "") \(c)", failed: t == "undo") }
        let i = await send(
            m,
            #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"1"}}}"#
        )
        #expect(
            i["result"]["protocolVersion"].text == "2025-06-18" && i["id"].number == 0
                && i["result"]["instructions"].text?.contains("bandmate") == true)
        #expect(await m.handle(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)) == nil)
        let l = await send(m, #"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#)["result"]["tools"].list!
        #expect(l.count == Tools.all.count && l.allSatisfy { $0["inputSchema"]["type"].text == "object" })
        let c = await send(m, #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"look","arguments":{"x":"y"}}}"#)
        #expect(c["result"]["content"].list?[0]["text"].text == "look y Claude Code" && c["result"]["isError"].bool == false)
        #expect(
            await send(m, #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"undo"}}"#)["result"]["isError"].bool == true)
        #expect(
            await send(m, #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"nope"}}"#)["error"]["code"].number == -32602)
        #expect(await send(m, "{oops")["error"]["code"].number == -32700)
        #expect(await send(m, #"{"jsonrpc":"2.0","id":5,"method":"x/y"}"#)["error"]["code"].number == -32601)
    }
    /// A model can write any number. None of them may bring the app down.
    @Test func absurdNumbersAreRefused() {
        for n in ["1e30", "-1e300", "1e12", "\"nan\"", "\"inf\""] { #expect(JSON.parse("{\"x\": \(n)}")!["x"].number == nil, "\(n)") }
        #expect(JSON.parse("{\"x\": \"12.5\"}")!["x"].number == 12.5)
        let big: JSON = .number(1e30)
        let s = ComposrAssistTests.beat()
        let f = Focus(section: s.sections[0].id)
        let p = JSON.string(s.sections[0].name)
        for o in [
            ["op": "playlist", "blocks": [["pattern": p, "bar": 1, "row": big]]],
            ["op": "playlist", "blocks": [["pattern": p, "bar": 1, "transpose": big]]], ["op": "edit_block", "pattern": p, "row": big],
            ["op": "drums", "bars": [big], "lines": ["Kick": "x..."]],
        ] as [JSON] {
            var t = s
            #expect(throws: AssistError.self) { try Changes.apply([o], to: &t, f) }
            #expect(t == s)
        }
        var t = s
        #expect(throws: Never.self) {
            try Changes.apply([["op": "playlist", "blocks": [["pattern": p, "bar": 2, "row": .null, "transpose": -3]]]], to: &t, f)
        }
        #expect(t.arrangement.count == 1 && t.arrangement[0].variation.transpose == -3 && t.arrangement[0].row == 0)
    }
    @Test func saysItsRealVersion() async throws {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Info.plist")
        let i = try PropertyListSerialization.propertyList(from: Data(contentsOf: u), format: nil) as? [String: Any]
        #expect(i?["CFBundleShortVersionString"] as? String == MCP.version)
    }
    @Test func voicesCanBeMendedAndMultiplied() throws {
        var s = Song(name: "v", tempo: 120, key: Key(0, .major))
        func clip(_ f: String) -> Part {
            Part(clips: [
                AudioClip(name: f, start: 4, length: 32, takes: [Take(name: "Take 1", file: f, offset: 0)], tempo: 120, stretch: .voice)
            ])
        }
        s.tracks = [
            Track(id: "l", name: "Lead", kind: .audio), Track(id: "d", name: "Double", kind: .audio),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        s.sections = [Section(id: "p", name: "Vocals", bars: 9, parts: ["l": clip("a"), "d": clip("b")])]
        let f = Focus(track: "l", section: "p")
        func run(_ o: JSON) throws -> [String] { try Changes.apply([o], to: &s, f) }
        _ = try run([
            "op": "recording", "track": "Lead", "pattern": "Vocals", "isolate": 90, "breaths": 40,
            "harmonies": [["steps": 2], ["steps": -3, "pan": 40]], "harmonies_bars": "2-3, 5",
        ])
        let c = s.sections[0].parts["l"]!.clips[0]
        #expect(c.repair == VoiceRepair(isolate: 0.9, breaths: 0.4) && c.harmonies?.voices.map(\.steps) == [2, -3])
        #expect(
            c.harmonies?.only == [Harmonies.Stretch(0, 8), Harmonies.Stretch(12, 16)] && c.harmonies?.bars(start: 4, bar: 4) == "2–3, 5")
        _ = try run(["op": "recording", "track": "Double", "pattern": "Vocals", "align_to": "Lead", "align_amount": 80])
        #expect(s.sections[0].parts["d"]!.clips[0].align == Alignment(to: "l", amount: 0.8))
        #expect(Describe.part(s.tracks[1], Place("p"), s).contains("timing follows Lead 80%"))
        _ = try run(["op": "recording", "track": "Lead", "pattern": "Vocals", "isolate": 0, "breaths": 0, "harmonies": []])
        #expect(s.sections[0].parts["l"]!.clips[0].repair == nil && s.sections[0].parts["l"]!.clips[0].harmonies == nil)
        _ = try run(["op": "vocal_preset", "track": "Lead", "preset": "emo rap"])
        #expect(s.tracks[0].effects.map(\.type).contains("doubler") && s.sections[0].parts["l"]!.clips[0].tuning.on)
        _ = try run(["op": "match_tone", "track": "Lead", "to": "x", "settings": ["b3": 2.5], "amount": 50])
        let e = s.tracks[0].effects
        let m = e.firstIndex { $0.type == "match" }
        #expect(m != nil && e[m!].params == ["b3": 2.5, "mix": 0.5] && m! < e.firstIndex { $0.type == "doubler" }!)
        _ = try run(["op": "effect", "track": "Lead", "effect": "Vocoder", "carrier": "Double"])
        #expect(s.tracks[0].effects.last?.sidechain == "d")
        for bad in [
            ["op": "recording", "track": "Lead", "pattern": "Vocals", "align_to": "Lead"],
            ["op": "vocal_preset", "track": "Lead", "preset": "Opera"], ["op": "match_tone", "track": "Lead", "to": "x"],
            ["op": "recording", "track": "Lead", "pattern": "Vocals", "harmonies": [["steps": 2, "speed": 3]]],
        ] as [JSON] { #expect(throws: AssistError.self) { try run(bad) } }
        #expect(
            try Catalog.find("effects", "vocal preset", track: nil, nil).contains("Telephone")
                && Catalog.find("effects", "nasal", track: nil, nil).contains("Resonance control"))
    }
    @Test func aiCanDoWhatAPersonCan() {
        for p in Tools.parity { #expect(Tools.exists(p.ai), "\(p.person): \(p.ai)") }
        let used = Set(Tools.parity.map(\.ai))
        for op in Changes.names
        where !["add_pattern", "add_track", "clear", "mute_part", "velocity", "duplicate_track", "delete_track", "balance"].contains(op) {
            #expect(used.contains("change \(op)"), "\(op) isn't in the parity list")
        }
    }
    @Test func guideCoversEveryOp() {
        for k in Changes.all.keys { #expect((Tools.guide + Tools.rest).contains(k), "\(k) isn't explained") }
    }
    /// Claude Code cuts longer texts off without a word, and what's cut isn't known to anyone.
    @Test func nothingIsTooLongToArrive() {
        #expect(Tools.instructions.utf8.count < Tools.most)
        for t in Tools.all {
            #expect(t.about.utf8.count < Tools.most, "\(t.name)")
            for (k, p) in t.input["properties"].object ?? [:] {
                #expect((p["description"].text ?? "").utf8.count < Tools.most, "\(t.name) \(k)")
            }
        }
        #expect(Tools.instructions.contains("\"how\"") && (try? Catalog.find("how", nil, track: nil, nil)) == Tools.how)
    }
    @Test func socketCarriesCalls() {
        let p = NSTemporaryDirectory() + "t\(getpid()).sock"
        let s = Wire.Server(path: p) { t, a, c in Reply("\(t):\(a["n"].text ?? ""):\(c)") }
        #expect(Wire.ask("look", .null, client: "x", path: p) == nil)
        #expect(s.start())
        #expect(!Wire.Server(path: p) { _, _, _ in Reply("") }.start())
        var st = stat()
        #expect(stat(p, &st) == 0 && st.st_mode & 0o777 == 0o600)
        let big = String(repeating: "é\n", count: 100_000)
        #expect(Wire.ask("change", ["n": .string(big)], client: "me", path: p)?.text == "change:\(big):me")
        s.stop()
        #expect(!FileManager.default.fileExists(atPath: p))
    }
    /// Whoever searches, by hand or through an assistant, finds a sound by what musicians call it.
    @Test func soundsAreFoundByTheirNicknames() throws {
        for (q, n) in [
            ("rhodes", "Suitcase EP"), ("wurli", "Reed EP"), ("e-piano", "Electric Piano"), ("hammond", "Jazz Organ"),
            ("vibes", "Vibraphone"), ("supersaw", "Super Saw"), ("tr-808", "808 Sub"),
        ] {
            #expect(SoundNotes.named(q).contains { $0.name == n }, "\(q)")
            #expect(try Catalog.find("sounds", q, track: nil, nil).contains(n), "\(q) for an assistant")
        }
        #expect(SoundNotes.named("zzz").isEmpty)
        #expect(SoundNotes.named("grand").first?.name == "Grand Piano")
        #expect(SoundNotes.named("gr").allSatisfy { ($0.name + $0.category + $0.tags.joined()).lowercased().contains("gr") })
    }
    /// A recording that begins at bar 3 is talked about in bars of the pattern, as it's drawn, also inside it.
    @Test func placesInARecordingAreBarsOfThePattern() throws {
        var s = Song(name: "v", tempo: 120, key: Key(0, .major))
        let t = Track(id: "v", name: "Voice", kind: .audio)
        s.tracks = [t, Track(id: Song.masterID, name: "M", kind: .master)]
        s.sections = [Section(id: "a", name: "a", bars: 4)]
        s.arrangement = [SectionUse(section: "a", at: 0, row: 0)]
        var c = AudioClip(
            name: "Voice", start: 8, length: 8,
            takes: [Take(id: "1", name: "Take 1", file: "x", offset: 0), Take(id: "2", name: "Take 2", file: "y", offset: 0)], tempo: 120)
        c.comp = [CompSpan(start: 0, take: "2")]
        s.sections[0].parts["v"] = Part(clips: [c])
        func now() -> AudioClip { s.sections[0].parts["v"]!.clips[0] }
        func run(_ o: [String: JSON]) throws {
            var q = o
            q["op"] = "recording"
            q["track"] = "Voice"
            try Changes.apply([.object(q)], to: &s, Focus(section: "a"))
        }
        try run(["use_takes": [["take": "Take 1", "from": "3:1", "to": "4:1"]], "tune": ["notes": "4:2 C4"]])
        #expect(now().comp.map(\.take) == ["1", "2"] && now().comp.map(\.start) == [0, 4])
        #expect(abs((now().tuning.edits.first?.time ?? 0) - 2.5) < 1e-6 && now().tuning.edits.first?.take == "2")
        #expect(now().tuning.on && now().tuning.strength == 0, "one note tuned by hand doesn't correct the others")
        try run(["tune": ["on": true]])
        #expect(now().tuning.strength == 0.8)
        let d = Describe.part(t, Place("a"), s)
        #expect(d.contains("Take 1 3:1 to 4:1") && d.contains("4:2 C4"), "\(d)")
        #expect(throws: AssistError.self) { try run(["use_takes": [["take": "Take 1", "from": "1:1", "to": "2:1"]]]) }
        #expect(throws: AssistError.self) { try run(["tune": ["notes": "1:2 C4"]]) }
    }
}

/// Single sung notes and stretches of a recording, the way Claude takes hold of them.
@Suite struct SungNoteTests {
    static func song() -> (Song, AudioStore) {
        let st = AudioStore()
        var x: [Float] = []
        var ph = 0.0
        // Three notes with gaps: on beats 1, 3 and 5 at 120 bpm, 1.2 beats long.
        for m in [57.0, 60, 64] {
            for i in 0..<48000 {
                ph += Pitch.frequency(m) / 48000
                let e = i < 28800 ? min(1, Double(min(i, 28800 - i)) / 480) : 0
                x.append(Float((1...8).reduce(0.0) { $0 + sin(2 * .pi * ph * Double($1)) / Double($1) } * 0.25 * e))
            }
        }
        st.insert("f", [x])
        var s = Song(name: "t", tempo: 120)
        s.tracks = [Track(id: "v", name: "Voice", kind: .audio), Track(id: Song.masterID, name: "Master", kind: .master)]
        let c = AudioClip(
            id: "c", name: "Voice", start: 0, length: 6, takes: [Take(id: "a", name: "Take 1", file: "f", offset: 0)], tempo: 120,
            stretch: .voice)
        s.sections = [Section(id: "p", name: "Vocals", bars: 4, parts: ["v": Part(clips: [c])])]
        return (s, st)
    }
    @Test func holdsMovesAndSilencesSungNotes() throws {
        var (s, st) = Self.song()
        let f = Focus(track: "v", section: "p")
        func run(_ k: String, _ v: JSON) throws -> String {
            try Changes.apply([.object(["op": "recording", "track": "Voice", k: v])], to: &s, f, store: st)[0]
        }
        func notes() -> [(from: Double, to: Double)] {
            let c = s.sections[0].parts["v"]!.clips[0]
            return st.sung(c).notes.map { (c.bend.heard($0.start) * 2, c.bend.heard($0.end) * 2) }
        }
        let a = try run("sung_notes", [["at": "1:3", "length": 1.8]])
        #expect(a.contains("C4") && abs(notes()[1].to - notes()[1].from - 1.8) < 0.02, "\(a)")
        _ = try run("sung_notes", [["at": "2:1", "ms": -50]])
        #expect(abs(notes()[2].from - 3.9) < 0.03, "\(notes())")
        // The last one past the end of the recording.
        _ = try run("sung_notes", [["at": "2:1", "to": "2:1", "length": 5]])
        #expect(abs(s.sections[0].parts["v"]!.clips[0].length - 9) < 0.05)
        #expect(Describe.part(s.tracks[0], Place("p"), s).contains("moved or held"))
        // A softened moment is no level: it stays when the stretch around it is turned up, and reset takes it away.
        _ = try run("level_at", [["from": "1:2", "to": "1:2.2", "level": "soften", "cut": -10]])
        _ = try run("level_at", [["from": "1:1", "to": "1:4", "level": 3]])
        let soft = s.sections[0].parts["v"]!.clips[0].levels!.filter { $0.soften != nil }
        #expect(soft.count == 1 && soft[0].gain == -10 && soft[0].soften == 4200)
        _ = try run("level_at", [["from": "1:1", "to": "1:4", "level": "reset"]])
        #expect(s.sections[0].parts["v"]!.clips[0].levels?.isEmpty != false)
        _ = try run("level_at", [["from": "1:3", "to": "2:1", "level": "silent"]])
        #expect(Describe.part(s.tracks[0], Place("p"), s).contains("silent"))
        _ = try run("quantize_notes", "1/8")
        #expect(notes().count == 3 && notes().dropFirst().allSatisfy { abs($0.from * 2 - ($0.from * 2).rounded()) < 0.05 }, "\(notes())")
        for i in ["1:1", "1:3", "2:1"] { _ = try run("sung_notes", [["at": .string(i), "reset": true]]) }
        #expect(s.sections[0].parts["v"]!.clips[0].timing == nil)
        for bad in [["at": "4:1", "length": 1], ["length": 2], ["at": "1:1", "loud": 2]] as [JSON] {
            #expect(throws: AssistError.self) { try run("sung_notes", [bad]) }
        }
        #expect(Changes.needsSinging([["op": "recording", "sung_notes": []]]) && !Changes.needsSinging([["op": "recording"]]))
    }
    /// A take begins where somebody breathed in, not on a bar line. It was quantized to a grid that began there as well, which put every word off the beat.
    @Test(arguments: [JSON.number(5), JSON.string("all")])
    func quantizesToTheBeatOfTheSong(_ bar: JSON) throws {
        let (p, st) = Self.song()
        var s = Song(name: "t", tempo: 120)
        s.tracked = true
        s.files = p.files
        s.tracks = p.tracks
        // Sung at 16.7, 18.7 and 20.7 beats into the song.
        let u = s.newRecording(p.sections[0].parts["v"]!.clips[0], on: "v", at: 16.7, name: "Voice")
        try Changes.apply([["op": "recording", "track": "Voice", "bar": bar, "quantize_notes": "1/4"]], to: &s, Focus(), store: st)
        let c = s.clip(in: u)!
        let at = st.sung(c).notes.map { 16.7 + c.bend.heard($0.start) * 2 }
        #expect(at.count == 3 && at.dropFirst().allSatisfy { abs($0 - $0.rounded()) < 0.05 }, "\(at)")
    }
}

/// Effects that are kept for every song, and copied from one channel to another.
/// What's kept for every song lies in one place, so these take turns.
@Suite(.serialized) struct ShelfTests {
    @Test func layersAndKeptSounds() throws {
        var s = beat()
        let k = try s.find(track: "keys", Focus())
        _ = try Changes.apply(
            [
                ["op": "layer", "track": "Keys", "sound": "Warm Analog Pad", "volume": -12, "low": "C3"],
                ["op": "layer", "track": "Keys", "sound": "Pure Sub", "high": "B2", "main_low": "C3"],
            ], to: &s, Focus())
        let l = s.track(k.id)!.layers!
        #expect(l.map(\.sound.preset) == ["Warm Analog Pad", "Pure Sub"] && l[0].low == 48 && l[1].high == 47 && s.track(k.id)!.low == 48)
        #expect(Describe.overview(s, Focus()).contains("layers: Warm Analog Pad"))
        Shelf.open(nil)
        _ = try Changes.apply([["op": "sound", "track": "Keys", "save": "Night Keys"]], to: &s, Focus())
        _ = try Changes.apply([["op": "layer", "track": "Keys", "which": 1, "remove": true]], to: &s, Focus())
        #expect(s.track(k.id)!.layers!.count == 1)
        #expect(try Catalog.find("sounds", nil, track: nil, s).contains("Night Keys"))
        _ = try Changes.apply([["op": "sound", "track": "Keys", "use": "night keys"]], to: &s, Focus())
        #expect(s.track(k.id)!.layers!.count == 2 && s.track(k.id)!.sound!.preset == "Grand Piano")
        fails(["op": "sound", "track": "Drums", "use": "Night Keys"], "not a drum kit", in: s)
        fails(["op": "layer", "track": "Keys", "sound": "Trap Kit"], "drum kit", in: s)
        Shelf.open(nil)
    }
    @Test func anEffectMovesWithItsAutomation() throws {
        var s = beat()
        let keys = try s.find(track: "Keys", Focus()).id
        let bass = try s.find(track: "Bass", Focus()).id
        s.tracks[s.trackIndex(keys)!].effects = [EffectSlot(id: "a", "eq"), EffectSlot(id: "b", "comp", sidechain: bass, sidechainPad: 36)]
        s.tracks[s.trackIndex(bass)!].effects = [EffectSlot(id: "c", "delay")]
        s.tracks[s.trackIndex(keys)!].automation = [
            AutomationLane(target: "volume", points: [AutomationPoint(0, 1)]),
            AutomationLane(target: "fx.b.threshold", points: [AutomationPoint(0, 0.5)]),
        ]
        s.move(effect: "b", to: bass, before: "c")
        #expect(s.track(bass)!.effects.map(\.id) == ["b", "c"] && s.track(keys)!.effects.map(\.id) == ["a"])
        #expect(s.track(bass)!.effects[0].sidechain == nil && s.track(bass)!.automation?.map(\.target) == ["fx.b.threshold"])
        #expect(s.track(keys)!.automation?.map(\.target) == ["volume"])
        s.move(effect: "b", to: keys, copy: true)
        let k = s.track(keys)!
        #expect(k.effects.count == 2 && k.effects[1].id != "b" && k.automation?.last?.target == "fx.\(k.effects[1].id).threshold")
        s.move(effect: "a", to: keys)
        #expect(s.track(keys)!.effects.last?.id == "a")
    }
    /// A new song has empty drums. Someone who then adds "Drums" with a kit means those, or the beat ends up on the wrong one.
    @Test func emptyDrumsTakeTheKitThatsAskedFor() throws {
        var s = Song(name: "t", tempo: 100)
        s.tracks = [
            Track(id: "d", name: "Drums", kind: .drums, sound: Sound(preset: "808 Kit"), volume: -6),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        s.tracked = true
        let said = try Changes.apply(
            [
                ["op": "add_track", "name": "Drums", "sound": "Jazz Kit"],
                ["op": "add_pattern", "name": "A", "bars": 2],
                ["op": "drums", "track": "Drums", "pattern": "A", "lines": ["Kick": "x..."]],
                ["op": "add_pattern", "name": "B", "bars": 2],
                ["op": "drums", "track": "Drums", "pattern": "B", "lines": ["Kick": "x..."]],
                ["op": "playlist", "blocks": [["pattern": "A", "bar": 1]]],
            ], to: &s, Focus())
        #expect(s.parts.count == 1 && s.track("d")?.sound?.preset == "Jazz Kit", "\(said)")
        #expect(!said[2].contains("playlist") && said[4].contains("isn't in the playlist yet"), "\(said)")
        // Drums with a beat on them stay as they are.
        _ = try Changes.apply([["op": "add_track", "name": "Drums", "sound": "808 Kit"]], to: &s, Focus())
        #expect(s.parts.map(\.name) == ["Drums", "Drums 2"] && s.track("d")?.sound?.preset == "Jazz Kit")
    }
    @Test func aWalkingBassIsNoMistake() throws {
        var s = Song(name: "t", tempo: 140)
        s.tracks = [Track(id: Song.masterID, name: "Master", kind: .master)]
        s.tracked = true
        func look(_ notes: String) throws -> Critic.Verdict {
            var b = s
            let ops: [JSON] = [
                ["op": "song", "key": "G major"], ["op": "add_track", "name": "Bass", "sound": "Upright Bass"],
                ["op": "add_pattern", "name": "A", "bars": 4, "chords": "Am7 | D7 | Gmaj7 | Cmaj7"],
                ["op": "notes", "track": "Bass", "pattern": "A", "notes": .string(notes)],
                ["op": "playlist", "blocks": [["pattern": "A", "bar": 1]]],
            ]
            _ = try Changes.apply(ops, to: &b, Focus())
            return Critic.review(ops, from: s, to: b)
        }
        let walk = try look(
            "1:1 A2 1, 1:2 C3 1, 1:3 E3 1, 1:4 Eb3 1, 2:1 D3 1, 2:2 F#3 1, 2:3 A3 1, 2:4 G#3 1, 3:1 G3 1, 3:2 B2 1, 3:3 D3 1, 3:4 Db3 1, 4:1 C3 1, 4:2 E3 1, 4:3 G3 1, 4:4 E3 1"
        )
        #expect(walk.serious.isEmpty, "\(walk.serious)")
        let wrong = try look("1:1 Bb2 4, 2:1 Eb3 4, 3:1 Ab2 4, 4:1 C#3 4")
        #expect(!wrong.serious.isEmpty)
    }
    @Test func aDamagedShelfIsSetAside() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(newID()).json")
        let aside = f.deletingPathExtension().appendingPathExtension("damaged.json")
        try Data("{ my sounds".utf8).write(to: f)
        Shelf.open(f)
        defer {
            Shelf.open(nil)
            Shelf.told = nil
            for u in [f, aside] { try? FileManager.default.removeItem(at: u) }
        }
        nonisolated(unsafe) var said = ""
        Shelf.told = { said = $0 }
        Shelf.change { $0.chains["New"] = [] }
        #expect(try Data(contentsOf: aside) == Data("{ my sounds".utf8) && said.contains("damaged"), "\(said)")
        Shelf.open(f)
        #expect(Shelf.now.chainNames == ["New"])
        // And when it can't be written, that's said.
        Shelf.open(URL(fileURLWithPath: "/dev/null/shelf.json"))
        said = ""
        Shelf.change { $0.chains["New"] = [] }
        #expect(said.contains("saved"), "\(said)")
    }
    @Test func channelPresetsAndWhatNewVoicesStartWith() throws {
        Shelf.open(nil)
        defer { Shelf.open(nil) }
        var s = beat()
        func run(_ o: JSON) throws -> String { try Changes.apply([o], to: &s, Focus())[0] }
        _ = try run(["op": "add_track", "name": "Lead", "kind": "voice", "volume": -3, "reverb": 40])
        _ = try run(["op": "effect", "track": "Lead", "effect": "Tape", "add": true])
        let fx = try s.find(track: "Lead", Focus()).effects.map(\.type)
        #expect(try run(["op": "channel_preset", "track": "Lead", "save": "My Mic"]).contains("pitch correction"))
        #expect(try Catalog.find("effects", "channel preset", track: nil, nil).contains("My Mic"))
        // Asked for by name, it's told with its settings and where it is.
        let kept = try Catalog.find("effects", "my mic", track: nil, nil)
        #expect(kept.contains("Level") && kept.contains("Effect ") && kept.contains("Channel Preset") && kept.contains(" = "), "\(kept)")
        _ = try run(["op": "channel_preset", "new_voices": "my mic"])
        // Another song: its first voice starts like that, and with dry it doesn't.
        var t = beat()
        _ = try Changes.apply([["op": "add_track", "name": "N", "kind": "voice"]], to: &t, Focus())
        let n = try t.find(track: "N", Focus())
        let wet = try s.find(track: "Lead", Focus()).sends["reverb"]
        #expect(n.effects.map(\.type) == fx && n.volume == -3 && n.sends["reverb"] == wet)
        var d = beat()
        _ = try Changes.apply([["op": "add_track", "name": "N", "kind": "voice", "dry": true]], to: &d, Focus())
        #expect(try d.find(track: "N", Focus()).effects.isEmpty)
        fails(["op": "channel_preset", "track": "Keys", "use": "My Mic"], "recordings", in: s)
        fails(["op": "channel_preset", "track": "Lead", "use": "Nope"], "My Mic", in: s)
        _ = try run(["op": "channel_preset", "forget": "My Mic"])
        #expect(Shelf.now.firstVoice == nil && Shelf.now.channelNames(.audio).isEmpty)
        // Sounds the same way.
        _ = try run(["op": "sound", "track": "Keys", "save": "Night Keys"])
        _ = try run(["op": "sound", "track": "Keys", "new_tracks": "Night Keys"])
        #expect(Shelf.now.firstSound(.instrument)?.sound.preset == "Grand Piano")
        _ = try run(["op": "sound", "track": "Keys", "forget": "Night Keys"])
        #expect(Shelf.now.firstSound(.instrument) == nil && Shelf.now.soundNames.isEmpty)
    }
    @Test func chainsAndSettingsAreKeptAndCopied() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(newID()).json")
        Shelf.open(f)
        defer {
            Shelf.open(nil)
            try? FileManager.default.removeItem(at: f)
        }
        var s = beat()
        func run(_ o: JSON) throws -> String { try Changes.apply([o], to: &s, Focus())[0] }
        _ = try run(["op": "effect", "track": "Keys", "effect": "Compressor", "set": ["Threshold": "-24 dB"], "save_settings": "Tight"])
        _ = try run(["op": "effect", "track": "Keys", "effect": "Reverb"])
        _ = try run(["op": "chain", "track": "Keys", "save": "My Keys"])
        // From the disk, as after a restart.
        Shelf.open(f)
        _ = try run(["op": "effect", "track": "Bass", "effect": "Compressor", "settings": "tight", "add": true])
        let bass = try s.find(track: "Bass", Focus()).effects.last!
        #expect(bass.type == "comp" && bass.params["threshold"] == -24)
        let said = try run(["op": "chain", "track": "Drums", "use": "my keys"])
        let keys = try s.find(track: "Keys", Focus()).effects
        let drums = try s.find(track: "Drums", Focus()).effects
        #expect(drums.map(\.type) == keys.map(\.type) && Set(drums.map(\.id)).isDisjoint(with: keys.map(\.id)), "\(said)")
        _ = try run(["op": "chain", "track": "Bass", "from": "Keys", "add": true])
        #expect(try s.find(track: "Bass", Focus()).effects.suffix(keys.count).map(\.type) == keys.map(\.type))
        #expect(try Catalog.find("effects", "saved", track: nil, nil).contains("My Keys"))
        for bad in [
            ["op": "chain", "track": "Bass", "use": "Nope"], ["op": "effect", "track": "Bass", "effect": "Reverb", "settings": "Tight"],
        ]
            as [JSON]
        { #expect(throws: AssistError.self) { try run(bad) } }
        // On the master the limiter stays last.
        var m = Track(id: Song.masterID, name: "Master", kind: .master)
        m.effects = [EffectSlot("eq"), EffectSlot("limiter")]
        m.take([EffectSlot("comp")], adding: true)
        #expect(m.effects.map(\.type) == ["eq", "comp", "limiter"])
    }
}

/// Working in a song made of tracks: every place is a bar of the song.
@Suite struct TrackAssistTests {
    static func song() -> Song {
        var s = beat()
        let id = s.sections[0].id
        s.arrangement = [SectionUse(section: id, at: 0), SectionUse(section: id, at: 32)]
        s.sections = s.sections.filter { $0.id == id }
        return s.toTracks()
    }
    private func run(_ o: JSON, _ s: inout Song, _ f: Focus = Focus()) throws -> String {
        let t = try Changes.apply([o], to: &s, f)[0]
        s.absorb()
        s.prune()
        return t
    }
    @Test func aRegionCanLandOnABarAndComeApart() throws {
        var s = Self.song()
        let bass = try s.find(track: "Bass", Focus())
        let long = s.regions(on: bass.id)[1].length
        _ = try run(["op": "region", "track": "Bass", "bar": 9, "unlink": true], &s)
        #expect(try run(["op": "region", "track": "Bass", "bar": 9, "land_on": 21], &s).contains("ends at bar 21"))
        #expect(s.regions(on: bass.id)[1].end == 80 && s.regions(on: bass.id)[1].length == long)
        #expect(throws: AssistError.self) { try run(["op": "region", "track": "Bass", "bar": 1, "land_on": 2], &s) }
        #expect(throws: AssistError.self) { try run(["op": "region", "track": "Bass", "bar": 1, "land_on": 9, "to_bar": 3], &s) }
        #expect(throws: AssistError.self) { try run(["op": "region", "track": "Bass", "bar": 1, "unloop": true], &s) }
        let n = s.regions(on: bass.id).count
        _ = try run(["op": "region", "track": "Bass", "bar": 1, "loop_to": 13], &s)
        _ = try run(["op": "region", "track": "Bass", "bar": 1, "unloop": true], &s)
        #expect(s.regions(on: bass.id).count == n + 2, "three rounds of four bars")
        #expect(try run(["op": "song", "notes": "Sing the hook again"], &s).contains("notes"))
        #expect(s.notes == "Sing the hook again" && Describe.overview(s, Focus()).contains("Sing the hook again"))
    }
    @Test func placesAreBarsOfTheSong() throws {
        var s = Self.song()
        let bass = try s.find(track: "Bass", Focus())
        #expect(s.regions(on: bass.id).count == 2 && s.isLinked(s.regions(on: bass.id)[0].use.section))
        _ = try run(["op": "region", "track": "Bass", "bar": 9, "unlink": true], &s)
        _ = try run(["op": "notes", "track": "Bass", "bar": 9, "notes": "9:1 F2 2, 10:3 G2 1"], &s)
        let r = s.regions(on: bass.id)
        func notes(_ p: Song.Placed) -> [Int] {
            NoteEdit.solid(s.section(p.use.section)!.parts[bass.id]!, in: s.regionContext(p.use.id)!, rhythms: s.rhythms, feels: s.feels)
                .map(\.pitch)
        }
        #expect(notes(r[1]) == [41, 43] && notes(r[0]).count > 2)
        let d = Describe.regions(s, track: bass, from: 32, to: 48)
        #expect(d.contains("9:1 F2 2") && d.contains("10:3 G2 1"), "\(d)")
        // Where there's nothing yet, a region is made for it, and it says so when it can't know where.
        _ = try run(["op": "notes", "track": "Keys", "bar": 17, "bars": 4, "notes": "17:1 C4 4, 20:4 E4 1"], &s)
        let k = try s.find(track: "Keys", Focus())
        #expect(s.regions(on: k.id).last!.start == 64 && s.regions(on: k.id).last!.length == 16)
        #expect(throws: AssistError.self) { try run(["op": "notes", "track": "Keys", "notes": "1:1 C4 1"], &s) }
        #expect(throws: AssistError.self) { try run(["op": "velocity", "track": "Keys", "bar": 40, "amount": 50], &s) }
        // Curves and chords run through the song.
        _ = try run(["op": "automate", "track": "Keys", "target": "volume", "points": "17:1 -20, 20:1 0"], &s)
        #expect(s.track(k.id)!.automation?.first?.points.map(\.beat) == [64, 76])
        _ = try run(["op": "chords", "bar": 17, "chords": "Am | F"], &s)
        #expect(s.chords(from: 64, to: 72).map(\.beat) == [0, 4])
        #expect(Describe.overview(s, Focus()).contains("17–21"), "\(Describe.overview(s, Focus()))")
    }
    @Test func regionsTimeAndParts() throws {
        var s = Self.song()
        let d = try s.find(track: "Drums", Focus())
        _ = try run(["op": "parts", "set": [["name": "Verse", "bar": 1, "bars": 4], ["name": "Hook", "bar": 9, "bars": 4]]], &s)
        _ = try run(["op": "time", "part": "Hook", "do": "copy", "at": [13, 17]], &s)
        #expect(s.regions(on: d.id).map(\.start) == [0, 32, 48, 64] && s.markers!.filter { $0.name == "Hook" }.count == 3)
        _ = try run(["op": "time", "from": 1, "to": 5, "do": "repeat", "times": 1], &s)
        #expect(s.regions(on: d.id).map(\.start) == [0, 16, 48, 64, 80])
        _ = try run(["op": "time", "from": 5, "to": 13, "do": "delete"], &s)
        #expect(s.regions(on: d.id).map(\.start) == [0, 16, 32, 48])
        _ = try run(["op": "region", "track": "Drums", "part": "Verse", "to_bar": 41, "copy": true], &s)
        _ = try run(["op": "region", "track": "Drums", "bar": 41, "loop_to": 49], &s)
        #expect(s.regions(on: d.id).last!.start == 160 && s.regions(on: d.id).last!.length == 32)
        _ = try run(["op": "region", "track": "Drums", "bar": 41, "split_at": 43], &s)
        _ = try run(["op": "region", "track": "Drums", "bar": 43, "mute": true], &s)
        #expect(s.regions(on: d.id).last!.use.muted == true)
        _ = try run(["op": "tempo_track", "changes": [["bar": 1, "tempo": 100, "glide": true], ["bar": 9, "tempo": 120]]], &s)
        #expect(s.bpm(at: 16) == 110)
        _ = try run(["op": "parts", "move": "Hook", "to_bar": 1], &s)
        #expect(s.markers![0].name == "Hook" && s.markers![0].at == 0)
        for bad in [
            ["op": "region", "track": "Drums", "bar": 300, "mute": true], ["op": "time", "from": 4, "to": 2, "do": "copy"],
            ["op": "parts", "move": "Bridge", "to_bar": 2],
        ] as [JSON] {
            #expect(throws: AssistError.self) { try run(bad, &s) }
        }
    }
    /// A whole beat is still written as patterns and laid out, and arrives as tracks with its parts named.
    @Test func aTrackHasSeveralVersions() throws {
        var s = Song(name: "t", tempo: 140)
        s.tracks = [Track(id: Song.masterID, name: "Master", kind: .master)]
        s.tracked = true
        _ = try Changes.apply(
            [
                ["op": "add_track", "name": "Drums", "sound": "Trap Kit"], ["op": "add_track", "name": "Bass", "sound": "808 Sub"],
                ["op": "drums", "track": "Drums", "bar": 1, "bars": 2, "lines": ["Kick": "X...x...X...x..."]],
                ["op": "notes", "track": "Bass", "bar": 1, "bars": 2, "notes": "1:1 C2 1.5"],
            ], to: &s, Focus())
        let first = s
        let drums = s.tracks.first { $0.name == "Drums" }!.id
        func alt(_ d: String, _ which: String? = nil) throws {
            var o: [String: JSON] = ["op": "alternative", "track": "Drums", "do": .string(d)]
            if let which { o["which"] = .string(which) }
            _ = try Changes.apply([.object(o)], to: &s, Focus())
            s.prune()
        }
        try alt("copy")
        #expect(s.regions(on: drums).count == 1 && s.alternatives(of: drums).map(\.name) == ["A", "B"])
        _ = try Changes.apply([["op": "drums", "track": "Drums", "bar": 1, "lines": ["Kick": "x..............."]]], to: &s, Focus())
        let changed = s.rhythms
        #expect(changed != first.rhythms)
        try alt("switch", "A")
        // What was there first is back to the last step, and the bass never moved.
        #expect(Set(s.rhythms) == Set(first.rhythms) && s.sections.count == first.sections.count)
        #expect(Set(s.arrangement) == Set(first.arrangement))
        try alt("new")
        #expect(s.regions(on: drums).isEmpty)
        try alt("switch", "B")
        #expect(Set(s.rhythms.map(\.hits)) == Set(changed.map(\.hits)))
        // It lasts through saving, and Claude sees which one plays.
        let back = try JSONDecoder().decode(Song.self, from: JSONEncoder().encode(s))
        #expect(back == s)
        #expect(Describe.overview(s, Focus()).contains("B (playing)"))
        #expect(throws: (any Error).self) { try alt("switch", "Z") }
        try alt("delete", "B")
        try alt("delete", s.alternatives(of: drums).first { $0.name != "A" }!.name)
        #expect(s.track(drums)?.alternatives == nil && Set(s.rhythms) == Set(first.rhythms))
    }
    @Test func recordingsOfOtherVersionsAreKept() {
        var s = Song(name: "t", tempo: 120)
        s.tracks = [Track(id: "v", name: "Voice", kind: .audio), Track(id: Song.masterID, name: "M", kind: .master)]
        s.tracked = true
        var x = Section(name: "Take", bars: 2)
        x.track = "v"
        x.parts["v"] = Part(clips: [
            AudioClip(name: "Take", start: 0, length: 4, takes: [Take(name: "1", file: "sung", offset: 0)], tempo: 120)
        ])
        s.sections = [x]
        s.arrangement = [SectionUse(section: x.id, at: 0)]
        s.addAlternative(to: "v", copy: false)
        s.prune()
        #expect(s.regions(on: "v").isEmpty)
        #expect(s.usedFiles.contains("sung") && s.audioInUse.contains("sung"))
    }
    @Test func oneDrumGetsItsOwnTrackAndSoundsTheSame() throws {
        var s = Song(name: "t", tempo: 140)
        s.tracks = [Track(id: Song.masterID, name: "Master", kind: .master)]
        s.tracked = true
        _ = try Changes.apply(
            [
                ["op": "add_track", "name": "Drums", "sound": "Trap Kit"],
                [
                    "op": "drums", "track": "Drums", "bar": 1, "bars": 2,
                    "lines": ["Kick": "X...x...X...x...", "Snare": "....X.......X..."],
                ],
                ["op": "drums", "track": "Drums", "bar": 5, "bars": 1, "lines": ["Snare": "....X.......X..."]],
            ], to: &s, Focus())
        let i = s.tracks.firstIndex { $0.name == "Drums" }!
        s.tracks[i].effects = []
        let store = AudioStore()
        let before = Exporter.render(s, store: store, tail: 0)[0]
        _ = try Changes.apply([["op": "drum_track", "track": "Drums", "drum": "Snare"]], to: &s, Focus())
        s.prune()
        let snare = try #require(s.tracks.first { $0.name == "Snare" })
        #expect(s.regions(on: snare.id).map(\.start) == [0, 16])
        let after = Exporter.render(s, store: store, tail: 0)[0]
        let far = zip(before, after).reduce(Float(0)) { max($0, abs($1.0 - $1.1)) }
        #expect(before.count == after.count && far < 0.001, "\(far)")
        #expect(throws: (any Error).self) {
            _ = try Changes.apply([["op": "drum_track", "track": "Drums", "drum": "Snare"]], to: &s, Focus())
        }
    }
    @Test func theBassMakesRoomForTheKickAlone() throws {
        var s = Song(name: "t", tempo: 120)
        s.tracks = [Track(id: Song.masterID, name: "Master", kind: .master)]
        s.tracked = true
        _ = try Changes.apply(
            [
                ["op": "add_track", "name": "Drums", "sound": "Trap Kit"], ["op": "add_track", "name": "Bass", "sound": "Pure Sub"],
                [
                    "op": "drums", "track": "Drums", "bar": 1, "bars": 1,
                    "lines": ["Kick": "x...............", "Snare": "........x......."],
                ],
                ["op": "notes", "track": "Bass", "bar": 1, "bars": 1, "notes": "1:1 A1 4"],
                ["op": "edit_track", "track": "Drums", "volume": -60],
            ], to: &s, Focus())
        func level(_ duck: String?) throws -> (kick: Float, snare: Float, late: Float) {
            var q = s
            var o: [String: JSON] = [
                "op": "effect", "track": "Bass", "effect": "Compressor", "set": ["Threshold": "-40 dB", "Ratio": 20, "Release": "0.05 s"],
            ]
            if let duck { o["duck_to"] = .string(duck) }
            _ = try Changes.apply([.object(o)], to: &q, Focus())
            let x = Exporter.render(q, store: AudioStore(), tail: 0)[0]
            func loud(_ b: Double) -> Float { x[Int(b * 24000)..<Int(b * 24000) + 2400].map(abs).max()! }
            return (loud(0.08), loud(2.08), loud(3.5))
        }
        let all = try level("Drums")
        let one = try level("Drums: Kick")
        #expect(one.kick < one.late * 0.5, "\(one)")
        #expect(one.snare > one.late * 0.85, "the snare leaves it alone: \(one)")
        #expect(all.snare < all.late * 0.7, "the whole kit doesn't: \(all)")
    }
    @Test func aLockedTrackKeepsItsRegions() throws {
        var s = Song(name: "t", tempo: 140)
        s.tracks = [Track(id: Song.masterID, name: "Master", kind: .master)]
        s.tracked = true
        _ = try Changes.apply(
            [
                ["op": "add_track", "name": "Drums", "sound": "Trap Kit"], ["op": "add_track", "name": "Bass", "sound": "808 Sub"],
                ["op": "drums", "track": "Drums", "bar": 1, "bars": 2, "lines": ["Kick": "X...x...X...x..."]],
                ["op": "notes", "track": "Bass", "bar": 1, "bars": 2, "notes": "1:1 C2 1.5"],
            ], to: &s, Focus())
        _ = try Changes.apply([["op": "edit_track", "track": "Drums", "locked": true]], to: &s, Focus())
        let shut = s
        // Steps are kept beside the region, and count all the same.
        #expect(throws: (any Error).self) {
            _ = try Changes.apply([["op": "drums", "track": "Drums", "bar": 1, "lines": ["Kick": "x..............."]]], to: &s, Focus())
        }
        #expect(throws: (any Error).self) { _ = try Changes.apply([["op": "delete_track", "track": "Drums"]], to: &s, Focus()) }
        #expect(s == shut)
        // The mix and the other tracks stay free.
        _ = try Changes.apply(
            [["op": "edit_track", "track": "Drums", "volume": -9], ["op": "notes", "track": "Bass", "bar": 1, "notes": "1:1 D2 1.5"]],
            to: &s,
            Focus())
        #expect(s.tracks.first { $0.name == "Drums" }?.volume == -9)
        _ = try Changes.apply(
            [
                ["op": "edit_track", "track": "Drums", "locked": false],
                ["op": "drums", "track": "Drums", "bar": 1, "lines": ["Kick": "x..............."]],
            ], to: &s, Focus())
        #expect(s.rhythms != shut.rhythms)
    }
    @Test func aBeatWrittenAsPatternsBecomesTracks() throws {
        var s = Song(name: "t", tempo: 140)
        s.tracks = [Track(id: Song.masterID, name: "Master", kind: .master)]
        s.tracked = true
        let said = try Changes.apply(
            [
                ["op": "add_track", "name": "Drums", "sound": "Trap Kit"], ["op": "add_track", "name": "Bass", "sound": "808 Sub"],
                ["op": "add_pattern", "name": "Verse", "bars": 4, "chords": "Cm | Ab | Eb | Bb"],
                ["op": "add_pattern", "name": "Hook", "bars": 4, "chords": "Cm | Ab | Eb | Bb"],
                [
                    "op": "drums", "track": "Drums", "pattern": "Verse",
                    "lines": ["Kick": "X..x..X.|..x.....", "Snare": "....X.......X..."],
                ],
                ["op": "drums", "track": "Drums", "pattern": "Hook", "lines": ["Kick": "X..x..X.|x.x.....", "Snare": "....X.......X..."]],
                ["op": "notes", "track": "Bass", "pattern": "Hook", "notes": "1:1 C2 1.5, 2:1 Ab1 3"],
                [
                    "op": "playlist",
                    "blocks": [
                        ["pattern": "Verse", "bar": 1], ["pattern": "Hook", "bar": 5], ["pattern": "Verse", "bar": 9],
                        ["pattern": "Hook", "bar": 13],
                    ],
                ],
            ], to: &s, Focus())
        #expect(said.count == 8)
        s.absorb()
        s.prune()
        #expect(s.sections.allSatisfy { $0.track != nil } && s.markers?.map(\.name) == ["Verse", "Hook", "Verse", "Hook"])
        let b = try s.find(track: "Bass", Focus())
        #expect(s.regions(on: b.id).map(\.start) == [16, 48] && s.isLinked(s.regions(on: b.id)[0].use.section))
        #expect(s.chords(from: 0, to: 64).count >= 4)
        // And the critic hears it together.
        let v = Critic.review([["op": "notes"], ["op": "drums"]], from: Song(name: ""), to: s)
        #expect(!v.serious.contains { $0.contains("nothing") }, "\(v.serious)")
    }
}

private enum TrackWordsProbe {
    static func says(_ s: Song, _ t: String) -> Bool { Describe.overview(s, Focus()).contains(t) }
}

struct StingingTests {
    /// Four seconds of held tone with an S as loud as the singing in the second bar, the region repeated linked.
    private func song() -> (Song, AudioStore, ID) {
        var seed: UInt64 = 7
        var high = 0.0
        var last = 0.0
        let x: [Float] = (0..<192_000).map { i in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            let noise = Double(Int64(bitPattern: seed) >> 40) / Double(1 << 23)
            high = 0.45 * (high + noise - last)
            last = noise
            return (120_000..<124_800).contains(i) ? Float(high * 0.7) : Float(sin(Double(i) * 2 * .pi * 220 / 48000) * 0.25)
        }
        let st = AudioStore()
        st.insert("f", [x])
        var s = Song(name: "s", tempo: 120)
        s.tracked = true
        s.files = [AudioFile(id: "f", name: "f", seconds: 4, channels: 1)]
        s.tracks = [Track(id: "v", name: "Voice", kind: .audio), Track(id: Song.masterID, name: "Master", kind: .master)]
        let c = AudioClip(
            name: "Take", start: 0, length: 8, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120, stretch: .voice)
        let u = s.newRecording(c, on: "v", at: 0, name: "Take")
        _ = s.repeated([u], times: 1, linked: true)
        return (s, st, u)
    }
    @Test func aMomentInLinkedRegionsIsToldAndSoftenedOnce() throws {
        var (s, st, u) = song()
        let spots = Stinging.find(s.tracks[0], in: s, store: st)
        #expect(spots.count == 1 && spots.first?.region == u, "\(spots)")
        guard let q = spots.first else { return }
        #expect(abs(q.from - 5) < 0.1, "beat \(q.from)")
        let said = Stinging.report(s.tracks[0], spots, s).joined(separator: "\n")
        #expect(said.contains("2:2") && said.contains("\"level\": \"soften\""), "\(said)")
        var clip = s.clip(in: u)!
        Stinging.soften(spots, in: &clip)
        var lighter = spots
        lighter[0].cut = -2
        Stinging.soften(lighter, in: &clip)
        #expect(clip.levels?.count == 1 && clip.levels?.first?.gain == q.cut, "asked again, it came back up: \(clip.levels ?? [])")
        // The change it asks for works as written.
        _ = try Changes.apply(
            [["op": "recording", "track": "Voice", "bar": 2.25, "level_at": [["from": "2:2", "to": "2:2.2", "level": "soften"]]]],
            to: &s, Focus(), store: st)
        #expect(s.clip(in: u)!.levels?.first?.soften == 4200)
    }
    @Test func placesOfRegionsAreBarsOrBeatsInThem() throws {
        var (s, st, u) = song()
        let bar = s.barLength
        _ = try Changes.apply([["op": "region", "track": "Voice", "bar": 2.25, "end_bar": "2:3.5"]], to: &s, Focus(), store: st)
        #expect(abs(s.region(u)!.end - (bar + 2.5)) < 0.01, "\(s.region(u)!.end)")
        let id = u
        _ = try Changes.apply([["op": "region", "track": "Voice", "bar": "2:1", "to_bar": "6:2"]], to: &s, Focus(), store: st)
        #expect(abs(s.region(id)!.start - (5 * bar + 1)) < 0.01, "\(s.region(id)!.start)")
        #expect(throws: AssistError.self) {
            _ = try Changes.apply(
                [["op": "region", "track": "Voice", "bar": "6:2", "to_bar": "somewhere: else"]], to: &s, Focus(), store: st)
        }
    }
    @Test func aStretchListenedToAloneTellsPlacesAsTheRulerHasThem() {
        let (s, st, _) = song()
        let part = s.excerptForBounce(s.beat(bar: 2), s.beat(bar: 3))
        let said = Notation.$before.withValue(s.beat(bar: 2)) { Ear.listen(part, store: st, scope: .song, title: "bar 2") }
        #expect(said.contains("2:2") && said.contains("bar: 2."), "\(said)")
    }
    /// An assistant tried `sound` three ways to swap a drum kit and was never told which op does it.
    @Test func asksForAnotherSoundInTheRightPlace() throws {
        let t = "Drums"
        var s = Song(name: "t")
        s.tracks = [
            Track(id: "d", name: t, kind: .drums, sound: Sound(preset: "808 Kit")), Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        s.sections = [Section(name: "Loop", bars: 1)]
        for o: JSON in [
            ["op": "sound", "track": .string(t), "sound": "Reggaeton Kit"], ["op": "sound", "track": .string(t), "set": "Reggaeton Kit"],
            ["op": "sound", "track": .string(t), "use": "Reggaeton Kit"], ["op": "sound", "track": .string(t), "preset": "Reggaeton Kit"],
        ] {
            let e = #expect(throws: AssistError.self) { try Changes.apply([o], to: &s, Focus()) }
            #expect(e?.message.contains("edit_track") == true, "\(e?.message ?? "")")
        }
        let e = #expect(throws: AssistError.self) {
            try Changes.apply([["op": "add_track", "name": "Sub", "instrument": "808 Sub"]], to: &s, Focus())
        }
        #expect(e?.message.contains("goes in \"sound\"") == true)
        try Changes.apply([["op": "edit_track", "track": .string(t), "sound": "Reggaeton Kit"]], to: &s, Focus())
        #expect(s.parts.first { $0.name == t }?.sound?.preset == "Reggaeton Kit")
    }
    /// Harmonies asked for in "bars 9-24" of the song began eight bars late, and in a later hook they were behind the end of the recording: silent, without a word.
    @Test func harmoniesSingInTheBarsOfTheSong() throws {
        var s = Song(name: "t", tempo: 120, key: Key(0, .minor))
        s.tracked = true
        s.tracks = [Track(id: "v", name: "Vocals", kind: .audio), Track(id: Song.masterID, name: "Master", kind: .master)]
        for (i, at) in [32.0, 96, 160].enumerated() {
            s.sections.append(
                Section(
                    id: "s\(i)", name: "Vocals", bars: 16,
                    parts: [
                        "v": Part(clips: [
                            AudioClip(
                                id: "c\(i)", name: "Take \(i)", start: i == 0 ? 0.5 : 0, length: 62,
                                takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120, stretch: .voice)
                        ])
                    ]))
            s.sections[i].track = "v"
            s.arrangement.append(SectionUse(section: "s\(i)", at: at))
        }
        func only(_ i: Int) -> [Harmonies.Stretch]? { s.sections[i].parts["v"]!.clips[0].harmonies?.only }
        func run(_ o: JSON) throws -> [String] { try Changes.apply([o], to: &s, Focus()) }
        let two: JSON = [["steps": 2], ["steps": -3]]
        _ = try run(["op": "recording", "track": "Vocals", "bar": 10, "harmonies": two, "harmonies_bars": "9-24"])
        #expect(only(0) == [Harmonies.Stretch(0, 63.5)], "\(only(0) ?? [])")
        #expect(Describe.regions(s, track: s.tracks[0], from: 32, to: 96).contains("only in bars 9–24"))
        _ = try run(["op": "recording", "track": "Vocals", "bar": 30, "harmonies": two, "harmonies_bars": "33-36, 39"])
        #expect(only(1) == [Harmonies.Stretch(32, 48), Harmonies.Stretch(56, 60)])
        // A place written with its beat finds the region too.
        #expect(try run(["op": "recording", "track": "Vocals", "bar": "30:3", "harmonies_bars": "25-26"])[0].contains("bars 25–26"))
        let e = #expect(throws: AssistError.self) { try run(["op": "recording", "track": "Vocals", "bar": 30, "harmonies_bars": "9-24"]) }
        #expect(e?.message.contains("never be heard") == true)
        // The intro gets shorter, and they stay with the singing.
        s.deleteTime(0, 16)
        #expect(Describe.regions(s, track: s.tracks[0], from: 0, to: 60).contains("only in bars 5–20"))
        // In all hooks at once: the recording in between is left alone.
        s.sections[1].parts["v"]!.clips[0].harmonies = nil
        let told = try run(["op": "recording", "track": "Vocals", "bar": "all", "harmonies": two, "harmonies_bars": "5-20, 37-52"])[0]
        #expect(told.contains("in bars 5-20, 37-52, on the 2 recordings there"), "\(told)")
        #expect(only(0) == [Harmonies.Stretch(0, 63.5)] && s.sections[1].parts["v"]!.clips[0].harmonies == nil)
        #expect(only(2) == [Harmonies.Stretch(0, 64)], "\(only(2) ?? [])")
        #expect(throws: AssistError.self) { try run(["op": "recording", "track": "Vocals", "bar": "all", "harmonies_bars": "80-90"]) }
    }
    @Test func aCopyLandsOnABeat() throws {
        var s = Song(name: "t", tempo: 120, key: Key(0, .minor))
        s.tracked = true
        s.tracks = [
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano")),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        try Changes.apply([["op": "notes", "track": "Keys", "bar": 1, "bars": 2, "notes": "1:1 C4 1"]], to: &s, Focus())
        try Changes.apply(
            [["op": "time", "from": 1, "to": 3, "tracks": ["Keys"], "do": "copy", "at": ["5:3", 9]]], to: &s, Focus())
        #expect(s.regions(on: "k").map(\.start) == [0, 18, 32], "\(s.regions(on: "k").map(\.start))")
        #expect(throws: AssistError.self) {
            try Changes.apply([["op": "time", "from": 1, "to": 3, "do": "copy", "at": "soon"]], to: &s, Focus())
        }
    }
    /// What an assistant guessed on an evening with real songs: each was refused without help, or done halfway without a word.
    @Test func understandsWhatWasMeant() throws {
        var s = Song(name: "t")
        s.tracks = [Track(id: "v", name: "Vocals", kind: .audio), Track(id: Song.masterID, name: "Master", kind: .master)]
        func run(_ o: JSON) throws -> [String] { try Changes.apply([o], to: &s, Focus()) }
        let said = try run([
            "op": "effect", "track": "Vocals", "add": "Reverb", "settings": ["Space": "Room", "Decay": 0.45, "Pre-delay": 8, "Mix": 12],
        ])[0]
        #expect(said.contains("Room") && said.contains("450 ms") && said.contains("8.0 ms") && said.contains("12%"), "\(said)")
        #expect(try run(["op": "effect", "track": "Vocals", "effect": "De-esser", "set": ["Frequency": 8]])[0].contains("8.0 kHz"))
        #expect(throws: AssistError.self) { try run(["op": "effect", "track": "Vocals", "effect": "Reverb", "set": ["Pre-delay": 900]]) }
        #expect(throws: AssistError.self) { try run(["op": "effect", "track": "Vocals", "effect": "Reverb", "set": "Room"]) }
        let e = #expect(throws: AssistError.self) { try run(["op": "balance", "track": "Vocals", "db": 1]) }
        #expect(e?.message.contains("edit_track") == true && e?.message.contains("takes: .") == false, "\(e?.message ?? "")")
        let f = #expect(throws: AssistError.self) { try run(["op": "recording", "invalid": true]) }
        #expect(f?.message.contains("kind ops") == true)
        // Every op can be looked up, and nearly all have a line of their own.
        for k in Changes.all.keys { #expect(try Catalog.find("ops", k, track: nil, nil).contains("\(k) takes:")) }
        #expect(try Catalog.find("ops", "effect recording", track: nil, nil).contains("duck_to?"))
    }
    /// Width on a sound with one voice per note was turned up for nothing on an evening with a real song.
    @Test func widthReachesWhatWorks() throws {
        var s = Song(name: "t")
        s.tracked = true
        s.tracks = [
            Track(id: "p", name: "Pluck", kind: .instrument, sound: Sound(preset: "Dark Pluck")),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        func run(_ o: JSON) throws -> [String] { try Changes.apply([o], to: &s, Focus()) }
        #expect(try run(["op": "sound", "track": "Pluck", "set": ["Width": 60]])[0].contains("60%"))
        #expect(s.tracks[0].sound?.params["wide"].map { abs($0 - 0.6) < 0.001 } == true && s.tracks[0].sound?.macros.isEmpty == true)
        #expect(Describe.controls(s.tracks[0], s).contains("Width 60"))
        // With voices to pull apart, it does that.
        _ = try run(["op": "sound", "track": "Pluck", "set": ["Oscillator A Unison": 3, "Width": 80]])
        #expect(s.tracks[0].sound?.macros.values.contains(0.8) == true, "\(s.tracks[0].sound!)")
        _ = try run(["op": "notes", "track": "Pluck", "bar": 1, "bars": 4, "notes": "1:1 C4 8"])
        #expect(throws: Never.self) { try run(["op": "automate", "track": "Pluck", "target": "Width", "points": "1:1 10, 3:1 80"]) }
    }
}
