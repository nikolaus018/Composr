import Foundation

struct FXContext {
    var tempo: Float = 120
    var beat: Double = 0
    var playing = false
    var bar: Float = 4
    var sideL: Buf?
    var sideR: Buf?
    /// The notes of the chord the song is on, one bit for each of the twelve.
    var chord: UInt16 = 0
    /// The notes of the song's key, the same way.
    var scale: UInt16 = 0xFFF
}

public struct EffectKind: Sendable, Identifiable {
    public var id: String, name: String, category: String, about: String
    public var specs: [ParamSpec]
    let make: @Sendable (EffectKind) -> Effect
    public static let all: [EffectKind] = EffectLibrary.kinds
    static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    public static func find(_ id: String) -> EffectKind? { byID[id] }
}

public class Effect: @unchecked Sendable {
    public let params: ParamBlock
    /// Gain reduction in dB for dynamics processors.
    public let meter = RTFloat()
    /// Gain reduction of each band, for those that have several.
    public var reductions: [RTFloat] { [] }
    /// 1 plays the sound as it was before this effect, as loud as it is after it.
    public let without = RTFloat()
    /// The drum it listens to, as a short thump that stands for it: how loud it still is, and where its wave is.
    fileprivate(set) var thump: Float = 0, thumpAt: Float = 0
    /// Writes the hits of one drum in this block as something a detector can hear.
    final func thumps(_ t: PlanTrack, _ pad: Int32, at pos: Int, _ n: Int, playing: Bool, _ l: Buf, _ r: Buf) {
        var i = t.cursor
        while i > 0, t.notes.p[i - 1].start >= pos { i -= 1 }
        let fall = exp(-1 / (0.045 * sr))
        for k in 0..<n {
            while playing, i < t.notes.count, t.notes.p[i].start <= pos + k {
                if t.notes.p[i].pitch == pad, t.notes.p[i].start == pos + k {
                    thump = max(thump, t.notes.p[i].velocity)
                    thumpAt = 0
                }
                i += 1
            }
            thump *= fall
            thumpAt += 2 * .pi * 110 / sr
            l[k] = thump * cosf(thumpAt)
            r[k] = l[k]
        }
    }
    // How loud it is before and after, and how far it has moved over to hearing the one before.
    private var before: Float = 0, after: Float = 0, gone: Float = 0
    /// Runs the effect, or lets the sound from before it be heard at the same loudness, so louder doesn't pass for better.
    @inline(__always) final func run(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext, _ dryL: Buf, _ dryR: Buf) {
        let to = without.value
        var a: Float = 0
        for i in stride(from: 0, to: n, by: 4) { a += l[i] * l[i] + r[i] * r[i] }
        let compared = to > 0 || gone > 0
        if compared {
            for i in 0..<n {
                dryL[i] = l[i]
                dryR[i] = r[i]
            }
        }
        process(l, r, n, cx)
        var b: Float = 0
        for i in stride(from: 0, to: n, by: 4) { b += l[i] * l[i] + r[i] * r[i] }
        // Over about a second, and silence doesn't count.
        let k = min(1, Float(n) / 48000)
        if a > 1e-7 * Float(n) {
            before += (a / Float(n) - before) * k
            after += (b / Float(n) - after) * k
        }
        guard compared else { return }
        let g = before > 1e-12 ? min(8, max(0.125, sqrtf(after / before))) : 1
        for i in 0..<n {
            gone += min(1 / 480, max(-1 / 480, to - gone))
            l[i] += (dryL[i] * g - l[i]) * gone
            r[i] += (dryR[i] * g - r[i]) * gone
        }
    }
    var latency: Int { 0 }
    init(_ k: EffectKind) { params = ParamBlock(k.specs) }
    func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {}
    /// Called away from the audio thread whenever its controls were set, for what takes long to work out.
    func ready() {}
    @inline(__always) final func p(_ i: Int) -> Float { params[i] }
}

let syncNames = ["1/32", "1/16T", "1/16", "1/8T", "1/16.", "1/8", "1/4T", "1/8.", "1/4", "1/2T", "1/4.", "1/2", "1 bar", "2 bars"]
@inline(__always) func syncBeats(_ i: Int, _ bar: Float) -> Float {
    switch i {
    case 0: 0.125
    case 1: 1 / 6
    case 2: 0.25
    case 3: 1 / 3
    case 4: 0.375
    case 5: 0.5
    case 6: 2 / 3
    case 7: 0.75
    case 8: 1
    case 9: 4 / 3
    case 10: 1.5
    case 11: 2
    case 12: bar
    default: bar * 2
    }
}
private func mixSpec(_ d: Float) -> ParamSpec { ParamSpec("mix", "Mix", 0, 1, d, .linear, "%") }

