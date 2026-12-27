import Foundation

/// What a person keeps for every song: settings of single effects, and whole chains.
public struct Shelf: Codable, Sendable, Equatable {
    /// By kind of effect, then by name.
    public var settings: [String: [String: [String: Double]]] = [:]
    public var chains: [String: [EffectSlot]] = [:]
    /// Sounds with their effects, by name.
    public var sounds: [String: SavedSound]?
    public init() {}
    public var soundNames: [String] { (sounds ?? [:]).keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    public func names(_ kind: String) -> [String] {
        (settings[kind] ?? [:]).keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    public var chainNames: [String] { chains.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept: Shelf?
    nonisolated(unsafe) private static var file: URL?
    /// Where it lies on disk. Tests give it a place of their own, or none.
    public static func open(_ u: URL?) {
        lock.withLock {
            file = u
            kept = nil
        }
    }
    public static var now: Shelf {
        lock.withLock {
            if let kept { return kept }
            let s = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Shelf.self, from: $0) } ?? Shelf()
            kept = s
            return s
        }
    }
    public static func change(_ f: (inout Shelf) -> Void) {
        var s = now
        f(&s)
        lock.withLock {
            kept = s
            guard let file, let d = try? JSONEncoder().encode(s) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: file, options: .atomic)
        }
    }
}

extension Track {
    /// Takes over a chain of effects. The limiter at the end of the master stays where it is.
    public mutating func take(_ chain: [EffectSlot], adding: Bool = false) {
        let new = chain.map {
            EffectSlot(
                $0.type, $0.params, bypass: $0.bypass, sidechain: $0.sidechain == id ? nil : $0.sidechain, sidechainPad: $0.sidechainPad)
        }
        guard adding else {
            effects = new
            return
        }
        if kind == .master, let i = effects.lastIndex(where: { $0.type == "limiter" }) {
            effects.insert(contentsOf: new, at: i)
        } else {
            effects += new
        }
    }
}
