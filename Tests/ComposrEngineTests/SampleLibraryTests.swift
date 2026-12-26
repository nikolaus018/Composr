import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

@Suite struct SampleLibraryTests {
    private func u32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 255), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)] }
    private func file(_ name: String, _ b: [UInt8]) throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("composr-\(newID())")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let u = d.appendingPathComponent(name)
        try Data(b).write(to: u)
        return u
    }
    @Test func readsAppleLoopTags() throws {
        var tag: [UInt8] = [0x29, 0x81, 0x92, 0x73, 0xb5, 0xbf, 0x4a, 0xef, 0xb7, 0x8d, 0x62, 0xd1, 0xef, 0x90, 0xbb, 0x2c, 0, 0, 0, 4]
        for w in ["category", "Guitars", "key signature", "B", "beat count", "16", "key type", "minor"] { tag += Array(w.utf8) + [0] }
        let rate = (44100.0).bitPattern
        let desc = (0..<8).map { UInt8(rate >> (56 - $0 * 8) & 255) } + Array("aac ".utf8) + u32(0) + u32(0) + u32(1024) + u32(2) + u32(0)
        let pakt = u32(0) + u32(0) + u32(0) + u32(441_000) + u32(0) + u32(0)
        func chunk(_ t: String, _ b: [UInt8]) -> [UInt8] { Array(t.utf8) + u32(0) + u32(b.count) + b }
        let t = SampleTags.read(
            try file(
                "a.caf",
                Array("caff".utf8) + [0, 1, 0, 0] + chunk("desc", desc) + chunk("pakt", pakt) + chunk("uuid", tag)
                    + chunk("data", [0, 0, 0, 0])))
        #expect(t.beats == 16 && t.seconds == 10 && t.bpm == 96 && t.tonic == 11 && t.minor == true && t.family == "Guitars" && t.isLoop)
        // Damaged and foreign files say nothing, and never crash.
        for b in [
            [], Array("caff".utf8), Array("caff".utf8) + [UInt8](repeating: 255, count: 400),
            Array("RIFF".utf8) + [255, 255, 255, 255] + Array("WAVEfmt ".utf8) + [255, 255, 255, 255, 1],
        ] as [[UInt8]] { #expect(!SampleTags.read(try file("b.wav", b)).isLoop) }
    }
    @Test func damagedSizesDontOverflow() throws {
        // A header that promises more sound than there are numbers for.
        let rate = (44100.0).bitPattern
        let desc = (0..<8).map { UInt8(rate >> (56 - $0 * 8) & 255) } + Array("lpcm".utf8) + u32(0) + u32(1) + [255, 255, 255, 255]
        let b =
            Array("caff".utf8) + [0, 1, 0, 0] + Array("desc".utf8) + u32(0) + u32(32) + desc + [0, 0, 0, 0, 0, 0, 0, 0] + Array("data".utf8)
            + [127, 255, 255, 255, 255, 255, 255, 255]
        #expect(SampleTags.read(try file("big.caf", b)).seconds == 0)
    }
    @Test func readsNames() throws {
        func t(_ n: String, _ s: Double) throws -> SampleTags {
            let u = try file(n + ".wav", [])
            try AudioFiles.write([[Float](repeating: 0.1, count: Int(s * engineRate))], to: u)
            return SampleTags.read(u)
        }
        let a = try t("sad_guitar_120bpm_F#min", 8)
        #expect(a.beats == 16 && a.tonic == 6 && a.minor == true)
        #expect(try !t("Kick 808", 0.5).isLoop && !t("vocal 120bpm", 7.3).isLoop)
        #expect(try t("Bass Am 90 bpm", 60.0 / 90 * 8).beats == 8)
    }
    @Test func loopsJoinTheSong() {
        var t = SampleTags()
        t.seconds = 60.0 / 70 * 16
        t.beats = 16
        t.tonic = 9
        t.minor = true
        let f = LoopFit(t, tempo: 140, key: Key(0, .minor))
        #expect(f.beats == 32 && abs(f.speed - 1) < 1e-9 && f.semitones == 3)
        #expect(LoopFit(t, tempo: 72, key: Key(0, .major)).semitones == 0)
        #expect(LoopFit(t, tempo: 70, key: Key(4, .minor)).semitones == -5)
        t.family = "Drums"
        #expect(LoopFit(t, tempo: 140, key: Key(0, .minor)).semitones == 0)
    }
    @Test func foldersBecomeKits() throws {
        let u = try file("Kick_1_Trap Heat.wav", [])
        let d = u.deletingLastPathComponent()
        for n in ["Snare 1", "Snare 2", "Clap", "Hi-Hat Open", "Hi-Hat 1", "Kick 3 Sub", "Tom Low", "PercFX 1", "Crash"] {
            try Data().write(to: d.appendingPathComponent(n + ".wav"))
        }
        let k = SampleKit(d)!
        #expect(Set(k.pads.keys) == [36, 38, 40, 39, 46, 42, 41, 63, 49] && k.subs.count == 1)
        #expect(SampleKit(FileManager.default.temporaryDirectory.appendingPathComponent("nothing-here")) == nil)
    }
    @Test func findsTheNoteOfAnEight0Eight() {
        for (hz, n) in [(41.2, 28.0), (32.7, 24.0), (261.6, 60.0)] {
            let x = (0..<72000).map { i -> Float in
                let t = Double(i) / engineRate
                return Float(sin(2 * .pi * (hz * t + hz * 0.02 * (1 - exp(-t / 0.02)))) * exp(-t / 0.9))
            }
            #expect(abs((VoiceAnalysis.root(x) ?? 0) - n) < 0.15, "\(hz)")
        }
        #expect(VoiceAnalysis.root((0..<48000).map { _ in Float.random(in: -1...1) }) == nil)
    }
    @Test func hearsChordsInALoop() {
        // Played by the app's own instruments, so what's right is known.
        for sound in ["Clean Electric", "Grand Piano", "Suitcase EP"] {
            var s = Song(name: "x", tempo: 120)
            let want = [[48, 55, 60, 63], [44, 51, 60, 63], [41, 53, 56, 60], [43, 55, 59, 62]]
            let r = Rhythm(name: "r", length: 16, hits: (0..<16).map { Hit(Double($0), velocity: 0.7, length: 1.5) })
            s.rhythms = [r]
            s.tracks = [
                Track(id: "t", name: "t", kind: .instrument, sound: Sound(preset: sound)),
                Track(id: Song.masterID, name: "M", kind: .master),
            ]
            var x = Section(name: "a", bars: 4)
            x.parts["t"] = Part(lanes: [
                Lane(
                    steps: (0..<16).map { NoteStep([want[$0 / 4][$0 % 4]]) }, rhythm: r.id, articulation: Articulation(.played),
                    follow: .off)
            ])
            s.sections = [x]
            s.arrangement = [SectionUse(section: x.id)]
            // A soft third may go unheard. The root may not, and neither may a wrong quality be made up.
            let got = VoiceAnalysis.chords(Exporter.render(s, store: AudioStore(), tail: 0), barSeconds: 2, bars: 4, key: Key(0, .minor))
            #expect(
                zip(got, [(0, "m"), (8, ""), (5, "m"), (7, "")]).allSatisfy { g, w in g?.root == w.0 && [w.1, "5"].contains(g?.suffix) },
                "\(sound): \(got.map { $0?.symbol() ?? "?" })")
        }
        // Guitars leave the third out.
        let power = (0..<4).flatMap { b in
            (0..<48000).map { i -> Float in
                let r = [98.0, 116.54, 130.81, 87.31][b]
                let t = Double(i) / engineRate
                return Float(
                    [(r, 1.0), (r * 1.5, 0.6), (r * 2, 0.8), (r * 3, 0.2)].reduce(0) { $0 + sin(2 * .pi * $1.0 * t) * $1.1 } * 0.2 * exp(-t)
                )
            }
        }
        #expect(
            VoiceAnalysis.chords([power], barSeconds: 1, bars: 4, key: Key(0, .minor)).map { $0?.symbol(flats: true) ?? "?" } == [
                "G5", "Bb5", "C5", "F5",
            ])
        #expect(VoiceAnalysis.chords([(0..<96000).map { _ in Float.random(in: -0.3...0.3) }], barSeconds: 2, bars: 1) == [nil])
    }
    /// Moving a loop in pitch used to follow one voice, which tears chords apart.
    @Test func chordsSurviveTransposing() {
        let hz = [220.0, 277.18, 329.63]
        let x = (0..<96000).map { i in Float(hz.map { sin(2 * .pi * $0 * Double(i) / engineRate) }.reduce(0, +) / 4) }
        let st = AudioStore()
        st.insert("f", [x])
        var c = AudioClip(name: "c", start: 0, length: 4, takes: [Take(name: "t", file: "f", offset: 0)], tempo: 120, stretch: .instrument)
        c.tuning.transpose = -3
        let d = st.ready(AudioStore.Job(clip: c, tempo: 120, feel: nil, chords: [], key: Key(0, .major), startInSection: 0), wait: true)!
        let y = (24000..<72000).map { Double(d.l[$0]) }
        func power(_ f: Double) -> Double {
            var a = 0.0
            var b = 0.0
            for (i, v) in y.enumerated() {
                let p = 2 * .pi * f * Double(i) / engineRate
                a += v * cos(p)
                b += v * sin(p)
            }
            return (a * a + b * b).squareRoot() / Double(y.count)
        }
        // E moved down lands on the C# that was there, so that one is meant to stay.
        for f in hz {
            let moved = power(f * pow(2, -3.0 / 12))
            #expect(moved > 0.05 && (abs(f - 277.18) < 0.01 || power(f) < moved * 0.25), "\(f) \(moved)")
        }
    }
    @Test func heldNotesRingOn() {
        for n in [45, 50, 60] {
            let x = Exporter.render(solo("Suitcase EP", n, 3), store: AudioStore(), tail: 0)[0]
            func e(_ s: Double) -> Float {
                let a = Int(s * engineRate)
                return x[a..<a + 9600].map(abs).max()!
            }
            #expect(e(2.4) > e(0.3) * 0.01, "\(n)")
        }
    }
    /// This once kept every core busy for as long as a song with tuned vocals was open.
    @Test func aTunedVoiceIsWorkedOutOnce() async throws {
        let st = AudioStore()
        st.insert("f", [(0..<96000).map { Float(sin(Double($0) * 0.03)) * 0.3 }])
        var t = Take(name: "Take 1", file: "f", offset: 0.1)
        t.gain = -2.9
        var c = AudioClip(name: "v", start: 0, length: 3, takes: [t], tempo: 120, stretch: .voice)
        c.tuning.on = true
        let j = AudioStore.Job(clip: c, tempo: 120, feel: nil, chords: [], key: Key(4, .minor), startInSection: 0)
        for _ in 0..<60 { _ = st.ready(j, wait: true) }
        #expect(st.renders == 1)
        // The same the way the app does it: every finished one asks again.
        let live = AudioStore()
        live.insert("f", st.channels("f")!)
        live.onReady = { [unowned live] in _ = live.ready(j, wait: false) }
        _ = live.ready(j, wait: false)
        try await Task.sleep(for: .milliseconds(800))
        #expect(live.renders == 1)
    }
    @Test func findsWhereSomeoneSings() {
        func x(_ a: Double, _ b: Double, _ g: Float) -> [Float] {
            (0..<480_000).map { i in
                let t = Double(i) / engineRate
                return Float.random(in: -0.0003...0.0003) + (t >= a && t < b ? g * Float(sin(t * 1400)) : 0)
            }
        }
        for g in [Float(0.03), 0.5] {
            let r = VoiceAnalysis.voiced(x(4, 7, g))!
            #expect(abs(r.lowerBound - 3.88) < 0.06 && abs(r.upperBound - 7.3) < 0.06)
        }
        #expect(VoiceAnalysis.voiced(x(0, 0, 0)) == nil)
        #expect(VoiceAnalysis.voiced(x(1, 9, 0.2), from: 2)!.lowerBound == 2)
    }
    @Test func lengthShortensRecordings() {
        func late(_ p: String) -> Float { Exporter.render(solo(p, 36, 3), store: AudioStore(), tail: 0)[0][96000..<105600].map(abs).max()! }
        #expect(late("Muted Bass") < late("Finger Bass") * 0.1)
    }
    private func solo(_ p: String, _ n: Int, _ beats: Double) -> Song {
        var s = Song(name: "x", tempo: 60)
        let r = Rhythm(name: "r", length: 4, hits: [Hit(0, velocity: 0.7, length: beats)])
        s.rhythms = [r]
        s.tracks = [
            Track(id: "t", name: "t", kind: .instrument, sound: Sound(preset: p)), Track(id: Song.masterID, name: "M", kind: .master),
        ]
        var x = Section(name: "a", bars: 1)
        x.parts["t"] = Part(lanes: [Lane(steps: [NoteStep([n])], rhythm: r.id, articulation: Articulation(.played), follow: .off)])
        s.sections = [x]
        s.arrangement = [SectionUse(section: x.id)]
        return s
    }
    @Test func threeDrumsAreAKit() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("kit-\(newID())")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: d) }
        for n in ["Kick", "Snare"] { try Data([1]).write(to: d.appendingPathComponent(n + ".wav")) }
        #expect(SampleKit(d) == nil)
        try Data([1]).write(to: d.appendingPathComponent("Closed Hat.flac"))
        #expect(SampleKit(d)?.pads.keys.sorted() == [36, 38, 42])
        // And a file that isn't sound says so in words.
        do {
            _ = try AudioFiles.read(d.appendingPathComponent("Kick.wav"))
            Issue.record("read it")
        } catch { #expect(error.localizedDescription.contains("damaged"), "\(error.localizedDescription)") }
    }
}
