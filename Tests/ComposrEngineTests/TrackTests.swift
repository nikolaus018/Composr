import Foundation
import Testing

@testable import ComposrCore
@testable import ComposrEngine

/// Songs made of tracks: converting, and working on regions and stretches of time.
@Suite struct TrackTests {
    static func levels(_ s: Song, _ st: AudioStore = AudioStore()) -> [Float] {
        let y = Exporter.render(s, store: st, tail: 0.5)
        return stride(from: 0, to: y[0].count - 2400, by: 2400).map { i in
            var a: Float = 0
            for k in i..<i + 2400 { a += y[0][k] * y[0][k] + y[1][k] * y[1][k] }
            return 10 * log10(a / 4800 + 1e-7)
        }
    }
    static func same(_ a: [Float], _ b: [Float], _ by: Float = 0.3) -> Bool {
        abs(a.count - b.count) <= 1 && zip(a, b).allSatisfy { abs($0 - $1) < by }
    }
    static let old = Library.song(Starter.all[1])
    static let song = old.toTracks()

    @Test func patternsBecomeTracksAndSoundTheSame() {
        for (i, x) in Starter.all.enumerated() where i % 3 == 0 {
            let a = Library.song(x)
            let b = a.toTracks()
            #expect(b.isTracked && b.sections.allSatisfy { $0.track != nil && $0.parts.count == 1 && $0.parts[$0.track!] != nil })
            #expect(Self.same(Self.levels(a), Self.levels(b)), "\(x)")
            // Converted twice it's the same song, so versions can be compared.
            let c = a.toTracks()
            #expect(
                c.sections.map(\.id) == b.sections.map(\.id) && c.arrangement == b.arrangement && c.markers == b.markers
                    && c.arrangement.count == Set(c.arrangement.map(\.id)).count)
            #expect((b.markers?.isEmpty == false || b.arrangement.isEmpty) && abs(b.totalBeats - a.totalBeats) < 0.01)
        }
    }
    @Test func placesCanBeTyped() {
        var s = Self.song
        s.setMeter(3, 4, from: 16)
        s.markers = [Marker(name: "Hook", at: 28, length: 12)]
        for (t, b) in [("1", 0.0), ("5", 16), ("5.3", 18), ("5:2", 17), (" 6 ", 19), ("hook", 28), ("6,1", 19)] {
            #expect(s.position(t) == b, "\(t)")
        }
        for t in ["", "0", "5.4", "4.5", "x", "3.0", "1.2.3", "-2"] { #expect(s.position(t) == nil, "\(t)") }
    }
    @Test func changesOnTheRulerMoveAndGo() {
        var s = Self.song
        s.setMeter(3, 4, from: 16)
        s.setMeter(4, 4, from: 28)
        s.setTempo(90, from: 8)
        s.setTempo(140, from: 16)
        s.setKey(Key(4, .minor), from: 8)
        s.move(.tempo, from: 8, to: 16.4)
        #expect(s.tempoTrack?.map(\.beat) == [0, 16] && s.tempoTrack?[1].bpm == 90)
        s.move(.key, from: 8, to: 0)
        #expect(s.keyTrack?.map(\.beat) == [4], "the beginning keeps its own")
        // Before it lie bars of four beats, whatever it makes of those after it.
        s.move(.meter, from: 16, to: 21)
        #expect(s.meterTrack?.map(\.beat) == [20, 28] && s.barLines.beat(6) == 23)
        s.remove(.meter, at: 20)
        #expect(s.meterTrack == nil, "four after four is no change")
        s.remove(.key, at: 4)
        s.remove(.tempo, at: 16)
        #expect(s.keyTrack == nil && s.tempoTrack == nil)
    }
    @Test func aSplitIsNeverHeardAndCanBeJoined() {
        var s = Self.song
        let was = Self.levels(s)
        for b in [3.0, 9.5, 17.25] { s.split(tracks: s.everything, at: b) }
        #expect(s.arrangement.count > Self.song.arrangement.count + 6)
        #expect(Self.same(was, Self.levels(s)))
        // Joined again, track by track.
        for t in s.tracks where t.kind != .bus && t.kind != .master {
            let r = s.regions(on: t.id).filter { $0.start < 24 }
            guard r.count > 1 else { continue }
            #expect(s.join(r.map(\.use.id)) != nil, "\(t.name)")
            #expect(s.regions(on: t.id).filter { $0.start < 24 }.count == 1)
        }
        // Humanized notes fall a little differently, but each second is as loud as before.
        func seconds(_ l: [Float]) -> [Float] {
            stride(from: 0, to: l.count - 20, by: 20).map { i in l[i..<i + 20].reduce(0) { $0 + pow(10, $1 / 10) } }.map { 10 * log10($0) }
        }
        #expect(Self.same(seconds(was), seconds(Self.levels(s)), 1.5), "\(zip(seconds(was), seconds(Self.levels(s))).map { $0 - $1 })")
    }
    @Test func timePutInAndTakenOutLeavesNothingBehind() {
        var s = Self.song
        s.lyrics = "▸2.1 one\n▸9.1 two"
        s.tracks[0].automation = [AutomationLane(target: "volume", points: [AutomationPoint(0, 0.5), AutomationPoint(40, 0.9)])]
        let was = Self.levels(s)
        let bars = s.totalBeats
        s.insertTime(at: 16, 8)
        #expect(abs(s.totalBeats - bars - 8) < 1e-6 && s.lyrics == "▸2.1 one\n▸11.1 two")
        #expect(!s.placed.contains { $0.start < 24 - 0.01 && $0.end > 16 + 0.01 })
        s.deleteTime(16, 24)
        #expect(abs(s.totalBeats - bars) < 1e-6 && s.lyrics == "▸2.1 one\n▸9.1 two")
        #expect(Self.same(was, Self.levels(s)))
        let v = s.tracks[0].automation![0]
        #expect(abs(v.value(at: 20)! - 0.7) < 0.01 && abs(v.value(at: 40)! - 0.9) < 0.01, "\(v.points)")
    }
    /// A fade-out at the end of a song once made every stretch before it nearly silent, when it was listened to or exported alone.
    @Test func aFadeAtTheEndLeavesWhatComesBeforeAlone() {
        var s = Self.song
        let end = s.totalBeats
        let fade = [AutomationPoint(end - 8, 0.8), AutomationPoint(end - 1, 0.1)]
        for i in s.tracks.indices { s.tracks[i].automation = [AutomationLane(target: "volume", points: fade)] }
        for (a, b) in [(0.0, 16.0), (8, 24), (end - 12, end - 4)] {
            let l = s.excerptForBounce(a, b).tracks[0].automation![0]
            for x in stride(from: 0.5, to: b - a, by: 1) {
                #expect(abs(l.value(at: x)! - s.tracks[0].automation![0].value(at: a + x)!) < 0.01, "\(a)–\(b) at \(x): \(l.points)")
            }
            let q = s.excerpt(a, b).tracks[0].automation![0]
            #expect(abs(q.value(at: 1)! - s.tracks[0].automation![0].value(at: a + 1)!) < 0.01, "\(q.points)")
        }
        // Cutting the ending off, or only emptying it, doesn't reach back either.
        var cut = s
        cut.deleteTime(end - 10, end)
        #expect(abs(cut.tracks[0].automation![0].value(at: 4)! - 0.8) < 0.01)
        cut = s
        cut.clear(end - 10, end - 2, tracks: s.everything)
        #expect(abs(cut.tracks[0].automation![0].value(at: 4)! - 0.8) < 0.01)
    }
    /// The four bars from bar 3 on, three more times: what everybody means by repeating a part.
    @Test func aStretchRepeatsExactly() {
        var s = Self.song
        for i in s.tracks.indices {
            s.tracks[i].effects = []
            s.tracks[i].sends = [:]
        }
        let bars = s.totalBeats
        s.repeatTime(8, 24, tracks: s.everything, times: 2, moving: true)
        #expect(abs(s.totalBeats - bars - 32) < 1e-6)
        // Each round measured from its own first sample, or the windows would fall differently on the hits. Drums take turns between samples, so a few windows differ.
        let y = Exporter.render(s, store: AudioStore(), tail: 0.5)[0]
        func round(_ k: Int) -> [Float] {
            let a = Int((8 + 16 * Double(k)) * 60 / s.tempo * engineRate) + 24000
            return stride(from: a, to: a + Int(16 * 60 / s.tempo * engineRate) - 48000, by: 4800).map { i in
                10 * log10(y[i..<i + 4800].reduce(0) { $0 + $1 * $1 } / 4800 + 1e-7)
            }
        }
        let first = round(0)
        for k in 1...2 {
            let far = zip(first, round(k)).filter { max($0, $1) > -45 && abs($0 - $1) > 3 }.count
            #expect(far <= first.count / 8, "round \(k): \(far) of \(first.count)")
        }
        #expect(s.markers!.count > Self.song.markers!.count)
        for (x, y) in zip(s.markers!, s.markers!.dropFirst()) { #expect(x.end <= y.at + 1e-6) }
        // Over what's there instead, the song stays as long as it was.
        var o = Self.song
        o.repeatTime(0, 8, tracks: [o.tracks[0].id], times: 1, moving: false)
        #expect(
            abs(o.totalBeats - bars) < 1e-6
                && Set(o.regions(on: o.tracks[1].id).map(\.start)) == Set(Self.song.regions(on: o.tracks[1].id).map(\.start)))
    }
    @Test func copiesAreFreeAndLinkedOnesShare() {
        var s = Self.song
        let t = s.tracks.first { $0.kind == .instrument && !s.regions(on: $0.id).isEmpty }!.id
        let u = s.regions(on: t)[0].use
        let n = s.copy([u.id], by: 400)
        #expect(n.count == 1 && s.region(n[0])!.use.section != u.section && s.region(n[0])!.start == s.region(u.id)!.start + 400)
        let l = s.copy([u.id], by: 800, linked: true)
        #expect(s.region(l[0])!.use.section == u.section && s.isLinked(u.section))
        s.unlink(l[0])
        #expect(s.region(l[0])!.use.section != u.section)
        let r = s.repeated(n, times: 3)
        #expect(r.count == 3 && s.region(r[2])!.start == s.region(n[0])!.start + 3 * s.region(n[0])!.length)
    }
    @Test func whatIsUnderneathGivesWay() {
        var s = Self.song
        let d = s.tracks.first { $0.kind == .drums }!.id
        s.arrangement = s.arrangement.filter { s.track(of: $0) != d }
        let a = s.newRegion(on: d, at: 0, length: 16)!
        let b = s.newRegion(on: d, at: 20, length: 4)!
        s.move([b], by: -14)
        let r = s.regions(on: d).map { [$0.start, $0.end] }
        #expect(r == [[0, 6], [6, 10], [10, 16]], "\(r)")
        s.move([a], by: 2)
        #expect(!zip(s.regions(on: d), s.regions(on: d).dropFirst()).contains { $0.end > $1.start + 1e-6 })
        // Drums can't go to a voice, and nothing goes before the start.
        s.move([b], by: -100)
        #expect(s.region(b)!.start == 0)
    }
    @Test func recordingsCrossfadeOnATrack() {
        let st = AudioStore()
        var n = Noise(4)
        st.insert("f", [(0..<96000 * 2).map { _ in n.next() * 0.3 }])
        var s = Song(name: "t", tempo: 120)
        s.tracked = true
        s.tracks = [
            Track(id: "v", name: "V", kind: .audio), Track(id: "w", name: "W", kind: .audio),
            Track(id: Song.masterID, name: "M", kind: .master),
        ]
        var x = Section(id: "x", name: "V")
        x.track = "v"
        x.beats = 8
        x.parts = [
            "v": Part(clips: [
                AudioClip(
                    id: "c", name: "V", start: 0, length: 8, takes: [Take(id: "a", name: "Take 1", file: "f", offset: 0)], tempo: 120,
                    stretch: .off)
            ])
        ]
        s.sections = [x]
        s.arrangement = [SectionUse(id: "u", section: "x", at: 0)]
        let was = Exporter.render(s, store: st, tail: 0)[0]
        let u2 = s.split("u", at: 3)!
        let cut = Exporter.render(s, store: st, tail: 0)[0]
        #expect(was.count == cut.count && zip(was, cut).enumerated().allSatisfy { abs($1.0 - $1.1) < 0.001 || abs($0 - 72000) < 200 })
        s.move([u2], by: -1)
        let a = s.clip(in: "u")!
        let b = s.clip(in: u2)!
        #expect(a.fadeOutCurve == .cross && b.fadeInCurve == .cross && abs(a.fadeOut - 0.5) < 1e-6 && abs(b.fadeIn - 0.5) < 1e-6)
        s.move([u2], by: 1)
        #expect(s.clip(in: "u")!.fadeOutCurve == nil && s.clip(in: u2)!.fadeInCurve == nil)
        #expect(s.join(["u", u2]) == "u" && s.arrangement.count == 1)
        #expect(zip(was, Exporter.render(s, store: st, tail: 0)[0]).allSatisfy { abs($0 - $1) < 0.001 })
        // Trimmed in front the sound stays where it is; on another track it's the same.
        s.trim("u", start: 2)
        #expect(s.region("u")!.start == 2 && s.clip(in: "u")!.takes[0].offset == 1)
        s.trim("u", start: 1)
        #expect(s.move(["u"], by: 0, tracks: 1) && s.track(of: s.arrangement[0]) == "w")
        let y = Exporter.render(s, store: st, tail: 0)[0]
        #expect((30000..<y.count).allSatisfy { abs(y[$0] - was[$0]) < 0.001 })
    }
    @Test func longerRegionsDontRepeatNotes() {
        var s = Self.song
        let t = s.tracks.first { k in
            k.kind == .instrument
                && s.regions(on: k.id).contains { p in s.section(p.use.section)!.parts[k.id]!.lanes.allSatisfy { $0.source == .written } }
        }!.id
        let u = s.regions(on: t).first { p in s.section(p.use.section)!.parts[t]!.lanes.allSatisfy { $0.source == .written } }!.use.id
        func notes() -> Int {
            let x = s.section(s.region(u)!.use.section)!
            return NoteEdit.notes(x.parts[t]!, in: s.regionContext(u)!, rhythms: s.rhythms).count
        }
        let n = notes()
        let p = s.region(u)!
        s.trim(u, end: p.end + 8)
        #expect(notes() == n && s.region(u)!.length == p.length + 8)
        s.trim(u, end: p.end)
        s.loop(u, until: p.start + p.length * 2)
        #expect(s.region(u)!.length == p.length * 2)
    }
    @Test func aPartOfTheSongMovesWithEverythingInIt() {
        var s = Self.song
        let m = s.markers!
        #expect(m.count > 2)
        let bars = s.totalBeats
        let e = s.excerpt(m[1].at, m[1].end, tracks: s.everything)
        s.move(part: m[1].id, to: 0)
        #expect(
            s.markers![0].name == m[1].name && s.markers![0].at == 0 && abs(s.totalBeats - bars) < 1e-6,
            "\(s.markers!.map { ($0.name, $0.at, $0.length) })")
        #expect(s.placed.filter { $0.start < m[1].length - 0.01 }.count == e.regions.count)
        s.copy(part: s.markers![0].id, to: s.totalBeats)
        #expect(abs(s.totalBeats - bars - m[1].length) < 1e-6 && s.markers!.last!.name == m[1].name)
    }
    @Test func tempoCurvesPlayAndConvert() {
        var s = Self.song
        s.tempoTrack = [TempoChange(beat: 0, bpm: 100, glide: true), TempoChange(beat: 16, bpm: 140)]
        #expect(abs(s.bpm(at: 8) - 120) < 1e-9 && s.bpm(at: 30) == 140)
        let m = Compiler.tempoMap(s, .song)
        // Halfway through an even change the average counts: ∫ 60/(100+2.5b) db.
        let secs = 60 / 2.5 * log(140.0 / 100)
        #expect(abs(m.sample(16) / engineRate - secs) < 0.002)
        s.insertTime(at: 32, 4)
        #expect(s.bpm(at: 40) == 140)
        s.tempoTrack = nil
        s.setTempo(150, from: 16)
        #expect(s.bpm(at: 0) == s.tempo && s.bpm(at: 16) == 150 && s.tempoTrack!.count == 2)
        #expect(MIDIFile.data(s).count > 100)
    }
}

