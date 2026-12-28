import ComposrCore
import Foundation

/// A whole vocal chain to start from: effects, how much reverb and echo, and how hard the pitch is held. Everything stays open to change.
public struct VocalPreset: Sendable, Identifiable {
    public var name: String, about: String
    var effects: [(String, [String: Double])], reverb: Double, echo: Double
    /// Amount and retune speed of the pitch correction, or nil to leave it as it is.
    var tune: (amount: Double, retune: Double)?
    public var id: String { name }

    private static func eq(_ low: Double, mud: Double = -2, at: Double = 300, presence: Double = 2, air: Double = 1.5) -> (
        String, [String: Double]
    ) { ("eq", ["lowCut": low, "midF": at, "midG": mud, "mid2F": 3500, "mid2G": presence, "highF": 10000, "highG": air]) }
    public static let all: [VocalPreset] = [
        VocalPreset(
            name: "Clean", about: "Even, clear and close, for any style",
            effects: [
                eq(90), ("resonance", ["amount": 0.4]), ("deess", [:]),
                ("comp", ["threshold": -22, "ratio": 3, "attack": 0.008, "makeup": 2]),
            ], reverb: 14, echo: 0, tune: nil),
        VocalPreset(
            name: "Emo Rap", about: "Hard-tuned, a little dirty, wide and wet",
            effects: [
                eq(100, presence: 1.5, air: 0), ("resonance", ["amount": 0.45]), ("deess", ["amount": 0.7]),
                ("comp", ["threshold": -26, "ratio": 4, "attack": 0.004, "makeup": 4]), ("drive", ["type": 1, "drive": 0.25, "level": -1]),
                ("doubler", ["detune": 9, "mix": 0.28]),
            ], reverb: 30, echo: 20, tune: (0.85, 18)),
        VocalPreset(
            name: "Dark Trap", about: "Low, tight and close, with the top held back",
            effects: [
                eq(80, mud: -3, at: 350, presence: 2.5, air: -1), ("resonance", ["amount": 0.5]), ("leveler", ["range": 6]),
                ("deess", ["amount": 0.7]), ("comp", ["threshold": -26, "ratio": 5, "attack": 0.003, "makeup": 4]),
                ("drive", ["type": 0, "drive": 0.15]),
            ], reverb: 12, echo: 12, tune: (0.8, 25)),
        VocalPreset(
            name: "Pop", about: "Bright, polished and right in front",
            effects: [
                eq(100, mud: -3, presence: 2.5, air: 2.5), ("resonance", ["amount": 0.5]), ("leveler", ["range": 6]),
                ("deess", ["amount": 0.75]), ("comp", ["threshold": -25, "ratio": 4, "attack": 0.006, "makeup": 4]),
                ("exciter", ["amount": 0.25]), ("doubler", ["detune": 6, "mix": 0.2]),
            ], reverb: 18, echo: 8, tune: (0.7, 40)),
        VocalPreset(
            name: "Dull Microphone", about: "Opens up a cheap or muffled recording",
            effects: [
                eq(90, mud: -4, at: 450, presence: 3, air: 1), ("resonance", ["amount": 0.75, "sense": 0.65, "low": 250]), ("leveler", [:]),
                ("exciter", ["amount": 0.5, "freq": 2600, "air": 2]), ("deess", ["amount": 0.8]),
                ("comp", ["threshold": -23, "ratio": 3, "makeup": 3]),
            ], reverb: 14, echo: 0, tune: nil),
        VocalPreset(
            name: "Ad-Libs", about: "Thin, distant and wet, behind the lead",
            effects: [
                ("eq", ["lowCut": 320, "midF": 1200, "midG": 2, "highCut": 5000]),
                ("comp", ["threshold": -28, "ratio": 6, "attack": 0.002, "makeup": 5]),
                ("doubler", ["voices": 1, "detune": 14, "mix": 0.5]),
            ], reverb: 34, echo: 34, tune: nil),
        VocalPreset(
            name: "Wide Hook", about: "One voice as a whole group",
            effects: [
                eq(110), ("resonance", ["amount": 0.4]), ("deess", ["amount": 0.7]), ("comp", ["threshold": -26, "ratio": 4, "makeup": 4]),
                ("doubler", ["voices": 1, "detune": 12, "delay": 0.022, "mix": 0.6]),
            ], reverb: 24, echo: 10, tune: (0.85, 25)),
        VocalPreset(
            name: "Telephone", about: "Narrow and crunchy, for intros and breaks",
            effects: [
                ("eq", ["lowCut": 450, "midF": 1500, "midG": 6, "midQ": 0.8, "highCut": 3200]),
                ("drive", ["type": 2, "drive": 0.35, "level": -2]), ("comp", ["threshold": -24, "ratio": 8, "attack": 0.001, "makeup": 3]),
            ], reverb: 4, echo: 0, tune: nil),
        VocalPreset(
            name: "Deep Voice", about: "The slowed-down, demonic one",
            effects: [
                ("shifter", ["pitch": -5, "formant": -3]), eq(60, mud: -2, presence: 2, air: 0),
                ("deess", ["amount": 0.6]), ("comp", ["threshold": -24, "ratio": 4, "makeup": 3]), ("drive", ["type": 0, "drive": 0.2]),
            ], reverb: 22, echo: 12, tune: nil),
        VocalPreset(
            name: "Robot", about: "A vocoder that sings the song's chords",
            effects: [
                ("eq", ["lowCut": 90]), ("comp", ["threshold": -30, "ratio": 6, "attack": 0.002, "makeup": 8]), ("vocoder", [:]), ("deess", ["amount": 1, "threshold": -45]),
                ("chorus", ["mix": 0.2]),
            ], reverb: 20, echo: 10, tune: nil),
    ]
    /// Its effects, with the EQ set for a voice.
    func fitted(_ tone: [Double]?) -> [(String, [String: Double])] {
        let boom = tone.map(VoiceTone.boom) ?? 0
        guard boom > 3 else { return effects }
        return effects.map { e in
            guard e.0 == "eq", e.1["lowG"] == nil, e.1["lowCut"] ?? 0 < 200 else { return e }
            return ("eq", e.1.merging(["lowF": 260, "lowG": -(min(8, boom - 1)).rounded()]) { a, _ in a })
        }
    }
    public static func find(_ q: String) -> VocalPreset? {
        func plain(_ s: String) -> String { s.lowercased().filter(\.isLetter) }
        return all.first { plain($0.name) == plain(q) }
    }
}
extension Song {
    /// Puts a chain on a voice. A Match EQ stays, because it was made for this voice, and so do level, takes and repairs.
    /// - Parameter tone: how the voice sounds as it was sung. A deep one, close to the microphone, has far more below 250 Hz than voices in finished songs, and no preset can know that. The EQ takes out what's too much.
    public mutating func apply(_ p: VocalPreset, to t: ID, tone: [Double]? = nil) {
        guard let i = trackIndex(t) else { return }
        let match = tracks[i].effects.filter { $0.type == "match" }
        tracks[i].effects = p.fitted(tone).map { EffectSlot($0.0, $0.1) } + match
        for (b, v) in [("reverb", p.reverb), ("echo", p.echo)] where track(b) != nil { tracks[i].sends[b] = v < 1.5 ? nil : Send.db(v) }
        guard let u = p.tune else { return }
        func set(_ x: inout PitchCorrection) {
            x.on = true
            x.strength = u.amount
            x.glide = u.retune
        }
        if tracks[i].takes != nil { set(&tracks[i].takes!.tuning) }
        for s in sections.indices {
            if var q = sections[s].parts[t] {
                for c in q.clips.indices where q.clips[c].stretch == .voice { set(&q.clips[c].tuning) }
                sections[s].parts[t] = q
            }
        }
    }
}
extension Exporter {
    /// A voice through the effects of a preset, without its reverb and echo, for measuring.
    public static func through(_ p: VocalPreset, _ x: [Float]) -> [Float] {
        let y = run(p.fitted(VoiceTone.spectrum(x)).map { EffectSlot($0.0, $0.1) }, on: [x, x])
        return zip(y[0], y[1]).map { ($0 + $1) / 2 }
    }
}
extension Repair {
    /// A recording with these repairs, one after the other, as a song plays it.
    public static func all(_ x: [Float], _ r: VoiceRepair, noise: Double) -> [Float] { steps(r, noise: noise).reduce(x) { $1.run($0) } }
}
