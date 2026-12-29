import ComposrAssist
import ComposrCore
import ComposrEngine
import Foundation

/// Which instruments of a finished song are wanted.
public struct SongParts: Equatable, Sendable {
    public static let all = ["voice", "drums", "bass", "guitar", "piano", "rest"]
    /// Empty means every instrument.
    public var names: [String] = [], whole = false
    public static let whole = SongParts(whole: true)
    public static let every = SongParts()
    public init(names: [String] = [], whole: Bool = false) {
        self.names = names
        self.whole = whole
    }
    public init(_ said: [String]) throws {
        for q in said.map({ $0.lowercased() }) {
            switch q {
            case "whole": whole = true
            case "melody": names.append(q)
            case let n where Self.all.contains(n): names.append(n)
            default: throw AssistError("\"\(q)\" isn't a part. Parts are \(Self.all.joined(separator: ", ")), melody and whole.")
            }
        }
        if whole, !names.isEmpty { throw AssistError("whole is the recording in one piece. Leave it out to have single parts.") }
    }
    /// What was asked for, out of what was found. The separation spreads one instrument over several parts, so `melody` puts them together again.
    public func pick(_ got: [(name: String, sound: [[Float]])]) throws -> [(name: String, sound: [[Float]])] {
        guard !names.isEmpty else { return got }
        let there = got.map { $0.name.lowercased() }
        var o: [(name: String, sound: [[Float]])] = []
        for n in names where !o.contains(where: { $0.name.lowercased() == n }) {
            if n == "melody" {
                let x = got.filter { !["voice", "drums", "bass"].contains($0.name.lowercased()) }.map(\.sound)
                guard var y = x.first else { continue }
                for z in x.dropFirst() { for c in y.indices { for i in y[c].indices { y[c][i] += z[c][i] } } }
                o.append(("Melody", y))
            } else if let i = there.firstIndex(of: n) {
                o.append(got[i])
            }
        }
        guard !o.isEmpty else {
            throw AssistError("There's no \(names.joined(separator: " or ")) in this song. What plays in it: \(there.joined(separator: ", ")).")
        }
        return o
    }
}

/// Where a recording has to lie so that its bars fall on the song's.
public struct SongFit: Equatable {
    /// How fast the recording was played, counted the way the song counts.
    public var tempo: Double
    /// Seconds of the recording left out before its bar 1, and beats of silence where it starts later than that.
    public var skip: Double, wait: Double
    public var stretch: AudioClip.Stretch?
    public init(tempo t: Double, firstBar: Double, song: Double) {
        var k = t
        while k * 1.42 < song { k *= 2 }
        while k > song * 1.42 { k /= 2 }
        tempo = k
        skip = max(0, firstBar)
        wait = max(0, -firstBar) * k / 60
        // A few cents of pitch are nothing; stretching a whole song for them would be heard.
        stretch = abs(k / song - 1) < 0.003 ? .tape : nil
    }
}

extension Score {
    /// How much earlier the hits of a recording really begin than they were heard, in seconds. The detector looks at a stretch of sound and says where it got loud,
    /// about 26 ms after the attack. On paper that cancels out, since the grid was found by the same hits, but a recording laid on the bars by it came in early.
    /// - Parameter x: the recording, or better its drums, at the engine's rate.
    public func lag(in x: [[Float]]) -> Double {
        let strong = h.hits.filter { $0.drum == .kick || $0.drum == .snare }.map(\.t)
        return Score.lag(of: strong.isEmpty ? h.hits.map(\.t) : strong, in: x)
    }
    static func lag(of hits: [Double], in x: [[Float]]) -> Double {
        guard let n = x.first?.count, n > 0 else { return 0 }
        // Energy added up from the start, so any stretch costs two look-ups.
        var sum = [Double](repeating: 0, count: n + 1)
        for i in 0..<n { sum[i + 1] = sum[i] + x.reduce(0.0) { $0 + Double($1[i]) * Double($1[i]) } }
        let w = Int(0.008 * engineRate)
        func loud(_ a: Int) -> Double { ((sum[a + w] - sum[a]) / Double(w)).squareRoot() }
        let every = max(1, hits.count / 400)
        var off: [Double] = []
        for t in stride(from: 0, to: hits.count, by: every).map({ hits[$0] }) {
            var best = (rise: 0.0, ms: 0)
            for ms in -60...20 {
                let at = Int((t + Double(ms) / 1000) * engineRate)
                guard at - w >= 0, at + w < n else { continue }
                let (before, after) = (loud(at - w), loud(at))
                if after > before * 1.5, after - before > best.rise { best = (after - before, ms) }
            }
            if best.rise > 0.002 { off.append(Double(best.ms) / 1000) }
        }
        guard off.count >= 8 else { return 0 }
        return off.sorted()[off.count / 2]
    }
}
