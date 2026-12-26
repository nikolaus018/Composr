import Foundation

/// What a player's hands do besides the keys, through a region: pitch wheel, modulation wheel and sustain pedal.
public struct ControlLane: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case bend, mod, sustain
        public var title: String {
            switch self {
            case .bend: "Pitch Bend"
            case .mod: "Modulation"
            case .sustain: "Sustain"
            }
        }
        /// Where it rests when nobody touches it.
        public var rest: Double { self == .bend ? 0.5 : 0 }
    }
    public var kind: Kind
    /// Places in beats of the region. Values from 0 to 1; the pitch wheel rests at 0.5.
    public var points: [AutomationPoint]
    public init(_ kind: Kind, _ points: [AutomationPoint] = []) {
        self.kind = kind
        self.points = points
    }
    public func value(at b: Double) -> Double {
        guard let f = points.first, b >= f.beat - 1e-9 else { return kind.rest }
        return AutomationLane(target: "", points: points).value(at: b) ?? kind.rest
    }
    /// Puts something new between two beats. What's outside stays as it was.
    public mutating func write(_ new: [AutomationPoint], from a: Double, to b: Double) {
        let before = value(at: a - 0.001)
        let after = value(at: b + 0.001)
        var p = points.filter { $0.beat < a - 0.001 }
        if a > 0.01, abs(before - (new.first?.value ?? before)) > 0.01 { p.append(AutomationPoint(max(0, a - 0.002), before)) }
        p += new.sorted { $0.beat < $1.beat }
        if points.contains(where: { $0.beat > b + 0.001 }) || abs(after - (new.last?.value ?? after)) > 0.01 {
            p.append(AutomationPoint(b + 0.002, after))
        }
        p += points.filter { $0.beat > b + 0.003 }
        points = p
    }
    /// Every step on the way from one beat to another, close enough together that nobody hears them. The last one lets go.
    public func steps(from a: Double, to b: Double, every d: Double = 1.0 / 96) -> [(beat: Double, value: Double)] {
        let q = points.sorted { $0.beat < $1.beat }
        guard let f = q.first, b > a else { return [] }
        let me = ControlLane(kind, q)
        var o: [(beat: Double, value: Double)] = []
        if a > f.beat { o.append((a, me.value(at: a))) }
        for (i, p) in q.enumerated() where p.beat < b {
            if p.beat >= a { o.append((p.beat, p.value)) }
            guard kind != .sustain, !p.hold, i + 1 < q.count, q[i + 1].beat > a, abs(q[i + 1].value - p.value) > 0.001 else { continue }
            let to = min(b, q[i + 1].beat)
            for x in stride(from: max(a, p.beat) + d, to: to - 1e-6, by: d) { o.append((x, me.value(at: x))) }
        }
        // Let go where the region ends, or the next one would be out of tune.
        if let l = o.last, abs(l.value - kind.rest) > 1e-6 { o.append((max(l.beat, b - 0.0005), kind.rest)) }
        return o
    }
    /// Moved in time and cut to a length.
    func cut(from a: Double, to b: Double) -> ControlLane {
        var o = ControlLane(kind)
        guard !points.isEmpty else { return o }
        // What leads up to the cut goes on from there, bent as before; before the first point nothing moves.
        let i = points.lastIndex { $0.beat <= a + 1e-6 }
        o.points =
            [AutomationPoint(0, value(at: a), curve: i.map { points[$0].curve } ?? 0, hold: i.map { points[$0].hold } ?? true)]
            + points.filter { $0.beat > a + 1e-6 && $0.beat < b - 1e-6 }.map {
                var q = $0
                q.beat -= a
                return q
            }
        return o
    }
}
extension Part {
    public func control(_ k: ControlLane.Kind) -> ControlLane? { controls?.first { $0.kind == k } }
    public mutating func setControl(_ l: ControlLane) {
        var c = (controls ?? []).filter { $0.kind != l.kind }
        if l.points.contains(where: { abs($0.value - l.kind.rest) > 0.004 }) { c.append(l) }
        controls = c.isEmpty ? nil : c
    }
}
