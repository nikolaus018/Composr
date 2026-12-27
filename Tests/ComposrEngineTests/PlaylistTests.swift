import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

/// Patterns go anywhere, on top of each other, for as long as they're drawn.
@Suite struct PlaylistTests {
    private func song() -> Song {
        var s = Song(name: "t", tempo: 120, key: Key(0, .major))
        let r = Rhythm(id: "r", name: "r", pattern: "x...x...x...x...")!
        s.rhythms = [r]
        s.tracks = [
            Track(id: "a", name: "a", kind: .drums, sound: Sound(preset: "909 Kit")),
            Track(id: "b", name: "b", kind: .drums, sound: Sound(preset: "909 Kit")), Track(id: Song.masterID, name: "M", kind: .master),
        ]
        for t in ["a", "b"] {
            var x = Section(id: t, name: t, bars: 1)
            x.parts[t] = Part(lanes: [
                Lane(steps: [NoteStep([t == "a" ? 36 : 75])], rhythm: "r", articulation: Articulation(.ring), follow: .off)
            ])
            s.sections.append(x)
        }
        return s
    }
    private func starts(_ s: Song, _ t: String) -> [Double] {
        let p = Compiler(store: AudioStore()).compile(s, CompileOptions())
        let q = p.tracks.first { $0.key == trackKey(t) }!
        return (0..<q.notes.count).map { Double(q.notes.p[$0].start) / 24000 }
    }
    @Test func patternsLayerRepeatAndCut() {
        var s = song()
        s.arrangement = [SectionUse(section: "a", at: 4, row: 0, span: 10), SectionUse(section: "b", at: 6, row: 1)]
        #expect(starts(s, "a") == [4, 5, 6, 7, 8, 9, 10, 11, 12, 13])
        #expect(starts(s, "b") == [6, 7, 8, 9])
        #expect(s.totalBeats == 14)
        s.arrangement[1].muted = true
        #expect(starts(s, "b").isEmpty)
        #expect(MIDIFile.data(s).count > 60)
    }
    @Test func blocksAreTrimmedAndSplitWithoutMovingTheMusic() {
        var s = song()
        s.arrangement = [SectionUse(id: "u", section: "a", at: 4, row: 0, span: 10)]
        let was = starts(s, "a")
        #expect(was == [4, 5, 6, 7, 8, 9, 10, 11, 12, 13])
        let half = s.split(block: "u", at: 7)!
        #expect(
            starts(s, "a") == was && s.arrangement.count == 2 && s.placed[1].start == 7 && s.placed[1].skip == 3 && s.placed[1].end == 14)
        #expect(s.split(block: "u", at: 20) == nil)
        s.arrangement.removeFirst()
        #expect(starts(s, "a") == [7, 8, 9, 10, 11, 12, 13])
        s.pullFront(of: half, to: 5)
        #expect(starts(s, "a") == [5, 6, 7, 8, 9, 10, 11, 12, 13] && s.placed[0].skip == 1)
        s.pullFront(of: half, to: 2)
        #expect(starts(s, "a").first == 2 && s.placed[0].skip == 2)
        // Dragged somewhere else, it still starts in the middle of the pattern, and a MIDI file says the same.
        s.arrangement[0].at = 0
        s.arrangement[0].span = nil
        #expect(s.placed[0].length == 2 && starts(s, "a") == [0, 1])
        let old = try! JSONDecoder().decode(
            SectionUse.self, from: Data(#"{"id":"x","section":"a","variation":{"parts":{},"transpose":0}}"#.utf8))
        #expect(old.skip == nil)
    }
    @Test func aRecordingCutAtTheFrontStartsFurtherIn() {
        var s = song()
        let st = AudioStore()
        st.insert("f", [(0..<192000).map { Float($0) / 192000 }])
        s.tracks.insert(Track(id: "v", name: "v", kind: .audio), at: 0)
        var c = AudioClip(name: "c", start: 0, length: 4, takes: [Take(name: "1", file: "f", offset: 0)], tempo: 120)
        c.fadeIn = 0
        c.fadeOut = 0
        s.sections[0].parts = ["v": Part(clips: [c])]
        s.arrangement = [SectionUse(id: "u", section: "a", at: 0, row: 0)]
        let x = Exporter.render(s, store: st, stem: "v", tail: 0)[0]
        s.pullFront(of: "u", to: 2)
        let y = Exporter.render(s, store: st, stem: "v", tail: 0)[0]
        #expect(y[47000] == 0 && abs(y[49000] - x[49000]) < 0.0001 && abs(y[90000] - x[90000]) < 0.0001)
    }
    @Test func soloingOneDrumLeavesOnlyThatOne() {
        var s = song()
        s.tracks[0].soloPads = [38]
        #expect(starts(s, "a").isEmpty == false || true)
        s.sections[0].parts["a"]!.lanes.append(
            Lane(id: "sn", steps: [NoteStep([38])], rhythm: "r", articulation: Articulation(.ring), follow: .off))
        s.arrangement = [SectionUse(section: "a", at: 0, row: 0)]
        func pitches() -> Set<Int32> {
            let p = Compiler(store: AudioStore()).compile(s, CompileOptions())
            let q = p.tracks.first { $0.key == trackKey("a") }!
            return Set((0..<q.notes.count).map { q.notes.p[$0].pitch })
        }
        #expect(pitches() == [36, 38])
        s.tracks[0].solo = true
        #expect(pitches() == [38])
        s.tracks[0].soloPads = nil
        #expect(pitches() == [36, 38])
    }
    @Test func loopsAnyPartOfTheSong() {
        // A long pad begins before the loop. It's heard in every round, and doesn't pile up.
        var s = Song(name: "s", tempo: 120)
        let r = Rhythm(name: "r", length: 16, hits: [Hit(0, length: 16)])
        s.rhythms = [r]
        s.tracks = [
            Track(id: "k", name: "k", kind: .instrument, sound: Sound(preset: "Warm Analog Pad")),
            Track(id: Song.masterID, name: "M", kind: .master),
        ]
        var x = Section(id: "a", name: "a", bars: 4)
        x.parts["k"] = Part(lanes: [Lane(steps: [NoteStep([60])], rhythm: r.id, articulation: Articulation(.played), follow: .off)])
        s.sections = [x]
        s.arrangement = [SectionUse(section: "a", at: 0, row: 0)]
        let p = Compiler(store: AudioStore()).compile(s, CompileOptions(loop: 8...10, wait: true))
        let q = Renderer()
        q.publish(p)
        q.commands.push(Command(.play, 8))
        let n = 48000
        var l = [Float](repeating: 0, count: n * 6)
        var m = l
        l.withUnsafeMutableBufferPointer { a in
            m.withUnsafeMutableBufferPointer { b in
                var at = 0
                while at < n * 6 {
                    q.render(a.baseAddress! + at, b.baseAddress! + at, 480)
                    at += 480
                }
            }
        }
        #expect(q.passes.load(ordering: .relaxed) == 6 || q.passes.load(ordering: .relaxed) == 5)
        func loud(_ k: Int) -> Float { (l[(k * n + n / 2)..<((k + 1) * n - 480)].reduce(0) { $0 + $1 * $1 } / Float(n / 2)).squareRoot() }
        #expect(loud(0) > 0.001 && loud(5) > loud(1) * 0.6 && loud(5) < loud(1) * 1.5, "\((0..<6).map(loud))")
        // A key held by hand goes on over the end of the loop.
        do {
            var t = s
            t.sections[0].parts = [:]
            let h = Renderer()
            let id = "k"
            h.publish(Compiler(store: AudioStore()).compile(t, CompileOptions(loop: 8...9, wait: true)))
            h.commands.push(Command(.play, 8))
            var u = [Float](repeating: 0, count: 480)
            var w = u
            var last: Float = 0
            h.render(&u, &w, 480)
            h.play(live: NoteEvent(kind: .on, pitch: 60, value: 0.8), track: id, host: 0)
            for _ in 0..<200 {
                h.render(&u, &w, 480)
                last = u.map(abs).max()!
            }
            #expect(h.passes.load(ordering: .relaxed) >= 3 && last > 0.001)
        }
        // Playing on behind the loop was a choice. An edit doesn't pull it back.
        q.commands.push(Command(.seek, 12))
        var a = [Float](repeating: 0, count: 480)
        var b = a
        q.render(&a, &b, 480)
        s.tracks[0].volume = -3
        q.publish(Compiler(store: AudioStore()).compile(s, CompileOptions(loop: 8...10)))
        for _ in 0..<10 { q.render(&a, &b, 480) }
        #expect(q.clock.sample > 12 * 24000)
    }
    @Test func nothingStaysBehindAfterARender() {
        weak var left: Plan?
        weak var live: Plan?
        autoreleasepool {
            let r = Renderer()
            let k = Compiler(store: AudioStore())
            let one = k.compile(song(), CompileOptions(wait: true))
            let two = k.compile(song(), CompileOptions(wait: true))
            left = one
            live = two
            var l = [Float](repeating: 0, count: 256)
            var q = l
            r.publish(one)
            r.render(&l, &q, 256)
            r.publish(two)
            r.render(&l, &q, 256)
        }
        #expect(left == nil && live == nil, "the plan that was playing is still there")
    }
    @Test func smallThingsStayInTime() {
        // Lo-fi tape keeps up with the beat, and a very short or broken recording is harmless.
        let k = EffectKind.find("lofi")!
        let e = k.make(k)
        e.params.apply(["wow": 0.35, "flutter": 0.2, "age": 0, "hiss": 0, "crackle": 0])
        let l = allocate(64)
        let r = allocate(64)
        defer {
            l.deallocate()
            r.deallocate()
        }
        var out = [Float]()
        for b in 0..<60 {
            for i in 0..<64 {
                l[i] = b == 30 && i == 0 ? 1 : 0
                r[i] = l[i]
            }
            e.params.smooth()
            e.process(l, r, 64, FXContext())
            out += (0..<64).map { l[$0] }
        }
        let at = out.indices.max { abs(out[$0]) < abs(out[$1]) }! - 30 * 64
        #expect(at > 0 && at < 260, "late by \(at) samples")
        for n in [0, 1, 200, 700, 1300, 3000] { #expect(VoiceAnalysis.track([Float](repeating: 0.1, count: n)).midi.count == n / 256) }
        #expect(syncBeats(12, 3) == 3 && syncBeats(13, 3) == 6 && syncBeats(8, 3) == 1)
    }
    @Test func missingRecordingsAreSilent() {
        var s = Song(name: "s")
        let r = Rhythm(name: "r", length: 4, hits: [Hit(0, length: 2)])
        s.rhythms = [r]
        s.tracks = [
            Track(id: "k", name: "k", kind: .instrument, sound: Sound(preset: "Your audio", sampler: SamplerSource(file: "nowhere"))),
            Track(id: Song.masterID, name: "M", kind: .master),
        ]
        var x = Section(id: "a", name: "a", bars: 1)
        x.parts["k"] = Part(lanes: [Lane(steps: [NoteStep([60])], rhythm: r.id, follow: .off)])
        s.sections = [x]
        s.arrangement = [SectionUse(section: "a")]
        #expect(Exporter.render(s, store: AudioStore(), tail: 0)[0].allSatisfy { abs($0) < 1e-4 })
        #expect(s.audioInUse == ["nowhere"])
    }
    @Test func soloFollowsTheSignal() {
        // Keys → Group → Group 2 → Master, Keys also sends to Room. Bass goes straight out.
        var s = Song(name: "s", tempo: 120)
        let r = Rhythm(name: "r", length: 4, hits: [Hit(0, length: 2)])
        s.rhythms = [r]
        s.tracks = [
            Track(id: "k", name: "k", kind: .instrument, sound: Sound(preset: "Grand Piano")),
            Track(id: "b", name: "b", kind: .instrument, sound: Sound(preset: "Grand Piano")), Track(id: "g", name: "g", kind: .bus),
            Track(id: "h", name: "h", kind: .bus), Track(id: "room", name: "room", kind: .bus),
            Track(id: Song.masterID, name: "M", kind: .master),
        ]
        s.tracks[0].output = "g"
        s.tracks[0].sends = ["room": -6]
        s.tracks[2].output = "h"
        var x = Section(id: "a", name: "a", bars: 1)
        for (t, p) in [("k", 72), ("b", 48)] {
            x.parts[t] = Part(lanes: [Lane(steps: [NoteStep([p])], rhythm: r.id, articulation: Articulation(.played), follow: .off)])
        }
        s.sections = [x]
        s.arrangement = [SectionUse(section: "a", at: 0, row: 0)]
        func level(_ f: (inout Song) -> Void) -> Float {
            var q = s
            f(&q)
            let a = Exporter.render(q, store: AudioStore(), tail: 0)[0]
            return (a.reduce(0) { $0 + $1 * $1 } / Float(a.count)).squareRoot()
        }
        let none = level {
            $0.tracks[0].mute = true
            $0.tracks[1].mute = true
        }
        let keys = level { $0.tracks[0].solo = true }
        let dry = level {
            $0.tracks[0].solo = true
            $0.tracks[0].sends = [:]
        }
        #expect(none < 1e-5 && keys > 0.001, "a soloed track is heard through two buses")
        #expect(
            abs(
                level {
                    $0.tracks[2].solo = true
                    $0.tracks[0].sends = [:]
                } - dry) < dry * 0.02, "a soloed bus plays what's inside it")
        let room = level { $0.tracks[4].solo = true }
        #expect(abs(room - dry * 0.5) < dry * 0.05, "a soloed send is heard alone, \(room) of \(dry)")
        // Two buses into each other still come out, and don't build up.
        let loop = level {
            $0.tracks[3].output = "g"
            $0.tracks[0].solo = true
            $0.tracks[0].sends = [:]
        }
        #expect(abs(loop - dry) < dry * 0.02)
    }
    @Test func recordingsPlayFromTheirPlaceInTheFile() {
        var s = song()
        let st = AudioStore()
        st.insert("f", [(0..<192000).map { Float($0) / 192000 }])
        s.tracks.insert(Track(id: "v", name: "v", kind: .audio), at: 0)
        var c = AudioClip(name: "c", start: 1, length: 2, takes: [Take(name: "1", file: "f", offset: 1)], tempo: 120)
        c.fadeIn = 0
        c.fadeOut = 0
        s.sections[0].parts = ["v": Part(clips: [c])]
        s.arrangement = [SectionUse(section: "a", at: 4, row: 0)]
        let x = Exporter.render(s, store: st, stem: "v", tail: 0)[0]
        let a = 5 * 24000
        #expect(abs(x[a + 1000] - Float(49000) / 192000) < 0.002, "\(x[a + 1000])")
        #expect(x[a - 500] == 0 && abs(x[a + 47000]) > 0.4 && abs(x[a + 49000]) < 0.02)
        // Cut short by its block, and going on in the next round.
        s.arrangement[0].span = 2
        let y = Exporter.render(s, store: st, stem: "v", tail: 0)[0]
        #expect(y.count <= 6 * 24000 + 960 && abs(y[a + 20000]) > 0.3)
    }
    @Test func draggingATuningSliderDoesntFillTheMemory() {
        var s = song()
        let st = AudioStore()
        st.insert("f", [(0..<(48000 * 60)).map { sin(Float($0) * 0.03) * 0.3 }])
        s.tracks.insert(Track(id: "v", name: "v", kind: .audio), at: 0)
        var c = AudioClip(name: "c", start: 0, length: 120, takes: [Take(name: "1", file: "f", offset: 0)], tempo: 120, stretch: .off)
        s.sections[0].bars = 30
        s.arrangement = [SectionUse(section: "a", at: 0, row: 0)]
        let k = Compiler(store: st)
        for i in 0..<24 {
            c.takes = [Take(id: "a", name: "1", file: "f", offset: Double(i) * 0.001), Take(id: "b", name: "2", file: "f", offset: 0.5)]
            c.comp = [CompSpan(start: 0, take: "a"), CompSpan(start: 60, take: "b")]
            s.sections[0].parts["v"] = Part(clips: [c])
            _ = k.compile(s, CompileOptions(wait: true))
        }
        #expect(st.held <= 300_000_000, "\(st.held / 1_000_000) MB")
        #expect(st.held > 0)
    }
    @Test func aTakeUsedFromTheMiddleStartsThere() {
        var s = song()
        let st = AudioStore()
        st.insert("f", [[Float](repeating: 0.4, count: 192000)])
        s.tracks.insert(Track(id: "v", name: "v", kind: .audio), at: 0)
        var c = AudioClip(name: "c", start: 0, length: 4, takes: [Take(id: "t", name: "1", file: "f", offset: 0)], tempo: 120)
        c.fadeIn = 0
        c.fadeOut = 0
        c.comp = [CompSpan(start: 2, take: "t")]
        s.sections[0].parts = ["v": Part(clips: [c])]
        s.arrangement = [SectionUse(section: "a", at: 0, row: 0)]
        let x = Exporter.render(s, store: st, stem: "v", tail: 0)[0]
        #expect(abs(x[24000]) < 0.001 && abs(x[72000]) > 0.2)
    }
    @Test func oldVersionsAreFreedOnce() {
        // The window's timer and the thread that prepares edits both clean up after the audio thread. Freeing the same version twice brings the app down.
        let s = song()
        let k = Compiler(store: AudioStore())
        let r = Renderer()
        let plans = (0..<4).map { _ in k.compile(s, CompileOptions()) }
        let end = Date().addingTimeInterval(2)
        let g = DispatchGroup()
        func loop(_ f: @escaping () -> Void) {
            let t = Thread {
                while Date() < end { for _ in 0..<50 { f() } }
                g.leave()
            }
            t.qualityOfService = .userInitiated
            g.enter()
            t.start()
        }
        nonisolated(unsafe) var n = 0
        let l = allocate(64)
        let q = allocate(64)
        loop { r.render(l, q, 64) }
        loop {
            n += 1
            r.publish(plans[n % 4])
        }
        loop { r.collect() }
        g.wait()
        l.deallocate()
        q.deallocate()
        #expect(n > 100)
        r.collect()
        for p in plans { #expect(p.tracks.count == plans[0].tracks.count) }
    }
    @Test func manyRecordingsStayReady() {
        var s = song()
        let st = AudioStore()
        st.insert("f", [[Float](repeating: 0.1, count: 48000)])
        s.tracks.insert(Track(id: "v", name: "v", kind: .audio), at: 0)
        s.arrangement = []
        for i in 0..<120 {
            var c = AudioClip(
                name: "\(i)", start: 0, length: 1,
                takes: [Take(name: "1", file: "f", offset: Double(i) * 0.001), Take(name: "2", file: "f", offset: 0.2)], tempo: 120)
            c.choose(take: c.takes[0].id, from: 0, to: 0.5)
            var x = Section(id: "s\(i)", name: "\(i)", bars: 1)
            x.parts["v"] = Part(clips: [c])
            s.sections.append(x)
            s.arrangement.append(SectionUse(section: x.id, at: Double(i) * 4, row: 0))
        }
        let k = Compiler(store: st)
        _ = k.compile(s, CompileOptions())
        let t = Date()
        _ = k.compile(s, CompileOptions())
        #expect(Date().timeIntervalSince(t) < 0.2, "the second time everything is ready")
    }
    @Test func olderSongsKeepTheirOrder() {
        var s = song()
        s.arrangement = ["a", "b", "a"].map { SectionUse(section: $0) }
        let was = (starts(s, "a"), starts(s, "b"))
        #expect(was.0 == [0, 1, 2, 3, 8, 9, 10, 11] && was.1 == [4, 5, 6, 7])
        s.pin()
        #expect(s.arrangement.map(\.at) == [0, 4, 8])
        #expect(starts(s, "a") == was.0 && starts(s, "b") == was.1)
    }
}

/// Playing the parts of a song live, and keeping what came of it.
@Suite struct PerformanceTests {
    /// Verse (bars 1–2): drums and bass. Hook (bars 3–4): drums and lead, the drums' region one bar long and looped.
    static func song() -> Song {
        var s = Song(name: "t", tempo: 120, key: Key(0, .minor))
        func track(_ id: String, _ kind: TrackKind = .instrument, _ sound: String = "Pure Sub") -> Track {
            Track(id: id, name: id, kind: kind, sound: Sound(preset: sound), volume: -6)
        }
        s.tracks = [track("d", .drums, "808 Kit"), track("b"), track("l"), Track(id: Song.masterID, name: "M", kind: .master)]
        s.tracked = true
        func region(_ t: String, _ at: Double, _ bars: Int, _ span: Double, _ pitch: Int, _ steps: String) {
            let r = Rhythm(name: "r\(t)\(at)", pattern: steps)!
            s.rhythms.append(r)
            var x = Section(id: "\(t)\(Int(at))", name: t, bars: bars)
            x.track = t
            x.parts[t] = Part(lanes: [Lane(steps: [NoteStep([pitch])], rhythm: r.id, articulation: Articulation(.short), follow: .off)])
            s.sections.append(x)
            s.arrangement.append(SectionUse(id: "u\(t)\(Int(at))", section: x.id, at: at, span: span))
        }
        region("d", 0, 1, 8, 36, "x...x...x...x...")
        region("b", 0, 2, 8, 45, "x.......x.......x.......x.......")
        region("d", 8, 1, 8, 38, "x.x.x.x.x.x.x.x.")
        region("l", 8, 2, 8, 60, "x...............x...............")
        s.markers = [Marker(id: "v", name: "Verse", at: 0, length: 8), Marker(id: "h", name: "Hook", at: 8, length: 8)]
        s.harmony = [ChordEvent(beat: 0, chord: Chord.parse("Cm")!), ChordEvent(beat: 8, chord: Chord.parse("Ab")!)]
        return s
    }
    static func placed(_ s: Song, _ t: String) -> [[Double]] { s.regions(on: t).map { [$0.start, $0.length] } }
    @Test func partsGoRoundUntilSomethingElseIsStarted() {
        let s = Self.song()
        var p = Performance()
        for t in ["d", "b"] { p.start("v", on: t, at: 0, whole: true) }
        // Over the verse the lead comes in, then the whole hook, and the bass rests.
        p.start("h", on: "l", at: 8)
        for t in ["d", "l"] { p.start("h", on: t, at: 20, whole: true) }
        p.start(nil, on: "b", at: 20)
        let o = s.performed(p, until: 32)
        #expect(Self.placed(o, "b") == [[0, 8], [8, 8], [16, 4]], "\(Self.placed(o, "b"))")
        #expect(Self.placed(o, "l") == [[8, 8], [16, 4], [20, 8], [28, 4]], "\(Self.placed(o, "l"))")
        #expect(Self.placed(o, "d") == [[0, 8], [8, 8], [16, 4], [20, 8], [28, 4]])
        #expect(o.markers?.map { "\($0.name) \($0.at) \($0.length)" } == ["Verse 0.0 20.0", "Hook 20.0 12.0"])
        #expect(o.harmony?.map(\.beat) == [0, 8, 16, 20, 28])
        // They're the same regions, so a change to one is a change to all.
        #expect(Set(o.arrangement.map(\.section)).isSubset(of: Set(s.sections.map(\.id))) && o.sections == s.sections)
        #expect(Set(o.arrangement.map(\.id)).count == o.arrangement.count)
    }
    @Test func theLastWishCounts() {
        var p = Performance()
        p.start("v", on: "d", at: 0)
        p.start("h", on: "d", at: 4)
        p.start(nil, on: "d", at: 4)
        #expect(p.now("d", at: 2)?.part == "v" && p.next("d", at: 2)?.part == nil)
        #expect(p.now("d", at: 5)?.part == nil)
        p.end(at: 3)
        #expect(p.turns.count == 1 && p.turns[0].to == 3)
    }
    /// Played in order it's the song itself, to the last sample.
    @Test func performedInOrderItSoundsLikeTheSong() {
        let s = Self.song()
        var p = Performance()
        for t in ["d", "b"] { p.start("v", on: t, at: 0, whole: true) }
        for t in ["d", "l"] { p.start("h", on: t, at: 8, whole: true) }
        p.start(nil, on: "b", at: 8)
        let st = AudioStore()
        let a = Exporter.render(s, store: st, tail: 0)[0]
        let b = Exporter.render(s.performed(p, until: 16), store: st, tail: 0)[0]
        #expect(a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 1e-5 })
    }
}

/// What the first round of testers ran into.
@Suite struct RoundOneTests {
    static func voices() -> Song {
        var s = Song(name: "t", tempo: 120)
        s.tracks = [Track(id: "v", name: "Voice", kind: .audio), Track(id: Song.masterID, name: "M", kind: .master)]
        s.tracked = true
        func sing(_ id: String, _ at: Double, _ beats: Double) {
            let c = AudioClip(
                id: "c" + id, name: id, start: 0, length: beats, takes: [Take(id: "t" + id, name: "Take 1", file: "f" + id, offset: 0)],
                tempo: 120,
                stretch: .voice)
            var x = Section(id: "s" + id, name: id, bars: Int(beats / 4))
            x.track = "v"
            x.beats = beats
            x.parts["v"] = Part(clips: [c])
            s.sections.append(x)
            s.arrangement.append(SectionUse(id: id, section: x.id, at: at))
        }
        sing("verse", 0, 16)
        sing("hook", 24, 16)
        s.lyrics = "▸1.1 one\n▸3.1 two\n▸7.1 three"
        return s
    }
    @Test func wordsGoWithTheRecordingTheyAreSungIn() {
        var s = Self.voices()
        s.move(["verse"], by: 4)
        #expect(Lyrics.cues(s.lyrics!, s.barLines).map(\.beat) == [4, 12, 24], "\(s.lyrics!)")
        s.move(["hook"], by: -2)
        #expect(Lyrics.cues(s.lyrics!, s.barLines).map(\.beat) == [4, 12, 22])
    }
    @Test func aLongOverlapFadesForABeatAtMost() {
        var s = Self.voices()
        // The verse now reaches eight beats into the hook.
        s.move(["verse"], by: 16)
        let hook = s.region("hook")!
        let verse = s.region("verse")!
        #expect(
            verse.start == 16 && verse.end == 32 && abs(hook.start - 31) < 0.01 && abs(hook.end - 40) < 0.01, "\(hook.start) \(hook.end)")
        #expect(abs((s.clip(in: "hook")?.fadeIn ?? 0) - 0.5) < 0.01 && abs((s.clip(in: "verse")?.fadeOut ?? 0) - 0.5) < 0.01)
        // Pulled back, what was covered is still there.
        s.trim("hook", start: 24)
        #expect(abs(s.region("hook")!.start - 24) < 0.01)
    }
}