enum EffectLibrary {
    static let kinds: [EffectKind] =
        [
            EffectKind(
                id: "eq", name: "EQ", category: "Tone", about: "Cuts, shelves and four bells, with the live spectrum",
                specs: [
                    ParamSpec("lowCut", "Low cut", 10, 2000, 10, .log, "Hz"), ParamSpec("lowF", "Low freq", 30, 800, 110, .log, "Hz"),
                    ParamSpec("lowG", "Low", -18, 18, 0, .linear, "dB"),
                    ParamSpec("midF", "Mid 1 freq", 80, 8000, 400, .log, "Hz"), ParamSpec("midG", "Mid 1", -18, 18, 0, .linear, "dB"),
                    ParamSpec("midQ", "Mid 1 width", 0.3, 8, 1, .log, "Q"),
                    ParamSpec("mid2F", "Mid 2 freq", 200, 16000, 2800, .log, "Hz"), ParamSpec("mid2G", "Mid 2", -18, 18, 0, .linear, "dB"),
                    ParamSpec("mid2Q", "Mid 2 width", 0.3, 8, 1, .log, "Q"),
                    ParamSpec("highF", "High freq", 1000, 16000, 8000, .log, "Hz"), ParamSpec("highG", "High", -18, 18, 0, .linear, "dB"),
                    ParamSpec("highCut", "High cut", 400, 22000, 22000, .log, "Hz"),
                    .pick("lowSlope", "Low cut slope", ["12 dB", "24 dB", "48 dB"]),
                    .pick("highSlope", "High cut slope", ["12 dB", "24 dB", "48 dB"]),
                    ParamSpec("mid3F", "Mid 3 freq", 40, 16000, 900, .log, "Hz"), ParamSpec("mid3G", "Mid 3", -18, 18, 0, .linear, "dB"),
                    ParamSpec("mid3Q", "Mid 3 width", 0.3, 16, 1, .log, "Q"),
                    ParamSpec("mid4F", "Mid 4 freq", 40, 18000, 6000, .log, "Hz"), ParamSpec("mid4G", "Mid 4", -18, 18, 0, .linear, "dB"),
                    ParamSpec("mid4Q", "Mid 4 width", 0.3, 16, 1, .log, "Q"),
                ]
            ) { EQ($0) },
            EffectKind(
                id: "filter", name: "Filter", category: "Tone", about: "Resonant filter with synced movement",
                specs: [
                    .pick("type", "Type", ["Low-pass", "High-pass", "Band-pass"]),
                    ParamSpec("cutoff", "Cutoff", 20, 20000, 2000, .log, "Hz"), ParamSpec("reso", "Resonance", 0, 1, 0.2, .linear, "%"),
                    ParamSpec("depth", "Sweep", 0, 1, 0, .linear, "%"), .pick("rate", "Sweep rate", syncNames, 8),
                    ParamSpec("follow", "Follow level", -1, 1, 0, .linear, "%"), ParamSpec("drive", "Drive", 0, 1, 0, .linear, "%"),
                ]
            ) { FilterFX($0) },
            EffectKind(
                id: "comp", name: "Compressor", category: "Dynamics", about: "Evens out level, or ducks to another track",
                specs: [
                    ParamSpec("threshold", "Threshold", -50, 0, -18, .linear, "dB"), ParamSpec("ratio", "Ratio", 1, 20, 3, .log, ":1"),
                    ParamSpec("attack", "Attack", 0.0002, 0.2, 0.01, .log, "s"), ParamSpec("release", "Release", 0.01, 2, 0.12, .log, "s"),
                    ParamSpec("knee", "Knee", 0, 18, 6, .linear, "dB"), ParamSpec("makeup", "Make-up", 0, 24, 0, .linear, "dB"),
                    ParamSpec("scHP", "Detector low cut", 10, 500, 10, .log, "Hz"), mixSpec(1),
                    ParamSpec("scLP", "Detector high cut", 60, 20000, 20000, .log, "Hz"),
                    .pick("model", "Character", ["Clean", "Punchy", "Smooth", "Glue"]), .flag("auto", "Automatic Release"),
                    ParamSpec("drive", "Saturation", 0, 1, 0, .linear, "%"), .flag("listen", "Hear the Detector"),
                ]
            ) { Compressor($0) },
            EffectKind(
                id: "multiband", name: "Multiband", category: "Dynamics", about: "Three-band compression for mastering",
                specs: [
                    ParamSpec("xLow", "Low split", 60, 500, 160, .log, "Hz"),
                    ParamSpec("xHigh", "High split", 1000, 8000, 3200, .log, "Hz"), ParamSpec("amount", "Amount", 0, 1, 0.4, .linear, "%"),
                    ParamSpec("low", "Low", -12, 12, 0, .linear, "dB"), ParamSpec("mid", "Mid", -12, 12, 0, .linear, "dB"),
                    ParamSpec("high", "High", -12, 12, 0, .linear, "dB"), ParamSpec("speed", "Speed", 0, 1, 0.5, .linear, "%"),
                ]
            ) { Multiband($0) },
            EffectKind(
                id: "multipressor", name: "Multipressor", category: "Dynamics",
                about: "Four bands, each with its own threshold, ratio and gain", specs: Multipressor.specs
            ) { Multipressor($0) },
            EffectKind(
                id: "limiter", name: "Limiter", category: "Dynamics", about: "Loudness with a hard ceiling",
                specs: [
                    ParamSpec("gain", "Loudness", 0, 24, 0, .linear, "dB"), ParamSpec("ceiling", "Ceiling", -12, 0, -0.8, .linear, "dB"),
                    ParamSpec("release", "Release", 0.01, 1, 0.12, .log, "s"), .flag("tp", "True Peak"),
                ]
            ) { Limiter($0) },
            EffectKind(
                id: "gate", name: "Gate", category: "Dynamics", about: "Silences what falls below a level",
                specs: [
                    ParamSpec("threshold", "Threshold", -80, 0, -45, .linear, "dB"),
                    ParamSpec("attack", "Attack", 0.0002, 0.05, 0.001, .log, "s"), ParamSpec("hold", "Hold", 0.001, 0.5, 0.04, .log, "s"),
                    ParamSpec("release", "Release", 0.005, 1, 0.1, .log, "s"), ParamSpec("floor", "Floor", -60, 0, -60, .linear, "dB"),
                ]
            ) { Gate($0) },
            EffectKind(
                id: "transient", name: "Transient", category: "Dynamics", about: "More or less attack and sustain",
                specs: [
                    ParamSpec("attack", "Attack", -1, 1, 0.3, .linear, "%"), ParamSpec("sustain", "Sustain", -1, 1, 0, .linear, "%"),
                    ParamSpec("level", "Level", -12, 12, 0, .linear, "dB"),
                ]
            ) { Transient($0) },
            EffectKind(
                id: "deess", name: "De-esser", category: "Dynamics", about: "Tames harsh S sounds",
                specs: [
                    ParamSpec("freq", "Frequency", 3000, 12000, 6200, .log, "Hz"),
                    ParamSpec("threshold", "Threshold", -50, 0, -30, .linear, "dB"), ParamSpec("amount", "Amount", 0, 1, 0.6, .linear, "%"),
                ]
            ) { DeEsser($0) },
            EffectKind(
                id: "pump", name: "Pump", category: "Dynamics", about: "Rhythmic ducking locked to the beat",
                specs: [
                    .pick("rate", "Every", syncNames, 8), ParamSpec("depth", "Depth", 0, 1, 0.7, .linear, "%"),
                    ParamSpec("shape", "Recovery", 0.1, 1, 0.55, .linear, "%"), ParamSpec("offset", "Offset", -0.5, 0.5, 0, .linear, "%"),
                ]
            ) { Pump($0) },
            EffectKind(
                id: "drive", name: "Drive", category: "Colour", about: "Tube, tape, clip, fuzz and fold",
                specs: [
                    .pick("type", "Type", ["Tube", "Tape", "Hard clip", "Fuzz", "Fold"]),
                    ParamSpec("drive", "Drive", 0, 1, 0.3, .linear, "%"), ParamSpec("tone", "Tone", -1, 1, 0, .linear, "%"),
                    ParamSpec("level", "Level", -18, 12, 0, .linear, "dB"), mixSpec(1),
                ]
            ) { Drive($0) },
            EffectKind(
                id: "amp", name: "Guitar amp", category: "Colour", about: "Preamp, tone stack and cabinet",
                specs: [
                    .pick("model", "Model", ["Clean", "Crunch", "Lead", "Bass"]), ParamSpec("gain", "Gain", 0, 1, 0.4, .linear, "%"),
                    ParamSpec("bass", "Bass", -12, 12, 0, .linear, "dB"), ParamSpec("mid", "Mid", -12, 12, 0, .linear, "dB"),
                    ParamSpec("treble", "Treble", -12, 12, 0, .linear, "dB"),
                    .flag("cab", "Cabinet", true), ParamSpec("level", "Level", -18, 12, 0, .linear, "dB"),
                ]
            ) { Amp($0) },
            EffectKind(
                id: "crush", name: "Bitcrush", category: "Colour", about: "Fewer bits, lower rate",
                specs: [
                    ParamSpec("bits", "Bits", 2, 16, 10, .linear, ""), ParamSpec("rate", "Sample rate", 500, 48000, 16000, .log, "Hz"),
                    mixSpec(1),
                ]
            ) { Crush($0) },
            EffectKind(
                id: "lofi", name: "Lo-fi tape", category: "Colour", about: "Wobble, hiss, crackle and dull highs",
                specs: [
                    ParamSpec("wow", "Wobble", 0, 1, 0.35, .linear, "%"), ParamSpec("flutter", "Flutter", 0, 1, 0.2, .linear, "%"),
                    ParamSpec("age", "Age", 0, 1, 0.4, .linear, "%"), ParamSpec("hiss", "Hiss", 0, 1, 0.15, .linear, "%"),
                    ParamSpec("crackle", "Crackle", 0, 1, 0.15, .linear, "%"),
                ]
            ) { LoFi($0) },
            EffectKind(
                id: "chorus", name: "Chorus", category: "Movement", about: "Widens and thickens",
                specs: [
                    ParamSpec("rate", "Rate", 0.05, 8, 0.6, .log, "Hz"), ParamSpec("depth", "Depth", 0, 1, 0.4, .linear, "%"),
                    ParamSpec("width", "Width", 0, 1, 1, .linear, "%"), mixSpec(0.45),
                ]
            ) { Chorus($0) },
            EffectKind(
                id: "flanger", name: "Flanger", category: "Movement", about: "Sweeping comb",
                specs: [
                    ParamSpec("rate", "Rate", 0.02, 5, 0.2, .log, "Hz"), ParamSpec("depth", "Depth", 0, 1, 0.7, .linear, "%"),
                    ParamSpec("feedback", "Feedback", -0.95, 0.95, 0.5, .linear, "%"), mixSpec(0.5),
                ]
            ) { Flanger($0) },
            EffectKind(
                id: "phaser", name: "Phaser", category: "Movement", about: "Six swirling notches",
                specs: [
                    ParamSpec("rate", "Rate", 0.02, 8, 0.35, .log, "Hz"), ParamSpec("depth", "Depth", 0, 1, 0.7, .linear, "%"),
                    ParamSpec("feedback", "Feedback", 0, 0.92, 0.4, .linear, "%"), mixSpec(0.5),
                ]
            ) { Phaser($0) },
            EffectKind(
                id: "tremolo", name: "Tremolo", category: "Movement", about: "Synced level or pan movement",
                specs: [
                    .pick("rate", "Rate", syncNames, 5), ParamSpec("depth", "Depth", 0, 1, 0.5, .linear, "%"),
                    ParamSpec("pan", "Pan", 0, 1, 0, .linear, "%"), ParamSpec("shape", "Hardness", 0, 1, 0, .linear, "%"),
                ]
            ) { Tremolo($0) },
            EffectKind(
                id: "rotary", name: "Rotary speaker", category: "Movement", about: "Spinning horn and drum for organs",
                specs: [
                    .pick("speed", "Speed", ["Slow", "Fast"], 1), ParamSpec("depth", "Depth", 0, 1, 0.7, .linear, "%"),
                    ParamSpec("drive", "Drive", 0, 1, 0.2, .linear, "%"), mixSpec(1),
                ]
            ) { Rotary($0) },
            EffectKind(
                id: "repeat", name: "Beat repeat", category: "Movement", about: "Catches a slice and stutters it",
                specs: [
                    .pick("slice", "Slice", syncNames, 2), .pick("every", "Every", syncNames, 12),
                    ParamSpec("length", "Length", 0, 1, 0.25, .linear, "%"), ParamSpec("decay", "Fade", 0, 1, 0.1, .linear, "%"),
                    mixSpec(1),
                ]
            ) { BeatRepeat($0) },
            EffectKind(
                id: "delay", name: "Delay", category: "Space", about: "Synced echoes with filtering and ducking",
                specs: [
                    .pick("time", "Time", syncNames, 7), ParamSpec("feedback", "Feedback", 0, 0.98, 0.38, .linear, "%"),
                    .flag("pingpong", "Ping-pong", true), ParamSpec("lowCut", "Low cut", 20, 2000, 180, .log, "Hz"),
                    ParamSpec("highCut", "High cut", 500, 20000, 5500, .log, "Hz"),
                    ParamSpec("wobble", "Wobble", 0, 1, 0.1, .linear, "%"), ParamSpec("duck", "Duck", 0, 1, 0, .linear, "%"), mixSpec(0.25),
                    .pick("right", "Right time", ["Same as Left"] + syncNames), ParamSpec("tape", "Tape", 0, 1, 0, .linear, "%"),
                ]
            ) { Delay($0) },
            EffectKind(
                id: "reverb", name: "Reverb", category: "Space", about: "Room to cathedral",
                specs: [
                    .pick("type", "Space", ["Room", "Plate", "Hall", "Cathedral", "Shimmer"], 1),
                    ParamSpec("decay", "Decay", 0.15, 20, 1.8, .log, "s"), ParamSpec("pre", "Pre-delay", 0, 0.2, 0.015, .linear, "s"),
                    ParamSpec("damp", "Damping", 0, 1, 0.4, .linear, "%"),
                    ParamSpec("lowCut", "Low cut", 20, 1000, 160, .log, "Hz"), ParamSpec("width", "Width", 0, 1, 1, .linear, "%"),
                    mixSpec(0.22),
                ]
            ) { Reverb($0) },
            EffectKind(
                id: "pitch", name: "Pitch shift", category: "Space", about: "Octaves and harmonies",
                specs: [
                    ParamSpec("semi", "Shift", -24, 24, 12, .integer, "st"), ParamSpec("fine", "Fine", -50, 50, 0, .linear, "ct"),
                    ParamSpec("grain", "Smoothness", 0.02, 0.15, 0.06, .linear, "s"), mixSpec(0.5),
                ]
            ) { PitchShift($0) },
            EffectKind(
                id: "width", name: "Stereo width", category: "Space", about: "Narrow, widen, mono the bass, turn a side's phase around",
                specs: [
                    ParamSpec("width", "Width", 0, 2, 1.2, .linear, "%"), ParamSpec("monoBelow", "Mono below", 20, 500, 100, .log, "Hz"),
                    .flag("swap", "Swap Left and Right"), .flag("flipL", "Invert Left"), .flag("flipR", "Invert Right"),
                ]
            ) { Width($0) },
        ] + MoreEffects.kinds + VoiceEffects.kinds
}

