import Foundation
import Testing

@testable import ComposrCore

private let c4 = SectionContext(chords: [], length: 4, bar: 4, tempo: 120, key: Key(0, .major))
private func lane(_ notes: String, _ r: Rhythm, _ a: Articulation.Style = .legato, over: Chord? = nil, follow: Follow = .off) -> Lane {
    guard case .success(let s) = NoteText.parse(notes, chord: over) else { fatalError("bad notes") }
    return Lane(steps: s, rhythm: r.id, articulation: Articulation(a), follow: follow)
}
private func play(_ l: Lane, _ r: Rhythm, feel: Feel = Feel(id: "f", name: "f"), _ cx: SectionContext = c4) -> [ResolvedNote] {
    Resolver.resolve(Part(lanes: [l], feel: feel.id), in: cx, rhythms: [r], feels: [feel])
}
private func near(_ a: Double, _ b: Double, _ e: Double = 1e-6) -> Bool { abs(a - b) < e }

/// The app was renamed. Everything kept under the old name has to come along, and nothing may be lost on the way.
@Suite struct FolderTests {
    @Test func songsAreKnownByTheirExtension() {
        #expect(Folders.isSong(URL(fileURLWithPath: "/x/A.composr")) && !Folders.isSong(URL(fileURLWithPath: "/x/A.wav")))
    }
}
@Suite struct TheoryTests {
    @Test func chordNamesRoundTrip() {
        for s in ["C", "Am7", "F#m7b5", "Bbmaj9", "G7sus4", "C/E", "D/F#", "Ebm", "C6/9", "A7#5", "Bdim7"] {
            let c = Chord.parse(s)
            #expect(c != nil, "\(s)")
            #expect(Chord.parse(c!.symbol()) == c)
        }
        for bad in ["", "H", "am", "Cfoo", "C/x"] { #expect(Chord.parse(bad) == nil, "\(bad)") }
    }
    @Test func bassFollowsItsFunction() {
        let c = Chord.parse("C")!
        let am = Chord.parse("Am")!
        let f = Chord.parse("F")!
        let key = Key(0, .major)
        #expect(mod(Chord.follow(36, from: c, to: f, key: key), 12) == 5)  // root stays root
        #expect(mod(Chord.follow(40, from: c, to: am, key: key), 12) == 0)  // major third becomes minor third
        #expect(Chord.follow(36, from: c, to: c, key: key) == 36)
        for p in 48...72 where key.contains(p) {
            for to in key.diatonicChords() { #expect(key.contains(Chord.follow(p, from: c, to: to, key: key)), "\(p) over \(to.symbol())") }
        }
    }
    @Test func voiceLeadingMovesLittle() {
        let v = Voicing.close.voice(["C", "Am", "F", "G"].map { Chord.parse($0)! }, center: 60)
        for (a, b) in zip(v, v.dropFirst()) { #expect(zip(a, b).allSatisfy { abs($0 - $1) <= 4 }, "\(a) → \(b)") }
        #expect(Set(v[1].map { mod($0, 12) }) == [9, 0, 4])
    }
    @Test func progressionsRoundTrip() {
        let p = Progression.parse("Am7 | F C/E | % | G", barLength: 4)!
        #expect(p.map(\.beat) == [0, 4, 6, 12])
        #expect(Progression.format(p, barLength: 4, length: 16, flats: false) == "Am7 | F C/E | % | G")
        #expect(Progression.parse("C G Am F", barLength: 4)!.map(\.beat) == [0, 4, 8, 12])
        #expect(Progression.parse("C | what", barLength: 4) == nil)
    }
}

@Suite struct NoteTextTests {
    @Test func parsesEverything() {
        guard
            case .success(let s) = NoteText.parse(
                "c4 eb g [c5 e5 g5] . b3' 60x".replacingOccurrences(of: " 60x", with: " c4*2 d!"), chord: nil)
        else {
            Issue.record("parse")
            return
        }
        #expect(s.count == 9)
        #expect(s[1].notes[0].pitch == 63)
        #expect(s[2].notes[0].pitch == 67)
        #expect(s[3].notes.map(\.pitch) == [72, 76, 79])
        #expect(s[4].isRest)
        #expect(s[5].articulation?.style == .short)
        #expect(s[8].accent)
        #expect(NoteText.parse("c4 zz", chord: nil) == .failure(NoteText.Failure(token: "zz")))
        guard case .success(let d) = NoteText.parse("1 3 5 8", chord: Chord.parse("Am")) else {
            Issue.record("degrees")
            return
        }
        #expect(d.map { $0.notes[0].pitch } == [57, 60, 64, 69])
    }
    @Test func roundTrips() {
        guard case .success(let s) = NoteText.parse("c4 [e4 g4] . bb3!", chord: Chord.parse("C")) else {
            Issue.record("parse")
            return
        }
        #expect(NoteText.parse(NoteText.format(s), chord: Chord.parse("C")) == .success(s))
    }
}

@Suite struct ResolverTests {
    let quarters = Rhythm(name: "q", pattern: "x...x...x...x...")!
    @Test func notesAndRhythmAreIndependent() {
        let swapped = Rhythm(name: "s", pattern: "x..x..x.........")!
        let a = play(lane("c4 e4 g4", quarters), quarters)
        let b = play(lane("c4 e4 g4", swapped), swapped)
        #expect(a.map(\.pitch) == [60, 64, 67, 60])
        #expect(a.map(\.start) == [0, 1, 2, 3])
        #expect(b.map(\.pitch) == [60, 64, 67])
        #expect(b.map(\.start) == [0, 0.75, 1.5])
    }
    @Test func articulationSetsEveryLength() {
        let l = play(lane("c4 e4", quarters, .legato), quarters)
        #expect(l.allSatisfy { near($0.length, 1) })
        #expect(l[1].tied && !l[0].tied)
        #expect(play(lane("c4 e4", quarters, .short), quarters).allSatisfy { near($0.length, 0.4) })
        #expect(!play(lane("c4 e4", quarters, .cut), quarters)[1].tied)
        let cx = SectionContext(chords: Progression.parse("C G", barLength: 2)!, length: 4, bar: 4, tempo: 120, key: Key(0, .major))
        let r = play(lane("c4 e4 g4 b4", quarters, .ring), quarters, cx)
        #expect(near(r[0].end, 2))
        #expect(near(r[1].end, 2))
        #expect(near(r[2].end, 4))
        #expect(!r[0].gated)
    }
    @Test func perNoteOverrideAndTweaks() {
        guard case .success(let s) = NoteText.parse("c4' e4", chord: nil) else { return }
        var l = lane("c4 e4", quarters)
        l.steps = s
        #expect(play(l, quarters).map(\.length) == [0.4, 1, 0.4, 1])
        var t = Tweak()
        t.shift = 0.1
        t.pitch = 12
        l.tweaks[2] = t
        var m = Tweak()
        m.muted = true
        l.tweaks[3] = m
        let n = play(l, quarters)
        #expect(n.count == 3)
        #expect(near(n[2].start, 2.1))
        #expect(n[2].pitch == 72)
        // Changing the notes keeps the nudges.
        l.steps = [NoteStep([50])]
        #expect(near(play(l, quarters)[2].start, 2.1))
    }
    @Test func sameKeyNeverOverlaps() {
        let r = Rhythm(name: "x", length: 4, hits: [Hit(0, length: 3), Hit(1, length: 3), Hit(1.5, length: 1)])
        let n = play(lane("c4", r, .played), r)
        for (a, b) in zip(n, n.dropFirst()) { #expect(a.end <= b.start + 1e-9) }
    }
    @Test func feelIsNonDestructiveAndExact() {
        let r = Rhythm(name: "x", length: 4, hits: [Hit(0.03), Hit(0.27), Hit(0.48), Hit(0.77)])
        let l = lane("c4 d4 e4 f4", r)
        #expect(play(l, r, feel: Feel(id: "f", name: "", tighten: 0)).map(\.start) == [0.03, 0.27, 0.48, 0.77])
        #expect(zip(play(l, r).map(\.start), [0, 0.25, 0.5, 0.75]).allSatisfy { near($0, $1) })
        let swung = play(l, r, feel: Feel(id: "f", name: "", swing: 66.6666667)).map(\.start)
        #expect(near(swung[1], 1.0 / 3, 1e-4))
        #expect(near(swung[2], 0.5))
        #expect(near(swung[3], 0.5 + 1.0 / 3, 1e-4))
        let pushed = play(l, r, feel: Feel(id: "f", name: "", push: 25)).map(\.start)
        #expect(near(pushed[1] - 0.25, 0.05))  // 25 ms at 120 bpm
        let half = play(l, r, feel: Feel(id: "f", name: "", tighten: 0.5)).map(\.start)
        #expect(near(half[1], 0.26))
    }
    @Test func humaniseRepeatsExactly() {
        let f = Feel(id: "f", name: "", human: 20, humanVelocity: 0.3)
        let l = lane("c4", quarters)
        #expect(play(l, quarters, feel: f) == play(l, quarters, feel: f))
        #expect(play(l, quarters, feel: f).map(\.start) != [0, 1, 2, 3])
    }
    @Test func rollsAndChance() {
        let r = Rhythm(name: "x", pattern: "4...")!
        let n = play(lane("c4", r), r, SectionContext(chords: [], length: 1, bar: 4, tempo: 120, key: Key(0, .major)))
        #expect(n.count == 4)
        #expect(near(n[1].start, 0.0625))
        var h = Hit(0)
        h.chance = 0
        let z = Rhythm(name: "z", hits: [h])
        #expect(play(lane("c4", z), z).isEmpty)
    }
    @Test func progressionDrivesParts() {
        let chords = Progression.parse("C | F", barLength: 4)!
        let cx = SectionContext(chords: chords, length: 8, bar: 4, tempo: 120, key: Key(0, .major))
        let r = Rhythm(name: "w", pattern: "x...............")!
        #expect(play(lane("c2", r, over: Chord.parse("C"), follow: .line), r, cx).map { mod($0.pitch, 12) } == [0, 5])
        #expect(play(lane("c2", r, over: Chord.parse("C"), follow: .off), r, cx).map(\.pitch) == [36, 36])
        #expect(play(Lane(source: .root, rhythm: r.id, center: 40), r, cx).map(\.pitch) == [36, 29])
        #expect(
            Set(play(Lane(source: .chords(.close), rhythm: r.id), r, cx).filter { $0.start >= 4 }.map { mod($0.pitch, 12) }) == [5, 9, 0])
        // An early downbeat takes the chord it belongs to.
        #expect(mod(play(Lane(source: .root, rhythm: r.id), r, feel: Feel(id: "f", name: "", push: -30), cx)[1].pitch, 12) == 5)
    }
    @Test func transposeLeavesDrumsAlone() {
        let cx = SectionContext(chords: [], length: 4, bar: 4, tempo: 120, key: Key(0, .major), transpose: 2)
        #expect(play(lane("c4", quarters, follow: .off), quarters, cx)[0].pitch == 62)
        #expect(play(lane("c4", quarters, follow: .line), quarters, cx)[0].pitch == 62)
        var s = Song(name: "t")
        s.tracks = [
            Track(id: "d", name: "d", kind: .drums, sound: Sound(preset: "x")),
            Track(id: "k", name: "k", kind: .instrument, sound: Sound(preset: "x")),
            Track(id: "c", name: "c", kind: .instrument, sound: Sound(preset: "x", sampler: SamplerSource(file: "f", slices: [0, 1]))),
        ]
        #expect(!s.transposes("d") && s.transposes("k") && !s.transposes("c"))
    }
    /// A label must never change music. This once turned a bass line into another one, a tritone off.
    @Test func namingChordsMovesNothing() {
        func song(_ f: Follow) -> Song {
            var s = Song(name: "t", key: Key(0, .minor))
            let r = Rhythm(name: "r", length: 16, hits: [0, 4, 8, 12].map { Hit($0, length: 4) })
            s.rhythms = [r]
            s.tracks = [Track(id: "k", name: "k", kind: .instrument, sound: Sound(preset: "x"))]
            let was = Progression.parse("Ab | Cm | Fm | G", barLength: 4)!
            var x = Section(id: "a", name: "a", bars: 4)
            x.chords = was
            x.parts["k"] = Part(lanes: [
                Lane(
                    id: "l", steps: zip([44, 36, 41, 43], was).map { NoteStep([$0], over: $1.chord) }, rhythm: r.id,
                    articulation: Articulation(.played), follow: f)
            ])
            s.sections = [x]
            s.arrangement = [SectionUse(id: "u", section: "a"), SectionUse(id: "v", section: "a")]
            return s
        }
        func heard(_ s: Song, _ u: Int = 0) -> [Int] {
            let x = s.effective(s.arrangement[u])!
            return Resolver.resolve(x.parts["k"]!, in: SectionContext(song: s, section: x), rhythms: s.rhythms, feels: s.feels).map(\.pitch)
        }
        let new = Progression.parse("Cm | Ab | Fm | Db", barLength: 4)!
        for f in [Follow.off, .line, .smooth] {
            var s = song(f)
            #expect(heard(s) == [44, 36, 41, 43])
            s.setChords(new, section: "a")
            #expect(heard(s) == [44, 36, 41, 43])
            #expect(s.sections[0].chords == new)
            s.setChords([], section: "a")
            #expect(heard(s) == [44, 36, 41, 43])
            s = song(f)
            s.setChords(new, section: "a", use: "v")
            #expect(heard(s) == heard(s, 1) && heard(s) == [44, 36, 41, 43])
        }
        // A song from before, already moved: it keeps the sound it has, in the pattern and in a block of its own.
        var s = song(.line)
        s.arrangement[1].variation.chords = new
        let odd = heard(s, 1)
        #expect(odd != heard(s))
        s.setChords(Progression.parse("Em", barLength: 4)!, section: "a")
        #expect(heard(s) == [44, 36, 41, 43] && heard(s, 1) == odd)
    }
    @Test func patternTextRoundTrips() {
        for x in RhythmLibrary.all {
            let r = x.make()
            let again = Rhythm(name: r.name, pattern: r.pattern, grid: r.grid)!
            #expect(again.hits == r.hits, "\(x.name)")
            #expect(r.length > 0)
        }
    }
}

@Suite struct VariationTests {
    @Test func editsReachEveryUseExceptDifferences() {
        var s = Starter.all.first { $0.name == "House" }!.song()
        let bass = s.tracks.first { $0.name == "Bass" }!.id
        let drums = s.tracks[0].id
        let sid = s.sections[0].id
        var use = s.arrangement[1]
        let base = s.sections[0].parts[bass]!
        var edited = base
        edited.lanes[0].articulation = Articulation(.legato)
        use.variation.setPart(bass, base: base, edited: edited)
        s.arrangement[1] = use
        #expect(use.variation.parts[bass]!.lanes.count == 1)
        #expect(use.variation.parts[bass]!.changedFields == ["articulation"])
        // Now change the section: notes reach the varied use, its articulation survives.
        s.sections[0].parts[bass]!.lanes[0].center = 45
        s.sections[0].parts[bass]!.lanes[0].articulation = Articulation(.ring)
        s.sections[0].parts[drums]!.push = 7
        let v = s.effective(s.arrangement[1])!.parts[bass]!.lanes[0]
        #expect(v.center == 45)
        #expect(v.articulation.style == .legato)
        #expect(s.effective(s.arrangement[1])!.parts[drums]!.push == 7)
        #expect(s.section(sid)!.parts[bass]!.lanes[0].articulation.style == .ring)
    }
    @Test func patchRoundTrips() {
        let l = (0..<3).map { Lane(id: "l\($0)", rhythm: "r") }
        let a = Part(lanes: l)
        let b = Part(
            lanes: [
                l[0],
                {
                    var x = l[1]
                    x.velocity = 0.5
                    return x
                }(), Lane(id: "new", rhythm: "q"),
            ], push: 5, automation: [AutomationLane(target: "volume")])
        #expect(PartPatch(from: a, to: b).apply(to: a) == b)
        #expect(PartPatch(from: a, to: a).isEmpty)
    }
}

@Suite struct HistoryTests {
    @Test func branchCompareAndTake() throws {
        var h = History()
        var s = Starter.all.first { $0.name == "Trap" }!.song()
        let first = try h.commit(s, message: "start")
        #expect(h.isClean(s))
        let again = try h.commit(s, message: "again")
        #expect(again.id == first.id)
        let made = h.branch("alt")
        #expect(made)
        let base = s
        let drums = s.tracks[0].id
        let lead = s.tracks.first { $0.name == "Lead" }!.id
        s.tempo = 150
        let i = s.rhythms.firstIndex { $0.id == s.sections[0].parts[drums]!.lanes[0].rhythm }!
        s.rhythms[i].toggle(step: 3)
        s.tracks[s.trackIndex(lead)!].volume = -20
        try h.commit(s, message: "busier")
        let onMain = try h.checkout("main")
        let onAlt = try h.checkout("alt")
        #expect(onMain == base)
        #expect(onAlt == s)
        let d = SongDiff.changes(from: base, to: s)
        #expect(d.contains { $0.what == "Tempo" })
        #expect(d.contains { $0.track == drums && $0.detail.contains("rhythm") })
        #expect(d.contains { $0.track == lead && $0.detail == "mix" })
        // Bring only the drums back; tempo and lead stay.
        let m = SongDiff.take(track: drums, from: s, into: base)
        #expect(m.tempo == base.tempo)
        #expect(m.track(lead)! == base.track(lead)!)
        #expect(m.rhythm(m.sections[0].parts[drums]!.lanes[0].rhythm)!.hits == s.rhythms[i].hits)
        #expect(SongDiff.changes(from: base, to: base).isEmpty)
        let keepsCurrent = !h.deleteBranch("alt")
        let removesOther = h.deleteBranch("main")
        #expect(keepsCurrent)
        #expect(removesOther)
        #expect(h.log.count == 2)
    }
    @Test func projectSurvivesDisk() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(newID() + ".composr")
        defer { try? FileManager.default.removeItem(at: u) }
        var h = History()
        let s = Starter.all[3].song()
        try h.commit(s, message: "a")
        _ = h.branch("b")
        try ProjectStore(url: u).save(s, h)
        let (s2, h2) = try ProjectStore(url: u).load()
        #expect(s2 == s)
        #expect(h2.branches == h.branches)
        #expect(try h2.song(at: h2.headCommit!.id) == s)
        #expect(h2.isClean(s2))
    }
    @Test func aBrokenSongFileOpensAsItsNewestVersion() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(newID() + ".composr")
        defer { try? FileManager.default.removeItem(at: u) }
        var h = History()
        var s = Starter.all[3].song()
        try h.commit(s, message: "a", date: Date(timeIntervalSince1970: 1000))
        s.tempo = 99
        try h.commit(s, message: "b", date: Date(timeIntervalSince1970: 2000))
        try ProjectStore(url: u).save(s, h)
        let file = u.appendingPathComponent("song.json")
        // Half of it, as after the power went out.
        let half = try Data(contentsOf: file).prefix(500)
        try half.write(to: file)
        let st = try ProjectStore(opening: u)
        let b = try st.load()
        #expect(b.0.tempo == 99 && st.damage == .song(Date(timeIntervalSince1970: 2000)))
        #expect(try Data(contentsOf: u.appendingPathComponent("song-damaged.json")) == half)
        try st.save(b.0, b.1)
        #expect(try ProjectStore(opening: u).load().0.tempo == 99)
        // Versions that can't be read are said and kept, and the song opens.
        try Data("x".utf8).write(to: u.appendingPathComponent("history.json"))
        let q = try ProjectStore(opening: u)
        #expect(try q.load().0.tempo == 99 && q.damage == .versions)
        #expect(FileManager.default.fileExists(atPath: u.appendingPathComponent("history-damaged.json").path))
        // With neither there's nothing to open.
        try Data("x".utf8).write(to: file)
        #expect(throws: (any Error).self) { try ProjectStore(opening: u).load() }
    }
    @Test func openingNeverCreatesAnything() throws {
        let fm = FileManager.default
        let d = fm.temporaryDirectory.appendingPathComponent(newID())
        defer { try? fm.removeItem(at: d) }
        // A song that was deleted, and a folder that isn't one.
        #expect(throws: ProjectStore.Missing.self) { try ProjectStore(opening: d.appendingPathComponent("Gone.composr")) }
        #expect(!fm.fileExists(atPath: d.path))
        try fm.createDirectory(at: d, withIntermediateDirectories: true)
        #expect(throws: ProjectStore.Missing.self) { try ProjectStore(opening: d) }
        #expect(try fm.contentsOfDirectory(atPath: d.path).isEmpty)
        let u = d.appendingPathComponent("A.composr")
        let s = Starter.all[1].song()
        try ProjectStore(url: u).save(s, History())
        #expect(try ProjectStore(opening: u).load().0 == s)
    }
    @Test func damagedSongsStillOpen() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(newID() + ".composr")
        defer { try? FileManager.default.removeItem(at: u) }
        var s = Starter.all[1].song()
        s.pin()
        s.tempo = 0
        s.meterTop = 0
        s.meterBottom = 0
        s.rhythms[0].grid = 0
        s.rhythms[1].length = -4
        s.sections[0].bars = -2
        s.sections[0].tempo = 0
        s.tracks.append(s.tracks[0])
        s.arrangement[0].at = 1e300
        s.arrangement[0].span = -5
        try ProjectStore(url: u).save(s, History())
        let b = try ProjectStore(opening: u).load().0
        #expect(
            b.tempo == 120 && b.barLength == 4 && b.sections[0].bars == 4 && Set(b.tracks.map(\.id)).count == b.tracks.count
                && b.totalBeats < 1e6 && b.rhythms.allSatisfy { $0.stepCount > 0 })
        #expect(MIDIFile.data(b).count > 100)
        for x in Starter.all {
            let a = x.song()
            var c = a
            c.repair()
            #expect(a == c, "\(x.name)")
        }
    }
}

