import Foundation
import Testing

@testable import ComposrCore
@testable import ComposrEngine

/// What was corrected in a voice stays corrected, whatever happens to the song around it. In other programs that's where hours of work get lost.
struct CorrectionTests {
    /// A voice at beat 8: A3, C4 and E4, with the C4 corrected to E♭4 and held a quarter of a second longer.
    static func sung() -> (Song, AudioStore, ID) {
        var (c, st, n) = BendTests.three()
        c.tuning.byHand()
        c.tuning.edits = [PitchEdit(time: n[1].start, pitch: 63, take: "a", until: n[1].end)]
        c.tuning.glide = 5
        c.place(n[1].span, start: n[1].start, end: n[1].end + 0.2, among: n.map(\.span), take: "a", voice: c.voices[0])
        var s = Song(name: "t", tempo: 120)
        s.tracks = [Track(id: "v", name: "Voice", kind: .audio), Track(id: Song.masterID, name: "Master", kind: .master)]
        s.tracked = true
        s.files = [AudioFile(id: c.takes[0].file, name: "a", seconds: c.seconds, channels: 1)]
        c.start = 0
        let u = s.newRecording(c, on: "v", at: 8, name: "Voice")
        return (s, st, u)
    }
    /// The notes heard in the whole song: where they begin and end in seconds, and how high.
    static func heard(_ s: Song, _ st: AudioStore) -> [SungNote] {
        let y = Exporter.render(s, store: st, tail: 0.2)
        return VoiceAnalysis.notes(VoiceAnalysis.track(y[0]))
    }
    static func like(_ a: [SungNote], _ b: [(Double, Double, Double)], _ by: Double = 0.04) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0.start - $1.0) < by && abs($0.end - $1.1) < by && abs($0.pitch - $1.2) < 0.2 }
    }
    static let want = [(4.3, 4.9, 57.0), (5.2, 6.0, 63.0), (6.1, 6.7, 64.0)]
    static func moved(_ d: Double, _ k: Double = 1) -> [(Double, Double, Double)] {
        want.map { (($0.0 - 4) * k + 4 + d, ($0.1 - 4) * k + 4 + d, $0.2) }
    }

    @Test func savingAndOpening() throws {
        let (s, st, _) = Self.sung()
        #expect(Self.like(Self.heard(s, st), Self.want), "\(Self.heard(s, st))")
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(newID() + ".composr")
        defer { try? FileManager.default.removeItem(at: u) }
        try ProjectStore(url: u).save(s, History())
        let b = try ProjectStore(opening: u).load().0
        #expect(Self.like(Self.heard(b, st), Self.want))
    }
    @Test func movingAndCopying() {
        let (s, st, u) = Self.sung()
        var a = s
        a.move([u], by: 5)
        #expect(Self.like(Self.heard(a, st), Self.moved(2.5)), "\(Self.heard(a, st))")
        for linked in [true, false] {
            var b = s
            b.copy([u], by: 8, linked: linked)
            #expect(Self.like(Self.heard(b, st), Self.want + Self.moved(4)), "\(linked) \(Self.heard(b, st))")
        }
        var c = s
        c.repeatTime(8, 16, tracks: c.everything, times: 1, moving: true, linked: false)
        #expect(Self.like(Self.heard(c, st), Self.want + Self.moved(4)), "\(Self.heard(c, st))")
    }
    @Test func splittingTrimmingAndJoining() {
        let (s, st, u) = Self.sung()
        var a = s
        // In the middle of the corrected note: nothing may be heard of it.
        let v = a.split(u, at: 11.2)
        #expect(v != nil && Self.like(Self.heard(a, st), Self.want), "\(Self.heard(a, st))")
        let j = a.join([u, v!])
        #expect(j != nil && Self.like(Self.heard(a, st), Self.want), "\(Self.heard(a, st))")
        var b = s
        b.trim(u, start: 10)
        #expect(Self.like(Self.heard(b, st), Array(Self.want.dropFirst())), "\(Self.heard(b, st))")
        b.trim(u, start: 8)
        #expect(Self.like(Self.heard(b, st), Self.want), "pulled back out: \(Self.heard(b, st))")
        var c = s
        c.split(u, at: 10)
        let late = c.regions(on: "v").last!.use.id
        c.move([late], by: 4)
        #expect(Self.like(Self.heard(c, st), [Self.want[0]] + Self.moved(2).dropFirst()), "\(Self.heard(c, st))")
    }
    @Test func changingTheTempo() {
        let (s, st, _) = Self.sung()
        var a = s
        a.tempo = 100
        #expect(Self.like(Self.heard(a, st), Self.moved(0.8, 1.2), 0.06), "\(Self.heard(a, st))")
        // From the second bar of the recording on.
        var b = s
        b.setTempo(100, from: 10)
        let w = Self.want.map { x in (x.0 < 5 ? x.0 : 5 + (x.0 - 5) * 1.2, x.1 < 5 ? x.1 : 5 + (x.1 - 5) * 1.2, x.2) }
        #expect(Self.like(Self.heard(b, st), w, 0.06), "\(Self.heard(b, st))")
        // A gap put in before it.
        var c = s
        c.insertTime(at: 4, 4)
        #expect(Self.like(Self.heard(c, st), Self.moved(2)), "\(Self.heard(c, st))")
    }
    /// Sung while the tempo changes: it's heard exactly as it was sung, and follows when the tempo is changed afterwards.
    @Test func singingOverATempoChange() throws {
        let (c, st, n) = BendTests.three()
        var s = Song(name: "t", tempo: 120)
        s.tracks = [Track(id: "v", name: "Voice", kind: .audio), Track(id: Song.masterID, name: "Master", kind: .master)]
        s.tracked = true
        s.setTempo(90, from: 10)
        s.setTempo(150, from: 12)
        // It begins at beat 8, which is second 4. Beat 10 is second 5, beat 12 second 6.33.
        let clock = Compiler.tempoMap(s, .song)
        let end = clock.beat(clock.sample(8) + c.seconds * engineRate)
        let flow = try #require(clock.flow(from: 8, end - 8))
        let k = s.keep(
            onTrack: "v", take: AudioFile(id: "f", name: "f", seconds: c.seconds, channels: 1), offset: 0, start: 8, beats: end - 8,
            tempo: 120, gain: nil, bent: flow.bends(at: 120))
        #expect(k != nil)
        let real = n.map { ($0.start + 4, $0.end + 4, $0.pitch) }
        #expect(Self.like(Self.heard(s, st), real, 0.02), "\(Self.heard(s, st))")
        // Cut anywhere, it stays in time.
        var b = s
        _ = b.split(k!.use, at: 11)
        #expect(b.regions(on: "v").count == 2 && Self.like(Self.heard(b, st), real, 0.03), "\(Self.heard(b, st))")
        // Without the changes every note is on the beat it was sung on.
        var a = s
        a.tempoTrack = nil
        let there = real.map { x in (clock.beat(x.0 * engineRate) / 2, clock.beat(x.1 * engineRate) / 2, x.2) }
        #expect(Self.like(Self.heard(a, st), there, 0.05), "\(Self.heard(a, st)) \(there)")
        // Every kind of stretching gets there.
        for how in [AudioClip.Stretch.voice, .instrument, .tape] {
            var q = a
            q.change(clipIn: k!.use) {
                $0.stretch = how
                $0.timing = nil
            }
            q.setTempo(90, from: 10)
            let y = Self.heard(q, st)
            #expect(y.count == 3 && abs(y[2].start - (5 + (n[2].start - 1) * 4 / 3)) < 0.06, "\(how) \(y)")
        }
    }
}