/// Recording on tracks, and what other parts of the app put into a song made of them.
@Suite struct TrackTakeTests {
    static func empty() -> Song {
        var s = Song(name: "t", tempo: 120)
        s.tracked = true
        s.tracks = [
            Track(id: "v", name: "Voice", kind: .audio), Track(id: "d", name: "Drums", kind: .drums, sound: Sound(preset: "808 Kit")),
            Track(id: Song.masterID, name: "M", kind: .master),
        ]
        return s
    }
    static func sing(_ s: inout Song, _ f: String, _ at: Double, _ long: Double) -> Song.Kept? {
        s.keep(
            onTrack: "v", take: AudioFile(id: f, name: f, seconds: 60, channels: 1), offset: 0.5, start: at, beats: long, tempo: 120,
            gain: nil)
    }
    /// Harmonies in the hooks only don't come along onto a new verse. On every recording, they belong to the voice.
    @Test func harmoniesOfTheHookStayThere() throws {
        var s = Self.empty()
        let verse = try #require(Self.sing(&s, "verse", 0, 28))
        let hook = try #require(Self.sing(&s, "hook", 32, 28))
        s.change(clipIn: hook.use) { $0.harmonies = Harmonies([HarmonyVoice(steps: 2)]) }
        let next = try #require(Self.sing(&s, "verse 2", 64, 28))
        #expect(s.clip(in: next.use)?.harmonies == nil && s.clip(in: hook.use)?.harmonies != nil)
        let h = s.clip(in: hook.use)?.harmonies
        for u in [verse.use, next.use] { s.change(clipIn: u) { $0.harmonies = h } }
        let last = try #require(Self.sing(&s, "last", 96, 20))
        #expect(
            h != nil && s.clip(in: last.use)?.harmonies == h,
            "\(s.sections.flatMap { $0.parts["v"]?.clips ?? [] }.map { "\($0.takes.map(\.file)) \(String(describing: $0.harmonies))" })")
    }
    /// The last word of a verse ran into the hook, covered its first word, and both became one region. That happened five times in two evenings.
    @Test func aTakeStopsWhereTheNextPartBegins() throws {
        var s = Self.empty()
        let hook = try #require(Self.sing(&s, "hook", 64.5, 30))
        // The verse, sung three beats into the hook.
        let verse = try #require(Self.sing(&s, "verse", 1, 66.5))
        #expect(verse.stopped && verse.use != hook.use && s.regions(on: "v").map { [$0.start, $0.end] } == [[1, 64.5], [64.5, 94.5]])
        let c = try #require(s.clip(in: verse.use))
        #expect(c.takes.count == 1 && c.fadeOut == 0.04 && abs((c.takes[0].sung?.to ?? 0) - (0.5 + 66.5 / 2)) < 1e-9)
        // Sung again over the first try, it's another take of the verse and still ends there.
        let again = try #require(Self.sing(&s, "again", 2, 64))
        #expect(again.stopped && again.take == 2 && again.use == verse.use && s.regions(on: "v").count == 2)
        // The hook itself sung again from its pickup on is a take of the hook.
        let new = try #require(Self.sing(&s, "new hook", 64, 28))
        #expect(!new.stopped && new.take == 2 && s.regions(on: "v").count == 2, "\(s.regions(on: "v").map { [$0.start, $0.end] })")
        // Only the beginning of the hook, after a short lead: that's meant for the hook.
        var h = Self.empty()
        let one = try #require(Self.sing(&h, "hook", 64, 30))
        let start = try #require(Self.sing(&h, "start", 61.5, 6))
        #expect(!start.stopped && start.use == one.use && h.regions(on: "v").count == 1)
        // Chosen bars are filled to their end.
        var p = Self.empty()
        _ = Self.sing(&p, "hook", 64.5, 30)
        let k = p.keep(
            onTrack: "v", take: AudioFile(id: "x", name: "x", seconds: 60, channels: 1), offset: 0, start: 32, beats: 34, tempo: 120,
            gain: nil,
            exact: true)
        #expect(k?.stopped == false && p.regions(on: "v").count == 1)
    }
    /// The second half was sung while the last word of the first still rang. The air before its first word cut that word off.
    @Test func aNewTakeLetsTheLastWordEnd() throws {
        var s = Self.empty()
        func tone(_ on: ClosedRange<Double>, _ long: Double) -> [Float] {
            (0..<Int(long * engineRate)).map { i in
                let t = Double(i) / engineRate
                return on.contains(t) ? Float(0.2 * sin(2 * .pi * 220 * t)) : 0.0005
            }
        }
        let store = AudioStore()
        // Two beats a second. The old take sounds until beat 16.1, the new one begins at 16 with its first word at 16.24.
        let old = tone(0.5...8.55, 10)
        store.insert("old", [old])
        _ = Self.sing(&s, "old", 0, 17)
        let new = tone(0.62...6, 7)
        #expect(abs(s.joinLater(on: "v", at: 16, file: new, offset: 0.5, air: 0.11, store: store) - 0.05) < 0.021)
        // Silence under it, nothing to wait for. A breath that's louder than the end of the word stays.
        store.insert("old", [tone(0.5...8.4, 10)])
        #expect(s.joinLater(on: "v", at: 16, file: new, offset: 0.5, air: 0.11, store: store) == 0)
        store.insert("old", [old.map { $0 * 0.1 }])
        #expect(s.joinLater(on: "v", at: 16, file: tone(0.5...6, 7), offset: 0.5, air: 0.11, store: store) == 0)
    }
    /// Deleted to be sung again: what's sung there is set up as it was there, whatever the newest take on the track had.
    @Test func aPlaceKeepsItsSetup() throws {
        var s = Self.empty()
        for (f, at, amount) in [("a", 0.0, 0.95), ("b", 16, 0.95), ("c", 32, 1)] {
            let k = try #require(Self.sing(&s, f, at, 14))
            s.change(clipIn: k.use) {
                $0.tuning.on = true
                $0.tuning.strength = amount
                $0.denoise = amount == 1 ? 0.6 : 0.25
                $0.gain = at / 16
            }
        }
        func strength(_ s: Song, _ at: Double) -> Double? {
            s.regions(on: "v").first { abs($0.start - at) < 0.01 }.flatMap { s.clip(in: $0.use.id) }?.tuning.strength
        }
        func again(_ s: inout Song, _ m: SungBefore, _ at: Double) {
            _ = s.keep(
                onTrack: "v", take: AudioFile(id: "n\(at)", name: "n", seconds: 60, channels: 1), offset: 0, start: at + 0.4, beats: 12,
                tempo: 120, gain: nil,
                style: m.style(on: "v", from: at + 0.4, to: at + 12.4))
        }
        // One of them goes, and is sung again.
        var m = SungBefore()
        var one = s
        one.delete(regions: [s.regions(on: "v")[0].use.id])
        m.follow(from: s, to: one)
        var plain = one
        again(&one, m, 0)
        again(&plain, SungBefore(), 0)
        #expect(strength(one, 0.4) == 0.95 && strength(plain, 0.4) == 1)
        // All of them at once: each place its own, and anywhere else what most of the voice had.
        var none = s
        none.delete(regions: s.regions(on: "v").map(\.use.id))
        m = SungBefore()
        m.follow(from: s, to: none)
        none.keepSetups(from: s)
        #expect(none.track("v")?.takes?.tuning.strength == 0.95 && none.track("v")?.takes?.denoise == 0.25)
        var all = none
        for at in [0.0, 16, 32] { again(&all, m, at) }
        #expect([0.4, 16.4, 32.4].map { strength(all, $0) } == [0.95, 0.95, 1])
        // Set up anew after that, the old setups are forgotten, on the track itself or on a recording that's left.
        var other = none
        other.tracks[other.trackIndex("v")!].takes?.tuning.strength = 0.5
        var n = m
        n.follow(from: none, to: other)
        #expect(m.style(on: "v", from: 32, to: 44) != nil && n.style(on: "v", from: 32, to: 44) == nil)
        var left = s
        left.delete(regions: [s.regions(on: "v")[0].use.id])
        m = SungBefore()
        m.follow(from: s, to: left)
        var less = left
        less.change(clipIn: left.regions(on: "v")[0].use.id) { $0.tuning.strength = 0.4 }
        m.follow(from: left, to: less)
        #expect(m.style(on: "v", from: 0, to: 12) == nil)
    }
    @Test func singingAgainIsATakeAndElsewhereARegion() {
        var s = Self.empty()
        let a = Self.sing(&s, "a", 8, 16)
        #expect(a?.take == 1 && s.region(a!.use)!.start == 8 && s.region(a!.use)!.length == 16)
        let b = Self.sing(&s, "b", 40, 8)
        #expect(b?.use != a?.use && s.regions(on: "v").count == 2)
        // Over the first, and beginning earlier: it grows to the front, and nothing that was heard moves.
        let c = Self.sing(&s, "c", 4, 12)
        #expect(c?.use == a?.use && c?.take == 2)
        let r = s.region(a!.use)!
        let k = s.clip(in: a!.use)!
        #expect(r.start == 4 && r.length == 20 && k.takes[0].offset == 0.5 - 2 && k.takes[1].offset == 0.5)
        #expect(k.compRegions.map(\.take.name) == ["Take 2", "Take 1"] && k.compRegions[1].start == 12, "\(k.compRegions)")
        // Across both, far into the second one: that becomes a take as well, and is still heard where nothing covers it.
        let d = Self.sing(&s, "d", 18, 28)
        #expect(d?.use == a?.use && s.regions(on: "v").count == 1 && s.clip(in: a!.use)!.takes.count == 4)
        #expect(s.region(a!.use)!.end == 48 && s.clip(in: a!.use)!.compRegions.last!.start == 42, "\(s.clip(in: a!.use)!.compRegions)")
        // Going on where it ends, with a breath over it, begins a new region.
        let e = Self.sing(&s, "e", 47, 16)
        #expect(e?.use != a?.use && s.region(a!.use)!.end == 47)
    }
    @Test func cuttingARecordingUpMakesRegions() {
        var s = Self.empty()
        let a = Self.sing(&s, "a", 8, 16)!
        let k = s.sectionIndex(a.section)!
        s.sections[k].parts["v"]!.clips = s.clip(in: a.use)!.cutting(4, 6)
        s.absorb()
        #expect(s.regions(on: "v").map { [$0.start, $0.end] } == [[8, 12], [14, 24]])
        #expect(s.sections.allSatisfy { $0.parts["v"]!.clips.count == 1 && $0.parts["v"]!.clips[0].start == 0 })
        s.sections[k].parts["v"]!.clips = []
        s.absorb()
        #expect(s.regions(on: "v").count == 1)
    }
    /// A pattern written the old way, by a file or an assistant, lands on the tracks it plays on.
    @Test func patternsAreTakenIn() {
        var s = TrackTests.song
        let bars = s.totalBeats
        let old = TrackTests.old
        var p = old.sections[0]
        p.id = "new"
        p.name = "Extra"
        p.tempo = nil
        s.rhythms += old.rhythms.filter { r in !s.rhythms.contains { $0.id == r.id } }
        s.sections.append(p)
        s.arrangement.append(SectionUse(section: "new", at: bars))
        s.absorb()
        #expect(s.sections.allSatisfy { $0.track != nil } && s.totalBeats > bars && s.markers!.last!.name == "Extra")
        let there = Set(s.placed.filter { $0.start >= bars - 0.01 }.compactMap { s.track(of: $0.use) })
        #expect(there == Set(p.parts.filter { !old.silent($0.value) }.keys))
    }
}