@Suite struct CaptureTests {
    @Test func tapsKeepRawTiming() {
        let r = Capture.rhythm(
            taps: [
                PlayedNote(pitch: 0, start: 0.02, length: 0.1, velocity: 0.8),
                PlayedNote(pitch: 0, start: 1.04, length: 0.1, velocity: 0.8),
                PlayedNote(pitch: 0, start: 3.97, length: 0.1, velocity: 0.8),
            ], name: "t", length: 4)
        #expect(r.hits.map(\.time) == [0, 1.04])  // the last tap is an early downbeat and replaces the first
    }
    @Test func aMIDIFileCarriesTheWholeFrameOfASong() throws {
        var s = Song(name: "t", tempo: 100, key: Key(9, .minor))
        s.tracks = [
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano")),
            Track(id: Song.masterID, name: "M", kind: .master),
        ]
        s.tracked = true
        let r = Rhythm(name: "r", pattern: "x...x...x...x...")!
        s.rhythms = [r]
        var x = Section(name: "a", bars: 1)
        x.track = "k"
        x.parts["k"] = Part(lanes: [Lane(steps: [NoteStep([60])], rhythm: r.id, follow: .off)])
        s.sections = [x]
        s.arrangement = [SectionUse(section: x.id, at: 0, span: 64)]
        var up = TempoChange(beat: 16, bpm: 100)
        up.glide = true
        s.tempoTrack = [TempoChange(beat: 0, bpm: 100), up, TempoChange(beat: 24, bpm: 140), TempoChange(beat: 40, bpm: 90)]
        s.setMeter(3, 4, from: 32)
        s.setKey(Key(4, .major), from: 32)
        s.markers = [Marker(name: "Verse", at: 0, length: 32), Marker(name: "Hook", at: 32, length: 32)]
        let m = try #require(MIDIFile.read(MIDIFile.data(s)))
        var b = Song(name: "b", tempo: 100)
        b.tracked = true
        b.frame(from: m)
        #expect(b.markers?.map(\.name) == ["Verse", "Hook"] && b.markers?.map(\.at) == [0, 32])
        #expect(b.key == Key(9, .minor) && b.key(at: 40) == Key(4, .major))
        #expect(b.barLines.run(at: 33).name == "3/4")
        for at in [0.0, 10, 20, 23, 30, 45] { #expect(abs(b.bpm(at: at) - s.bpm(at: at)) < 1.5, "\(at) \(b.bpm(at: at)) \(s.bpm(at: at))") }
        #expect((b.tempoTrack?.count ?? 0) < 8, "\(b.tempoTrack?.count ?? 0) signs")
    }
    @Test func midiFilesComeBackAsTheyWentOut() {
        var s = Song(name: "m", tempo: 93)
        s.setMeter(3, 4)
        let r = Rhythm(
            name: "r", length: 6, hits: [Hit(0, velocity: 1, length: 1, exact: true), Hit(1.5, velocity: 0.5, length: 0.5, exact: true)])
        s.rhythms = [r]
        s.tracks = [Track(id: "k", name: "Keys", kind: .instrument), Track(id: "d", name: "Kit", kind: .drums)]
        var x = Section(id: "a", name: "a", bars: 2)
        x.parts["k"] = Part(lanes: [
            Lane(steps: [NoteStep([60, 64]), NoteStep([67])], rhythm: r.id, articulation: Articulation(.played), follow: .off)
        ])
        x.parts["d"] = Part(lanes: [Lane(steps: [NoteStep([36])], rhythm: r.id, articulation: Articulation(.ring), follow: .off)])
        s.sections = [x]
        s.arrangement = [SectionUse(section: "a", at: 0)]
        let m = MIDIFile.read(MIDIFile.data(s))!
        #expect(
            abs(m.tempo! - 93) < 0.01 && m.meter! == (3, 4) && m.parts.map(\.name) == ["Keys", "Kit"]
                && m.parts.map(\.drums) == [false, true])
        #expect(
            m.parts[0].notes.map(\.pitch) == [60, 64, 67] && m.parts[0].notes.map(\.start) == [0, 0, 1.5]
                && near(m.parts[0].notes[2].velocity, 0.5, 0.01))
        #expect(MIDIFile.read(Data("not a midi file at all".utf8)) == nil)
        let whole = MIDIFile.data(s)
        for n in 0..<whole.count { _ = MIDIFile.read(whole.prefix(n)) }
        var bad = [UInt8](whole)
        for i in stride(from: 14, to: bad.count, by: 3) {
            bad[i] ^= 0xFF
            _ = MIDIFile.read(Data(bad))
        }
        // Running status, and a note that's never let go.
        let raw: [UInt8] =
            Array("MThd".utf8) + [0, 0, 0, 6, 0, 0, 0, 1, 0, 96] + Array("MTrk".utf8) + [
                0, 0, 0, 14, 0, 0x90, 60, 100, 48, 60, 0, 0, 62, 90, 96, 0xFF, 0x2F, 0,
            ]
        #expect(MIDIFile.read(Data(raw))!.parts[0].notes.map { [$0.start, $0.length] } == [[0, 0.5], [0.5, 1]])
    }
    @Test func hearsTriplets() {
        #expect(Capture.isTriplet([0, 0.34, 0.66, 1.01, 1.32]))
        #expect(!Capture.isTriplet([0, 0.26, 0.5, 0.77, 1]))
    }
    @Test func handsSeparate() {
        let p = [36, 43, 40, 72, 76, 79, 74].map { PlayedNote(pitch: $0, start: 0, length: 1, velocity: 1) }
        let h = Capture.hands(p)!
        #expect(h.low.count == 3 && h.high.count == 4)
        #expect(Capture.hands([60, 62, 64].map { PlayedNote(pitch: $0, start: 0, length: 1, velocity: 1) }) == nil)
    }
}