// MARK: - Tone

/// The EQ's filters in order, also used to draw its curve: the first six as they always were, then what steeper cuts add, then two more bells.
let eqCount = 14
func eqSet(_ f: UnsafeMutablePointer<Biquad>, _ p: (Int) -> Float) {
    let a = Int(p(12))
    let b = Int(p(13))
    f[0].set(.high, p(0), a == 0 ? 0.707 : a == 1 ? 0.541 : 0.51)
    f[1].set(.lowShelf, p(1), 0.7, p(2))
    f[2].set(.peak, p(3), p(5), p(4))
    f[3].set(.peak, p(6), p(8), p(7))
    f[4].set(.highShelf, p(9), 0.7, p(10))
    let top = min(p(11), 22000)
    f[5].set(.low, top, b == 0 ? 0.707 : b == 1 ? 0.541 : 0.51)
    if a > 0 { f[6].set(.high, p(0), a == 1 ? 1.307 : 0.601) }
    if a > 1 {
        f[7].set(.high, p(0), 0.9)
        f[8].set(.high, p(0), 2.563)
    }
    if b > 0 { f[9].set(.low, top, b == 1 ? 1.307 : 0.601) }
    if b > 1 {
        f[10].set(.low, top, 0.9)
        f[11].set(.low, top, 2.563)
    }
    f[12].set(.peak, p(14), p(16), p(15))
    f[13].set(.peak, p(17), p(19), p(18))
}
/// Which of them do nothing right now.
func eqIdle(_ k: Int, _ p: (Int) -> Float) -> Bool {
    switch k {
    case 0: p(0) <= 11
    case 1: abs(p(2)) < 0.02
    case 2: abs(p(4)) < 0.02
    case 3: abs(p(7)) < 0.02
    case 4: abs(p(10)) < 0.02
    case 5: p(11) >= 21900
    case 6: p(0) <= 11 || p(12) < 0.5
    case 7, 8: p(0) <= 11 || p(12) < 1.5
    case 9: p(11) >= 21900 || p(13) < 0.5
    case 10, 11: p(11) >= 21900 || p(13) < 1.5
    case 12: abs(p(15)) < 0.02
    default: abs(p(18)) < 0.02
    }
}
public func eqResponse(_ values: [String: Double], at hz: [Float]) -> [Float] {
    let specs = EffectKind.find("eq")!.specs
    let v = specs.map { Float(values[$0.id] ?? Double($0.def)) }
    var f = [Biquad](repeating: Biquad(), count: eqCount)
    f.withUnsafeMutableBufferPointer { eqSet($0.baseAddress!) { v[$0] } }
    let on = (0..<eqCount).filter { !eqIdle($0) { v[$0] } }
    return hz.map { h in on.reduce(0) { $0 + f[$1].response(h) } }
}
final class EQ: Effect, @unchecked Sendable {
    let f: UnsafeMutablePointer<Biquad>
    override init(_ k: EffectKind) {
        f = .allocate(capacity: eqCount * 2)
        f.initialize(repeating: Biquad(), count: eqCount * 2)
        super.init(k)
    }
    deinit { f.deallocate() }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        eqSet(f) { params[$0] }
        eqSet(f + eqCount) { params[$0] }
        for b in 0..<eqCount {
            if eqIdle(b, { params[$0] }) { continue }
            for i in 0..<n {
                l[i] = f[b].tick(l[i])
                r[i] = f[b + eqCount].tick(r[i])
            }
        }
    }
}
final class FilterFX: Effect, @unchecked Sendable {
    var a = SVF(), b = SVF(), env: Float = 0
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let t = Int(p(0))
        let g = 1 + p(6) * 8
        let inv = 1 / (1 + p(6) * 2)
        let x = Float((cx.beat / Double(syncBeats(Int(p(4)), cx.bar))).truncatingRemainder(dividingBy: 1))
        let w = -cos(2 * .pi * x)
        for i in 0..<n { env += (max(abs(l[i]), abs(r[i])) - env) * 0.004 }
        a.set(p(1) * exp2(w * p(3) * 3 + p(5) * min(1, env * 3) * 5), 0.6 + p(2) * p(2) * 14)
        b.copyCoefs(a)
        for i in 0..<n {
            let u = p(6) > 0.001 ? softclip(l[i] * g) * inv : l[i]
            let v = p(6) > 0.001 ? softclip(r[i] * g) * inv : r[i]
            let o = a.tick(u)
            let q = b.tick(v)
            switch t {
            case 0:
                l[i] = o.lp
                r[i] = q.lp
            case 1:
                l[i] = o.hp
                r[i] = q.hp
            default:
                l[i] = o.bp
                r[i] = q.bp
            }
        }
    }
}

