import ComposrCore
import Foundation

public struct MacroTarget: Sendable {
    public var param: String
    public var amount: Float
}
/// A front-panel control. It moves one main parameter across its range and pulls others along with it.
public struct Macro: Sendable, Identifiable {
    public var name: String, targets: [MacroTarget]
    public var id: String { name }
    init(_ name: String, _ main: String, _ more: [(String, Float)] = []) {
        self.name = name
        targets = [MacroTarget(param: main, amount: 1)] + more.map { MacroTarget(param: $0.0, amount: $0.1) }
    }
}

public struct Preset: Sendable, Identifiable {
    public enum Engine: Sendable {
        case synth, fm, modal, string
        case drums(DrumKit)
        case sampler
        case samples([String])
    }
    public var id: String { name }
    public var name: String, category: String, tags: [String]
    public var engine: Engine
    public var params: [String: Float]
    public var macros: [Macro]
    public var effects: [EffectSlot]
    /// Comfortable register, used when auditioning and for chord voicing.
    public var center: Int
    public var articulation: Articulation

    public var specs: [ParamSpec] {
        switch engine {
        case .synth: SynthInstrument.specs
        case .fm: FMInstrument.specs
        case .modal: ModalInstrument.specs
        case .string: StringInstrument.specs
        case .sampler: SamplerInstrument.specs
        case .samples: SampleInstrument.specs
        case .drums(let k): DrumInstrument.specs(k)
        }
    }
    public var isDrums: Bool { if case .drums = engine { true } else { false } }
    public var engineName: String {
        switch engine {
        case .synth: "Wavetable"
        case .fm: "FM"
        case .modal: "Struck & ringing"
        case .string: "Plucked string"
        case .drums: "Drum synthesis"
        case .sampler: "Sampler"
        case .samples: "Recorded"
        }
    }
    func make(wait: Bool = false) -> Instrument {
        switch engine {
        case .synth, .sampler: SynthInstrument()
        case .fm: FMInstrument()
        case .modal: ModalInstrument()
        case .string: StringInstrument()
        case .drums(let k): DrumInstrument(k)
        case .samples(let p): SampleInstrument(p, wait: wait)
        }
    }

