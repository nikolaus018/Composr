import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

@Suite struct DenoiseTests {
    private func rms(_ x: ArraySlice<Float>) -> Double {
        20 * log10((x.reduce(0.0) { $0 + Double($1 * $1) } / Double(x.count)).squareRoot() + 1e-9)
    }
    /// A tone that comes and goes over steady hiss, like someone singing into a cheap microphone.
    private func noisy(_ hiss: Float) -> [Float] {
        var g = SystemRandomNumberGenerator()
        return (0..<48000 * 6).map { i in
            let on = (i / 48000) % 2 == 1
            return (on ? sin(Float(i) * 220 * 2 * .pi / 48000) * 0.3 : 0) + (hiss > 0 ? Float.random(in: -hiss...hiss, using: &g) : 0)
        }
    }
    @Test func hissGoesAndTheVoiceStays() {
        let x = noisy(0.02)
        let y = Denoiser.clean([x], 0.8)[0]
        #expect(y.count == x.count)
        let quiet = 100_000..<140_000
        let loud = 60_000..<90_000
        #expect(rms(x[quiet]) - rms(y[quiet]) > 15, "\(rms(x[quiet])) \(rms(y[quiet]))")
        #expect(abs(rms(x[loud]) - rms(y[loud])) < 0.6, "\(rms(x[loud])) \(rms(y[loud]))")
        #expect(Denoiser.clean([x], 0)[0] == x)
    }
    @Test func aCleanRecordingIsLeftAlone() {
        let x = noisy(0)
        let y = Denoiser.clean([x], 1)[0]
        let e = zip(x[52000..<90000], y[52000..<90000]).map { abs($0 - $1) }.max()!
        #expect(e < 0.02, "\(e)")
    }
}
@Suite struct VoicesTests {
    private func clip() -> AudioClip {
        var c = AudioClip(
            name: "v", start: 0, length: 16,
            takes: [Take(id: "a", name: "Take 1", file: "a", offset: 0), Take(id: "b", name: "Take 2", file: "b", offset: 0)], tempo: 120,
            stretch: .voice)
        c.comp = [CompSpan(start: 0, take: "a"), CompSpan(start: 8, take: "b")]
        return c
    }
    private func store() -> AudioStore {
        let s = AudioStore()
        s.insert("a", [[Float](repeating: 0.25, count: 48000 * 8)])
        s.insert("b", [[Float](repeating: 0.5, count: 48000 * 8)])
        return s
    }
    @Test func takesCanBeHeardTogetherOrNotAtAll() {
        let s = store()
        var c = clip()
        func at(_ sec: Double) -> Float { s.flatten(c)[0][Int(sec * 48000)] }
        #expect(at(2) == 0.25 && at(6) == 0.5 && c.voices.count == 1 && c.heard("a") == .part)
        c.hear("a", true)
        #expect(at(2) == 0.25 && at(6) == 0.75 && c.voices.count == 2 && c.heard("a") == .all)
        c.hear("b", false)
        #expect(at(6) == 0.25 && c.heard("b") == .none)
        c.hear("a", false)
        #expect(at(2) == 0 && c.voices.isEmpty)
        // Picking a silent take makes it sound again.
        c.choose(take: "a", from: 0, to: 4)
        #expect(at(1) == 0.25)
    }
    @Test func onlyWhatWasSungSounds() {
        let s = store()
        var c = clip()
        c.takes[0].sung = Take.Stretch(1, 2)
        c.hear("a", true)
        c.comp = [CompSpan(start: 0, take: "b")]
        let y = s.flatten(c)[0]
        #expect(y[24000] == 0.5 && y[72000] == 0.75 && y[120000] == 0.5)
        // Moved later, it stays the same piece of singing.
        c.nudge("a", by: 0.5)
        #expect(c.reach(of: c.takes[0]) == 3...5)
    }
    /// Tuned one by one: two tones at once would have no pitch to find.
    @Test func eachVoiceIsTunedOnItsOwn() {
        let s = AudioStore()
        func tone(_ m: Double) -> [Float] {
            let f = Pitch.frequency(m)
            return (0..<48000 * 4).map { Float(sin(Double($0) * f * 2 * .pi / 48000) * 0.3) }
        }
        s.insert("a", [tone(60.35)])
        s.insert("b", [tone(67.35)])
        var c = clip()
        c.length = 8
        c.comp = [CompSpan(start: 0, take: "a")]
        c.hear("b", true)
        c.tuning.on = true
        c.tuning.strength = 1
        c.tuning.glide = 0
        c.tuning.target = .chromatic
        #expect(abs(Double(s.pitch(c, voice: 0).at(2)) - 60.35) < 0.1 && abs(Double(s.pitch(c, voice: 1).at(2)) - 67.35) < 0.1)
        let d = s.ready(AudioStore.Job(clip: c, tempo: 120, feel: nil, chords: [], key: Key(0, .major), startInSection: 0), wait: true)!
        func level(_ m: Double) -> Double {
            let f = Pitch.frequency(m)
            var a = 0.0
            var b = 0.0
            for i in 48000..<96000 {
                let p = Double(i) * f * 2 * .pi / 48000
                a += Double(d.l[i]) * cos(p)
                b += Double(d.l[i]) * sin(p)
            }
            return (a * a + b * b).squareRoot() / 24000
        }
        #expect(level(60) > 0.2 && level(67) > 0.2, "\(level(60)) \(level(67))")
    }
    /// A note pinned in one take doesn't bend the next take sung over it.
    @Test func pinsBelongToTheirTake() {
        var c = clip()
        c.tuning.edits = [PitchEdit(time: 1, pitch: 60, take: "a"), PitchEdit(time: 5, pitch: 62, take: "a")]
        #expect(c.pins(in: c.voices[0]).map(\.time) == [1])
        c.choose(take: "b", from: 0, to: 16)
        #expect(c.pins(in: c.voices[0]).isEmpty)
    }
}
