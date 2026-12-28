import Accelerate
import ComposrCore
import Foundation

extension Tuner {
    /// A voice on its own, corrected to a key: for measuring.
    public static func corrected(_ x: [[Float]], tuning: PitchCorrection, key: Key) -> [[Float]] {
        let tr = VoiceAnalysis.track(x[0])
        let c = curve(tr, tuning: tuning, key: key, chords: [], beat: { $0 })
        let secs = Double(x[0].count) / engineRate
        return Stretcher.corrected(
            x, track: tr, map: TimeMap(out: [0, secs], src: [0, secs]), length: x[0].count,
            shift: { at(c, $0) }, formant: { _ in tuning.formant })
    }
    /// The correction at a moment, evenly between two frames.
    static func at(_ c: [Float], _ s: Double, or: Double = 0) -> Double {
        let f = s * engineRate / Double(PitchTrack.hop)
        let i = Int(f.rounded(.down))
        guard i >= 0, i < c.count else { return or }
        let a = Double(c[i])
        return i + 1 < c.count ? a + (Double(c[i + 1]) - a) * (f - Double(i)) : a
    }
    /// How far held notes lie from the key, in cents: the middle one, and the share of them within 25. Then how much they all lean to one side of the nearest semitone, and how surely (0–1).
    public static func landing(_ x: [Float], key: Key) -> String {
        let l = VoiceAnalysis.notes(VoiceAnalysis.track(x)).filter { $0.end - $0.start > 0.12 }
        let off = l.map { abs($0.pitch - target($0.pitch, .key, key, nil)) * 100 }.sorted()
        guard !off.isEmpty else { return "nothing held" }
        var a = 0.0
        var b = 0.0
        for n in l {
            a += cos(n.pitch * 2 * .pi)
            b += sin(n.pitch * 2 * .pi)
        }
        return String(
            format: "%d held notes, %.0f cents off, %.0f%% on the note, lean %.0f (%.2f)", l.count, off[off.count / 2],
            Double(off.filter { $0 < 25 }.count) / Double(off.count) * 100, atan2(b, a) / 2 / .pi * 100,
            (a * a + b * b).squareRoot() / Double(l.count))
    }
    /// How alike neighbouring periods of a voice are, below 1 kHz, from 1 to 4 kHz and above, and how much its pitch jumps from one frame to the next.
    public static func texture(_ x: [Float]) -> String {
        let t = VoiceAnalysis.track(x)
        func band(_ lo: Float, _ hi: Float) -> [Float] {
            var a = Biquad()
            var b = Biquad()
            var c = Biquad()
            var d = Biquad()
            a.set(.high, lo, 0.7)
            b.set(.high, lo, 0.7)
            c.set(.low, hi, 0.7)
            d.set(.low, hi, 0.7)
            return x.map { v in d.tick(c.tick(b.tick(a.tick(v)))) }
        }
        var said: [String] = []
        for (lo, hi) in [(Float(60), Float(1000)), (1000, 4000), (4000, 12000)] {
            let y = band(lo, hi)
            var all: [Double] = []
            for f in t.midi.indices where t.midi[f] > 0 && t.level[f] > 0.01 {
                let p = engineRate / Pitch.frequency(Double(t.midi[f]))
                let at = f * PitchTrack.hop
                let n = Int(p * 2)
                guard at + n + Int(p * 1.05) + 2 < y.count else { continue }
                var best = -1.0
                y.withUnsafeBufferPointer { b in
                    let q = b.baseAddress! + at
                    var e0: Float = 0
                    vDSP_svesq(q, 1, &e0, vDSP_Length(n))
                    for k in Int(p * 0.96)...Int(p * 1.04) + 1 {
                        var s: Float = 0
                        var e1: Float = 0
                        vDSP_dotpr(q, 1, q + k, 1, &s, vDSP_Length(n))
                        vDSP_svesq(q + k, 1, &e1, vDSP_Length(n))
                        best = max(best, Double(s) / max(1e-12, (Double(e0) * Double(e1)).squareRoot()))
                    }
                }
                all.append(best)
            }
            said.append(String(format: "%.3f", all.reduce(0, +) / Double(max(1, all.count))))
        }
        var jumps = 0
        var frames = 0
        for i in 1..<max(2, t.midi.count) where t.midi[i] > 0 && t.midi[i - 1] > 0 {
            frames += 1
            if abs(t.midi[i] - t.midi[i - 1]) > 0.25 { jumps += 1 }
        }
        return "alike " + said.joined(separator: " ") + String(format: ", pitch jumps %.1f in 100 frames", Double(jumps) / Double(max(1, frames)) * 100)
    }
}
