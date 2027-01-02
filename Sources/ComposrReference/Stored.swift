import ComposrAssist
import ComposrCore
import ComposrEngine
import CryptoKit
import Foundation

/// Songs heard before, found again without going online. An assistant that won't fetch a song itself once cancelled the very call that would have answered from here, because nothing told it that the song was already there.
extension References {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var going: [String: String] = [:]
    nonisolated static func began(_ id: String, _ name: String) { lock.withLock { going[id] = name } }
    nonisolated static func ended(_ id: String) { _ = lock.withLock { going.removeValue(forKey: id) } }
    /// Songs being taken apart at the moment, for whoever asked for them.
    public nonisolated static var underway: [String] { lock.withLock { going.values.sorted() } }

    /// The song `what` means among those heard before: its name, its link, or nil. Never fetches or searches anything.
    public nonisolated static func stored(_ what: String) -> Heard? {
        let t = what.trimmingCharacters(in: CharacterSet(charactersIn: " \n\t\""))
        if t.lowercased().hasPrefix("http") {
            return Finder.tube(t).flatMap(kept) ?? recent(.max).first { $0.link == t }
        }
        let l = recent(.max)
        return Finder.pick(l.map { ($0.title, $0.artist) }, t).map { l[$0] }
    }
    /// What an assistant can ask for by name, the latest first.
    public nonisolated static func list(_ most: Int = 30) -> String {
        let l = recent(.max)
        let now = underway
        return
            (now.isEmpty
            ? "" : "Being listened to right now: \(now.joined(separator: "; ")). That takes about a minute, then it's in this list.\n")
            + (l.isEmpty
                ? "No song has been listened to here yet."
                : "Songs heard before, the latest first. With stored true each can be read at once, without going online:\n"
                    + l.prefix(most).map { "- \($0.name)" }.joined(separator: "\n")
                    + (l.count > most ? "\n… and \(l.count - most) older ones, which are found by name too." : ""))
    }
}
extension Heard {
    /// A minute of nothing but kicks, for tests that need a song nobody has to fetch.
    static func madeUp(_ title: String, _ artist: String, link: String? = nil) -> Heard {
        let b = (0..<128).map { Double($0) * 0.5 }
        return Heard(
            title: title, artist: artist, link: link, seconds: 64, loud: -8, peak: -1, bands: [-10, -14, -18, -24, -30], width: 0.1,
            grid: BeatGrid(beats: b, firsts: stride(from: 0, to: 128, by: 4).map { b[$0] }, hits: [], seconds: 64)!, cents: 0,
            hits: b.map { Hit(t: $0, drum: .kick, v: 1) }, clap: false,
            parts: [
                "drums": Part(loud: -12, bands: [-12, -17, -22, -27, -32], width: 0.1, bright: 800, hold: -8, on: [], tones: [])
            ], turns: [], glides: 0)
    }
}
extension References {
    /// Puts a made-up song among those heard before. Only in a test's own folder.
    public nonisolated static func pretend(_ title: String, by artist: String, link: String? = nil) throws -> Heard {
        guard ProcessInfo.processInfo.environment["COMPOSR_HOME"] != nil else { throw AssistError("Only for tests.") }
        let h = Heard.madeUp(title, artist, link: link)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(h).write(to: file(link.flatMap(Finder.tube) ?? title), options: .atomic)
        return h
    }
}
extension Finder {
    /// The id in a YouTube link.
    static func tube(_ t: String) -> String? {
        guard let u = URLComponents(string: t), let h = u.host?.lowercased() else { return nil }
        let id =
            h == "youtu.be"
            ? String(u.path.dropFirst())
            : h == "youtube.com" || h.hasSuffix(".youtube.com") ? u.queryItems?.first { $0.name == "v" }?.value : nil
        return id?.isEmpty == false ? id : nil
    }
    /// Which of these songs is meant by `q`. The whole name has to fit: every word asked for is in title or artist, or the whole title was said and what's left names the artist. A song of the same name by somebody else isn't it.
    static func pick(_ l: [(title: String, artist: String)], _ q: String) -> Int? {
        let want = words(q)
        func fits(_ x: (title: String, artist: String)) -> (fits: Bool, whole: Bool) {
            let n = words(x.title)
            let by = words(x.artist)
            let whole = !n.isEmpty && n.isSubset(of: want)
            if want.isSubset(of: n.union(by)) { return (!want.isDisjoint(with: n), whole) }
            // "bonezmc" is Bonez MC.
            let run = String(plain(x.artist).filter { $0.isLetter || $0.isNumber })
            let rest = want.subtracting(n)
            return (whole && (by.isEmpty ? n.count > 1 : rest.contains { by.contains($0) || $0.count > 3 && run.contains($0) }), whole)
        }
        let all = l.indices.map { ($0, fits(l[$0])) }.filter(\.1.fits)
        return (all.first(where: \.1.whole) ?? all.first)?.0
    }
}
/// What comes closest to a song on this Mac, kept once it's been measured. It plays the song's loop with every sound there is, which takes seconds, and an answer from memory shouldn't take longer than a moment.
public actor Closest {
    public static let shared = Closest()
    private var busy: [String: Task<String, Never>] = [:]
    static var folder: URL { References.folder.appendingPathComponent("Closest") }

    /// The same as `Alike.text`, at once from the second time on. New sounds, loops or folders make it measure again.
    public func text(_ h: Heard, count: Double? = nil, _ roots: [String], priority: TaskPriority = .userInitiated) async -> String {
        guard h.tune != nil else { return "" }
        let k = await Task.detached(priority: priority) { Self.key(h, count, roots) }.value
        if let t = try? String(contentsOf: Self.folder.appendingPathComponent(k + ".txt"), encoding: .utf8) { return t }
        if let b = busy[k] { return await b.value }
        let t = Task.detached(priority: priority) {
            let o = Alike.text(Score(h, count: count), roots)
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try? o.write(to: Self.folder.appendingPathComponent(k + ".txt"), atomically: true, encoding: .utf8)
            return o
        }
        busy[k] = t
        defer { busy[k] = nil }
        return await t.value
    }
    /// Everything the answer depends on.
    static func key(_ h: Heard, _ count: Double?, _ roots: [String]) -> String {
        var s = SHA256()
        func add(_ t: String) { s.update(data: Data((t + "\n").utf8)) }
        add("2 \(MCP.version) \(h.link ?? h.name) \(h.seconds) \(h.loud) \(count ?? 1)")
        for e in SampleIndex.shared.entries(roots) where Alike.melodic(e) { add(e.url.path) }
        return s.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