// MARK: - Dynamics

/// Static curve with a soft knee: gain change in dB for a level in dB.
@inline(__always) func compCurve(_ x: Float, _ t: Float, _ slope: Float, _ knee: Float) -> Float {
    let o = x - t
    if o <= -knee / 2 { return 0 }
    if o >= knee / 2 { return -o * slope }
    let q = o + knee / 2
    return -slope * q * q / (2 * max(knee, 0.01))
}
final class Compressor: Effect, @unchecked Sendable {
    var gr: Float = 0, slow: Float = 0, rms: Float = 0, hp = SVF(), hr = SVF(), lp = SVF(), lr = SVF()
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let slope = 1 - 1 / p(1)
        let model = Int(p(9))
        // Punchy grabs faster and lets the corner be harder, like the transistor ones. Smooth takes its time, like the optical ones.
        let at = pole(p(2) * (model == 1 ? 0.35 : model == 2 ? 1.6 : 1))
        let rl = pole(p(3) * (model == 2 ? 0.5 : 1))
        let knee = p(4) * (model == 1 ? 0.4 : 1) + (model == 2 ? 6 : 0)
        let auto = p(10) > 0.5 || model >= 2
        let creep = pole(max(0.25, p(3) * 6))
        let sat = p(11) + (model == 1 ? 0.12 : 0)
        let listen = p(12) > 0.5
        let mk = p(5)
        let mix = p(7)
        let sl = cx.sideL ?? l
        let srr = cx.sideR ?? r
        hp.set(p(6), 0.7)
        hr.copyCoefs(hp)
        let cut = p(6) > 11
        let top = p(8) < 19500
        lp.set(p(8), 0.7)
        lr.copyCoefs(lp)
        for i in 0..<n {
            var a = sl[i]
            var b = srr[i]
            if cut {
                a = hp.tick(a).hp
                b = hr.tick(b).hp
            }
            if top {
                a = lp.tick(a).lp
                b = lr.tick(b).lp
            }
            if listen {
                l[i] = a
                r[i] = b
                continue
            }
            var lev = max(abs(a), abs(b))
            if model == 3 {
                // Glue listens to the average, not to every peak.
                rms += (lev * lev * 2 - rms) * 0.004
                lev = max(rms.squareRoot(), lev * 0.5)
            }
            let want = compCurve(gainToDb(lev), p(0), slope, knee)
            gr += (want - gr) * (want < gr ? at : rl)
            var now = gr
            if auto {
                // After a short peak it's back at once; what's been held down for long comes back slowly.
                slow += (gr - slow) * creep
                now = min(gr, slow * 0.75)
            }
            let g = dbToGainFine(now + mk)
            var u = l[i] * g
            var v = r[i] * g
            if sat > 0.001 {
                let d = 1 + sat * 4
                u += (softclip(u * d) / d - u) * min(1, sat * 2)
                v += (softclip(v * d) / d - v) * min(1, sat * 2)
            }
            l[i] = u * mix + l[i] * (1 - mix)
            r[i] = v * mix + r[i] * (1 - mix)
        }
        meter.value = gr
    }
}
@inline(__always) func dbToGainFine(_ db: Float) -> Float { exp(db * 0.115129255) }
final class Multiband: Effect, @unchecked Sendable {
    var x = (SVF(), SVF(), SVF(), SVF()), g = SIMD3<Float>(repeating: 0)
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        x.0.set(p(0), 0.5)
        x.1.copyCoefs(x.0)
        x.2.set(p(1), 0.5)
        x.3.copyCoefs(x.2)
        let sp = exp2(1 - p(6) * 2)
        let at = SIMD3<Float>(pole(0.025 * sp), pole(0.012 * sp), pole(0.004 * sp))
        let rl = SIMD3<Float>(pole(0.22 * sp), pole(0.14 * sp), pole(0.09 * sp))
        let th = SIMD3<Float>(-22, -24, -28)
        let amt = p(2)
        let mk = SIMD3<Float>(p(3), p(4), p(5)) + SIMD3<Float>(4, 3.5, 4.5) * amt
        for i in 0..<n {
            // First-order-style complementary splits (Q 0.5): the bands sum back to the input exactly.
            let a = x.0.tick(l[i]).lp
            let b = x.1.tick(r[i]).lp
            let ra = l[i] - a
            let rb = r[i] - b
            let c = x.2.tick(ra).lp
            let d = x.3.tick(rb).lp
            let e = ra - c
            let f = rb - d
            let lev = SIMD3<Float>(gainToDb(max(abs(a), abs(b))), gainToDb(max(abs(c), abs(d))), gainToDb(max(abs(e), abs(f))))
            for k in 0..<3 {
                let w = compCurve(lev[k], th[k], 0.6 * amt, 10)
                g[k] += (w - g[k]) * (w < g[k] ? at[k] : rl[k])
            }
            let q = SIMD3<Float>(dbToGainFine(g.x + mk.x), dbToGainFine(g.y + mk.y), dbToGainFine(g.z + mk.z))
            l[i] = a * q.x + c * q.y + e * q.z
            r[i] = b * q.x + d * q.y + f * q.z
        }
        meter.value = g.min()
    }
}
/// Look-ahead limiter. The minimum over the look-ahead window is smoothed by a box of the same length, so gain always arrives in time.
final class Limiter: Effect, @unchecked Sendable {
    static let look = 96
    var dl = DelayLine(256), dr = DelayLine(256), g: Float = 1, sum = Float(Limiter.look), w = 0
    let box = allocate(Limiter.look), dqV = allocate(256), dqI = UnsafeMutablePointer<Int>.allocate(capacity: 256)
    var head = 0, tail = 0, t = 0, long = Limiter.look
    /// Three moments between each two samples, twelve taps each, from the newest on.
    private let taps = allocate(36)
    /// How much later a peak between the samples is known.
    private static let wait = 6
    override init(_ k: EffectKind) {
        for i in 0..<Limiter.look { box[i] = 1 }
        for (p, h) in LoudnessMeter.between.enumerated() { for i in 0..<12 { taps[p * 12 + i] = h[i] } }
        super.init(k)
    }
    deinit {
        dl.free()
        dr.free()
        box.deallocate()
        dqV.deallocate()
        dqI.deallocate()
        taps.deallocate()
    }
    override var latency: Int { Limiter.look - 1 }  // every averaged gain then already knows about the sample leaving
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let inG = dbToGainFine(p(0))
        let ceil = dbToGainFine(p(1))
        let rel = pole(p(2))
        var low: Float = 1
        // What's between the samples is known a little later, so the gain is averaged over that much less.
        let tp = p(3) > 0.5
        let span = tp ? Limiter.look - Limiter.wait : Limiter.look
        if span != long {
            long = span
            w = 0
            for k in 0..<Limiter.look { box[k] = g }
            sum = g * Float(span)
        }
        for i in 0..<n {
            let a = l[i] * inG
            let b = r[i] * inG
            dl.write(a)
            dr.write(b)
            var pk = max(abs(a), abs(b))
            if tp {
                for q in 0..<3 {
                    var u: Float = 0
                    var v: Float = 0
                    for k in 0..<12 {
                        u += taps[q * 12 + k] * dl.at(k + 1)
                        v += taps[q * 12 + k] * dr.at(k + 1)
                    }
                    pk = max(pk, max(abs(u), abs(v)))
                }
            }
            let need = pk > ceil ? ceil / pk : 1
            while tail > head, dqV[(tail - 1) & 255] >= need { tail -= 1 }
            dqV[tail & 255] = need
            dqI[tail & 255] = t
            tail += 1
            while dqI[head & 255] <= t - Limiter.look { head += 1 }
            t += 1
            let m = dqV[head & 255]
            g = m < g ? m : g + (m - g) * rel
            if g > m { g = m }
            sum += g - box[w]
            box[w] = g
            w += 1
            if w >= span {
                w = 0
                sum = 0
                for k in 0..<span { sum += box[k] }
            }  // stops rounding error building up
            let q = min(sum / Float(span), 1)
            l[i] = clampf(dl.at(Limiter.look) * q, -ceil, ceil)
            r[i] = clampf(dr.at(Limiter.look) * q, -ceil, ceil)
            low = min(low, q)
        }
        meter.value = gainToDb(low)
    }
}
final class Gate: Effect, @unchecked Sendable {
    var g: Float = 0, hold = 0, env: Float = 0
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let th = dbToGainFine(p(0))
        let at = pole(p(1))
        let rl = pole(p(3))
        let fl = dbToGain(p(4))
        let sl = cx.sideL ?? l
        let srr = cx.sideR ?? r
        for i in 0..<n {
            env = max(max(abs(sl[i]), abs(srr[i])), env * 0.9985)
            if env > th { hold = Int(p(2) * sr) } else if hold > 0 { hold -= 1 }
            let w: Float = env > th || hold > 0 ? 1 : fl
            g += (w - g) * (w > g ? at : rl)
            l[i] *= g
            r[i] *= g
        }
    }
}
final class Transient: Effect, @unchecked Sendable {
    var f: Float = 0, s: Float = 0, s2: Float = 0, g: Float = 1
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let lv = dbToGainFine(p(2))
        let fa = pole(0.0006)
        let sa = pole(0.018)
        let fr = pole(0.03)
        let sr2 = pole(0.35)
        for i in 0..<n {
            let x = max(abs(l[i]), abs(r[i]))
            f += (x - f) * (x > f ? fa : fr)
            s += (x - s) * (x > s ? sa : fr)
            s2 += (x - s2) * (x > s2 ? fa : sr2)
            let a = clampf(gainToDb(f + 1e-4) - gainToDb(s + 1e-4), 0, 18)
            let b = clampf(gainToDb(s2 + 1e-4) - gainToDb(f + 1e-4), 0, 18)
            let w = dbToGainFine(clampf(a * p(0) * 1.2 + b * p(1), -24, 15))
            g += (w - g) * 0.05
            l[i] *= g * lv
            r[i] *= g * lv
        }
    }
}
/// Turns an S down for as long as it lasts. The filter itself bends, like an EQ that somebody rides.
/// It used to take a filtered copy of the highs away from the voice. That copy comes late by a part of a wave, so at the frequency it was set to nothing went away at all.
final class DeEsser: Effect, @unchecked Sendable {
    private var a = SVF(), b = SVF(), c = SVF(), d = SVF(), gr: Float = 0, high: Float = 0, body: Float = 0
    private var l1: Float = 0, l2: Float = 0, r1: Float = 0, r2: Float = 0
    /// How far down an S goes at most, with Amount all the way up. Usual are 3 to 6 dB; much more and it's a lisp.
    static let most: Float = 9
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        a.set(p(0) * 0.7, 0.6)
        b.copyCoefs(a)
        c.set(1800, 0.6)
        d.copyCoefs(c)
        let at = pole(0.0015)
        let rl = pole(0.03)
        let fall = pole(0.008)
        // An S begins far below the frequency it's loudest at. With only its top turned down, the rest of it sounds like a "th".
        let g0 = tan(.pi * clampf(p(0) * 0.3, 16, sr * 0.46) / sr)
        let k: Float = 1.4
        let least = -DeEsser.most * p(2)
        var i = 0
        while i < n {
            let m = min(n, i + 8)
            let q = dbToGainFine(gr * 0.5)
            let g = g0 * q.squareRoot()
            let a1 = 1 / (1 + g * (g + k))
            let a2 = g * a1
            let a3 = g * a2
            let m0 = q * q
            let m1 = k * (1 - q) * q
            let m2 = 1 - q * q
            while i < m {
                let x = l[i]
                let y = r[i]
                let top = max(abs(a.tick(x).hp), abs(b.tick(y).hp))
                let low = max(abs(c.tick(x).lp), abs(d.tick(y).lp))
                high += (top - high) * (top > high ? at : fall)
                body += (low - body) * (low > body ? at : fall)
                let e = gainToDb(high)
                // In a bright vowel the body of the voice is louder than its highs. Only where it isn't, it's an S.
                let s = min(1, max(0, (e - gainToDb(body) + 4) / 6))
                let w = max(least, compCurve(e, p(1), 0.6, 6)) * s
                gr += (w - gr) * (w < gr ? at : rl)
                let v = x - l2
                let v1 = a1 * l1 + a2 * v
                let v2 = l2 + a2 * l1 + a3 * v
                l1 = 2 * v1 - l1
                l2 = 2 * v2 - l2
                l[i] = m0 * x + m1 * v1 + m2 * v2
                let u = y - r2
                let u1 = a1 * r1 + a2 * u
                let u2 = r2 + a2 * r1 + a3 * u
                r1 = 2 * u1 - r1
                r2 = 2 * u2 - r2
                r[i] = m0 * y + m1 * u1 + m2 * u2
                i += 1
            }
        }
        meter.value = gr
    }
}
final class Pump: Effect, @unchecked Sendable {
    var g: Float = 1
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let len = Double(syncBeats(Int(p(0)), cx.bar))
        let db = Double(cx.tempo) / 60 / engineRate
        for i in 0..<n {
            var x = Float(((cx.beat + Double(i) * db) / len + Double(p(3))).truncatingRemainder(dividingBy: 1))
            if x < 0 { x += 1 }
            let u = min(1, x / p(2))
            let w = cx.playing ? 1 - p(1) * (1 - u * u * (3 - 2 * u)) : 1
            g += (w - g) * 0.012
            l[i] *= g
            r[i] *= g
        }
    }
}

