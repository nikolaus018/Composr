import Foundation
import Testing

@testable import ComposrCore
@testable import ComposrEngine

/// Sung notes that are moved, held or shortened by hand, and stretches with a level of their own.
struct BendTests {
    /// Three notes with breaths between them: at 0.3, 1.2 and 2.1 seconds, each 0.6 long.
    static func three() -> (AudioClip, AudioStore, [SungNote]) {
        let s = AudioStore()
        let gap = [Float](repeating: 0, count: Int(0.3 * engineRate))
        var x: [Float] = []
        for m in [57.0, 60, 64] { x += gap + AudioClipTests.sing([(m, 0.6)]) }
        x += gap
        let c = AudioClipTests.clip(x, stretch: .voice, s)
        return (c, s, s.sung(c).notes)
    }
    static func heard(_ c: AudioClip, _ s: AudioStore, tempo: Double = 120) -> [SungNote] {
        VoiceAnalysis.notes(VoiceAnalysis.track(AudioClipTests.out(c, s, tempo: tempo)))
    }
    static func place(_ c: inout AudioClip, _ n: [SungNote], _ i: Int, start: Double? = nil, end: Double? = nil) {
        c.place(n[i].span, start: start, end: end, among: n.map(\.span), take: "a", voice: c.voices[0])
    }

