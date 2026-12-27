import ComposrCore
import Foundation

/// Lays several recordings of one instrument out over the keys: each near its own note, and louder ones for harder playing.
public enum SampleZones {
    public struct Input: Sendable {
        public var file: ID, name: String, x: [Float]
        public init(file: ID, name: String, x: [Float]) {
            self.file = file
            self.name = name
            self.x = x
        }
    }
    /// The note a file name says, like "Piano C#3 soft": which of the twelve, and its octave when C4 is middle C.
    static func named(_ n: String) -> (pitch: Int, octave: Int)? {
        let words = n.split { !($0.isLetter || $0.isNumber || $0 == "#" || $0 == "-") }
        let letters: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        for w in words.reversed() {
            var c = Array(w)
            guard let f = c.first, let base = letters[Character(f.uppercased())], c.count > 1 else { continue }
            c.removeFirst()
            var p = base
            if c.first == "#" || c.first == "s" {
                p += 1
                c.removeFirst()
            } else if c.first == "b" {
                p -= 1
                c.removeFirst()
            }
            guard let o = Int(String(c)), (-2...9).contains(o) else { continue }
            return ((p + 12) % 12, (o + 1) * 12 + p)
        }
        return nil
    }
    /// Which note a recording is. What's heard counts, and the name settles a doubt: people number their octaves differently.
    public static func root(_ i: Input) -> Int? {
        let heard = VoiceAnalysis.root(i.x)
        guard let n = named(i.name) else { return heard.map { Int($0.rounded()) } }
        guard let h = heard else { return n.octave }
        // An overtone can be heard as the note. The name's own octave wins when it's an octave or two away.
        let near = Int(((h - Double(n.pitch)) / 12).rounded()) * 12 + n.pitch
        return abs(Double(near) - h) < 1.2 ? near : n.octave
    }
    public static func loudness(_ x: [Float]) -> Double {
        guard let m = x.map(abs).max(), m > 0.0001, let a = x.firstIndex(where: { abs($0) > m * 0.05 }) else { return -90 }
        let s = x[a..<min(x.count, a + 24000)]
        return Double(10 * log10(s.reduce(0) { $0 + $1 * $1 } / Float(s.count) + 1e-9))
    }
    public static func map(_ all: [Input]) -> [SampleZone] {
        arrange(all.map { (SampleZone(file: $0.file, root: root($0) ?? 60), loudness($0.x)) })
    }
    /// - Returns: zones that cover every key without a gap, lowest first. Recordings of the same note become velocity layers when one is clearly louder, and take turns when they're alike.
    public static func arrange(_ all: [(zone: SampleZone, loud: Double)]) -> [SampleZone] {
        let groups = Dictionary(grouping: all, by: \.zone.root).sorted { $0.key < $1.key }
        var out: [SampleZone] = []
        for (k, g) in groups.enumerated() {
            let low = k == 0 ? 0 : (groups[k - 1].key + g.key) / 2 + 1
            let high = k == groups.count - 1 ? 127 : (g.key + groups[k + 1].key) / 2
            var layers: [[(zone: SampleZone, loud: Double)]] = []
            for x in g.value.sorted(by: { $0.loud < $1.loud }) {
                if let l = layers.last?.first, x.loud - l.loud < 2 { layers[layers.count - 1].append(x) } else { layers.append([x]) }
            }
            for (j, l) in layers.enumerated() {
                for x in l {
                    var z = x.zone
                    z.low = low
                    z.high = high
                    z.soft = j * 127 / layers.count + 1
                    z.loud = (j + 1) * 127 / layers.count
                    out.append(z)
                }
            }
        }
        return out
    }
}
