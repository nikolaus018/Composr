import ComposrEngine
import Foundation

/// Takes a finished recording apart into the instruments it's made of.
public enum Splitting {
    /// What each part is called, and which of the model's instruments go into it.
    static let parts: [(name: String, from: [String])] = [
        ("Voice", ["vocals"]), ("Drums", ["drums"]), ("Bass", ["bass"]), ("Guitar", ["guitar"]), ("Piano", ["piano"]), ("Rest", ["other"]),
    ]
    /// - Parameter x: one or two channels at the engine's rate.
    /// - Returns: the parts that really play something, as long as what went in. Together they sound like it.
    public static func run(_ x: [[Float]], progress: @escaping (Double) -> Void) throws -> [(name: String, sound: [[Float]])] {
        guard let n = x.first?.count, n > Int(engineRate) else { throw AudioIOError.empty }
        let two = x.count > 1 ? x : [x[0], x[0]]
        let low = try AudioFiles.convert(two, from: engineRate, to: listenRate)
        let got = try StemSplitter().split(Stereo(left: low[0], right: low[1]), progress: progress)
        let whole = Exporter.measure(two).integrated
        var o: [(name: String, sound: [[Float]])] = []
        var rest: [[Float]]?
        for p in parts {
            var y: [[Float]]?
            for s in p.from.compactMap({ got[$0] }) {
                y = y.map { [zip($0[0], s.left).map { $0 + $1 }, zip($0[1], s.right).map { $0 + $1 }] } ?? [s.left, s.right]
            }
            guard let y else { continue }
            let z = try AudioFiles.convert(y, from: listenRate, to: engineRate).map {
                Array($0.prefix(n)) + [Float](repeating: 0, count: max(0, n - $0.count))
            }
            // What's 30 dB below the rest is only a trace of the others. It goes to what's left over, so nothing is lost.
            if Exporter.measure(z).integrated > whole - 30 || p.name == "Rest" && rest != nil {
                o.append((p.name, z))
            } else {
                rest = rest.map { r in r.indices.map { c in zip(r[c], z[c]).map { $0 + $1 } } } ?? z
            }
        }
        if let rest, let i = o.indices.last { o[i].sound = o[i].sound.indices.map { c in zip(o[i].sound[c], rest[c]).map { $0 + $1 } } }
        return x.count > 1 ? o : o.map { ($0.name, [zip($0.sound[0], $0.sound[1]).map { ($0 + $1) / 2 }]) }
    }
}