@Suite struct ModelTests {
    @Test func compingKeepsTheRest() {
        let t = ["a", "b", "c"].map { Take(id: $0, name: $0, file: "f", offset: 0) }
        var c = AudioClip(name: "v", start: 0, length: 8, takes: t, tempo: 100)
        #expect(c.comp == [CompSpan(start: 0, take: "c")])
        c.choose(take: "a", from: 2, to: 4)
        #expect(c.comp == [CompSpan(start: 0, take: "c"), CompSpan(start: 2, take: "a"), CompSpan(start: 4, take: "c")])
        c.choose(take: "b", from: 3, to: 8)
        #expect(c.comp.map(\.take) == ["c", "a", "b"])
        c.choose(take: "c", from: 0, to: 8)
        #expect(c.comp.count == 1)
    }
    @Test func automationInterpolates() {
        let a = AutomationLane(
            target: "volume",
            points: [AutomationPoint(0, 0), AutomationPoint(4, 1), AutomationPoint(6, 1, hold: true), AutomationPoint(8, 0)])
        #expect(a.value(at: 2) == 0.5)
        #expect(a.value(at: 7) == 1)
        #expect(a.value(at: 9) == 0)
    }
    @Test func startersAreSound() {
        for st in Starter.all {
            let s = st.song()
            #expect(s.master != nil)
            for sec in s.sections {
                for p in sec.parts.values {
                    for l in p.lanes {
                        #expect(s.rhythm(l.rhythm) != nil)
                        #expect(l.source != .written || !l.steps.isEmpty, "\(st.name) \(l.name)")
                    }
                    #expect(s.feel(p.feel) != nil)
                }
            }
            for u in s.arrangement { #expect(s.effective(u) != nil) }
            #expect(st.chords.isEmpty || Progression.parse(st.chords, barLength: 4) != nil, "\(st.name)")
            if let c = st.chorus { #expect(Progression.parse(c, barLength: 4) != nil) }
        }
    }
    @Test func midiFileIsWellFormed() {
        let d = MIDIFile.data(Starter.all[4].song())
        #expect(d.prefix(4) == Data("MThd".utf8))
        #expect(d.count > 1000)
        #expect(d.suffix(3) == Data([0xFF, 0x2F, 0]))
    }
}

@Suite struct ReworkTests {
    let cx = SectionContext(chords: Progression.parse("Dm | Bb", barLength: 4)!, length: 8, bar: 4, tempo: 120, key: Key(2, .minor))
    @Test func editingWritesOutRepeatsWithoutChangingThem() {
        let r = Rhythm(name: "r", pattern: "x..x..x...x.x...")!
        let l = Lane(source: .arp(.up, octaves: 1), rhythm: r.id, articulation: Articulation(.short))
        let before = Resolver.resolve(Part(lanes: [l]), in: cx, rhythms: [r], feels: [])
        let notes = NoteEdit.notes(Part(lanes: [l]), in: cx, rhythms: [r])
        #expect(notes.count == before.count && notes.count == 10)
        let (l2, r2) = NoteEdit.write(notes, to: l, in: cx, grid: 0.25)
        let after = Resolver.resolve(Part(lanes: [l2]), in: cx, rhythms: [r2], feels: [])
        #expect(after.map(\.pitch) == before.map(\.pitch))
        #expect(
            zip(after, before).allSatisfy { near($0.start, $1.start) && near($0.length, $1.length) && near($0.velocity, $1.velocity, 0.01) }
        )
        #expect(NoteEdit.notes(Part(lanes: [l2]), in: cx, rhythms: [r2]) == notes)
    }
    @Test func movingOneNoteMovesOnlyThatNote() {
        let r = Rhythm(name: "r", pattern: "x...x...x...x...")!
        let l = Lane(steps: [NoteStep([60, 64])], rhythm: r.id, follow: .off)
        var n = NoteEdit.notes(Part(lanes: [l]), in: cx, rhythms: [r])
        #expect(n.count == 16)
        n[1].time += 0.5
        n[1].pitch = 67
        n[1].length = 0.25
        let (l2, r2) = NoteEdit.write(n, to: l, in: cx, grid: 0.25)
        let a = Resolver.resolve(Part(lanes: [l2]), in: cx, rhythms: [r2], feels: [])
        #expect(a.count == 16)
        #expect(a.contains { $0.pitch == 67 && near($0.start, 0.5) && near($0.length, 0.25) })
        #expect(a.filter { near($0.start, 1) }.map(\.pitch) == [60, 64])
    }
    @Test func hearsKeyAndChords() {
        func block(_ p: [Int], _ at: Double) -> [PlayedNote] { p.map { PlayedNote(pitch: $0, start: at, length: 3.8, velocity: 0.7) } }
        let n = block([38, 57, 62, 65], 0) + block([34, 58, 62, 65], 3.95) + block([41, 57, 60, 65], 8) + block([36, 55, 60, 64], 12)
        let k = Listen.key(n)!
        #expect(k == Key(2, .minor) || k == Key(5, .major), "\(k.name)")
        #expect(Listen.chords(n, length: 16, bar: 4, key: k).map { $0.chord.symbol(flats: true) } == ["Dm", "Bb", "F", "C"])
        // A left-hand pattern with a tune on top, broken up in time.
        let arp = [
            (38, 0.0), (45, 0.5), (50, 1), (53, 1.5), (45, 2), (50, 2.5), (74, 0), (77, 1), (31, 4), (43, 4.5), (46, 5), (50, 5.5), (43, 6),
            (74, 4), (70, 6),
        ].map { PlayedNote(pitch: $0.0, start: $0.1, length: 0.5, velocity: 0.7) }
        #expect(Listen.chords(arp, length: 8, bar: 4, key: Key(2, .minor)).map { $0.chord.root } == [2, 7])
    }
    @Test func recordingFindsItsLength() {
        func b(_ t: Double) -> Int {
            Listen.bars(
                [PlayedNote(pitch: 60, start: 0, length: 1, velocity: 1), PlayedNote(pitch: 60, start: t, length: 1, velocity: 1)], bar: 4)
        }
        #expect(b(15) == 4)
        #expect(b(15.8) == 4)
        #expect(b(6) == 2)
        #expect(b(30) == 8)
        #expect(b(12.1) == 4)
        #expect(b(2) == 1)
        #expect(b(17) == 5)
    }
    @Test func nearlyJoinedPlayingJoinsUp() {
        let r = Rhythm(name: "r", length: 8, hits: [Hit(0, length: 0.9), Hit(1, length: 1.1), Hit(2, length: 0.4)])
        let n = Resolver.resolve(
            Part(lanes: [
                Lane(
                    steps: [NoteStep([60]), NoteStep([62]), NoteStep([64])], rhythm: r.id, articulation: Articulation(.played), follow: .off
                )
            ]), in: cx, rhythms: [r], feels: [])
        #expect(n.map(\.length) == [1, 1, 0.4])
    }
}

@Suite struct BarLineTests {
    @Test func countsBarsAcrossTimeSignatures() {
        let one = BarLines(top: 4, bottom: 4)
        for b in [0.0, 3.9, 4, 17.5] { #expect(one.number(b) == b / 4 && one.beat(b / 4) == b) }
        let l = BarLines(top: 4, bottom: 4, changes: [MeterChange(beat: 16, top: 7, bottom: 8), MeterChange(beat: 23, top: 3, bottom: 4)])
        #expect(l.number(16) == 4 && l.number(19.5) == 5 && l.number(23) == 6 && l.number(26) == 7)
        #expect(l.beat(4) == 16 && l.beat(5) == 19.5 && l.beat(6) == 23 && l.beat(8) == 29)
        for n in stride(from: 0.0, to: 12, by: 0.25) { #expect(abs(l.number(l.beat(n)) - n) < 1e-9) }
        #expect(l.down(22.9) == 19.5 && l.up(20) == 23 && l.up(23) == 23 && l.nearest(18) == 19.5 && l.nearest(17) == 16)
        #expect(l.isLine(19.5) && !l.isLine(20) && l.moved(12, by: 2) == 19.5)
        // A change in the middle of a bar cuts that bar short, and the next one is counted on.
        let c = BarLines(top: 4, bottom: 4, changes: [MeterChange(beat: 6, top: 4, bottom: 4)])
        #expect(c.number(6) == 2 && c.beat(2) == 6 && c.beat(1) == 4 && c.down(5.9) == 4 && c.up(5) == 6)
    }
}

@Suite struct MoreNoteToolTests {
    private func note(_ t: Double, _ p: Int, _ v: Double = 0.7) -> GridNote {
        GridNote(lane: "l", time: t, pitch: p, velocity: v, length: 0.5, exact: true)
    }
    @Test func chordsStayTogetherWhenHumanized() {
        let n = [note(1, 60), note(1, 64), note(1, 67), note(2, 62)]
        let o = NoteTool.humanize.apply(n, key: Key(0, .major), tempo: 120, length: 8)
        #expect(o.count == 4 && Set(o.map(\.pitch)) == [60, 62, 64, 67])
        let c = o.filter { $0.pitch != 62 }.map(\.time)
        #expect(c.max()! - c.min()! < 0.02 && c.allSatisfy { abs($0 - 1) < 0.05 }, "\(c)")
        let v = NoteTool.vary.apply(n, key: Key(0, .major), tempo: 120, length: 8)
        #expect(v.map(\.time) == [1, 1, 1, 2] && v.map(\.velocity) != n.map(\.velocity))
    }
    @Test func thinningKeepsTheBeat() {
        let n = (0..<8).map { note(Double($0) / 4, 60 + $0) }
        #expect(NoteTool.thin.apply(n, key: Key(0, .major), tempo: 120, length: 8).map(\.time) == [0, 0.5, 1, 1.5])
        #expect(NoteTool.thin.apply(Rhythm(name: "h", pattern: "xxxxxxxxxxxxxxxx")!).hits.count == 8)
    }
    @Test func oneNoteBecomesAChordOfTheKey() {
        #expect(NoteEffects.chord(on: 57, shape: 1, key: Key(9, .minor)) == [57, 60, 64, 67])
        #expect(NoteEffects.chordNames.count == 8)
    }
}
