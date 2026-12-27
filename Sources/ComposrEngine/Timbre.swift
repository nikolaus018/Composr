import Accelerate
import ComposrCore
import Foundation

/// How something sounds, in numbers that can be held against each other: its colour, how its notes die away, how busy and how wide it is.
/// An assistant can't hear. Words like "warm, wide" fit half of all instruments, and a beat with the right notes on the wrong sound is the wrong beat.
public struct Timbre: Codable, Sendable, Equatable {
    /// Decibels in thirds of an octave from 100 Hz up, as `VoiceTone` measures them.
    public var tone: [Double]
    /// How much of a note is left a third of a second after it starts, in decibels.
    public var fade: Double
    /// Attacks in a second.
    public var pace: Double
    /// 0 is mono, 0.5 has as much at the sides as in the middle.
    public var width: Double
    public init(tone: [Double], fade: Double, pace: Double, width: Double) {
        self.tone = tone
        self.fade = fade
        self.pace = pace
        self.width = width
    }
    /// nil when there's too little to hear.
    public init?(_ x: [[Float]], rate: Double = engineRate) {
        guard let l = x.first, let r = x.last, !l.isEmpty else { return nil }
        let y = zip(l, r).map { ($0 + $1) / 2 }
        guard let t = VoiceTone.spectrum(y, rate: rate) else { return nil }
        tone = t
        let e = Timbre.attacks(y, rate: rate)
        fade = e.fade
        pace = e.pace
        width = Timbre.width(l, r)
    }
    public static func width(_ l: [Float], _ r: [Float]) -> Double {
        var a = 0.0
        var b = 0.0
        for i in stride(from: 0, to: min(l.count, r.count), by: 3) {
            let m = Double(l[i] + r[i])
            let s = Double(l[i] - r[i])
            a += m * m
            b += s * s
        }
        return b / max(1e-12, a + b)
    }
    static func attacks(_ y: [Float], rate: Double) -> (fade: Double, pace: Double) {
        let h = Int(rate / 100)
        guard y.count > h * 60 else { return (0, 0) }
        let env = stride(from: 0, to: y.count - h, by: h).map { a -> Float in
            var r: Float = 0
            y.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + a, 1, &r, vDSP_Length(h)) }
            return r
        }
        let top = env.sorted()[env.count * 98 / 100]
        guard top > 0 else { return (0, 0) }
        var left: [Double] = []
        var n = 0
        var last = -99
        for i in 4..<env.count - 1 where env[i] > top * 0.12 && env[i] > env[i - 4] * 1.35 && env[i] >= env[i + 1] && i - last > 7 {
            n += 1
            last = i
            if env[i] > env[i - 4] * 2, i + 33 < env.count { left.append(20 * log10(Double(max(env[i + 33], 1e-6) / env[i]))) }
        }
        // Pauses of the whole part don't count.
        let on = Double(env.filter { $0 > top * 0.03 }.count) / 100
        return (left.isEmpty ? 0 : max(-40, left.sorted()[left.count / 2]), on > 0.5 ? Double(n) / on : 0)
    }

    /// The colour moved up or down with the pitch. Four semitones are one band.
    func shifted(_ semitones: Int) -> [Double] {
        guard semitones != 0 else { return tone }
        return tone.indices.map { i in
            let p = min(Double(tone.count - 1), max(0, Double(i) - Double(semitones) / 4))
            let k = min(tone.count - 2, Int(p))
            return tone[k] + (tone[k + 1] - tone[k]) * (p - Double(k))
        }
    }
    /// What's 40 dB under the strongest band is as good as silent, however far down it lies.
    private static func floored(_ t: [Double]) -> [Double] {
        let top = t.max() ?? 0
        return t.map { max($0, top - 40) }
    }
    /// How far two sounds lie apart, about in decibels: under 5 they're close relatives, over 10 they're different things. Width isn't in it, because that's quickly changed.
    public func distance(to o: Timbre, semitones: Int = 0, speed: Double = 1, notes: Bool = false) -> Double {
        let a = Timbre.floored(tone)
        let b = Timbre.floored(o.shifted(semitones))
        let mid = zip(a, b).reduce(0) { $0 + $1.0 - $1.1 } / Double(a.count)
        let colour = (zip(a, b).reduce(0) { $0 + pow($1.0 - $1.1 - mid, 2) } / Double(a.count)).squareRoot()
        let hold = min(20, abs(max(-24, fade) - max(-24, o.fade))) * 0.35
        // Playing the same notes, two sounds are as busy as each other.
        let busy = notes || pace < 0.2 || o.pace < 0.2 ? 0 : min(2, abs(log2(o.pace * speed / pace))) * 2.5
        return (colour * colour + hold * hold + busy * busy).squareRoot()
    }
    /// The biggest differences in words, from the side of the one being worked on.
    public func gaps(to real: Timbre) -> [String] {
        var o: [String] = []
        if real.width > 0.15, width < real.width * 0.5 {
            o.append(
                String(
                    format:
                        "Melodic parts are %.0f%% wide against %.0f%% in theirs: Chorus or a second, late copy panned the other way, a stereo recording, more room.",
                    width * 100, real.width * 100))
        }
        let a = Timbre.floored(tone)
        let b = Timbre.floored(real.tone)
        let mid = zip(a, b).reduce(0) { $0 + $1.0 - $1.1 } / Double(a.count)
        for (r, n) in [(0...4, "low mids (100–280 Hz)"), (5...10, "middle (300 Hz–1 kHz)"), (11...16, "upper mids (1.2–4 kHz)"), (17...21, "top (above 5 kHz)")] {
            let d = r.reduce(0) { $0 + a[$1] - b[$1] - mid } / Double(r.count)
            if abs(d) >= 5 { o.append("Colour of the melodic parts: \(Int(abs(d).rounded())) dB \(d > 0 ? "more" : "less") \(n) than theirs.") }
        }
        if abs(max(-24, fade) - max(-24, real.fade)) >= 7 {
            o.append("Melodic notes \(fade < real.fade ? "die away faster" : "ring longer") than theirs: choose another sound, or change its release, reverb or note lengths.")
        }
        if pace > 0.2, real.pace > 0.2, max(pace / real.pace, real.pace / pace) >= 1.8 {
            o.append(String(format: "Melodic parts strike %.1f times a second, theirs %.1f: %@.", pace, real.pace, pace < real.pace ? "theirs is busier" : "theirs leaves more room"))
        }
        return o
    }
}
