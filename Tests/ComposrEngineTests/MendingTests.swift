import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

/// Someone taps along exactly in time while the microphone or the Mac stumbles. Afterwards every tap has to be back where it was.
@Suite struct MendingTests {
    let rate = engineRate, long = 40.0, lead = 1.25
    /// What the singer did, as clicks at whole seconds of the song. `heard` says at which host time a moment of the song was heard, `file` which frame of the microphone a host time fell on (nil: nothing arrived).
    private func take(heard: (Double) -> Double, frame: (Double) -> Double?, jitter: Double = 0) -> (
        x: [Float], input: [Mending.Stamp], song: [Mending.Stamp]
    ) {
        var g = SystemRandomNumberGenerator()
        func j() -> Double { jitter == 0 ? 0 : Double.random(in: -jitter...jitter, using: &g) }
        let end = heard(long) + 0.5
        var x = [Float](repeating: 0, count: Int((frame(end) ?? 0)) + 100)
        for k in 0..<Int(long) {
            if let f = frame(heard(Double(k))) {
                let i = Int(f)
                for n in 0..<200 where i + n < x.count { x[i + n] = Float(sin(Double(n) * 0.35)) * (1 - Float(n) / 200) }
            }
        }
        var input: [Mending.Stamp] = []
        for b in stride(from: 0.0, to: end, by: 1024 / rate) { if let f = frame(b) { input.append(.init(frame: f, at: b + j())) } }
        let song = stride(from: -0.5, to: long, by: 0.02).map { Mending.Stamp(frame: $0 * rate, at: heard($0)) }
        return (x, input, song)
    }
    /// How far each tap is from where it belongs, in milliseconds. Taps nobody could have recorded are left out.
    private func errors(_ x: [Float], skip: Set<Int> = []) -> [Double] {
        (0..<Int(long)).filter { !skip.contains($0) }.map { k in
            let c = Int((Double(k) + lead) * rate)
            let a = max(0, c - 14000)
            let b = min(x.count, c + 14000)
            guard a < b, let i = (a..<b).first(where: { abs(x[$0]) > 0.25 }) else { return 999 }
            return Double(i - c) / rate * 1000
        }
    }
    @Test func nothingWrongNothingChanged() {
        let t = take(heard: { $0 + lead }, frame: { $0 * rate }, jitter: 0.0008)
        let r = Mending.mend([t.x], input: t.input, song: t.song, lead: lead)
        #expect(r.channels[0] == t.x && r.lost == 0 && r.moved == 0)
    }
    @Test func aDropoutLeavesTheRestInTime() {
        for jitter in [0, 0.0015] {
            let t = take(heard: { $0 + lead }, frame: { h in h < 12.3 ? h * rate : h < 12.95 ? nil : (h - 0.65) * rate }, jitter: jitter)
            let broken = errors(t.x, skip: [11])
            let r = Mending.mend([t.x], input: t.input, song: t.song, lead: lead)
            let e = errors(r.channels[0], skip: [11])
            #expect(broken.map(abs).max()! > 200)
            #expect(e.map(abs).max()! < 5, "\(e)")
            #expect(abs(r.lost - 0.65) < 0.03, "\(r.lost)")
        }
    }
    @Test func severalSmallDropouts() {
        let gaps = [5.2, 9.4, 21.7, 30.1]
        let t = take(
            heard: { $0 + lead },
            frame: { h in
                let n = gaps.filter { h >= $0 + 0.06 }.count
                return gaps.contains { h >= $0 && h < $0 + 0.06 } ? nil : (h - Double(n) * 0.06) * rate
            }, jitter: 0.001)
        let e = errors(Mending.mend([t.x], input: t.input, song: t.song, lead: lead).channels[0], skip: [4])
        #expect(e.map(abs).max()! < 6, "\(e)")
    }
    @Test func theSongStandingStillDoesntShiftTheVoice() {
        let t = take(heard: { $0 + lead + ($0 > 15.5 ? 0.18 : 0) + ($0 > 28.5 ? 0.05 : 0) }, frame: { $0 * rate })
        let r = Mending.mend([t.x], input: t.input, song: t.song, lead: lead)
        let e = errors(r.channels[0])
        #expect(e.map(abs).max()! < 2, "\(e)")
        #expect(abs(r.moved - 0.23) < 0.01)
    }
    @Test func clocksThatDriftApart() {
        for ppm in [180e-6, -240e-6] {
            let t = take(heard: { $0 + lead }, frame: { $0 * rate * (1 + ppm) }, jitter: 0.0005)
            let r = Mending.mend([t.x], input: t.input, song: t.song, lead: lead)
            let e = errors(r.channels[0])
            #expect(e.map(abs).max()! < 1.2, "\(e)")
            #expect(errors(t.x).map(abs).max()! > 6)
        }
    }
    @Test func aBlockThatOnlyArrivesLateIsntAGap() {
        var t = take(heard: { $0 + lead }, frame: { $0 * rate })
        for i in [200, 201, 600, 900, 901, 902] { t.input[i].at += 0.02 }
        let r = Mending.mend([t.x], input: t.input, song: t.song, lead: lead)
        #expect(r.lost == 0)
        #expect(errors(r.channels[0]).map(abs).max()! < 2)
    }

    @Test func aBumpIsTakenOutAndTheVoiceStays() {
        // A sung A with a thump and a click on it.
        let n = 96_000
        func voice(_ i: Int) -> Float {
            let p = Double(i) / engineRate * 220 * 2 * .pi
            return Float((sin(p) + 0.5 * sin(2 * p) + 0.3 * sin(3 * p)) * 0.15)
        }
        let clean = (0..<n).map(voice)
        var bad = clean
        for i in 0..<9600 { bad[48_000 + i] += Float(sin(Double(i) / engineRate * 62 * 2 * .pi) * 0.6 * exp(-Double(i) / 2600)) }
        for i in 0..<40 { bad[50_000 + i] += (i % 2 == 0 ? 1 : -1) * 0.5 }
        var y = bad
        Repair.mend(&y, 47_500, 58_500)
        func off(_ x: [Float]) -> Float {
            (47_500..<58_500).reduce(Float(0)) { $0 + (x[$1] - clean[$1]) * (x[$1] - clean[$1]) }
        }
        #expect(10 * log10(off(y) / off(bad)) < -12, "\(10 * log10(off(y) / off(bad))) dB")
        // The voice is as loud as before, and outside the spot not a sample changed.
        func rms(_ x: [Float]) -> Float { (x[49_000..<57_000].reduce(0) { $0 + $1 * $1 } / 8000).squareRoot() }
        #expect(abs(20 * log10(rms(y) / rms(clean))) < 1.5, "\(20 * log10(rms(y) / rms(clean)))")
        #expect(Array(y[..<47_500]) == Array(bad[..<47_500]) && Array(y[58_500...]) == Array(bad[58_500...]))
    }
}
