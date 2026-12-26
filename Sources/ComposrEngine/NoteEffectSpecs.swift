import ComposrCore

extension NoteEffect.Kind {
    /// The controls, as the settings panel and Claude see them.
    public var specs: [ParamSpec] {
        func d(_ k: String) -> Float { Float(defaults[k]!) }
        return switch self {
        case .transpose:
            [ParamSpec("semitones", "Semitones", -36, 36, d("semitones"), .integer), .flag("fit", "Stay in Key", d("fit") > 0.5)]
        case .chord: [.pick("shape", "Chord", NoteEffect.shapes, Int(d("shape"))), .pick("inversion", "Inversion", NoteEffect.inversions)]
        case .arp:
            [
                .pick("rate", "Rate", NoteEffect.rates.map(\.name), Int(d("rate"))), .pick("order", "Order", NoteEffect.orders),
                ParamSpec("octaves", "Octaves", 1, 4, d("octaves"), .integer),
                ParamSpec("gate", "Note Length", 0.05, 1.5, d("gate"), .linear, "%"),
            ]
        case .velocity:
            [
                ParamSpec("low", "Softest", 0, 1, d("low"), .linear, "%"), ParamSpec("high", "Hardest", 0, 1, d("high"), .linear, "%"),
                ParamSpec("random", "Random", 0, 1, d("random"), .linear, "%"),
            ]
        }
    }
}
