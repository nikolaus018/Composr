import Foundation

public struct ParamSpec: Sendable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case linear, log
        case choice([String])
        case toggle, integer
    }
    public var id: String, name: String, group: String
    public var min: Float, max: Float, def: Float
    public var kind: Kind, unit: String

    public init(
        _ id: String, _ name: String, _ min: Float, _ max: Float, _ def: Float, _ kind: Kind = .linear, _ unit: String = "",
        group: String = ""
    ) {
        self.id = id
        self.name = name
        self.min = min
        self.max = max
        self.def = def
        self.kind = kind
        self.unit = unit
        self.group = group
    }
    public static func pick(_ id: String, _ name: String, _ options: [String], _ def: Int = 0, group: String = "") -> ParamSpec {
        ParamSpec(id, name, 0, Float(options.count - 1), Float(def), .choice(options), group: group)
    }
    public static func flag(_ id: String, _ name: String, _ on: Bool = false, group: String = "") -> ParamSpec {
        ParamSpec(id, name, 0, 1, on ? 1 : 0, .toggle, group: group)
    }
    public func normalized(_ v: Float) -> Float {
        guard max > min else { return 0 }
        if kind == .log { return clampf(Foundation.log(Swift.max(v, min) / min) / Foundation.log(max / min), 0, 1) }
        return clampf((v - min) / (max - min), 0, 1)
    }
    public func value(_ n: Float) -> Float {
        let n = clampf(n, 0, 1)
        switch kind {
        case .log: return min * pow(max / min, n)
        case .linear: return min + (max - min) * n
        default: return (min + (max - min) * n).rounded()
        }
    }
    /// Where nothing happens, for controls that go both ways from there. From 0 to 1, like the slider.
    public var middle: Double? { kind == .linear && min < 0 && max > 0 ? Double(normalized(0)) : nil }
    public func text(_ v: Float) -> String {
        switch kind {
        case .choice(let o): return o[Swift.max(0, Swift.min(o.count - 1, Int(v.rounded())))]
        case .toggle: return v > 0.5 ? "On" : "Off"
        case .integer: return "\(Int(v.rounded()))\(unit.isEmpty ? "" : " " + unit)"
        default:
            switch unit {
            case "Hz": return v >= 1000 ? String(format: "%.1f kHz", v / 1000) : String(format: v < 20 ? "%.2f Hz" : "%.0f Hz", v)
            case "s": return v < 1 ? String(format: v < 0.01 ? "%.1f ms" : "%.0f ms", v * 1000) : String(format: "%.2f s", v)
            case "%": return "\(Int((v * 100).rounded()))%"
            case "dB": return v <= -59.9 ? "−∞ dB" : abs(v) < 0.05 ? "0.0 dB" : String(format: "%+.1f dB", v)
            default: return String(format: "%.2f", v) + (unit.isEmpty ? "" : " " + unit)
            }
        }
    }
}

/// Live parameter values. Main writes targets; the audio thread glides towards them so edits never click.
/// Plain numbers on purpose: one is always written whole, and reading the old one for one more block does no harm. It's the only thing Thread Sanitizer reports in the running app.
public final class ParamBlock: @unchecked Sendable {
    public let specs: [ParamSpec]
    let index: [String: Int]
    let target: Buf, value: Buf
    private let stepped: UnsafeMutablePointer<Bool>
    private let count: Int
    private var fresh = true

    init(_ specs: [ParamSpec]) {
        self.specs = specs
        count = specs.count
        index = Dictionary(uniqueKeysWithValues: specs.enumerated().map { ($1.id, $0) })
        target = allocate(count + 1)
        value = allocate(count + 1)
        stepped = .allocate(capacity: count + 1)
        for (i, s) in specs.enumerated() {
            target[i] = s.def
            value[i] = s.def
            stepped[i] = !(s.kind == .linear || s.kind == .log)
        }
    }
    deinit {
        target.deallocate()
        value.deallocate()
        stepped.deallocate()
    }

    /// Main side. Anything not listed returns to its default; `skip` lists parameters automation is driving.
    func apply(_ v: [String: Float], skip: Set<String> = []) {
        for (i, s) in specs.enumerated() where !skip.contains(s.id) { target[i] = clampf(v[s.id] ?? s.def, s.min, s.max) }
    }
    /// Audio side, once per block.
    @inline(__always) func smooth() {
        if fresh {
            value.update(from: target, count: count)
            fresh = false
            return
        }
        for i in 0..<count { value[i] = stepped[i] ? target[i] : value[i] + (target[i] - value[i]) * 0.25 }
    }
    @inline(__always) subscript(_ i: Int) -> Float { value[i] }
}
