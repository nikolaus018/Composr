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
    public func macroDefault(_ i: Int, _ s: Sound) -> Float {
        guard i < macros.count, let t = macros[i].targets.first, let spec = specs.first(where: { $0.id == t.param }) else { return 0.5 }
        return base(t.param, s, spec)
    }
    /// The values actually sent to the instrument.
    public func resolve(_ s: Sound) -> [String: Float] {
        var out: [String: Float] = [:]
        for spec in specs {
            var n = base(spec.id, s, spec)
            var touched = false
            for (i, m) in macros.enumerated() {
                if let v = s.macros[i], let t = m.targets.first(where: { $0.param == spec.id }) {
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