    @Test func aHeldNoteLastsLongerAndNothingElseMoves() {
        var (c, s, n) = Self.three()
        #expect(n.count == 3, "\(n)")
        Self.place(&c, n, 1, end: n[1].end + 0.25)
        let m = Self.heard(c, s)
        #expect(m.count == 3, "\(m)")
        #expect(abs(m[1].start - n[1].start) < 0.03 && abs(m[1].end - n[1].end - 0.25) < 0.04, "\(m)")
        for i in [0, 2] { #expect(abs(m[i].start - n[i].start) < 0.03 && abs(m[i].end - n[i].end) < 0.03, "\(m)") }
        for (a, b) in zip(m, [57.0, 60, 64]) { #expect(abs(a.pitch - b) < 0.15) }
    }
    /// Two takes, one after the other: holding the last note of the first leaves the second alone.
    @Test func holdingANoteWhereTakesMeetMovesNothingElse() {
        var (c, _, n) = Self.three()
        var other = c.takes[0]
        other.id = "b"
        c.takes.append(other)
        let cut = (n[1].end + n[2].start) / 2 * c.tempo / 60
        c.comp = [CompSpan(start: 0, take: "a"), CompSpan(start: cut, take: "b")]
        let v = c.voices[0]
        #expect(v.map(\.take.id) == ["a", "b"])
        c.place(n[1].span, start: n[1].start, end: n[1].end + 0.1, among: n.map(\.span), take: "a", voice: v)
        let b = c.bend(in: v)
        for t in [n[0].start, n[2].start, n[2].end, c.seconds - 0.01] { #expect(abs(b.heard(t) - t) < 0.03, "\(t): \(b.heard(t))") }
        #expect(abs(b.heard(n[1].end) - n[1].end - 0.1) < 0.005)
        c.unplace(n[1].span, among: n.map(\.span), take: "a", voice: v)
        let r = c.bend(in: v)
        for q in n { for t in [q.start, q.end] { #expect(abs(r.heard(t) - t) < 0.002, "\(t): \(r.heard(t))") } }
    }
    /// The last note can be held past the end of the recording, also three times as long, and stays one even tone.
    @Test func theLastNoteCanBeHeldLong() {
        var (c, s, n) = Self.three()
        let to = n[2].start + 1.9
        Self.place(&c, n, 2, end: to)
        #expect(abs(c.seconds - to) < 0.01)
        let x = AudioClipTests.out(c, s)
        #expect(abs(Double(x.count) / engineRate - to) < 0.01)
        let t = VoiceAnalysis.track(x)
        let m = VoiceAnalysis.notes(t)
        #expect(m.count == 3 && m[2].end - m[2].start > 1.8, "\(m)")
        // No holes and no wobble in the middle of it.
        let h = Double(PitchTrack.hop) / engineRate
        let mid = Int((m[2].start + 0.1) / h)..<Int((m[2].end - 0.1) / h)
        #expect(t.midi[mid].allSatisfy { abs($0 - 64) < 0.4 }, "\(t.midi[mid].min()!) to \(t.midi[mid].max()!)")
        let l = t.level[mid]
        #expect(20 * log10(l.max()! / l.min()!) < 3, "\(l.min()!) to \(l.max()!)")
    }
    @Test func aMovedNoteTakesNothingWithIt() {
        var (c, s, n) = Self.three()
        Self.place(&c, n, 1, start: n[1].start - 0.12)
        let m = Self.heard(c, s)
        #expect(m.count == 3 && abs(m[1].start - n[1].start + 0.12) < 0.03 && abs(m[1].end - n[1].end + 0.12) < 0.03, "\(m)")
        #expect(abs(m[0].end - n[0].end) < 0.03 && abs(m[2].start - n[2].start) < 0.03, "\(m)")
        // Too far would swallow the note before. It gives way, but stays.
        Self.place(&c, n, 1, start: 0)
        let k = Self.heard(c, s)
        #expect(k.count >= 2 && c.bend.heard(n[1].start) > c.bend.heard(n[0].start), "\(k)")
        // And back to how it was sung.
        for q in n { c.unplace(q.span, among: n.map(\.span), take: "a", voice: c.voices[0]) }
        #expect(c.timing == nil)
    }
    /// One note pushed the one before it aside. Put back, both are where they were, and others that were moved stay moved.
    @Test func puttingANoteBackFreesItsNeighbour() {
        var (c, _, n) = Self.three()
        Self.place(&c, n, 2, start: n[2].start + 0.05)
        Self.place(&c, n, 1, start: n[0].end - 0.2)
        #expect(c.bend.heard(n[0].end) < n[0].end - 0.1)
        c.unplace(n[1].span, among: n.map(\.span), take: "a", voice: c.voices[0])
        for t in [n[0].start, n[0].end, n[1].start, n[1].end] { #expect(abs(c.bend.heard(t) - t) < 0.002, "\(t): \(c.bend.heard(t))") }
        #expect(abs(c.bend.heard(n[2].start) - n[2].start - 0.05) < 0.002)
        c.unplace(n[2].span, among: n.map(\.span), take: "a", voice: c.voices[0])
        #expect(c.timing == nil, "\(c.timing ?? [])")
    }
    @Test func bendsFollowTheTempoOfTheSong() {
        var (c, s, n) = Self.three()
        Self.place(&c, n, 1, start: n[1].start + 0.1)
        let k = 120.0 / 90
        let m = Self.heard(c, s, tempo: 90)
        #expect(m.count == 3 && abs(m[1].start - (n[1].start + 0.1) * k) < 0.04, "\(m)")
    }
    /// Notes sung in one breath: the one before is held until the moved one begins.
    @Test func joinedNotesStayJoined() {
        let s = AudioStore()
        var c = AudioClipTests.clip(
            AudioClipTests.sing([(57, 0.7)]).dropLast(480) + AudioClipTests.sing([(62, 0.7)]).dropFirst(480), stretch: .voice, s)
        let n = s.sung(c).notes
        #expect(n.count == 2, "\(n)")
        guard n.count == 2 else { return }
        c.place(n[1].span, start: n[1].start + 0.15, end: n[1].end, among: n.map(\.span), take: "a", voice: c.voices[0])
        let t = VoiceAnalysis.track(AudioClipTests.out(c, s))
        let m = VoiceAnalysis.notes(t)
        #expect(m.count == 2 && abs(m[1].start - n[1].start - 0.15) < 0.04 && m[1].start - m[0].end < 0.06, "\(m)")
    }
    /// Cutting a recording in two changes nothing that's heard, also where time was bent.
    @Test func cuttingABentRecordingChangesNothing() {
        var (c, s, n) = Self.three()
        Self.place(&c, n, 1, start: n[1].start - 0.1, end: n[1].end + 0.2)
        Self.place(&c, n, 2, start: n[2].start + 0.1)
        let whole = Self.heard(c, s)
        for at in [1.0, 1.9, 2.05] {
            let p = c.cutting(at * 2, at * 2)
            #expect(p.count == 2)
            let b = Self.heard(p[1], s).map { $0.start + p[1].start / 2 }
            let late = whole.filter { $0.start > at }.map(\.start)
            #expect(zip(b.suffix(late.count), late).allSatisfy { abs($0 - $1) < 0.03 }, "\(at): \(b) and \(late)")
            #expect(abs(p[0].seconds + p[1].seconds - c.seconds) < 1e-6)
        }
    }
    @Test func aStretchCanBeSilentOrLouder() {
        var (c, s, n) = Self.three()
        c.level(LevelEdit.silent, from: n[0].start, to: n[0].end, take: "a")
        c.level(6, from: n[2].start, to: n[2].end, take: "a")
        let was = s.flatten(AudioClipTests.three(c))[0]
        let x = s.flatten(c)[0]
        func rms(_ x: [Float], _ i: Int) -> Float {
            let q = x[Int((n[i].start + 0.05) * engineRate)..<Int((n[i].end - 0.05) * engineRate)]
            return (q.reduce(0) { $0 + $1 * $1 } / Float(q.count)).squareRoot()
        }
        #expect(rms(x, 0) < 1e-6 && abs(rms(x, 1) - rms(was, 1)) < 1e-6)
        #expect(abs(20 * log10(rms(x, 2) / rms(was, 2)) - 6) < 0.1)
        // What was set on part of it is replaced there and stays beside it.
        c.level(nil, from: n[0].start + 0.2, to: n[0].end, take: "a")
        #expect(c.level(at: n[0].start + 0.1, take: "a") == LevelEdit.silent && c.level(at: n[0].start + 0.3, take: "a") == 0)
    }
    @Test func oldSongsHaveNoBends() throws {
        let (c, _, _) = Self.three()
        let d = try JSONEncoder().encode(c)
        #expect(!String(decoding: d, as: UTF8.self).contains("timing"))
        #expect(try JSONDecoder().decode(AudioClip.self, from: d) == c)
    }
}
extension AudioClipTests {
    static func three(_ c: AudioClip) -> AudioClip {
        var c = c
        c.levels = nil
        return c
    }
}

/// Joins, fades and playing backwards.
@Suite struct ClipShapeTests {
    static func song(_ clips: [AudioClip], _ files: [String: [Float]]) -> (Song, AudioStore) {
        let st = AudioStore()
        for (k, x) in files { st.insert(k, [x]) }
        var s = Song(name: "t", tempo: 120)
        s.tracks = [Track(id: "v", name: "V", kind: .audio), Track(id: Song.masterID, name: "Master", kind: .master)]
        s.tracks[1].effects = []
        s.sections = [Section(id: "p", name: "P", bars: 4, parts: ["v": Part(clips: clips)])]
        s.arrangement = [SectionUse(section: "p")]
        return (s, st)
    }
    static func clip(_ f: String, _ at: Double, _ long: Double, offset: Double = 0) -> AudioClip {
        AudioClip(
            id: f, name: f, start: at, length: long, takes: [Take(id: f, name: f, file: f, offset: offset)], tempo: 120, stretch: .off)
    }
    /// Noise that overlaps hands over without a hole and without a bump, also at another tempo.
    @Test func overlapsHandOverEvenly() {
        var a = Noise(1)
        var b = Noise(2)
        let x = (0..<96000).map { _ in a.next() * 0.3 }
        let y = (0..<96000).map { _ in b.next() * 0.3 }
        let c = [Self.clip("a", 0, 4), Self.clip("b", 3, 4)].crossed("b")
        #expect(
            c[0].fadeOutCurve == .cross && c[1].fadeInCurve == .cross && abs(c[0].fadeOut - 0.5) < 1e-9 && abs(c[1].fadeIn - 0.5) < 1e-9)
        let (s, st) = Self.song(c, ["a": x, "b": y])
        let o = Exporter.render(s, store: st, tail: 0)[0]
        let lv = stride(from: 9600, to: 150_000, by: 4800).map { i in o[i..<i + 4800].reduce(0) { $0 + $1 * $1 } }
        #expect(10 * log10(lv.max()! / lv.min()!) < 1.2, "\(lv)")
        // Moved apart again, the fades are short again. Two laid over each other earlier aren't touched.
        var apart = c
        apart[1].start = 5
        #expect(apart.crossed("b").allSatisfy { $0.fadeInCurve == nil && $0.fadeOutCurve == nil && $0.fadeOut < 0.02 })
        let old = [Self.clip("a", 0, 4), Self.clip("b", 3, 4), Self.clip("c", 9, 2)]
        #expect(old.crossed("c") == old)
    }
    @Test func backwardsIsTheMirrorAndCanBeCut() {
        let x = (0..<96000).map { Float($0) / 96000 }
        var c = Self.clip("a", 0, 4)
        let st = AudioStore()
        st.insert("a", [x])
        c.reverse()
        let y = st.flatten(c)[0]
        #expect(abs(y[0] - x[95999]) < 1e-6 && abs(y[95999] - x[0]) < 1e-6)
        let q = c.cutting(1, 1)
        let z = q.flatMap { st.flatten($0)[0] }
        #expect(z.count == y.count && stride(from: 0, to: z.count, by: 997).allSatisfy { abs(z[$0] - y[$0]) < 1e-3 })
        c.reverse()
        #expect(st.flatten(c)[0] == x && c.backwards == nil)
    }
    @Test func phrasesAreFoundAndNothingSungIsLost() {
        let gap = [Float](repeating: 0, count: 48000)
        let x = gap + AudioClipTests.sing([(60, 0.8)]) + gap + AudioClipTests.sing([(62, 0.5), (64, 0.5)]) + gap
        let st = AudioStore()
        let c = AudioClipTests.clip(x, stretch: .voice, st)
        let p = st.phrases(c)
        #expect(p.count == 2, "\(p)")
        let q = c.split(into: p)
        #expect(
            q.count == 2 && q[0].start / 2 < 1 && q[0].end / 2 > 1.8 && q[1].start / 2 < 2.8 && q[1].end / 2 > 3.8,
            "\(q.map { ($0.start, $0.end) })")
        #expect(abs(st.peak(c)! - 20 * log10(Double(x.map(abs).max()!))) < 0.01)
    }
}

@Suite struct ShortVoiceTests {
    /// An ad-lib of three seconds in a song of two minutes has a tone like any other voice.
    @Test func aShortVoiceInALongSongIsMeasured() {
        let voice = AudioClipTests.sing([(57, 1), (60, 1), (62, 1)])
        let long = [Float](repeating: 0, count: 48000 * 60) + voice + [Float](repeating: 0, count: 48000 * 60)
        let a = VoiceTone.spectrum(voice)
        let b = VoiceTone.spectrum(long)
        #expect(a != nil && b != nil)
        if let a, let b { #expect(zip(a, b).allSatisfy { $0 < -12 || abs($0 - $1) < 1.5 }, "\(a) \(b)") }
        #expect(VoiceTone.spectrum([Float](repeating: 0, count: 480_000)) == nil)
    }
}

@Suite struct PitchMeterTests {
    /// From the lowest string of a bass to a high whistle, within two cents, and nothing for noise or silence.
    @Test func readsEveryStringExactly() {
        for (m, rate) in [
            (23.0, 48000.0), (28, 44100), (40.12, 48000), (45, 48000), (55.4, 96000), (64, 48000), (69, 44100), (83.8, 48000),
        ] {
            let hz = Pitch.frequency(m)
            let x = (0..<Int(8192 * rate / 48000)).map { i -> Float in
                let p = 2 * .pi * hz * Double(i) / rate
                return Float(0.2 * sin(p) + 0.15 * sin(2 * p + 1) + 0.1 * sin(3 * p + 2) + 0.05 * sin(5 * p))
            }
            let r = PitchMeter.read(x, rate: rate)
            #expect(r.map { abs($0 - m) < 0.02 } == true, "\(m) at \(rate): \(r ?? -1)")
        }
        var n = Noise(9)
        #expect(PitchMeter.read((0..<8192).map { _ in n.next() * 0.3 }, rate: 48000) == nil)
        #expect(PitchMeter.read([Float](repeating: 0, count: 8192), rate: 48000) == nil)
    }
    @Test func theClickCanBeDivided() {
        let r = Renderer()
        r.publish(Compiler(store: AudioStore()).compile(TrackTakeTests.empty(), CompileOptions(scope: .song)))
        r.commands.push(Command(.metronome, 1))
        r.commands.push(Command(.clickSound, 1, 2))
        r.commands.push(Command(.play, 0))
        var l = [Float](repeating: 0, count: 96000)
        var q = l
        for i in stride(from: 0, to: 95744, by: 256) {
            l.withUnsafeMutableBufferPointer { a in
                q.withUnsafeMutableBufferPointer { b in r.render(a.baseAddress! + i, b.baseAddress! + i, 256) }
            }
        }
        // Four beats of half a second, each with a softer one in between.
        func top(_ i: Int) -> Float { l[i..<i + 2000].map(abs).max()! }
        for b in 0..<4 { #expect(top(b * 24000) > 0.1 && top(b * 24000 + 12000) > 0.04 && top(b * 24000 + 12000) < top(b * 24000) * 0.8) }
    }
}