/// Pitch wheel, modulation wheel and sustain pedal in a region.
@Suite struct ControllerTests {
    /// One long note on a plain synth, four bars at 120.
    static func held(_ c: [ControlLane], length: Double = 15, preset: String = "Jazz Organ") -> Song {
        var s = TrackTakeTests.empty()
        s.tracks.insert(Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: preset)), at: 0)
        let u = s.newRegion(on: "k", at: 0, length: 16)!
        let i = s.sectionIndex(s.region(u)!.use.section)!
        var p = s.sections[i].parts["k"] ?? Part()
        let l = Lane(id: "l", name: "Keys", rhythm: "", articulation: Articulation(.legato), follow: .off)
        let (l2, r) = NoteEdit.write(
            [GridNote(lane: "l", time: 0, pitch: 69, velocity: 0.8, length: length, exact: true)], to: l,
            in: SectionContext(song: s, section: s.sections[i]), grid: 0.25)
        s.rhythms.append(r)
        p.lanes = [l2]
        for x in c { p.setControl(x) }
        s.sections[i].parts["k"] = p
        return s
    }
    static func pitch(_ x: [Float], _ beat: Double) -> Double {
        let a = Int(beat * 24000)
        return PitchMeter.read(Array(x[a..<a + 8192]), rate: 48000) ?? 0
    }
    static func loud(_ x: [Float], _ beat: Double) -> Float { x[Int(beat * 24000)..<Int(beat * 24000) + 4800].map(abs).max()! }
    static let up = ControlLane(
        .bend, [AutomationPoint(4, 0.5), AutomationPoint(6, 1), AutomationPoint(12, 1, hold: true), AutomationPoint(12.01, 0.5)])

    @Test func theWheelBendsTwoSemitonesAndComesBack() {
        let x = Exporter.render(Self.held([Self.up], preset: "Sine Lead"), store: AudioStore(), tail: 0)[0]
        let base = Self.pitch(x, 2)
        #expect(base > 20)
        for (b, d) in [(4.95, 1.0), (8.0, 2.0), (13.0, 0.0)] {
            #expect(abs(Self.pitch(x, b) - base - d) < 0.15, "\(b): \(Self.pitch(x, b) - base)")
        }
    }
    /// A region that ends bent leaves nothing behind for the next, and one that's cut, joined or looped sounds the same.
    @Test func cutJoinedAndLoopedItSoundsTheSame() {
        var s = Self.held([Self.up], preset: "Sine Lead")
        let was = s
        let a = Exporter.render(s, store: AudioStore(), tail: 0)[0]
        s.split(tracks: s.everything, at: 5)
        #expect(s.regions(on: "k").count == 2)
        #expect(s.join(s.regions(on: "k").map(\.use.id)) != nil)
        let l = s.sections.last!.parts["k"]!.control(.bend)!
        for b in stride(from: 0.5, to: 15.5, by: 0.31) { #expect(abs(l.value(at: b) - Self.up.value(at: b)) < 0.01, "\(b)") }
        s = was
        let u = s.regions(on: "k")[0].use.id
        s.trim(u, start: 5)
        s.crop(u)
        let c = s.regions(on: "k")[0]
        let cut = s.effective(c.use)!.parts["k"]!.control(.bend)!
        for b in stride(from: 0.0, to: 10.5, by: 0.37) { #expect(abs(cut.value(at: b) - Self.up.value(at: b + 5)) < 0.01, "\(b)") }
        // Without a last point it still lets go at its end.
        let open = ControlLane(.bend, [AutomationPoint(0, 1)]).steps(from: 0, to: 4)
        #expect(open.last!.value == 0.5 && open.last!.beat < 4)
        #expect(a.count > 0)
    }
    @Test func thePedalHoldsWrittenNotes() {
        let short = Self.held([], length: 1)
        let pedal = Self.held([ControlLane(.sustain, [AutomationPoint(0.5, 1, hold: true), AutomationPoint(6, 0, hold: true)])], length: 1)
        let a = Exporter.render(short, store: AudioStore(), tail: 0)[0]
        let b = Exporter.render(pedal, store: AudioStore(), tail: 0)[0]
        #expect(Self.loud(a, 3) < 0.001 && Self.loud(b, 3) > 0.01 && Self.loud(b, 5.5) > 0.01 && Self.loud(b, 9) < 0.001)
    }
    /// Playing from the middle, stopping and taking the curve away while it plays: the wheel is always where it belongs.
    @Test func playbackFromAnywhereIsInTune() {
        let c = Compiler(store: AudioStore())
        let r = Renderer()
        func run(_ n: Int) -> [Float] {
            var l = [Float](repeating: 0, count: n)
            var q = l
            for i in stride(from: 0, to: n - 255, by: 256) {
                l.withUnsafeMutableBufferPointer { a in
                    q.withUnsafeMutableBufferPointer { b in r.render(a.baseAddress! + i, b.baseAddress! + i, 256) }
                }
            }
            return l
        }
        func now() -> Double { PitchMeter.read(Array(run(24064).suffix(8192)), rate: 48000) ?? 0 }
        let plain = Self.held([], preset: "Sine Lead")
        r.publish(c.compile(plain, CompileOptions(scope: .song)))
        r.commands.push(Command(.play, 8))
        let base = now()
        r.publish(c.compile(Self.held([Self.up], preset: "Sine Lead"), CompileOptions(scope: .song)))
        #expect(abs(now() - base - 2) < 0.1)
        r.publish(c.compile(plain, CompileOptions(scope: .song)))
        #expect(abs(now() - base) < 0.1)
        r.publish(c.compile(Self.held([Self.up], preset: "Sine Lead"), CompileOptions(scope: .song)))
        r.commands.push(Command(.seek, 9))
        #expect(abs(now() - base - 2) < 0.1)
        r.commands.push(Command(.seek, 1))
        #expect(abs(now() - base) < 0.1)
    }
    @Test func midiFilesKeepWheelsAndPedal() {
        let pedal = ControlLane(.sustain, [AutomationPoint(1, 1, hold: true), AutomationPoint(3, 0, hold: true)])
        let mod = ControlLane(.mod, [AutomationPoint(0, 0), AutomationPoint(8, 1), AutomationPoint(9, 0)])
        let m = MIDIFile.read(MIDIFile.data(Self.held([Self.up, pedal, mod])))!
        let p = m.parts[0]
        #expect(p.notes.count == 1 && p.controls.count == 3)
        for (k, l) in [(ControlLane.Kind.bend, Self.up), (.sustain, pedal), (.mod, mod)] {
            let got = p.controls.first { $0.kind == k }!
            for b in stride(from: 0.3, to: 15, by: 0.7) { #expect(abs(got.value(at: b) - l.value(at: b)) < 0.03, "\(k) \(b)") }
        }
    }
}

/// Note effects, written and live.
@Suite struct NoteEffectTests {
    static let c = Key(0, .major)
    static func note(_ p: Int, _ a: Double, _ l: Double, _ v: Double = 0.8) -> ResolvedNote {
        ResolvedNote(lane: "l", ordinal: 0, step: 0, pitch: p, start: a, length: l, velocity: v, raw: a, tied: false, gated: true)
    }
    static func play(_ e: [NoteEffect], _ n: [ResolvedNote], at: Double = 0) -> [ResolvedNote] {
        NoteEffects(e, key: c)!.apply(n, at: at, length: 16, feel: nil, tempo: 120)
    }
    @Test func chordsFitTheKey() {
        func chord(_ p: Int, _ shape: Double, _ inv: Double = 0) -> [Int] {
            Self.play([NoteEffect(.chord, ["shape": shape, "inversion": inv])], [Self.note(p, 0, 1)]).map(\.pitch)
        }
        #expect(chord(60, 0) == [60, 64, 67] && chord(62, 0) == [62, 65, 69] && chord(71, 0) == [71, 74, 77])
        #expect(chord(60, 1) == [60, 64, 67, 71] && chord(67, 1) == [67, 71, 74, 77] && chord(60, 2) == [60, 64, 67, 71, 74])
        #expect(chord(60, 0, 1) == [64, 67, 72] && chord(60, 0, 2) == [67, 72, 76] && chord(60, 6) == [60, 67])
        #expect(
            Self.play([NoteEffect(.transpose, ["semitones": 1, "fit": 1])], [Self.note(60, 0, 1), Self.note(64, 1, 1)]).map(\.pitch) == [
                60, 65,
            ])
    }
    @Test func arpeggiosFollowTheBeat() {
        let held = [Self.note(60, 0, 2), Self.note(64, 0, 2), Self.note(67, 0, 2)]
        func run(_ p: [String: Double], _ n: [ResolvedNote], at: Double = 0) -> [ResolvedNote] {
            Self.play([NoteEffect(.arp, p)], n, at: at)
        }
        let up = run([:], held)
        #expect(up.map(\.pitch) == [60, 64, 67, 60, 64, 67, 60, 64] && up.map(\.start) == (0..<8).map { Double($0) * 0.25 })
        #expect(up.allSatisfy { abs($0.length - 0.2) < 1e-9 })
        #expect(run(["order": 1], held).prefix(4).map(\.pitch) == [67, 64, 60, 67])
        #expect(run(["order": 2], held).prefix(6).map(\.pitch) == [60, 64, 67, 64, 60, 64])
        #expect(run(["octaves": 2], held).prefix(7).map(\.pitch) == [60, 64, 67, 72, 76, 79, 60])
        #expect(run(["order": 5, "rate": 0], held).map(\.pitch) == [60, 64, 67, 60, 64, 67])
        // Steps stay on the song's beats, also when the region starts between them, and a note pressed slightly late is in time.
        #expect(run(["rate": 0], [Self.note(60, 0, 3)], at: 0.5).map(\.start) == [0.5, 1.5, 2.5])
        #expect(run([:], [Self.note(60, 0.04, 0.9)]).map(\.start) == [0, 0.25, 0.5, 0.75])
        // Random is the same every time.
        #expect(run(["order": 4], held) == run(["order": 4], held) && Set(run(["order": 4], held).map(\.pitch)).count > 1)
    }
    @Test func velocityIsKeptInBounds() {
        let v = Self.play([NoteEffect(.velocity, ["low": 0.5, "high": 0.7])], [Self.note(60, 0, 1, 0), Self.note(62, 1, 1, 1)]).map(
            \.velocity)
        #expect(abs(v[0] - 0.5) < 1e-6 && abs(v[1] - 0.7) < 1e-6)
    }
    /// Live keys do what written notes do, and nothing is left hanging whatever is switched while a key is down.
    @Test func liveKeysPlayTheSameAndNeverHang() {
        let c = Compiler(store: AudioStore())
        let r = Renderer()
        func run(_ n: Int) -> Float {
            var l = [Float](repeating: 0, count: n)
            var q = l
            for i in stride(from: 0, to: n - 255, by: 256) {
                l.withUnsafeMutableBufferPointer { a in
                    q.withUnsafeMutableBufferPointer { b in r.render(a.baseAddress! + i, b.baseAddress! + i, 256) }
                }
            }
            return l.suffix(4000).map(abs).max()!
        }
        func load(_ e: [NoteEffect]?) {
            var s = ControllerTests.held([])
            s.tracks[0].noteEffects = e
            s.arrangement = []
            r.publish(c.compile(s, CompileOptions(scope: .song)))
        }
        func key(_ on: Bool, _ p: Int32 = 60) { r.play(live: NoteEvent(kind: on ? .on : .off, pitch: p, value: 0.8), track: "k", host: 0) }
        let kinds: [[NoteEffect]?] = [
            nil, [NoteEffect(.chord)], [NoteEffect(.arp)],
            [NoteEffect(.chord), NoteEffect(.arp, ["gate": 1.4, "order": 4, "octaves": 2])],
            [NoteEffect(.transpose, ["semitones": 7])],
        ]
        for a in kinds {
            for b in kinds {
                load(a)
                key(true)
                #expect(run(24064) > 0.005, "\(String(describing: a))")
                load(b)
                _ = run(12032)
                key(false)
                #expect(run(96000) < 0.001, "\(String(describing: a)) to \(String(describing: b))")
            }
        }
        // Two keys that share notes of their chords: letting one go leaves the other whole.
        load([NoteEffect(.chord)])
        key(true, 60)
        key(true, 64)
        _ = run(4864)
        key(false, 60)
        #expect(run(48128) > 0.005)
        key(false, 64)
        #expect(run(96000) < 0.001)
    }
    @Test func songsAndMIDIFilesPlayThem() {
        var s = ControllerTests.held([], length: 4)
        #expect(MIDIFile.read(MIDIFile.data(s))!.parts[0].notes.count == 1)
        s.tracks[0].noteEffects = [NoteEffect(.arp, ["rate": 0])]
        #expect(MIDIFile.read(MIDIFile.data(s))!.parts[0].notes.map(\.start) == [0, 1, 2, 3])
        let a = Exporter.render(s, store: AudioStore(), tail: 0)[0]
        s.writeNoteEffects("k")
        let b = Exporter.render(s, store: AudioStore(), tail: 0)[0]
        #expect(s.tracks[0].noteEffects == nil && TrackTests.same([a.map(abs).max()!], [b.map(abs).max()!], 0.02))
        // Between two steps it's quieter than in the middle of one.
        let gap = a[Int(1.93 * 24000)..<Int(1.99 * 24000)].map(abs).max()!
        #expect(gap < 0.6 * ControllerTests.loud(a, 1.2) && ControllerTests.loud(a, 6) < 0.001, "\(gap)")
    }
}
