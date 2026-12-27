import ComposrAssist
import ComposrCore
import ComposrReference
import Foundation

/// What Claude keeps from one song to the next. Every song has a chat of its own, so without this it would start from nothing each time.
@MainActor enum Remembered {
    private static var folder: URL { References.folder.deletingLastPathComponent() }
    private static func write(_ d: Data, _ name: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? d.write(to: folder.appendingPathComponent(name), options: .atomic)
    }
    /// Notes about you, a line each. You can edit them in the settings.
    static var you: String {
        get { (try? String(contentsOf: folder.appendingPathComponent("About You.txt"), encoding: .utf8)) ?? "" }
        set { write(Data(newValue.utf8), "About You.txt") }
    }
    static var habits: Habits {
        get {
            // Counted anew when it can't be read. Nothing in it was made by hand.
            (try? Data(contentsOf: folder.appendingPathComponent("Habits.json"))).flatMap {
                try? JSONDecoder().decode(Habits.self, from: $0)
            } ?? Habits()
        }
        set { if let d = try? JSONEncoder().encode(newValue) { write(d, "Habits.json") } }
    }
    static func remember(_ a: JSON) throws -> String {
        var l = you.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var said = ""
        if let q = a["forget"].text?.trimmingCharacters(in: .whitespaces), !q.isEmpty {
            let gone = l.filter { $0.localizedCaseInsensitiveContains(q) }
            guard gone.count == 1 else {
                throw AssistError(
                    gone.isEmpty
                        ? "There’s no note like that. Notes:\n\(l.joined(separator: "\n"))"
                        : "Several notes match: \(gone.joined(separator: " / ")).")
            }
            l.removeAll { $0 == gone[0] }
            said = "Forgotten: \(gone[0])"
        }
        if let t = a["add"].text?.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces), !t.isEmpty {
            guard t.count <= 240 else { throw AssistError("That’s too long. One short line for one thing.") }
            if !l.contains(where: { $0.lowercased() == t.lowercased() }) { l.append(t) }
            guard l.count <= 40 else { throw AssistError("There are 40 notes already. Forget one that matters less first.") }
            said += (said.isEmpty ? "" : "\n") + "Noted: \(t)"
        }
        guard !said.isEmpty else { return l.isEmpty ? "Nothing noted yet." : l.joined(separator: "\n") }
        you = l.joined(separator: "\n")
        return said
    }
}
