import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

/// What the real chats of 29 December showed: judgements that have to hold, and a voice that has to be heard.
struct MicCheckTests {
    /// Syllables with pauses, in a room as noisy as `noise`, with `low` more bass.
    private func voice(_ level: Float, noise: Float = 0.0001, low: Float = 1, seconds: Int = 4) -> [Float] {
        var r = SystemRandomNumberGenerator()
        return (0..<48000 * seconds).map { i in
            let t = Double(i) / 48000
            let on = t.truncatingRemainder(dividingBy: 1) < 0.6
            var v: Float = 0
            if on { for k in 1...30 { v += Float(sin(t * 130 * Double(k) * 2 * .pi)) / Float(k) * (k < 3 ? low : 1) } }
            return v * level + Float.random(in: -noise...noise, using: &r)
        }
    }
    @Test func saysWhichWayToMove() {
        #expect(MicCheck([Float](repeating: 0, count: 96000)) == nil)
        #expect(MicCheck(voice(0.8))?.hint == .loud || MicCheck(voice(0.8))!.peak > -0.3)
        #expect(MicCheck(voice(0.008))?.hint == .quiet)
        #expect(MicCheck(voice(0.1, noise: 0.03))?.hint == .noisy)
        #expect(MicCheck(voice(0.03, low: 9))?.hint == .boom)
        #expect(MicCheck(voice(0.1))?.hint == .good, "\(String(describing: MicCheck(voice(0.1))))")
    }
    /// Without a pause there's no telling what's noise.
    @Test func softSyllablesArentNoise() throws {
        let x = (0..<48000 * 4).map { i -> Float in
            let t = Double(i) / 48000
            return Float(sin(t * 150 * 2 * .pi) + sin(t * 900 * 2 * .pi) * 0.5) * Float(0.06 + 0.055 * sin(t * 9))
        }
        let m = try #require(MicCheck(x))
        #expect(m.noise == nil && m.hint != .noisy)
        #expect(try #require(MicCheck(voice(0.1))?.noise) > 35)
    }
    @Test func comparesWithThePlaceBefore() throws {
        let far = try #require(MicCheck(voice(0.05)))
        let near = try #require(MicCheck(voice(0.1, low: 3)))
        let w = try #require(near.against(far))
        #expect(w.contains("louder") && w.contains("more low end"), "\(w)")
        #expect(far.against(far) == nil)
    }
    /// While somebody records, everything but the voice and the guide is turned down, and exports know nothing of it.
    @Test func theBeatStepsBackWhileRecording() throws {
        var s = Song(name: "x", tempo: 120)
        s.tracks = [
            Track(id: "a", name: "Beat", kind: .audio, volume: 0), Track(id: "v", name: "Voice", kind: .audio, volume: 0),
            Track(id: Song.masterID, name: "m", kind: .master),
        ]
        var sec = Section(id: "s", name: "s", bars: 2)
        for t in ["a", "v"] {
            var q = Part()
            q.clips = [AudioClip(name: t, start: 0, length: 8, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120)]
            sec.parts[t] = q
        }
        s.sections = [sec]
        s.arrangement = [SectionUse(section: "s")]
        let st = AudioStore()
        st.insert("f", [(0..<48000 * 4).map { Float(sin(Double($0) * 0.05) * 0.2) }])
        var o = CompileOptions(wait: true)
        o.beat = 0.5
        o.singing = ["v"]
        let p = Compiler(store: st).compile(s, o)
        #expect(p.tracks.first { $0.id == "a" }?.lower == 0.5)
        #expect(p.tracks.first { $0.id == "v" }?.lower == 1 && p.tracks.last?.lower == 1)
        #expect(Compiler(store: st).compile(s, CompileOptions(wait: true)).tracks.allSatisfy { $0.lower == 1 })
    }
    /// Echo sent before the fader steps back with its beat. It once stayed as loud as ever.
    @Test func whatIsSentBeforeTheFaderStepsBackToo() {
        var s = Song(name: "x", tempo: 120)
        s.tracks = [
            Track(id: "a", name: "Beat", kind: .audio, volume: -60), Track(id: "b", name: "Bus", kind: .bus, volume: 0),
            Track(id: Song.masterID, name: "m", kind: .master),
        ]
        s.tracks[0].sends = ["b": 0]
        s.tracks[0].preSends = ["b"]
        var sec = Section(id: "s", name: "s", bars: 2)
        var q = Part()
        q.clips = [AudioClip(name: "a", start: 0, length: 8, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120)]
        sec.parts["a"] = q
        s.sections = [sec]
        s.arrangement = [SectionUse(section: "s")]
        let st = AudioStore()
        st.insert("f", [(0..<48000 * 4).map { Float(sin(Double($0) * 0.05) * 0.2) }])
        func loud(_ beat: Float) -> Float {
            var o = CompileOptions(wait: true)
            o.beat = beat
            o.singing = ["v"]
            let r = Renderer()
            r.publish(Compiler(store: st).compile(s, o))
            r.commands.push(Command(.play, 0))
            var l = [Float](repeating: 0, count: 96000)
            var x = l
            l.withUnsafeMutableBufferPointer { a in
                x.withUnsafeMutableBufferPointer { b in
                    for k in stride(from: 0, to: 96000 - 512, by: 512) { r.render(a.baseAddress! + k, b.baseAddress! + k, 512) }
                }
            }
            return l[48000..<90000].map(abs).max()!
        }
        let full = loud(1)
        #expect(full > 0.05 && abs(loud(0.5) / full - 0.5) < 0.02, "\(full) \(loud(0.5))")
    }
    /// A number that chance could make isn't a reason to move somebody's verse.
    @Test func timingIsOnlySaidWhenItsSure() {
        func sing(_ at: (Int) -> Double) -> Singing {
            let st = AudioStore()
            var x = [Float](repeating: 0, count: 48000 * 24)
            for k in 0..<44 {
                let a = Int((at(k) + 0.2) * 48000)
                for i in 0..<9000 where a + i < x.count {
                    let e = Float(min(1, Double(i) / 200) * exp(-Double(i) / 4000))
                    x[a + i] += Float(sin(Double(i) / 48000 * 220 * 2 * .pi)) * e * 0.4
                }
            }
            st.insert("f", [x])
            let c = AudioClip(
                name: "v", start: 0, length: 46, takes: [Take(name: "Take 1", file: "f", offset: 0.2)], tempo: 120, stretch: .voice)
            return Singing(c, at: 0, song: Song(name: "x", tempo: 120), store: st)
        }
        let early = sing { Double($0) * 0.5 - 0.05 + 0.5 }
        #expect(early.timed && early.detail.contains("move a take only when they say"))
        var g = 1.0
        let loose = sing { k in
            g = (g * 16807).truncatingRemainder(dividingBy: 2_147_483_647)
            return Double(k) * 0.5 + g / 2_147_483_647 * 0.25 + 0.2
        }
        #expect(!loose.timed && loose.detail.contains("no reason to move the take"), "\(String(describing: loose.timing))")
    }
}
