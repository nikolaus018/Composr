import Accelerate
import ComposrCore
import Foundation

/// What comes in through the microphone while somebody sings to find the right distance.
public struct MicCheck: Sendable, Equatable {
    /// The loudest moment and the voice itself, in decibels below full.
    public var peak: Double, voice: Double
    /// How much more lies below 250 Hz than in released voices. Close to the microphone it grows, and low notes bring some themselves.
    public var low: Double?
    /// How far the noise lies under the voice, and how long the room rings.
    public var noise: Double?, ring: Double?
    public enum Hint: String, Sendable {
        case loud = "Too loud. Turn the input down."
        case quiet = "Quiet. Move closer or turn the input up."
        case room = "The room can be heard. Move closer."
        case noisy = "Noise behind your voice. Move closer."
        case boom = "A lot of low end. Move back a little."
        case good = "Good distance."
    }
    public var hint: Hint {
        if peak > -0.3 { return .loud }
        if voice < -38 { return .quiet }
        if ring ?? 0 > 0.38 { return .room }
        if noise ?? 99 < 25 { return .noisy }
        // A low voice measures 8 or 9 at any sensible distance, so only much more than that is a reason to move.
        if low ?? 0 > 12 { return .boom }
        return .good
    }
    /// - Parameter x: the last seconds of one input, as they came in. Nil while nobody sings.
    public init?(_ x: [Float], rate: Double = engineRate) {
        let n = Int(rate / 20)
        let top = Double(vDSP.maximumMagnitude(x))
        let all = stride(from: 0, to: max(0, x.count - n), by: n).map { Double(vDSP.rootMeanSquare(x[$0..<$0 + n])) }
        let l = all.sorted()
        guard l.count >= 20, top > 0.003 else { return nil }
        peak = 20 * log10(top)
        voice = 20 * log10(max(1e-6, l[l.count * 9 / 10]))
        // Between two lines there's only breath and the room, and that isn't a voice that's too quiet.
        guard voice > -45 else { return nil }
        low = VoiceTone.spectrum(x, rate: rate).map(VoiceTone.boom)
        // Noise can only be heard where nobody sings: a quarter of a second that's quiet and even. Without a pause the softest
        // syllables counted as noise, in one of six moments of real takes.
        let db = all.map { 20 * log10(max(1e-6, $0)) }
        let rests = (0..<max(0, db.count - 4)).map { db[$0..<$0 + 5] }.filter { $0.max()! - $0.min()! < 5 && $0.max()! < voice - 11 }
        noise = rests.map { $0.reduce(0, +) / 5 }.min().map { voice - $0 }
        ring = Repair.ring(x)
    }
    /// The change since another place, in a few words, or nil when they're as good as the same.
    public func against(_ o: MicCheck) -> String? {
        func say(_ d: Double, _ more: String, _ less: String) -> String? {
            abs(d) < 1.5 ? nil : "\(Int(abs(d).rounded())) dB \(d > 0 ? more : less)"
        }
        let w = [
            say(voice - o.voice, "louder", "quieter"), low.flatMap { a in o.low.flatMap { say(a - $0, "more low end", "less low end") } },
            noise.flatMap { a in o.noise.flatMap { say(a - $0, "further above the noise", "closer to the noise") } },
        ].compactMap { $0 }
        return w.isEmpty ? nil : w.joined(separator: ", ")
    }
}
