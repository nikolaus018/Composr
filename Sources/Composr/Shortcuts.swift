import AppKit
import ComposrAssist
import SwiftUI

/// One key with what's held down beside it. Written "cmd shift e".
struct Shortcut: Equatable {
    var key: Character, mods: EventModifiers
    private static let names: [(String, Character, String)] =
        [
            ("up", "\u{F700}", "↑"), ("down", "\u{F701}", "↓"), ("left", "\u{F702}", "←"), ("right", "\u{F703}", "→"),
            ("return", "\r", "↩"), ("tab", "\t", "⇥"), ("space", " ", "Space"), ("delete", "\u{8}", "⌫"),
            ("home", "\u{F729}", "↖"), ("end", "\u{F72B}", "↘"), ("pageup", "\u{F72C}", "⇞"), ("pagedown", "\u{F72D}", "⇟"),
        ] + (1...19).map { ("f\($0)", Character(UnicodeScalar(0xF703 + UInt32($0))!), "F\($0)") }
    private static let held: [(EventModifiers, String, String)] = [
        (.control, "ctrl", "⌃"), (.option, "option", "⌥"), (.shift, "shift", "⇧"), (.command, "cmd", "⌘"),
    ]
    init(_ key: Character, _ mods: EventModifiers) {
        self.key = key
        self.mods = mods
    }
    init?(_ t: String) {
        var mods: EventModifiers = []
        var key: Character?
        for w in t.lowercased().replacingOccurrences(of: "+ ", with: " ").split(whereSeparator: { $0 == " " }).flatMap({ w in
            w.count > 1 ? w.split(separator: "+", omittingEmptySubsequences: true).map(String.init) : [String(w)]
        }) {
            switch w {
            case "cmd", "command", "⌘": mods.insert(.command)
            case "shift", "⇧": mods.insert(.shift)
            case "option", "alt", "opt", "⌥": mods.insert(.option)
            case "ctrl", "control", "⌃": mods.insert(.control)
            default:
                guard key == nil, let k = Self.names.first(where: { $0.0 == w })?.1 ?? (w.count == 1 ? w.first : nil) else { return nil }
                key = k
            }
        }
        guard let key else { return nil }
        self.init(key, mods)
    }
    /// What was pressed, without what Shift or Option make of the key.
    init?(_ e: NSEvent) {
        guard let c = e.characters(byApplyingModifiers: [])?.lowercased().first else { return nil }
        let f = e.modifierFlags
        var m: EventModifiers = []
        if f.contains(.command) { m.insert(.command) }
        if f.contains(.shift) { m.insert(.shift) }
        if f.contains(.option) { m.insert(.option) }
        if f.contains(.control) { m.insert(.control) }
        self.init(c == "\u{7F}" ? "\u{8}" : c, m)
    }
    var text: String {
        (Self.held.filter { mods.contains($0.0) }.map(\.1) + [Self.names.first { $0.1 == key }?.0 ?? String(key)]).joined(separator: " ")
    }
    /// As the menus show it.
    var sign: String {
        Self.held.filter { mods.contains($0.0) }.map(\.2).joined() + (Self.names.first { $0.1 == key }?.2 ?? String(key).uppercased())
    }
    private var isFunction: Bool { key.unicodeScalars.first.map { (0xF704...0xF716).contains($0.value) } ?? false }
    /// Why this one can't be used, or nil.
    var trouble: String? {
        if !isFunction, !mods.contains(.command), !mods.contains(.control) {
            return "A shortcut needs ⌘ or ⌃. The other keys play notes."
        }
        let taken = [
            "cmd z", "shift cmd z", "cmd x", "cmd c", "cmd v", "cmd a", "cmd w", "cmd q", "cmd h", "option cmd h", "cmd m", "cmd ,",
            "cmd ?",
            "cmd space", "cmd tab", "ctrl cmd space", "ctrl cmd f", "ctrl cmd q", "option cmd escape",
        ]
        return taken.contains { Shortcut($0) == self } ? "\(sign) belongs to macOS or to editing." : nil
    }
}

/// The shortcuts you chose instead of the usual ones.
@MainActor @Observable final class Shortcuts {
    static let shared = Shortcuts()
    /// By command. An empty text means it has none.
    private(set) var own = UserDefaults.standard.dictionary(forKey: "shortcuts") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(own, forKey: "shortcuts") }
    }
    func current(_ a: Action) -> Shortcut? { own[a.id].map { Shortcut($0) } ?? a.key.map { Shortcut($0.character, a.mods) } }
    func isOwn(_ a: Action) -> Bool { own[a.id] != nil }
    /// - Returns: the command that has these keys already.
    func user(of s: Shortcut, besides a: Action, _ app: AppModel) -> Action? {
        Action.all(app).first { $0.id != a.id && current($0) == s }
    }
    /// - Parameter s: nil for none at all.
    func set(_ a: Action, _ s: Shortcut?) {
        // Its usual one again is no choice of your own.
        if let s, a.key.map({ Shortcut($0.character, a.mods) }) == s { own[a.id] = nil } else { own[a.id] = s?.text ?? "" }
    }
    func reset(_ id: String? = nil) { if let id { own[id] = nil } else { own = [:] } }
    /// A help text with the keys behind it: "Export your song (⌘E)".
    static func help(_ text: String, _ id: String, _ usual: String) -> String {
        guard let o = shared.own[id] else { return "\(text) (\(usual))" }
        return Shortcut(o).map { "\(text) (\($0.sign))" } ?? text
    }
}

