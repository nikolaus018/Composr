import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

/// Everything that can be set on a recording and every note effect has to change what's heard.
@Suite struct RecordingKnobTests {
    /// Sung a little flat, with a wavering pitch, breaths, an S, a click and some room and hiss.
    static let voice: [Float] = {
        var g = Noise(99)
        var ph = 0.0
        var x = [Float](repeating: 0, count: Int(engineRate * 6))
        for i in x.indices {
            let t = Double(i) / engineRate
            let w = t.truncatingRemainder(dividingBy: 1.5)
            let midi = [57.3, 59.6, 61.2, 56.7][Int(t / 1.5)] + 0.35 * sin(2 * .pi * 5.5 * t)
            ph += 440 * pow(2, (midi - 69) / 12) / engineRate
            let on = w < 1 ? min(1, w * 30) * min(1, (1 - w) * 20) : 0
            var v = 0.0
            for h in 1...14 { v += sin(2 * .pi * ph * Double(h)) / Double(h) * (h == 5 || h == 6 ? 1.8 : 1) }
            let n = Double(g.next())
            v = v * 0.16 * on * (Int(t / 1.5) == 2 ? 0.4 : 1)
            if w > 1.05, w < 1.15 { v += n * 0.35 }
            if w > 1.25, w < 1.45 { v += n * 0.03 }
            if abs(t - 2.2) < 0.0004 { v += 0.7 }
            x[i] = Float(v + n * 0.002)
        }
        let d = Int(engineRate * 0.09)
        for i in d..<x.count { x[i] += x[i - d] * 0.35 }
        return x
    }()
    static func sung(_ f: (inout AudioClip) -> Void) -> [[Float]] {
        var s = Song(name: "r", tempo: 120, key: Key(9, .minor))
        s.tracked = true
        s.files = [AudioFile(id: "f", name: "f", seconds: 6, channels: 1)]
        s.tracks = [Track(id: "v", name: "V", kind: .audio), Track(id: Song.masterID, name: "Master", kind: .master)]
        s.harmony = [ChordEvent(beat: 0, chord: Chord.parse("Dm")!), ChordEvent(beat: 6, chord: Chord.parse("E")!)]
        var c = AudioClip(name: "a", start: 0, length: 12, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120, stretch: .voice)
        f(&c)
        let st = AudioStore()
        st.insert("f", [voice])
        s.newRecording(c, on: "v", at: 0, name: "a")
        return Exporter.render(s, store: st, tail: 0)
    }
    @Test func everythingOnARecordingIsHeard() async {
        func tuned(_ c: inout AudioClip) {
            c.tuning.on = true
            c.tuning.strength = 1
            c.tuning.glide = 40
        }
        let two = Harmonies([HarmonyVoice(steps: 2, level: -3, pan: 0.5)])
        /// What's changed, against what.
        let all: [(String, (inout AudioClip) -> Void, (inout AudioClip) -> Void)] = [
            ("gain", { _ in }, { $0.gain = -6 }), ("fade in", { _ in }, { $0.fadeIn = 1 }), ("fade out", { _ in }, { $0.fadeOut = 1 }),
            (
                "fade shape", { $0.fadeOut = 2 },
                {
                    $0.fadeOut = 2
                    $0.fadeOutCurve = .cross
                }
            ), ("backwards", { _ in }, { $0.backwards = true }),
            ("noise reduction", { _ in }, { $0.denoise = 0.8 }), ("room", { _ in }, { $0.repair = VoiceRepair(room: 0.8) }),
            // Breaths and pops need a lifelike voice: VoiceToolTests.
            ("S sounds", { _ in }, { $0.repair = VoiceRepair(sibilance: 1) }), ("tuning", { _ in }, tuned),
            (
                "strength", tuned,
                {
                    tuned(&$0)
                    $0.tuning.strength = 0.4
                }
            ),
            (
                "retune", tuned,
                {
                    tuned(&$0)
                    $0.tuning.glide = 200
                }
            ),
            (
                "vibrato", tuned,
                {
                    tuned(&$0)
                    $0.tuning.vibrato = 0
                }
            ),
            (
                "transpose", tuned,
                {
                    tuned(&$0)
                    $0.tuning.transpose = 3
                }
            ),
            (
                "formant", tuned,
                {
                    tuned(&$0)
                    $0.tuning.formant = 3
                }
            ),
            (
                "chords", tuned,
                {
                    tuned(&$0)
                    $0.tuning.target = .chords
                }
            ),
            (
                "chromatic", tuned,
                {
                    tuned(&$0)
                    $0.tuning.target = .chromatic
                }
            ), ("harmonies", { _ in }, { $0.harmonies = two }),
            ("harmony steps", { $0.harmonies = two }, { $0.harmonies = Harmonies([HarmonyVoice(steps: -3, level: -3, pan: 0.5)]) }),
            ("harmony level", { $0.harmonies = two }, { $0.harmonies = Harmonies([HarmonyVoice(steps: 2, level: -12, pan: 0.5)]) }),
            ("harmony pan", { $0.harmonies = two }, { $0.harmonies = Harmonies([HarmonyVoice(steps: 2, level: -3, pan: -0.5)]) }),
            (
                "harmony formant", { $0.harmonies = two },
                { $0.harmonies = Harmonies([HarmonyVoice(steps: 2, level: -3, pan: 0.5, formant: 4)]) }
            ),
            (
                "harmony chords", { $0.harmonies = two },
                {
                    var h = two
                    h.chords = true
                    $0.harmonies = h
                }
            ),
            ("tempo", { _ in }, { $0.madeAt(100) }), ("level edit", { _ in }, { $0.levels = [LevelEdit(from: 0.2, to: 0.8, gain: -12)] }),
        ]
        for (n, a, b) in all {
            let d = KnobTests.change(Self.sung(a), Self.sung(b))
            #expect(d > -35, "\(n): \(Int(d)) dB")
        }
    }
    @Test func everyNoteEffectSettingIsHeard() {
        func play(_ e: [NoteEffect]) -> [[Float]] {
            var s = Song(name: "n", tempo: 120, key: Key(0, .minor))
            var t = Track(id: "t", name: "t", kind: .instrument, sound: Sound(preset: "Grand Piano"))
            t.noteEffects = e
            s.tracks = [t, Track(id: Song.masterID, name: "Master", kind: .master)]
            let r = Rhythm(
                id: "r", name: "r", length: 8,
                hits: [Hit(0, velocity: 0.3, length: 2), Hit(2, velocity: 0.9, length: 2), Hit(4, velocity: 0.6, length: 3)])
            s.rhythms = [r]
            s.sections = [Section(id: "a", name: "a", bars: 2)]
            s.sections[0].parts["t"] = Part(lanes: [
                Lane(
                    steps: [NoteStep([61, 64, 68]), NoteStep([60]), NoteStep([63, 66])], rhythm: "r", articulation: Articulation(.played),
                    follow: .off)
            ])
            s.arrangement = [SectionUse(section: "a")]
            return Exporter.render(s, store: AudioStore(), tail: 0.5)
        }
        for k in NoteEffect.Kind.allCases {
            for s in k.specs {
                let ends = DetailKnobTests.ends(s).map { v in
                    play([NoteEffect(k, k.defaults.merging([s.id: s.kind == .integer ? v.rounded() : v]) { $1 })])
                }
                var best = -200.0
                for i in ends.indices { for j in ends.indices where j > i { best = max(best, KnobTests.change(ends[i], ends[j])) } }
                #expect(best > -35, "\(k.title) · \(s.name): \(Int(best)) dB")
            }
        }
    }
}