// MARK: - Colour

@inline(__always) func shape(_ t: Int, _ x: Float) -> Float {
    switch t {
    case 0: return softclip(x + 0.18) - 0.178  // asymmetric: even harmonics
    case 1: return x / (1 + abs(x) * 0.7)
    case 2: return clampf(x, -0.8, 0.8)
    case 3:
        let y = softclip(x * 2.5)
        return clampf(y * 1.6 - y * y * 0.35, -0.95, 0.95)
    default:
        let q = x * 0.25 + 0.25
        return abs(4 * (q - (q + 0.5).rounded(.down))) - 1  // triangle fold
    }
}
final class Drive: Effect, @unchecked Sendable {
    var pl: Float = 0, pr: Float = 0, tl: Float = 0, tr: Float = 0, dcx = SIMD2<Float>(), dcy = SIMD2<Float>()
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let t = Int(p(0))
        let d = 1 + p(1) * p(1) * 30
        let comp = 1 / (1 + p(1) * p(1) * 30 * 0.22).squareRoot() / (1 + p(1) * 0.6)
        let lv = dbToGainFine(p(3)) * comp
        let mix = p(4)
        let tone = p(2)
        let hi = 1 + max(-0.9, tone)
        let lo = 1 - max(0, tone) * 0.75
        for i in 0..<n {
            let x = l[i] * d
            let y = r[i] * d
            // Evaluating halfway points as well halves the worst aliasing.
            var a = (shape(t, x) + shape(t, (x + pl) * 0.5)) * 0.5
            var b = (shape(t, y) + shape(t, (y + pr) * 0.5)) * 0.5
            pl = x
            pr = y
            let nx = SIMD2(a, b)
            dcy = nx - dcx + dcy * 0.9985
            dcx = nx
            a = dcy.x
            b = dcy.y
            tl += (a - tl) * 0.13
            tr += (b - tr) * 0.13
            a = (tl * lo + (a - tl) * hi) * lv
            b = (tr * lo + (b - tr) * hi) * lv
            l[i] += (a - l[i]) * mix
            r[i] += (b - r[i]) * mix
        }
    }
}
final class Amp: Effect, @unchecked Sendable {
    let f: UnsafeMutablePointer<Biquad>
    var lastX: Float = 0, dcx: Float = 0, dcy: Float = 0
    override init(_ k: EffectKind) {
        f = .allocate(capacity: 10)
        f.initialize(repeating: Biquad(), count: 10)
        super.init(k)
    }
    deinit { f.deallocate() }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let m = Int(p(0))
        let g0: Float = m == 0 ? 1.2 : m == 1 ? 5 : m == 2 ? 14 : 2.2
        let g = g0 * exp2(p(1) * 4.5 - 1)
        let bass = m == 3
        f[0].set(.high, bass ? 35 : 95, 0.7)
        f[1].set(.peak, bass ? 700 : 800, 0.6, m == 2 ? 5 : 2)
        f[2].set(.lowShelf, 130, 0.7, p(2))
        f[3].set(.peak, 620, 0.7, p(3))
        f[4].set(.highShelf, 2600, 0.7, p(4))
        f[5].set(.peak, bass ? 90 : 115, 1.3, 4)
        f[6].set(.peak, bass ? 900 : 2700, 1.1, 4)
        f[7].set(.low, bass ? 3800 : 5200, 0.8)
        f[8].set(.low, bass ? 5000 : 6000, 0.6)
        let lv = dbToGainFine(p(6)) * 0.42 / (0.6 + 0.16 * sqrt(g))
        let cab = p(5) > 0.5
        for i in 0..<n {
            // Amps are mono; the two sides meet at the input jack.
            let x = f[1].tick(f[0].tick((l[i] + r[i]) * 0.5)) * g
            var y = (shape(0, x) + shape(0, (x + lastX) * 0.5)) * 0.5
            lastX = x
            if m == 2 { y = shape(1, y * 3) }
            dcy = y - dcx + dcy * 0.998
            dcx = y
            y = f[4].tick(f[3].tick(f[2].tick(dcy)))
            if cab { y = f[8].tick(f[7].tick(f[6].tick(f[5].tick(y)))) }
            l[i] = y * lv
            r[i] = y * lv
        }
    }
}
final class Crush: Effect, @unchecked Sendable {
    var h: Float = 1, a: Float = 0, b: Float = 0
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let q = exp2(p(0) - 1)
        let step = p(1) / sr
        for i in 0..<n {
            h += step
            if h >= 1 {
                h -= 1
                a = (l[i] * q).rounded() / q
                b = (r[i] * q).rounded() / q
            }
            l[i] += (a - l[i]) * p(2)
            r[i] += (b - r[i]) * p(2)
        }
    }
}
final class LoFi: Effect, @unchecked Sendable {
    var dl = DelayLine(4000), dr = DelayLine(4000), ph: Float = 0, ph2: Float = 0, drift: Float = 0, target: Float = 0, nz = Noise(31),
        lp = (SVF(), SVF()), nl = SVF(), pop: Float = 0, popPan: Float = 0, live: Float = 0, since = 1 << 30
    let sine = Wavetable.sine
    deinit {
        dl.free()
        dr.free()
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        lp.0.set(17000 * exp2(-p(2) * 2.9), 0.65)
        lp.1.copyCoefs(lp.0)
        nl.set(4200, 0.6)
        // Only as far behind as the wobble needs, or lo-fi drums would drag against everything else.
        let sat = 1 + p(2) * 1.6
        let rest = 5 + p(0) * 210 * 1.7 + p(1) * 11
        // The tape runs while music does; its noise shouldn't hang on after Stop.
        var pk: Float = 0
        for i in 0..<n { pk = max(pk, abs(l[i])) }
        since = pk > 0.0005 || cx.playing ? 0 : min(1 << 30, since + n)
        let run: Float = since < 48000 ? 1 : 0
        for i in 0..<n {
            live += (run - live) * 0.0002
            ph += 0.55 / sr
            if ph >= 1 {
                ph -= 1
                target = nz.next()
            }
            ph2 += 7.3 / sr
            if ph2 >= 1 { ph2 -= 1 }
            drift += (target - drift) * 0.00003
            let d = rest + (sinCycles(ph, sine) * 0.7 + drift) * p(0) * 210 + sinCycles(ph2, sine) * p(1) * 11
            dl.write(l[i])
            dr.write(r[i])
            var a = lp.0.tick(softclip(dl.read(d) * sat) / sat).lp
            var b = lp.1.tick(softclip(dr.read(d) * sat) / sat).lp
            let h = nl.tick(nz.next()).lp * p(3) * p(3) * 0.03 * live
            a += h
            b += h * 0.8
            if nz.unit() < p(4) * p(4) * 0.0006 {
                pop = nz.next() * 0.35 * p(4)
                popPan = nz.unit()
            }
            a += pop * popPan * live
            b += pop * (1 - popPan) * live
            pop *= -0.72
            l[i] = a
            r[i] = b
        }
    }
}