struct ShortcutSettings: View {
    @Environment(AppModel.self) private var app
    @State private var find = ""
    @State private var picking: String?
    @State private var watch: Any?
    @State private var trouble = ""
    @State private var clash: (Action, Shortcut, Action)?
    var body: some View {
        let keys = Shortcuts.shared
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $find, prompt: Text("Search")).textFieldStyle(.roundedBorder).labelsHidden()
            }.padding(12)
            List {
                ForEach(Action.menus(app), id: \.0) { m in
                    let l = m.1.flatMap { $0 }.filter { find.isEmpty || $0.title.localizedCaseInsensitiveContains(find) }
                    if !l.isEmpty { SwiftUI.Section(m.0) { ForEach(l) { row($0, keys) } } }
                }
            }
            Divider()
            HStack {
                Text(trouble.isEmpty ? "Click a shortcut, then press the new keys. Delete removes it, Esc cancels." : trouble).font(
                    .callout
                )
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Restore Defaults") {
                    stop()
                    keys.reset()
                }.disabled(keys.own.isEmpty)
            }.padding(12)
        }.onDisappear { stop() }.alert(
            clash.map { "\($0.1.sign) is used by “\($0.2.title)”" } ?? "",
            isPresented: Binding(get: { clash != nil }, set: { if !$0 { clash = nil } })
        ) {
            Button("Use It Here") {
                if let c = clash {
                    keys.set(c.2, nil)
                    keys.set(c.0, c.1)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\(clash?.2.title ?? "")” will have no shortcut then.")
        }
    }
    private func row(_ a: Action, _ keys: Shortcuts) -> some View {
        HStack {
            Text(a.title)
            Spacer()
            if keys.isOwn(a) {
                Button("Back to the Usual Shortcut", systemImage: "arrow.uturn.backward") { keys.reset(a.id) }.labelStyle(.iconOnly)
                    .buttonStyle(
                        .borderless
                    ).help("Back to the usual shortcut")
            }
            Button {
                if picking == a.id { stop() } else { listen(a) }
            } label: {
                Text(picking == a.id ? "Press Keys…" : keys.current(a)?.sign ?? "None").foregroundStyle(
                    picking == a.id ? AnyShapeStyle(.tint) : keys.current(a) == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary)
                ).frame(minWidth: 84)
            }.accessibilityLabel("Shortcut for \(a.title)")
        }
    }
    private func stop() {
        picking = nil
        if let watch { NSEvent.removeMonitor(watch) }
        watch = nil
    }
    private func listen(_ a: Action) {
        stop()
        trouble = ""
        picking = a.id
        watch = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            MainActor.assumeIsolated { take(e, a) }
            return nil
        }
    }
    private func take(_ e: NSEvent, _ a: Action) {
        let plain = e.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty
        if e.keyCode == 53 { return stop() }
        if plain, e.keyCode == 51 || e.keyCode == 117 {
            Shortcuts.shared.set(a, nil)
            return stop()
        }
        guard let s = Shortcut(e) else { return }
        if let t = s.trouble {
            trouble = t
            NSSound.beep()
            return
        }
        stop()
        if let u = Shortcuts.shared.user(of: s, besides: a, app) { clash = (a, s, u) } else { Shortcuts.shared.set(a, s) }
    }
}

extension Assistant {
    /// Shortcuts by command, like {"Export…": "cmd shift e"}. "none" takes one away, "default" brings the usual one back.
    func shortcuts(_ v: JSON) throws {
        guard let o = v.object else {
            throw AssistError("shortcuts looks like {\"Balance Levels\": \"cmd shift b\"}, with none or default instead of keys.")
        }
        func plain(_ t: String) -> String {
            t.lowercased().replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "")
        }
        let keys = Shortcuts.shared
        for (name, k) in o.sorted(by: { $0.key < $1.key }) {
            let all = Action.all(app)
            guard let a = all.first(where: { plain($0.title) == plain(name) || plain($0.id) == plain(name) }) else {
                throw AssistError("There’s no command called \(name). Commands: \(all.map(\.title).joined(separator: ", ")).")
            }
            let t = k.text?.lowercased() ?? "none"
            if t == "default" {
                keys.reset(a.id)
            } else if t == "none" || t.isEmpty {
                keys.set(a, nil)
            } else {
                guard let s = Shortcut(t) else { throw AssistError("\"\(t)\" isn’t a shortcut. Write it like \"cmd shift e\".") }
                if let x = s.trouble { throw AssistError(x) }
                if let u = keys.user(of: s, besides: a, app) {
                    throw AssistError("\(s.sign) is used by \(u.title). Give that one other keys or none first.")
                }
                keys.set(a, s)
            }
        }
    }
}
