import Foundation

/// Whether the Claude Code on this Mac is too old for the newest model.
/// Claude Code writes that down itself, in its settings, and takes it out again once it's updated. So nobody is bothered with every small release.
public struct ClaudeVersion: Equatable, Sendable {
    /// The model that's missing, like "Opus 5.6", and the version it takes.
    public var model: String, needs: String

    /// - Parameters:
    ///   - settings: what's in `.claude.json`. Anything unexpected in it means there's nothing to say.
    ///   - now: what `claude --version` answers. After an update by hand the note can be older than the program.
    ///   - family: the kind of model Composr asks for.
    public static func missing(_ settings: Data, now: String, family: String = "Opus") -> ClaudeVersion? {
        guard let l = JSON.parse(settings)?["additionalModelOptionsCache"].list else { return nil }
        for j in l where j["disabled"].bool == true {
            guard let label = j["label"].text, label.hasPrefix(family + " "), let about = j["description"].text,
                let needs = version(about), let have = version(now), older(have, than: needs)
            else { continue }
            let name = label.replacingOccurrences(of: "(disabled)", with: "").trimmingCharacters(in: .whitespaces)
            return ClaudeVersion(model: name, needs: needs)
        }
        return nil
    }
    /// The first thing in a text that looks like 2.1.354.
    public static func version(_ t: String) -> String? {
        t.split(whereSeparator: { !$0.isNumber && $0 != "." }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
            .first { $0.split(separator: ".").count == 3 }
    }
    public static func older(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        return x.lexicographicallyPrecedes(y)
    }
}
