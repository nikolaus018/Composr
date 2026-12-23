import Foundation
import Testing
import ComposrCore
@testable import ComposrEngine

/// Patterns go anywhere, on top of each other, for as long as they're drawn.
@Suite struct PlaylistTests {
    private func song() -> Song {
        var s = Song(name: "t", tempo: 120, key: Key(0, .major)); let r = Rhythm(id: "r", name: "r", pattern: "x...x...x...x...")!; s.rhythms = [r]
        s.tracks = [Track(id: "a", name: "a", kind: .drums, sound: Sound(preset: "909 Kit")), Track(id: "b", name: "b", kind: .drums, sound: Sound(preset: "909 Kit")), Track(id: Song.masterID, name: "M", kind: .master)]
        for t in ["a", "b"] { var x = Section(id: t, name: t, bars: 1); x.parts[t] = Part(lanes: [Lane(steps: [NoteStep([t == "a" ? 36 : 75])], rhythm: "r", articulation: Articulation(.ring), follow: .off)]); s.sections.append(x) }
        return s
    }
    private func starts(_ s: Song, _ t: String) -> [Double] { let p = Compiler(store: AudioStore()).compile(s, CompileOptions()), q = p.tracks.first { $0.key == trackKey(t) }!; return (0..<q.notes.count).map { Double(q.notes.p[$0].start) / 24000 } }
    @Test func patternsLayerRepeatAndCut() {
        var s = song(); s.arrangement = [SectionUse(section: "a", at: 4, row: 0, span: 10), SectionUse(section: "b", at: 6, row: 1)]
        #expect(starts(s, "a") == [4, 5, 6, 7, 8, 9, 10, 11, 12, 13]); #expect(starts(s, "b") == [6, 7, 8, 9]); #expect(s.totalBeats == 14)
        s.arrangement[1].muted = true; #expect(starts(s, "b").isEmpty)
        #expect(MIDIFile.data(s).count > 60)
    }
    @Test func smallThingsStayInTime() {
        // Lo-fi tape keeps up with the beat, and a very short or broken recording is harmless.
        let k = EffectKind.find("lofi")!, e = k.make(k); e.params.apply(["wow": 0.35, "flutter": 0.2, "age": 0, "hiss": 0, "crackle": 0]); let l = allocate(64), r = allocate(64); defer { l.deallocate(); r.deallocate() }; var out = [Float]()
        for b in 0..<60 { for i in 0..<64 { l[i] = b == 30 && i == 0 ? 1 : 0; r[i] = l[i] }; e.params.smooth(); e.process(l, r, 64, FXContext()); out += (0..<64).map { l[$0] } }
        let at = out.indices.max { abs(out[$0]) < abs(out[$1]) }! - 30 * 64; #expect(at > 0 && at < 260, "late by \(at) samples")
        for n in [0, 1, 200, 700, 1300, 3000] { #expect(VoiceAnalysis.track([Float](repeating: 0.1, count: n)).midi.count == n / 256) }
        #expect(syncBeats(12, 3) == 3 && syncBeats(13, 3) == 6 && syncBeats(8, 3) == 1)
    }
    @Test func missingRecordingsAreSilent() {
        var s = Song(name: "s"); let r = Rhythm(name: "r", length: 4, hits: [Hit(0, length: 2)]); s.rhythms = [r]; s.tracks = [Track(id: "k", name: "k", kind: .instrument, sound: Sound(preset: "Your audio", sampler: SamplerSource(file: "nowhere"))), Track(id: Song.masterID, name: "M", kind: .master)]
        var x = Section(id: "a", name: "a", bars: 1); x.parts["k"] = Part(lanes: [Lane(steps: [NoteStep([60])], rhythm: r.id, follow: .off)]); s.sections = [x]; s.arrangement = [SectionUse(section: "a")]
        #expect(Exporter.render(s, store: AudioStore(), tail: 0)[0].allSatisfy { abs($0) < 1e-4 }); #expect(s.audioInUse == ["nowhere"])
    }
    @Test func soloFollowsTheSignal() {
        // Keys → Group → Group 2 → Master, Keys also sends to Room. Bass goes straight out.
        var s = Song(name: "s", tempo: 120); let r = Rhythm(name: "r", length: 4, hits: [Hit(0, length: 2)]); s.rhythms = [r]
        s.tracks = [Track(id: "k", name: "k", kind: .instrument, sound: Sound(preset: "Grand Piano")), Track(id: "b", name: "b", kind: .instrument, sound: Sound(preset: "Grand Piano")), Track(id: "g", name: "g", kind: .bus), Track(id: "h", name: "h", kind: .bus), Track(id: "room", name: "room", kind: .bus), Track(id: Song.masterID, name: "M", kind: .master)]
        s.tracks[0].output = "g"; s.tracks[0].sends = ["room": -6]; s.tracks[2].output = "h"; var x = Section(id: "a", name: "a", bars: 1)
        for (t, p) in [("k", 72), ("b", 48)] { x.parts[t] = Part(lanes: [Lane(steps: [NoteStep([p])], rhythm: r.id, articulation: Articulation(.played), follow: .off)]) }; s.sections = [x]; s.arrangement = [SectionUse(section: "a", at: 0, row: 0)]
        func level(_ f: (inout Song) -> Void) -> Float { var q = s; f(&q); let a = Exporter.render(q, store: AudioStore(), tail: 0)[0]; return (a.reduce(0) { $0 + $1 * $1 } / Float(a.count)).squareRoot() }
        let none = level { $0.tracks[0].mute = true; $0.tracks[1].mute = true }, keys = level { $0.tracks[0].solo = true }, dry = level { $0.tracks[0].solo = true; $0.tracks[0].sends = [:] }
        #expect(none < 1e-5 && keys > 0.001, "a soloed track is heard through two buses"); #expect(abs(level { $0.tracks[2].solo = true; $0.tracks[0].sends = [:] } - dry) < dry * 0.02, "a soloed bus plays what's inside it")
        let room = level { $0.tracks[4].solo = true }; #expect(abs(room - dry * 0.5) < dry * 0.05, "a soloed send is heard alone, \(room) of \(dry)")
        // Two buses into each other still come out, and don't build up.
        let loop = level { $0.tracks[3].output = "g"; $0.tracks[0].solo = true; $0.tracks[0].sends = [:] }; #expect(abs(loop - dry) < dry * 0.02)
    }
    @Test func recordingsPlayFromTheirPlaceInTheFile() {
        var s = song(); let st = AudioStore(); st.insert("f", [(0..<192000).map { Float($0) / 192000 }]); s.tracks.insert(Track(id: "v", name: "v", kind: .audio), at: 0); var c = AudioClip(name: "c", start: 1, length: 2, takes: [Take(name: "1", file: "f", offset: 1)], tempo: 120); c.fadeIn = 0; c.fadeOut = 0
        s.sections[0].parts = ["v": Part(clips: [c])]; s.arrangement = [SectionUse(section: "a", at: 4, row: 0)]; let x = Exporter.render(s, store: st, stem: "v", tail: 0)[0], a = 5 * 24000
        #expect(abs(x[a + 1000] - Float(49000) / 192000) < 0.002, "\(x[a + 1000])"); #expect(x[a - 500] == 0 && abs(x[a + 47000]) > 0.4 && abs(x[a + 49000]) < 0.02)
        // Cut short by its block, and going on in the next round.
        s.arrangement[0].span = 2; let y = Exporter.render(s, store: st, stem: "v", tail: 0)[0]; #expect(y.count <= 6 * 24000 + 960 && abs(y[a + 20000]) > 0.3)
    }
    @Test func draggingATuningSliderDoesntFillTheMemory() {
        var s = song(); let st = AudioStore(); st.insert("f", [(0..<(48000 * 60)).map { sin(Float($0) * 0.03) * 0.3 }]); s.tracks.insert(Track(id: "v", name: "v", kind: .audio), at: 0); var c = AudioClip(name: "c", start: 0, length: 120, takes: [Take(name: "1", file: "f", offset: 0)], tempo: 120, stretch: .off); s.sections[0].bars = 30; s.arrangement = [SectionUse(section: "a", at: 0, row: 0)]; let k = Compiler(store: st)
        for i in 0..<24 { c.takes = [Take(id: "a", name: "1", file: "f", offset: Double(i) * 0.001), Take(id: "b", name: "2", file: "f", offset: 0.5)]; c.comp = [CompSpan(start: 0, take: "a"), CompSpan(start: 60, take: "b")]; s.sections[0].parts["v"] = Part(clips: [c]); _ = k.compile(s, CompileOptions(wait: true)) }
        #expect(st.held <= 300_000_000, "\(st.held / 1_000_000) MB"); #expect(st.held > 0)
    }
    @Test func aTakeUsedFromTheMiddleStartsThere() {
        var s = song(); let st = AudioStore(); st.insert("f", [[Float](repeating: 0.4, count: 192000)]); s.tracks.insert(Track(id: "v", name: "v", kind: .audio), at: 0); var c = AudioClip(name: "c", start: 0, length: 4, takes: [Take(id: "t", name: "1", file: "f", offset: 0)], tempo: 120); c.fadeIn = 0; c.fadeOut = 0; c.comp = [CompSpan(start: 2, take: "t")]
        s.sections[0].parts = ["v": Part(clips: [c])]; s.arrangement = [SectionUse(section: "a", at: 0, row: 0)]; let x = Exporter.render(s, store: st, stem: "v", tail: 0)[0]; #expect(abs(x[24000]) < 0.001 && abs(x[72000]) > 0.2)
    }
    @Test func oldVersionsAreFreedOnce() {
        // The window's timer and the thread that prepares edits both clean up after the audio thread. Freeing the same version twice brings the app down.
        let s = song(), k = Compiler(store: AudioStore()), r = Renderer(), plans = (0..<4).map { _ in k.compile(s, CompileOptions()) }, end = Date().addingTimeInterval(2), g = DispatchGroup()
        func loop(_ f: @escaping () -> Void) { let t = Thread { while Date() < end { for _ in 0..<50 { f() } }; g.leave() }; t.qualityOfService = .userInitiated; g.enter(); t.start() }
        nonisolated(unsafe) var n = 0; let l = allocate(64), q = allocate(64)
        loop { r.render(l, q, 64) }; loop { n += 1; r.publish(plans[n % 4]) }; loop { r.collect() }; g.wait(); l.deallocate(); q.deallocate()
        #expect(n > 100); r.collect(); for p in plans { #expect(p.tracks.count == plans[0].tracks.count) }
    }
    @Test func manyRecordingsStayReady() {
        var s = song(); let st = AudioStore(); st.insert("f", [[Float](repeating: 0.1, count: 48000)]); s.tracks.insert(Track(id: "v", name: "v", kind: .audio), at: 0); s.arrangement = []
        for i in 0..<120 { var c = AudioClip(name: "\(i)", start: 0, length: 1, takes: [Take(name: "1", file: "f", offset: Double(i) * 0.001), Take(name: "2", file: "f", offset: 0.2)], tempo: 120); c.choose(take: c.takes[0].id, from: 0, to: 0.5); var x = Section(id: "s\(i)", name: "\(i)", bars: 1); x.parts["v"] = Part(clips: [c]); s.sections.append(x); s.arrangement.append(SectionUse(section: x.id, at: Double(i) * 4, row: 0)) }
        let k = Compiler(store: st); _ = k.compile(s, CompileOptions()); let t = Date(); _ = k.compile(s, CompileOptions()); #expect(Date().timeIntervalSince(t) < 0.2, "the second time everything is ready")
    }
    @Test func olderSongsKeepTheirOrder() {
        var s = song(); s.arrangement = ["a", "b", "a"].map { SectionUse(section: $0) }; let was = (starts(s, "a"), starts(s, "b")); #expect(was.0 == [0, 1, 2, 3, 8, 9, 10, 11] && was.1 == [4, 5, 6, 7])
        s.pin(); #expect(s.arrangement.map(\.at) == [0, 4, 8]); #expect(starts(s, "a") == was.0 && starts(s, "b") == was.1)
    }
}
