import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

/// What the feedback on someone's singing says, checked with a made-up voice whose notes are known.
@Suite struct VoiceTests {
    /// Notes of one beat at 120 bpm. `slide` starts each one lower, `late` moves them against the beat, `wave` adds vibrato.
    private func voice(_ tune: [Double], slide: Double = 0, late: Double = 0, wave: Double = 0, beats: Double = 1) -> [Float] {
        let per = 0.5 * beats * engineRate
        let n = Int(Double(tune.count) * per + engineRate)
        var ph = 0.0
        return (0..<n).map { i in
            let t = Double(i) / engineRate - late
            let k = Int((t / (0.5 * beats)).rounded(.down))
            let f = t - Double(k) * 0.5 * beats
            let long = 0.5 * beats - 0.08
            guard k >= 0, k < tune.count, f < long else { return 0 }
            let m = tune[k] - slide * max(0, 1 - f / 0.07) + wave * sin(2 * .pi * 5.5 * f)
            ph += 440 * pow(2, (m - 69) / 12) / engineRate * 2 * .pi
            return Float((sin(ph) + 0.5 * sin(2 * ph) + 0.3 * sin(3 * ph)) * 0.2 * min(1, f / 0.008) * min(1, (long - f) / 0.02))
        }
    }
    private func judge(_ x: [Float], within: ClosedRange<Double>? = nil, at: Double = 0) -> Singing {
        let st = AudioStore()
        st.insert("f", [x])
        var s = Song(name: "t", tempo: 120, key: Key(0, .major))
        s.lyrics = nil
        let c = AudioClip(
            name: "v", start: 0, length: Double(x.count) / engineRate * 2, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120,
            stretch: .voice)
        return Singing(c, at: at, song: s, store: st, within: within)
    }
    private let tune = [60.0, 62, 64, 65, 67, 65, 64, 62, 60, 64, 67, 64, 60, 62, 64, 60, 62, 64, 65, 67]
    @Test func slidesIntoANoteDontCountAsFlat() {
        let r = judge(voice(tune, slide: 1.5))
        #expect(r.onPitch > 0.95 && abs(r.lean) < 8, "\(r.onPitch) \(r.lean)")
        #expect(r.scooped > 0.8)
        #expect(judge(voice(tune)).scooped < 0.1)
        let flat = judge(voice(tune.map { $0 - 0.45 }))
        #expect(flat.onPitch < 0.1 && flat.lean < -38)
    }
    @Test func timingComesFromTheBeat() {
        for ms in [0.0, 45, -40] {
            let r = judge(voice(tune, late: 0.5 + ms / 1000))
            #expect(abs((r.timing?.late ?? 999) - ms) < 12 && r.timing!.tight > 0.8, "\(String(describing: r.timing)) for \(ms)")
        }
    }
    /// At 140.3 bpm the end of a take came out one sample past the last one there is, and listening to it took the app down.
    @Test func aTakeOfAnyLengthCanBeJudged() {
        let x = voice(Array(tune.prefix(4)))
        for (tempo, cut) in [140.3, 97.7, 120, 133.3].flatMap({ t in (0..<40).map { (t, $0 * 37) } }) {
            let st = AudioStore()
            st.insert("f", [Array(x.dropLast(cut))])
            let c = AudioClip(
                name: "v", start: 0, length: Double(x.count - cut) / engineRate * tempo / 60,
                takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: tempo, stretch: .voice)
            #expect(Singing(c, at: 0, song: Song(name: "t", tempo: tempo, key: Key(0, .major)), store: st).peak > -40)
        }
    }
    @Test func onlyWhatCanBeHeardIsJudged() {
        // The second half is out of tune, and cut away in the playlist.
        let x = voice(tune.enumerated().map { $0 < 10 ? $1 : $1 - 0.48 })
        #expect(judge(x).onPitch < 0.6)
        let r = judge(x, within: 8...18, at: 8)
        #expect(r.onPitch > 0.95 && r.notes.allSatisfy { $0.beat < 18 }, "\(r.onPitch)")
        #expect(!judge(x, within: 200...210, at: 8).heard)
    }
    @Test func vibratoIsHeard() {
        let v = judge(voice([60, 64, 62, 60, 65, 64, 62, 60], wave: 0.5, beats: 2)).vibrato
        #expect(v != nil && abs(v!.rate - 5.5) < 0.6 && v!.depth > 25, "\(String(describing: v))")
        #expect(judge(voice([60, 64, 62, 60, 65, 64], beats: 2)).vibrato == nil)
    }
    @Test func shortOctaveSlipsAreRepaired() {
        var m = [Float](repeating: 60, count: 600)
        for i in 200..<230 { m[i] = 48.2 }
        for i in 400..<412 { m[i] = 72 }
        #expect(VoiceAnalysis.steadied(m).allSatisfy { abs($0 - 60) < 0.5 })
        // A low part that was really sung stays low.
        for i in 200..<420 { m[i] = 48 }
        #expect(VoiceAnalysis.steadied(m)[300] == 48)
    }
    @Test func placesInTheSongStayInsideTheirBar() {
        let r = judge(voice(tune.map { $0 - 0.45 }), at: 3.9)
        #expect(!r.summary.joined().contains("beat 5") && !r.detail.contains(":5.0"))
    }
}