// MARK: - Movement

final class Chorus: Effect, @unchecked Sendable {
    var dl = DelayLine(3000), dr = DelayLine(3000), ph: Float = 0
    let sine = Wavetable.sine
    deinit {
        dl.free()
        dr.free()
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let inc = p(0) / sr
        let d = p(1) * 220
        let w = p(2)
        let m = p(3)
        let dry = 1 - m * 0.45
        for i in 0..<n {
            dl.write(l[i])
            dr.write(r[i])
            ph += inc
            if ph >= 1 { ph -= 1 }
            let a = dl.read(520 + d * sinCycles(ph, sine))
            let b = dr.read(610 + d * sinCycles(ph + 0.25, sine))
            let c = (dl.read(790 + d * sinCycles(ph * 1 + 0.55, sine)) + dr.read(870 + d * sinCycles(ph + 0.8, sine))) * 0.5
            let x = a + c * 0.7
            let y = b - c * 0.7 * w + c * 0.7 * (1 - w)
            l[i] = l[i] * dry + (x + (y - x) * (1 - w) * 0.5) * m * 0.7
            r[i] = r[i] * dry + (y + (x - y) * (1 - w) * 0.5) * m * 0.7
        }
    }
}
final class Flanger: Effect, @unchecked Sendable {
    var dl = DelayLine(1024), dr = DelayLine(1024), ph: Float = 0, fl: Float = 0, fr: Float = 0
    let sine = Wavetable.sine
    deinit {
        dl.free()
        dr.free()
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        for i in 0..<n {
            ph += p(0) / sr
            if ph >= 1 { ph -= 1 }
            dl.write(l[i] + fl * p(2))
            dr.write(r[i] + fr * p(2))
            fl = dl.read(20 + 180 * p(1) * (1 + sinCycles(ph, sine)))
            fr = dr.read(20 + 180 * p(1) * (1 + sinCycles(ph + 0.22, sine)))
            let m = p(3)
            l[i] = l[i] * (1 - m * 0.4) + fl * m * 0.8
            r[i] = r[i] * (1 - m * 0.4) + fr * m * 0.8
        }
    }
}
final class Phaser: Effect, @unchecked Sendable {
    let z = allocate(12)
    var ph: Float = 0, fl: Float = 0, fr: Float = 0
    let sine = Wavetable.sine
    deinit { z.deallocate() }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        ph += p(0) * Float(n) / sr
        ph -= ph.rounded(.down)
        @inline(__always) func co(_ x: Float) -> Float {
            let t = tan(.pi * 700 * exp2(sinCycles(x, sine) * p(1) * 2.2) / sr)
            return (t - 1) / (t + 1)
        }
        let ca = co(ph)
        let cb = co(ph + 0.2)
        for i in 0..<n {
            var a = l[i] + fl * p(2)
            var b = r[i] + fr * p(2)
            for k in 0..<6 {
                let y = ca * a + z[k]
                z[k] = a - ca * y
                a = y
                let q = cb * b + z[k + 6]
                z[k + 6] = b - cb * q
                b = q
            }
            fl = a
            fr = b
            let m = p(3) * 0.7
            l[i] = l[i] * (1 - m * 0.4) + a * m
            r[i] = r[i] * (1 - m * 0.4) + b * m
        }
    }
}
final class Tremolo: Effect, @unchecked Sendable {
    var gl: Float = 1, gr: Float = 1
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let len = Double(syncBeats(Int(p(0)), cx.bar))
        let db = Double(cx.tempo) / 60 / engineRate
        let k = 1 + p(3) * p(3) * 20
        for i in 0..<n {
            let x = Float(((cx.beat + Double(i) * db) / len).truncatingRemainder(dividingBy: 1))
            let w = softclip(cos(2 * .pi * x) * k) / softclip(k)
            let a = 1 - p(1) * 0.5 * (1 - w)
            let b = 1 - p(1) * 0.5 * (1 - w * (1 - 2 * p(2)))
            gl += (a - gl) * 0.02
            gr += (b - gr) * 0.02
            l[i] *= gl
            r[i] *= gr
        }
    }
}
final class Rotary: Effect, @unchecked Sendable {
    var dl = DelayLine(1024), dd = DelayLine(1024), hp: Float = 0, lp: Float = 0, hs: Float = 1, ls: Float = 1, x = SVF()
    let sine = Wavetable.sine
    deinit {
        dl.free()
        dd.free()
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let fast = p(0) > 0.5
        let th: Float = fast ? 6.7 : 0.8
        let tl: Float = fast ? 5.8 : 0.66
        let dt = Float(n) / sr
        // The rotors take time to spin up and down; the drum is heavier.
        hs += (th - hs) * min(1, dt * 1.6)
        ls += (tl - ls) * min(1, dt * 0.55)
        x.set(800, 0.6)
        let g = 1 + p(2) * 7
        let d = p(1)
        let m = p(3)
        for i in 0..<n {
            let s = softclip((l[i] + r[i]) * 0.5 * g) / (1 + p(2) * 2)
            let o = x.tick(s)
            hp += hs / sr
            if hp >= 1 { hp -= 1 }
            lp += ls / sr
            if lp >= 1 { lp -= 1 }
            dl.write(s - o.lp)
            dd.write(o.lp)
            let a = sinCycles(hp, sine)
            let b = sinCycles(hp + 0.25, sine)
            let c = sinCycles(lp, sine)
            let hl = dl.read(60 + 26 * d * a) * (1 + 0.55 * d * b)
            let hr = dl.read(60 + 26 * d * b) * (1 + 0.55 * d * -a)
            let lo = dd.read(40 + 10 * d * c)
            l[i] += ((hl + lo * (1 + 0.25 * d * c)) * 1.2 - l[i]) * m
            r[i] += ((hr + lo * (1 - 0.25 * d * c)) * 1.2 - r[i]) * m
        }
    }
}
final class BeatRepeat: Effect, @unchecked Sendable {
    static let most = 90000
    var dl = DelayLine(BeatRepeat.most), dr = DelayLine(BeatRepeat.most), since = 0, slice = 1, on = false, g: Float = 0
    /// The slice that was caught. It's kept apart from what goes on arriving, so it can be repeated for as long as it takes.
    let kept = allocate(BeatRepeat.most * 2)
    deinit {
        dl.free()
        dr.free()
        kept.deallocate()
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let spb = 60 / Double(cx.tempo) * engineRate
        let every = Double(syncBeats(Int(p(1)), cx.bar))
        for i in 0..<n {
            let x = ((cx.beat + Double(i) / spb) / every).truncatingRemainder(dividingBy: 1)
            let want = cx.playing && x > 1 - Double(p(2))
            if want && !on {
                on = true
                since = 0
                slice = max(1, min(BeatRepeat.most, Int(Double(syncBeats(Int(p(0)), cx.bar)) * spb)))
            } else if !want {
                on = false
            }
            dl.write(l[i])
            dr.write(r[i])
            if on {
                let at = since % slice
                let k = since / slice
                since += 1
                if k == 0 {
                    kept[at * 2] = dl.at(slice + 1)
                    kept[at * 2 + 1] = dr.at(slice + 1)
                }
                let e = Float(min(1, Double(min(at, slice - at)) / 64)) * pow(1 - p(3), Float(k))
                g += (p(4) - g) * 0.02
                l[i] = l[i] * (1 - g) + kept[at * 2] * e * g
                r[i] = r[i] * (1 - g) + kept[at * 2 + 1] * e * g
            } else if g > 0.0001 {
                g *= 0.98
                l[i] *= 1 - g
                r[i] *= 1 - g
            }
        }
    }
}

