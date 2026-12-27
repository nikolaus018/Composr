import Foundation

/// How high the song's A is, and how the twelve notes stand to each other.
public struct SongTuning: Codable, Hashable, Sendable {
    public enum Temperament: String, Codable, CaseIterable, Sendable {
        case equal, just, pythagorean, meantone
        public var title: String {
            switch self {
            case .equal: "Equal"
            case .just: "Pure (Just)"
            case .pythagorean: "Pythagorean"
            case .meantone: "Meantone"
            }
        }
        /// Cents above the tonic, for each of the twelve notes.
        var cents: [Double] {
            func of(_ r: [[Double]]) -> [Double] { r.map { 1200 * log2($0[0] / $0[1]) } }
            switch self {
            case .equal: return (0..<12).map { Double($0) * 100 }
            case .just:
                return of([[1, 1], [16, 15], [9, 8], [6, 5], [5, 4], [4, 3], [45, 32], [3, 2], [8, 5], [5, 3], [9, 5], [15, 8]])
            case .pythagorean:
                return of([
                    [1, 1], [256, 243], [9, 8], [32, 27], [81, 64], [4, 3], [729, 512], [3, 2], [128, 81], [27, 16], [16, 9], [243, 128],
                ])
            case .meantone: return [0, 76, 193.2, 310.3, 386.3, 503.4, 579.5, 696.6, 772.6, 889.7, 1006.8, 1082.9]
            }
        }
    }
    public var a4: Double, temperament: Temperament
    public init(a4: Double = 440, temperament: Temperament = .equal) {
        self.a4 = a4
        self.temperament = temperament
    }
    public var isStandard: Bool { abs(a4 - 440) < 0.005 && temperament == .equal }
    /// Semitones all of it is higher than at 440 Hz.
    public var shift: Double { 12 * log2(a4 / 440) }
    /// Semitones each note, from C on, differs from the usual, in a key. Its A stays where it was asked to be.
    public func offsets(tonic: Int) -> [Double] {
        let c = temperament.cents
        let own = (0..<12).map { pc -> Double in
            let step = ((pc - tonic) % 12 + 12) % 12
            return (c[step] - Double(step) * 100) / 100
        }
        return own.map { $0 - own[9] + shift }
    }
}