    /// Normalised base value of a parameter: the user's override, or the preset, or the default.
    func base(_ id: String, _ s: Sound, _ spec: ParamSpec) -> Float {
        spec.normalized(s.params[id].map { Float($0) } ?? params[id] ?? spec.def)
    }
    /// The setting that does the work of a main control where its own can't. Width pulls several voices apart, and with one voice per note it had nothing to pull. Glide did nothing where notes ring together, Growl nothing where the fourth operator is off.
    /// It's a setting of its own, so songs in which one of these was turned in vain still sound the way they were left.
    public func stand(_ i: Int, _ s: Sound) -> String? {
        func now(_ k: String) -> Float { s.params[k].map { Float($0) } ?? params[k] ?? specs.first { $0.id == k }?.def ?? 0 }
        switch (engine, macros.indices.contains(i) ? macros[i].targets.first?.param : nil) {
        case (.synth, "detune") where now("unison") < 1.5: return "wide"
        case (.synth, "glide") where now("mono") < 0.5: return "chordGlide"
        case (.fm, "feedback") where (params["lev4"] ?? 0) < 0.15: return "growl"
        default: return nil
        }
    }
    /// The settings that do something on this sound as it stands. A marimba has no strings to detune, and a single voice nothing to spread.
    public func shown(_ s: Sound) -> [ParamSpec] {
        func now(_ k: String) -> Float { s.params[k].map { Float($0) } ?? params[k] ?? specs.first { $0.id == k }?.def ?? 0 }
        var idle: Set<String> = []
        switch engine {
        case .modal: if now("model") > 2.5 { idle = ["strike", "detune", "stiff"] }
        case .fm: if (params["lev4"] ?? 0) >= 0.15, now("growl") < 0.001 { idle = ["growl"] }
        case .synth:
            if now("unison") < 1.5 { idle = ["detune", "spread"] } else if now("wide") < 0.001 { idle = ["wide"] }
            idle.insert(now("mono") < 0.5 ? "glide" : "chordGlide")
        case .samples(let ids): if !ids.allSatisfy(SampleInstrument.plucked.contains) { idle = ["vary"] }
        default: break
        }
        return specs.filter { !idle.contains($0.id) }
    }
    /// What a main control moves on this sound.
    public func targets(_ i: Int, _ s: Sound) -> [MacroTarget] {
        stand(i, s).map { [MacroTarget(param: $0, amount: 1)] } ?? macros[i].targets
    }
    /// Where a main control stands, from 0 to 1.
    public func level(_ i: Int, _ s: Sound) -> Double {
        (stand(i, s) == nil ? s.macros[i] : nil) ?? Double(macroDefault(i, s))
    }
    /// Turns a main control.
    public func turn(_ i: Int, to v: Double, _ s: inout Sound) {
        guard let k = stand(i, s), let sp = specs.first(where: { $0.id == k }) else {
            s.macros[i] = v
            return
        }
        s.params[k] = Double(sp.value(Float(v)))
        s.macros[i] = nil
    }
    public func macroDefault(_ i: Int, _ s: Sound) -> Float {
        guard i < macros.count, let t = targets(i, s).first, let spec = specs.first(where: { $0.id == t.param }) else { return 0.5 }
        return base(t.param, s, spec)
    }
    /// The values actually sent to the instrument.
    public func resolve(_ s: Sound) -> [String: Float] {
        var out: [String: Float] = [:]
        let idle = macros.indices.filter { s.macros[$0] != nil && stand($0, s) != nil }
        for spec in specs {
            var n = base(spec.id, s, spec)
            var touched = false
            for (i, m) in macros.enumerated() {
                if let v = s.macros[i], !idle.contains(i), let t = m.targets.first(where: { $0.param == spec.id }) {
                    n += (Float(v) - macroDefault(i, s)) * t.amount
                    touched = true
                }
            }
            out[spec.id] = touched ? spec.value(n) : s.params[spec.id].map { Float($0) } ?? params[spec.id] ?? spec.def
        }
        return out
    }
}

public enum Library {
    public static let presets: [Preset] = Presets.all.map(levelled)
    /// Applies the measured trim, so switching sounds doesn't jump in volume.
    private static func levelled(_ p: Preset) -> Preset {
        var p = p
        guard let t = Trims.db[p.name] else { return p }
        if let i = p.effects.firstIndex(where: { $0.type == "amp" }) {
            p.effects[i].params["level", default: 0] += t
        } else {
            p.params["level", default: 0] += Float(t)
        }
        return p
    }
    static let byName = Dictionary(uniqueKeysWithValues: presets.map { ($0.name, $0) })
    public static func preset(_ name: String) -> Preset { byName[name] ?? presets[0] }
    public static func exists(_ name: String) -> Bool { byName[name] != nil }
    public static let categories: [String] = {
        var seen: [String] = []
        for p in presets where !seen.contains(p.category) { seen.append(p.category) }
        return seen
    }()
    public static let tags: [String] = Array(Set(presets.flatMap(\.tags))).sorted()
    public static func search(_ q: String, category: String? = nil, tag: String? = nil) -> [Preset] {
        let words = q.lowercased().split(separator: " ")
        return presets.filter { p in
            (category == nil || p.category == category) && (tag == nil || p.tags.contains(tag!))
                && words.allSatisfy { w in
                    p.name.lowercased().contains(w) || p.category.lowercased().contains(w) || p.tags.contains { $0.contains(w) }
                }
        }
    }
}

extension Library {
    /// A starting point as a playable song, with each sound's own effects in place.
    public static func song(_ s: Starter, named n: String? = nil) -> Song {
        var o = s.song(named: n)
        for i in o.tracks.indices {
            if let p = o.tracks[i].sound?.preset {
                o.tracks[i].effects = preset(p).effects.map { EffectSlot($0.type, $0.params) } + o.tracks[i].effects
            }
        }
        return o
    }
}
extension Library { public static func trim(_ n: String) -> Double { Trims.db[n] ?? 0 } }
