import Foundation

/// What a person keeps for every song: settings of single effects, and whole chains.
public struct Shelf: Codable, Sendable, Equatable {
    /// By kind of effect, then by name.
    public var settings: [String: [String: [String: Double]]] = [:]
    public var chains: [String: [EffectSlot]] = [:]
    /// Sounds with their effects, by name.
    public var sounds: [String: SavedSound]?
    /// Whole channels, by name.
    public var channels: [String: SavedChannel]?
    /// What a new track starts with, by its kind: the name of a channel for recordings, of a sound for instruments and drums.
    public var starts: [String: String]?
    public init() {}
    public func channelNames(_ k: TrackKind) -> [String] {
        (channels ?? [:]).filter { $0.value.fits(k) }.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    /// The channel a new voice starts with, if one was chosen.
    public var firstVoice: SavedChannel? {
        starts?[TrackKind.audio.rawValue].flatMap { channels?[$0] }.flatMap { $0.kind == .audio ? $0 : nil }
    }
    public func firstSound(_ k: TrackKind) -> SavedSound? { starts?[k.rawValue].flatMap { sounds?[$0] } }
    /// Takes one away. Nothing starts with it any more.
    public mutating func forget(channel n: String) {
        channels?[n] = nil
        if starts?[TrackKind.audio.rawValue] == n { starts?[TrackKind.audio.rawValue] = nil }
    }
    public mutating func forget(sound n: String) {
        sounds?[n] = nil
        for k in [TrackKind.instrument, .drums] where starts?[k.rawValue] == n { starts?[k.rawValue] = nil }
    }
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
        defer { tell() }
        return lock.withLock {
            if let kept { return kept }
            var s = Shelf()
            if let file, let d = try? Data(contentsOf: file) {
                do { s = try JSONDecoder().decode(Shelf.self, from: d) } catch {
                    // The next thing that's kept would write over it, so it's set aside.
                    let to = file.deletingPathExtension().appendingPathExtension("damaged.json")
                    if !FileManager.default.fileExists(atPath: to.path) { try? d.write(to: to) }
                    trouble = "Your saved sounds and effects can\u{2019}t be read. The file is kept as \(to.lastPathComponent)."
                }
            }
            kept = s
            return s
        }
    }
    public static func change(_ f: (inout Shelf) -> Void) {
        var s = now
        f(&s)
        lock.withLock {
            kept = s
            guard let file else { return }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(s).write(to: file, options: .atomic)
            } catch { trouble = "That couldn\u{2019}t be saved for other songs: \(error.localizedDescription)" }
        }
        tell()
    }
    private static func tell() {
        let t = lock.withLock {
            defer { trouble = nil }
            return trouble
        }
        if let t { told?(t) }
    }
    /// What went wrong with the file, until somebody was told.
    nonisolated(unsafe) private static var trouble: String?
    nonisolated(unsafe) public static var told: (@Sendable (String) -> Void)?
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
extension Song {
    /// Takes one effect to another track, or to another place on its own, with the automation of its controls. A copy leaves the first one there.
    /// - Parameter before: the effect it goes in front of; nil is the end.
    public mutating func move(effect e: ID, to t: ID, before: ID? = nil, copy: Bool = false) {
        guard e != before, let a = tracks.firstIndex(where: { $0.effects.contains { $0.id == e } }), let b = trackIndex(t),
            let i = tracks[a].effects.firstIndex(where: { $0.id == e })
        else { return }
        var x = tracks[a].effects[i]
        var lanes = (tracks[a].automation ?? []).filter { $0.target.hasPrefix("fx.\(e).") }
        if copy {
            x.id = newID()
            for k in lanes.indices {
                lanes[k] = AutomationLane(
                    target: lanes[k].target.replacingOccurrences(of: "fx.\(e).", with: "fx.\(x.id)."), points: lanes[k].points)
            }
        } else {
            tracks[a].effects.remove(at: i)
            tracks[a].automation?.removeAll { $0.target.hasPrefix("fx.\(e).") }
            if tracks[a].automation?.isEmpty == true { tracks[a].automation = nil }
        }
        if x.sidechain == t {
            x.sidechain = nil
            x.sidechainPad = nil
        }
        if let k = tracks[b].effects.firstIndex(where: { $0.id == before }) {
            tracks[b].effects.insert(x, at: k)
        } else if tracks[b].kind == .master, let k = tracks[b].effects.lastIndex(where: { $0.type == "limiter" }), x.type != "limiter" {
            tracks[b].effects.insert(x, at: k)
        } else {
            tracks[b].effects.append(x)
        }
        if !lanes.isEmpty { tracks[b].automation = (tracks[b].automation ?? []) + lanes }
    }
}