// MARK: - Space

final class Delay: Effect, @unchecked Sendable {
    var dl = DelayLine(400_000), dr = DelayLine(400_000), t: Float = 0, tr: Float = 0, ph: Float = 0, a = (SVF(), SVF(), SVF(), SVF()),
        env: Float = 0
    let sine = Wavetable.sine
    deinit {
        dl.free()
        dr.free()
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let want = min(390_000, syncBeats(Int(p(0)), cx.bar) * 60 / cx.tempo * sr)
        let own = Int(p(8))
        let other = own == 0 ? want : min(390_000, syncBeats(own - 1, cx.bar) * 60 / cx.tempo * sr)
        let tape = p(9)
        let fb = p(1)
        let pp = p(2) > 0.5
        let m = p(7)
        if t == 0 {
            t = want
            tr = other
        }
        a.0.set(p(3), 0.6)
        a.1.copyCoefs(a.0)
        a.2.set(p(4), 0.6)
        a.3.copyCoefs(a.2)
        for i in 0..<n {
            t += (want - t) * 0.0004
            tr += (other - tr) * 0.0004
            ph += 0.4 / sr
            if ph >= 1 { ph -= 1 }
            let sway = sinCycles(ph, sine) * p(5) * 60
            var x = a.2.tick(a.0.tick(dl.read(max(2, t + sway))).hp).lp
            var y = a.3.tick(a.1.tick(dr.read(max(2, tr + sway))).hp).lp
            if tape > 0.001 {
                // Every time round it gets a little thicker, as on tape.
                x += (softclip(x * (1 + tape * 5) + tape * 0.08) / (1 + tape * 2.5) - x) * tape
                y += (softclip(y * (1 + tape * 5) + tape * 0.08) / (1 + tape * 2.5) - y) * tape
            }
            env += (max(abs(l[i]), abs(r[i])) - env) * (max(abs(l[i]), abs(r[i])) > env ? 0.01 : 0.0001)
            if pp {
                let s = (l[i] + r[i]) * 0.6
                dl.write(s + softclip(y * fb))
                dr.write(softclip(x * fb))
            } else {
                dl.write(l[i] + softclip(x * fb))
                dr.write(r[i] + softclip(y * fb))
            }
            let k = m * (1 - p(6) * min(1, env * 4))
            let dry = min(1, 2 - 2 * m)
            l[i] = l[i] * dry + x * k
            r[i] = r[i] * dry + y * k
        }
    }
}
/// Eight-line feedback delay network with input diffusion and slowly moving taps.
final class Reverb: Effect, @unchecked Sendable {
    typealias V = SIMD8<Float>
    var pre = DelayLine(12000), ap: UnsafeMutablePointer<DelayLine>, ln: UnsafeMutablePointer<DelayLine>
    var lp = V.zero, ph: Float = 0, hl = SVF(), hr = SVF(), size: Float = 1, sh = DelayLine(9000), shp: Float = 0, shl: Float = 0
    let sine = Wavetable.sine
    static let base = V(1103, 1327, 1559, 1811, 2069, 2333, 2621, 2917)
    override init(_ k: EffectKind) {
        ap = .allocate(capacity: 8)
        ln = .allocate(capacity: 8)
        for i in 0..<8 {
            (ap + i).initialize(to: DelayLine(1400))
            (ln + i).initialize(to: DelayLine(9000))
        }
        super.init(k)
    }
    deinit {
        pre.free()
        sh.free()
        for i in 0..<8 {
            ap[i].free()
            ln[i].free()
        }
        ap.deallocate()
        ln.deallocate()
    }
    @inline(__always) func allpass(_ i: Int, _ x: Float, _ d: Int, _ g: Float) -> Float {
        let z = ap[i].at(d)
        let y = z - g * x
        ap[i].write(x + g * y)
        return y
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let type = Int(p(0))
        let want: Float
        let diff: Float
        switch type {
        case 0:
            want = 0.42
            diff = 0.55
        case 1:
            want = 0.72
            diff = 0.72
        case 2:
            want = 1.35
            diff = 0.65
        case 3:
            want = 2.3
            diff = 0.68
        default:
            want = 1.7
            diff = 0.7
        }
        if size != want {
            size += (want - size) * 0.01
            if abs(size - want) < 0.002 { size = want }
        }
        let len = Reverb.base * size
        var g = V.zero
        for k in 0..<8 { g[k] = exp(-6.91 * len[k] / (p(1) * sr)) }
        let dc = 0.08 + p(3) * 0.78
        let pd = max(1, Int(p(2) * sr))
        let m = p(6)
        let w = p(5)
        let dry = min(1, 2 - 2 * m)
        let wet = m * (type == 0 ? 0.62 : 0.5)
        let sp = min(1.4, sqrt(size))
        hl.set(p(4), 0.7)
        hr.copyCoefs(hl)
        ph += 0.31 * Float(n) / sr
        ph -= ph.rounded(.down)
        var md = V.zero
        for k in 0..<8 { md[k] = len[k] + sinCycles(ph * Float(k % 3 + 1) + Float(k) * 0.13, sine) * 7 + 8 }
        for i in 0..<n {
            pre.write((l[i] + r[i]) * 0.5)
            let x0 = pre.at(pd) + shl
            let s = (l[i] - r[i]) * 0.35
            var a = allpass(1, allpass(0, x0 + s, Int(142 * sp), diff), Int(379 * sp), diff)
            var b = allpass(3, allpass(2, x0 - s, Int(151 * sp), diff), Int(397 * sp), diff)
            a = allpass(4, a, Int(107 * sp), diff * 0.8)
            b = allpass(5, b, Int(113 * sp), diff * 0.8)
            var o = V.zero
            for k in 0..<8 { o[k] = ln[k].linear(md[k]) }
            lp += (o - lp) * (1 - dc)
            // Householder reflection mixes every line into every other without gain.
            let y = lp * g
            let h = y - V(repeating: y.sum() * 0.25)
            let inp = V(a, b, a, b, -a, -b, a, -b) * 0.35
            let z = h + inp
            for k in 0..<8 { ln[k].write(z[k]) }
            var u = o[0] - o[2] + o[4] + o[6] * 0.8
            var v = o[1] + o[3] - o[5] + o[7] * 0.8
            u = hl.tick(u).hp
            v = hr.tick(v).hp
            if type == 4 {
                // Octave-up grains fed back in: the shimmer.
                sh.write((u + v) * 0.5)
                shp += 1 / 3600
                if shp >= 1 { shp -= 1 }
                let q = shp + 0.5 >= 1 ? shp - 0.5 : shp + 0.5
                shl = softclip(
                    (sh.linear(3700 - shp * 3600) * sinCycles(shp * 0.5, sine) + sh.linear(3700 - q * 3600) * sinCycles(q * 0.5, sine))
                        * 0.16)
            } else {
                shl = 0
            }
            let c = (u + v) * 0.5
            l[i] = l[i] * dry + (c + (u - c) * w) * wet
            r[i] = r[i] * dry + (c + (v - c) * w) * wet
        }
    }
}
final class PitchShift: Effect, @unchecked Sendable {
    var dl = DelayLine(16000), dr = DelayLine(16000), ph: Float = 0
    let sine = Wavetable.sine
    deinit {
        dl.free()
        dr.free()
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let shift = p(0) + p(1) / 100
        let still = abs(shift) < 0.005
        let ratio = semis(shift)
        let win = p(2) * sr
        let inc = (1 - ratio) / win
        let m = p(3)
        for i in 0..<n {
            dl.write(l[i])
            dr.write(r[i])
            ph += inc
            ph -= ph.rounded(.down)
            // With nothing to shift, two places standing still would cancel some tones. It settles on one of them.
            if still {
                ph += ((ph < 0.25 ? 0 : ph < 0.75 ? 0.5 : 1) - ph) * 0.001
                if ph >= 1 { ph = 0 }
            }
            let q = ph + 0.5 >= 1 ? ph - 0.5 : ph + 0.5
            let a = sinCycles(ph * 0.5, sine)
            let b = sinCycles(q * 0.5, sine)
            let d1 = 2 + ph * win
            let d2 = 2 + q * win
            let x = dl.linear(d1) * a * a + dl.linear(d2) * b * b
            let y = dr.linear(d1) * a * a + dr.linear(d2) * b * b
            l[i] += (x - l[i]) * m
            r[i] += (y - r[i]) * m
        }
    }
}
final class Width: Effect, @unchecked Sendable {
    var f = SVF()
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        f.set(p(1), 0.6)
        // Before anything else, so a badly wired microphone is right again for the width.
        if p(2) > 0.5 {
            for i in 0..<n {
                let x = l[i]
                l[i] = r[i]
                r[i] = x
            }
        }
        if p(3) > 0.5 { for i in 0..<n { l[i] = -l[i] } }
        if p(4) > 0.5 { for i in 0..<n { r[i] = -r[i] } }
        for i in 0..<n {
            let m = (l[i] + r[i]) * 0.5
            var s = (l[i] - r[i]) * 0.5 * p(0)
            s = f.tick(s).hp
            l[i] = m + s
            r[i] = m - s
        }
    }
}
