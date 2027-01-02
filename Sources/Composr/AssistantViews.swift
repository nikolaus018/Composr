import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI

/// Ideas from an assistant: try each over the music, keep one or none.
struct OfferBar: View {
    @Environment(AppModel.self) private var app
    var offer: Assistant.Offer
    var body: some View {
        let a = app.assistant
        let pick = Binding<Int?>(get: { offer.choice }, set: { a.tryOut($0) })
        HStack(spacing: 12) {
            Image(systemName: "sparkles").foregroundStyle(.tint).font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                Text(offer.title).font(.headline).lineLimit(1)
                Text("From \(offer.by). Click one to hear it.").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.layoutPriority(1)
            Spacer(minLength: 8)
            ViewThatFits(in: .horizontal) {
                Picker("Ideas", selection: pick) {
                    Text("As It Was").tag(Int?.none)
                    ForEach(offer.options.indices, id: \.self) { Text(offer.options[$0].name).tag(Int?.some($0)) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Picker("Ideas", selection: pick) {
                    Text("As It Was").tag(Int?.none)
                    ForEach(offer.options.indices, id: \.self) { Text(offer.options[$0].name).tag(Int?.some($0)) }
                }.pickerStyle(.menu).labelsHidden().fixedSize()
            }
            Button("Discard") { a.dismiss() }.help("Leave the song as it was")
            Button("Keep") { a.keep() }.buttonStyle(.borderedProminent).disabled(offer.choice == nil).help(
                "Keep the idea you’re hearing. Undo still takes it back")
        }.padding(.horizontal, 16).padding(.vertical, 8).background(.bar).accessibilityElement(children: .contain).accessibilityLabel(
            "Ideas from \(offer.by)")
    }
}
/// Something that needs attention and mustn't disappear by itself.
struct SaveWarning: View {
    @Environment(AppModel.self) private var app
    var why: String
    var body: some View {
        HStack(spacing: 12) {
            Label("Your song can’t be saved. \(why)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.primary, .yellow)
                .lineLimit(2)
            Spacer()
            Button("Try Again") { app.retrySave() }
        }.padding(.horizontal, 16).padding(.vertical, 8).background(.yellow.opacity(0.15))
    }
}

/// Claude beside the song: the conversation, with every change and idea in the place it happened, and a box to type in at the bottom.
struct AssistantPanel: View {
    @Environment(AppModel.self) private var app
    @State private var over = false
    @FocusState private var focus: Bool
    private enum Item: Identifiable {
        case line(Chat.Line)
        case done(Assistant.Entry)
        var id: UUID {
            switch self {
            case .line(let l): l.id
            case .done(let e): e.id
            }
        }
        var at: Date {
            switch self {
            case .line(let l): l.at
            case .done(let e): e.at
            }
        }
    }
    var body: some View {
        let a = app.assistant
        let chat = a.chat
        let items = (chat.lines.map(Item.line) + a.log.filter { $0.at >= chat.since }.map(Item.done)).sorted { $0.at < $1.at }
        let ready = Chat.claude != nil && chat.signedIn != false
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Menu("Earlier Chats", systemImage: "clock.arrow.circlepath") {
                    ForEach(chat.past) { o in
                        Button {
                            chat.goBack(to: o.id)
                        } label: {
                            Text(o.title)
                            Text(o.at.formatted(.relative(presentation: .named)))
                        }
                    }
                    if chat.past.isEmpty {
                        Text("No Earlier Chats")
                    } else {
                        Divider()
                        Button("Clear Earlier Chats", role: .destructive) { chat.forget() }
                    }
                    Divider()
                    SettingsLink { Text("Claude Account…") }
                }.menuStyle(.button).buttonStyle(.borderless).labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize().help(
                    "Earlier chats about this song, and your Claude account")
                Spacer()
                Button("New Chat", systemImage: "square.and.pencil") { chat.startOver() }.labelStyle(.titleAndIcon).disabled(
                    chat.lines.isEmpty && !chat.busy
                ).help(
                    Shortcuts.help("Start a new chat", "New Chat with Claude", "⇧⌘J") + ". This one is kept, and the song stays as it is")
            }.buttonStyle(.bordered).padding(.horizontal, 14).padding(.bottom, 8)
            // Ideas can come from another assistant while nothing was said here yet.
            if items.isEmpty, !chat.busy, a.offer == nil, !YouTube.shared.wanted {
                Spacer(minLength: 0)
                if ready { welcome } else { setup(chat) }
                Spacer(minLength: 0)
                if ready { Suggestions(text: Bindable(chat).draft) { toEnd() } }
            } else {
                ScrollViewReader { sv in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(items) { i in
                                switch i {
                                case .line(let l): bubble(l, last: l.id == chat.lines.last?.id)
                                case .done(let e): done(e, last: e.id == a.log.last?.id)
                                }
                            }
                            if !chat.writing.isEmpty { words(chat.writing) }
                            if chat.busy { Working() }
                            if let o = a.offer { offer(o) }
                            if YouTube.shared.wanted, !chat.busy {
                                SignInToYouTube {
                                    chat.ask(
                                        "I’m signed in to YouTube now, so the song can be fetched. Go on with what I asked for.",
                                        shown: "Signed in to YouTube")
                                }
                            }
                            ForEach(Array(chat.waiting.enumerated()), id: \.0) { i, q in
                                HStack(spacing: 6) {
                                    Text(q.shown ?? q.q).lineLimit(2)
                                    Button("Remove", systemImage: "xmark.circle.fill") { chat.unqueue(i) }.labelStyle(.iconOnly)
                                        .buttonStyle(.borderless)
                                }.foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 7).overlay {
                                    RoundedRectangle(cornerRadius: 14).strokeBorder(Look.line)
                                }.frame(maxWidth: .infinity, alignment: .trailing).help("Sent when Claude is done")
                            }
                            Color.clear.frame(height: 1).id("end")
                        }.padding(.horizontal, 16).padding(.bottom, 12)
                    }.defaultScrollAnchor(.bottom).onChange(of: items.count) { withAnimation { sv.scrollTo("end") } }.onChange(
                        of: chat.writing
                    ) { sv.scrollTo("end") }.onChange(of: chat.doing) { sv.scrollTo("end") }.onChange(of: a.offer?.id) {
                        withAnimation { sv.scrollTo("end") }
                    }.onChange(of: YouTube.shared.wanted) { withAnimation { sv.scrollTo("end") } }
                }
                if !ready {
                    Divider()
                    setup(chat)
                }
            }
            if ready, let v = chat.newer { NewerClaude(chat: chat, version: v) }
            if ready { input(chat) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).onAppear {
            chat.checkSignIn()
            chat.checkVersion()
            if ready { toEnd() }
        }.onChange(of: focus) { chat.typing = focus }.onDisappear { chat.typing = false }.onChange(of: chat.focus) { toEnd() }.onChange(
            of: ready
        ) { if ready { toEnd() } else { focus = false } }
        .overlay { if over { RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: 2).padding(4) } }
        .onDrop(of: [.fileURL], isTargeted: $over) { l in
            for i in l {
                _ = i.loadObject(ofClass: URL.self) { u, _ in
                    if let u {
                        Task { @MainActor in
                            chat.draft += (chat.draft.isEmpty ? "" : " ") + "\"\(u.path)\" "
                            toEnd()
                        }
                    }
                }
            }
            return true
        }
    }
    private func toEnd() {
        focus = true
        Task {
            for d in [0.02, 0.08, 0.2, 0.3] {
                try? await Task.sleep(for: .seconds(d))
                // Asked for while the panel was closed, the field isn't in the window yet, and the wish was lost with it.
                if app.assistant.chat.wanted {
                    if app.assistant.open, !focus || !Keys.typing {
                        focus = false
                        try? await Task.sleep(for: .seconds(0.02))
                        focus = true
                    } else if d > 0.1 {
                        app.assistant.chat.wanted = false
                    }
                }
                if let v = (NSApp.keyWindow ?? NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true })?.firstResponder
                    as? NSTextView, v.isFieldEditor
                {
                    let n = (v.string as NSString).length
                    if n > 0, v.selectedRange() == NSRange(location: 0, length: n) { v.setSelectedRange(NSRange(location: n, length: 0)) }
                }
            }
        }
    }
    private func input(_ chat: Chat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().padding(.bottom, 4)
            Sees()
            HStack(alignment: .bottom, spacing: 8) {
                TextField(chat.busy ? "Add something for after this" : "Message Claude", text: Bindable(chat).draft, axis: .vertical)
                    .lineLimit(1...8)
                    .textFieldStyle(.plain).focused($focus).onSubmit(send).padding(.vertical, 3)
                if chat.busy, chat.draft.isEmpty {
                    Button("Stop", systemImage: "stop.circle.fill") { chat.cancel() }.help("Stop")
                } else {
                    Button("Send", systemImage: "arrow.up.circle.fill", action: send).disabled(
                        chat.draft.trimmingCharacters(in: .whitespaces).isEmpty
                    ).help("Send (Return)")
                }
            }.labelStyle(.iconOnly).buttonStyle(.borderless).imageScale(.large).padding(.leading, 12).padding(.trailing, 8).padding(
                .vertical, 7
            ).background(Look.well, in: RoundedRectangle(cornerRadius: 16)).overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(Look.line)
            }.padding(.horizontal, 12).padding(.bottom, 12)
        }
    }
    private func send() {
        let t = app.assistant.chat.draft
        guard !t.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        app.assistant.chat.draft = ""
        app.assistant.chat.ask(t)
    }
    private func words(_ t: String) -> some View {
        Text(
            (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t)
        ).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func bubble(_ l: Chat.Line, last: Bool) -> some View {
        if l.mine {
            Text(l.text).textSelection(.enabled).padding(.horizontal, 12).padding(.vertical, 7).background(
                .quaternary, in: RoundedRectangle(cornerRadius: 14)
            ).frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 36)
        } else if l.failed == true {
            let chat = app.assistant.chat
            let limit = Chat.isLimit(l.text)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Label(l.text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.primary, .yellow)
                    Spacer(minLength: 0)
                    if last, !limit { Button("Try Again") { chat.retry() }.controlSize(.small) }
                }
                // Composr has the sign-in of Claude Code, which can be another one than the Claude app's. Without saying so, an app that still works beside it makes no sense.
                if last, limit {
                    Text(
                        "Composr uses \(chat.account.map { "the account \($0)" } ?? "an account"), signed in with Claude Code. The Claude app can have another one."
                    ).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Try Again") { chat.retry() }
                        Button("Switch Account…") { chat.signIn() }.help(
                            "Sign in to Claude Code with another account, in Terminal and your browser")
                    }.controlSize(.small)
                    if let at = chat.later ?? Chat.resets(l.text) {
                        Toggle(
                            "Send again at \(at.formatted(date: .omitted, time: .shortened))",
                            isOn: Binding(get: { chat.later != nil }, set: { chat.askLater($0 ? at : nil) })
                        ).toggleStyle(.checkbox).controlSize(.small).help(
                            "Your message goes out by itself then, as long as this song stays open")
                    }
                }
            }
        } else {
            words(l.text)
        }
    }
    /// One change, where it happened in the conversation. Click it to see the part.
    private func done(_ e: Assistant.Entry, last: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            line(e, last: last)
            // What's new can be judged one thing at a time. The switch is the track's mute or the effect's own power button.
            ForEach(e.added.filter { $0.plays(in: app.song) != nil }.prefix(8)) { x in
                Toggle(
                    isOn: Binding(
                        get: { x.plays(in: app.song) == true },
                        set: { on in app.edit(label: "\(on ? "Switched On" : "Switched Off") \(x.name)") { x.turn(on, in: &$0) } })
                ) { Text(x.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading) }
                .toggleStyle(.switch).controlSize(.mini).padding(.leading, 22)
                .help("Hear the song with and without this. Claude is told what you switch off")
            }
        }.font(.callout).foregroundStyle(.secondary)
    }
    private func line(_ e: Assistant.Entry, last: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button {
                app.assistant.show(e)
            } label: {
                Label {
                    Text((e.undone ? "Undone: " : "") + (e.here ? e.what : "\(e.what), from \(e.by)")).multilineTextAlignment(.leading)
                } icon: {
                    Image(systemName: e.undone || e.back ? "arrow.uturn.backward.circle" : "checkmark.circle.fill").foregroundStyle(
                        e.undone || e.back ? AnyShapeStyle(.secondary) : AnyShapeStyle(.green))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Show where")
            Spacer(minLength: 0)
            if last, !e.undone, app.undoingBy != nil { Button("Undo") { app.undo() }.buttonStyle(.borderless).help("Take this back") }
        }
    }
    /// The ideas on offer, to try without leaving the conversation.
    private func offer(_ o: Assistant.Offer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(o.title).font(.callout.weight(.semibold))
            ForEach([Int?.none] + o.options.indices.map { $0 }, id: \.self) { i in
                Button {
                    app.assistant.tryOut(i)
                } label: {
                    HStack {
                        Image(systemName: o.choice == i ? "speaker.wave.2.fill" : "play.fill").foregroundStyle(
                            o.choice == i ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)
                        ).frame(width: 18)
                        Text(i.map { o.options[$0].name } ?? "As it was")
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 10).padding(.vertical, 6).background(
                        o.choice == i ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.quinary), in: RoundedRectangle(cornerRadius: 8)
                    ).contentShape(Rectangle())
                }.buttonStyle(Plain())
            }
            HStack {
                Button("Discard") { app.assistant.dismiss() }
                Spacer()
                Button("Keep") { app.assistant.keep() }.buttonStyle(.borderedProminent).disabled(o.choice == nil)
            }.controlSize(.small)
        }.padding(12).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line) }
    }
    private var welcome: some View {
        ContentUnavailableView(
            "Ask Claude", systemImage: "sparkles",
            description: Text("Claude knows this song and can do anything here that you can. Say it in your own words."))
    }
    @ViewBuilder private func setup(_ chat: Chat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if Chat.claude == nil {
                Text("Work with an AI").font(.headline)
                Text(
                    "Install Claude Code to ask for things right here, or connect another assistant. It works in this song while you keep playing."
                )
                SettingsLink { Text("Connect…") }
            } else if chat.signedIn == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            } else {
                Text("Ask Claude from Here").font(.headline)
                Text("Claude Code is on this Mac but not signed in. Sign in once to ask for things right here.")
                Button("Sign In…") { chat.signIn() }.buttonStyle(.borderedProminent)
            }
        }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(16)
    }
}

/// Always there while Claude works, also between two steps, with the time it has taken. Without it a long think looks like it got stuck.
struct Working: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let c = app.assistant.chat
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(c.doing.isEmpty ? "Answering…" : c.doing)
            TimelineView(.periodic(from: c.began, by: 1)) { t in
                let s = max(0, Int(t.date.timeIntervalSince(c.began)))
                if s >= 5 { Text("\(s / 60):\(String(format: "%02d", s % 60))").monospacedDigit().foregroundStyle(.tertiary) }
            }
        }.foregroundStyle(.secondary).help("Big changes can take a few minutes. You can go on working, or press Stop")
    }
}
/// The line above the message box. On its own, so moving notes doesn't redraw the conversation.
private struct Sees: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let chat = app.assistant.chat
        HStack(spacing: 5) {
            Image(systemName: "eye").foregroundStyle(.tertiary)
            Text("Sees \(chat.about ?? seen)").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            if chat.about != nil {
                Button("Clear", systemImage: "xmark.circle.fill") { chat.about = nil }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
        }.font(.caption).padding(.horizontal, 16).help("What Claude sees along with your message")
    }
    /// What's open, in a few words.
    private var seen: String {
        let n = app.picked.count
        let s = app.section?.name
        return [s == app.track?.name ? nil : s, app.track?.name, n > 0 ? "\(n) note\(n == 1 ? "" : "s") selected" : nil].compactMap { $0 }
            .joined(
                separator: ", ")
    }
}
/// Starting points, never the only way in. Ones that end in … go in the box for you to finish.
private struct Suggestions: View {
    @Environment(AppModel.self) private var app
    @Binding var text: String
    var ready: () -> Void
    var body: some View {
        Wrap(spacing: 6) {
            if app.isBlank {
                ForEach(
                    [
                        ("Make a Beat…", "Make a beat that feels like "), ("Write a Melody…", "Write a melody that "),
                        ("Find a Sound…", "Find me a sound that’s "),
                    ], id: \.0
                ) { p in
                    Button(p.0) {
                        text = p.1
                        ready()
                    }
                }
            } else {
                // Drums for a song that has some, or a mix of vocals nobody sang, would only show that it isn't looking.
                let head = app.head
                ForEach(
                    Tools.prompts.filter { p in
                        p.name == "drums_for_this" ? !head.drums : p.name == "mix_vocals" ? head.sung : p.name == "variation" ? app.useID != nil : true
                    }, id: \.name
                ) { p in Button(p.title) { app.assistant.chat.ask(p.text, shown: p.title) } }
            }
        }.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small).padding(.horizontal, 14).padding(.bottom, 10).frame(
            maxWidth: .infinity, alignment: .leading)
    }
}

/// Which assistants on this Mac can reach Composr.
@MainActor @Observable final class Connections {
    enum State: Equatable { case missing, off, on, stale, busy }
    struct Kind: Identifiable { var id: String, name: String, about: String }
    static let kinds = [
        Kind(id: "claude", name: "Claude", about: "The Claude app and Claude Code. Restart the app after connecting."),
        Kind(id: "cursor", name: "Cursor", about: "Restart it after connecting"),
    ]
    private(set) var state: [String: State] = [:]
    var problem: String?
    nonisolated private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static func file(_ k: String) -> URL? {
        switch k {
        case "code": home.appendingPathComponent(".claude.json")
        case "desktop": home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        case "cursor": home.appendingPathComponent(".cursor/mcp.json")
        default: nil
        }
    }
    /// Claude keeps two lists of its own, one for the app and one for Claude Code. Here they're one thing: connecting sets both.
    private static func parts(_ k: String) -> [String] {
        (k == "claude" ? ["code", "desktop"] : [k]).filter { p in
            p == "code"
                ? Chat.claude != nil : file(p).map { FileManager.default.fileExists(atPath: $0.deletingLastPathComponent().path) } == true
        }
    }
    /// Only reads the one entry that's ours.
    private static func look(_ part: String) -> State {
        let q = file(part).flatMap { try? Data(contentsOf: $0) }.flatMap { JSON.parse($0) }?["mcpServers"]["composr"]["command"].text
        return q == nil ? .off : q == Chat.helper.path ? .on : .stale
    }
    func refresh() {
        for k in Self.kinds {
            let all = Self.parts(k.id).map(Self.look)
            state[k.id] = all.isEmpty ? .missing : all.allSatisfy { $0 == .on } ? .on : all.allSatisfy { $0 == .off } ? .off : .stale
        }
    }
    func connect(_ k: String, _ on: Bool) {
        problem = nil
        state[k] = .busy
        let parts = Self.parts(k)
        for p in parts where p != "code" {
            if let f = Self.file(p) { do { try Self.write(f, on) } catch { problem = error.localizedDescription } }
        }
        // Claude Code keeps its own settings, so it makes the change itself.
        guard parts.contains("code"), let exe = Chat.claude else {
            refresh()
            return
        }
        let helper = Chat.helper.path
        Task {
            let e = await Task.detached { () -> String? in
                func run(_ a: [String]) -> (Int32, String) {
                    let p = Process()
                    let o = Pipe()
                    p.executableURL = exe
                    p.arguments = a
                    p.standardOutput = o
                    p.standardError = o
                    p.standardInput = FileHandle.nullDevice
                    p.currentDirectoryURL = Self.home
                    p.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("CLAUDE") }
                    do { try p.run() } catch { return (1, error.localizedDescription) }
                    let d = o.fileHandleForReading.readDataToEndOfFile()
                    p.waitUntilExit()
                    return (p.terminationStatus, String(decoding: d, as: UTF8.self))
                }
                _ = run(["mcp", "remove", "--scope", "user", "composr"])
                guard on else { return nil }
                let r = run(["mcp", "add", "--scope", "user", "composr", "--", helper])
                return r.0 == 0 ? nil : r.1.trimmingCharacters(in: .whitespacesAndNewlines)
            }.value
            if let e { problem = e }
            refresh()
        }
    }
    /// Changes our entry in an app's settings and nothing else. How they were is kept beside them.
    private static func write(_ f: URL, _ on: Bool) throws {
        var j: [String: JSON] = [:]
        if let d = try? Data(contentsOf: f), !d.isEmpty {
            guard let o = JSON.parse(d)?.object else {
                throw AssistError(
                    "\(f.lastPathComponent) has a mistake in it, so it was left alone. Fix it, or add Composr by hand with Copy Setup.")
            }
            j = o
            try d.write(to: f.appendingPathExtension("before-composr"), options: .atomic)
        }
        var s = j["mcpServers"]?.object ?? [:]
        s["composr"] = on ? .object(["command": .string(Chat.helper.path)]) : nil
        j["mcpServers"] = .object(s)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try e.encode(JSON.object(j)).write(to: f, options: .atomic)
    }
    static var setup: String {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return (try? e.encode(JSON.object(["mcpServers": ["composr": ["command": .string(Chat.helper.path)]]]))).map {
            String(decoding: $0, as: UTF8.self)
        } ?? ""
    }
}
struct AssistantSettings: View {
    @Environment(AppModel.self) private var app
    @State private var c = Connections()
    @State private var copied = false
    @State private var you = ""
    var body: some View {
        let a = app.assistant
        let chat = a.chat
        Form {
            SwiftUI.Section {
                Toggle(
                    "Show Claude",
                    isOn: Binding(
                        get: { app.usesClaude },
                        set: { v in
                            if !v { chat.cancel() }
                            app.usesClaude = v
                            if v { chat.checkSignIn(again: true) }
                        }))
            } footer: {
                Text(
                    "Turn this off for a music program without AI. The Claude button, its panel and everything that asks Claude disappear. Your chats are kept."
                )
            }
            if Chat.claude != nil, app.usesClaude {
                SwiftUI.Section {
                    LabeledContent {
                        if chat.signedIn == nil {
                            ProgressView().controlSize(.small)
                        } else if chat.signedIn == false {
                            Button("Sign In…") { chat.signIn() }
                        } else {
                            Button("Switch Account…") { chat.signIn() }
                        }
                    } label: {
                        Text("Claude")
                        Text(
                            chat.signedIn == true
                                ? chat.account.map { "Signed in as \($0)" } ?? "Signed in"
                                : chat.signedIn == nil ? "Checking…" : "Not signed in")
                    }
                } header: {
                    Text("Account")
                } footer: {
                    Text(
                        "Composr uses the sign-in of Claude Code on this Mac. The Claude app has its own, so the two can be different accounts."
                    )
                }
            }
            if app.usesClaude {
                SwiftUI.Section {
                    TextEditor(text: $you).font(.body).scrollContentBackground(.hidden).padding(.vertical, 2).frame(
                        minHeight: 72, maxHeight: 160
                    ).accessibilityLabel("What Claude knows about you").onChange(of: you) {
                        if you != Remembered.you { Remembered.you = you }
                    }
                } header: {
                    Text("What Claude Knows About You")
                } footer: {
                    Text(
                        "One note per line. Claude reads this in every song and adds facts about your voice and your gear. It doesn’t keep what you liked: every song starts fresh."
                    )
                }
            }
            SwiftUI.Section {
                LabeledContent {
                    if YouTube.shared.signedIn {
                        Button("Sign Out") { YouTube.shared.signOut() }
                    } else {
                        Button("Sign In…") { YouTube.shared.signIn() }
                    }
                } label: {
                    Text("YouTube")
                    Text(YouTube.shared.signedIn ? "Signed in" : "Not signed in")
                }
            } footer: {
                Text("Used only to fetch songs you want Composr to listen to.")
            }
            SwiftUI.Section {
                Toggle("Let AI Assistants Help", isOn: Binding(get: { a.on }, set: { a.on = $0 }))
                if a.busyElsewhere {
                    Label("Another copy of Composr is open, and assistants are talking to that one.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text(
                    "Assistants on this Mac can read and change the open song while you work. They can’t see your screen or move your pointer. Every change can be undone, and nothing changes while you’re recording."
                )
            }
            SwiftUI.Section {
                ForEach(Connections.kinds) { k in
                    let s = c.state[k.id] ?? .off
                    if s != .missing {
                        LabeledContent {
                            switch s {
                            case .busy: ProgressView().controlSize(.small)
                            case .on:
                                HStack {
                                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green, .primary)
                                    Button("Disconnect") { c.connect(k.id, false) }
                                }
                            case .stale: Button("Connect Again") { c.connect(k.id, true) }
                            default: Button("Connect") { c.connect(k.id, true) }
                            }
                        } label: {
                            Text(k.name)
                            Text(k.about)
                        }
                    }
                }
                LabeledContent {
                    Button(copied ? "Copied" : "Copy Setup") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Connections.setup, forType: .string)
                        copied = true
                    }
                } label: {
                    Text("Another App")
                    Text("Paste this into the MCP settings of any app that supports it")
                }
                if let p = c.problem { Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.primary, .yellow) }
            } header: {
                Text("Connect")
            }.disabled(!a.on)
        }.formStyle(.grouped).onAppear {
            c.refresh()
            chat.checkSignIn(again: true)
            you = Remembered.you
        }.onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in you = Remembered.you }
    }
}

/// Everything you can do with your hands, on one page.
struct HelpView: View {
    private var ai: Bool { AppModel.shared?.usesClaude != false }
    private var groups: [(String, [(String, String)])] {
        [
            (
                "How It Works",
                [
                    ("Track", "One voice, instrument or drum kit. Its lane shows what it plays, all through the song"),
                    ("Region", "A recording, notes or a beat on a track. Move, copy, trim and repeat it; double-click to edit it below"),
                    ("Parts", "Name intro, verse and hook above the tracks. Drag a part, and all its music moves along"),
                ]
            ),
            (
                "Play and Record",
                [
                    ("Space", "Play or stop, also a sound you’re trying in the browser. While you tap in the lyrics, it taps"),
                    ("Esc", "Silence a sound that rings on"), ("Return", "Go to the beginning, or to the start of the loop"),
                    ("⌘G", "Go to a bar, a beat or a part of the song"), ("⌥⌘← →", "One bar back or on"),
                    ("⌃⌘← →", "To the part before or after"),
                    ("← and →", "With nothing selected, move the playhead by a bar. ⌥ moves by a beat"),
                    ("⇧⌘L", "Loop part of the song. Drag across the bar numbers to choose which"), ("⇧⌘M", "Metronome"),
                    ("⌘R", "Record on the selected track. In a loop, every time round is a take"),
                    ("⇧⌘R", "Capture what you just played, even if you weren’t recording"),
                    ("Letters", "Play the selected track. On drums, the middle row is the kit"),
                    ("\(Keys.octaveKeys.down) and \(Keys.octaveKeys.up)", "Octave down and up"),
                ]
            ),
            (
                "Steps",
                [
                    ("Click", "Add or remove a step. Drag to paint a row"),
                    ("Drag a step", "Up and down for velocity, sideways to move it"),
                    ("Control-click", "Velocity, roll and probability"), ("M and S", "Mute and solo, for each drum too"),
                    ("⌘C and ⌘V", "Take the selected row to another region or drum"),
                    ("Drop a sound file", "On a drum to replace it, or below to add a track"),
                    ("Drag a name", "Put the track somewhere else"),
                ]
            ),
            (
                "Piano Roll",
                [
                    ("Double-click", "Add a note, or delete one. Keep holding and drag to set its length"),
                    ("Drag", "Move a note, or pull either end. ⌥ copies, ⌘ ignores the grid"),
                    ("⌘U", "Quantize: put notes exactly on the grid"), ("Velocity", "Drag across the bars at the bottom"),
                    ("Click “Velocity”", "Draw pitch bend, modulation or the sustain pedal there instead. ⇧ draws a straight line"),
                    ("⌃M", "Mute the selected notes. Edit › Change Notes has legato, strum, reverse and more"),
                    ("Arrow keys", "Move selected notes. ⇧ moves by an octave or a bar"),
                    ("Delete", "Remove what’s selected, or what’s under the pointer"),
                    ("Step Input", "In the Track menu: each key you press is the next note. → is a rest, ⌫ goes back, Esc ends it"),
                    ("⌘C and ⌘V", "Copy notes. They land where you last clicked"),
                    ("Pinch, or ⌘+ and ⌘−", "Zoom, in every editor. ⌘0 or a double tap with two fingers shows everything"),
                ]
            ),
            (
                "Tracks",
                [
                    ("Double-click", "In a lane, make a region. On one, edit it below"),
                    ("Drag a region", "Move it, also to another track. ⌥ copies, ⌥⇧ makes a linked copy. ⌃ ignores the grid"),
                    ("Pull an edge", "Trim. The upper right corner repeats the region instead"),
                    ("Drag across empty space", "Choose time on those tracks. With ⌘ also right through regions"),
                    ("⌘D and ⇧⌘D", "Repeat what’s chosen, once or as often as you say"),
                    ("⌘C and ⌘V", "Copy. It lands where you last clicked"), ("⌘T and ⌥⌘J", "Split at the playhead, join"),
                    ("A part’s name", "Click to choose everything in it, drag to move it, ⌥ to copy it"),
                    ("Bar numbers", "Click to move the playhead, drag to loop"),
                    ("Two recordings that overlap", "They crossfade by themselves"),
                    ("⌥-click S", "Hear only that track. Once more, and everything is back"),
                    ("⇧-click regions", "Choose several. What you set in the inspector is set for all of them"),
                ]
            ),
            (
                "Singing",
                [
                    ("Red button", "Record that voice. The song plays along"),
                    ("I, or ⌃I", "Input monitoring: hear yourself through the track’s effects. Use headphones"),
                    ("Sing it again", "Adds a take. Choose whether you hear the new one, the earlier one, or both at once"),
                    ("Sing a few bars again", "Drag across them on the track, then record. Everything around them stays"),
                    ("⌥-click a record button", "That track records along with the others, from its own input"),
                    (
                        "Guide melody",
                        "Notes with your words on them, to sing along to.\(ai ? " Write them yourself, or ask Claude." : "") They’re never in the finished song"
                    ),
                    ("Level and tuning", "Set once for a voice. Every later take has them"),
                    (
                        "Channel Preset",
                        "In the inspector: keep your microphone’s effects and tuning for every song, and let new voices start with them"
                    ),
                    ("Control-click a line of lyrics", "In Sing: say that it starts at the playhead, or move it by half a beat"),
                    ("Microphone", "Choose it and check its level under the voices"),
                    ("Click a take", "Use that take there. Drag across it to use only a part"),
                    ("The speaker on a take", "Play all of it together with the others, or silence it"),
                    ("Noise Reduction", "In the track settings, for hiss, hum and cheap microphones"),
                    ("Save as Sample", "Control-click a region to have it in every song, like a producer tag"),
                ]
            ),
            (
                "Your Songs",
                [
                    ("⌘O", "All songs, with when you last changed them. Click a column to sort"), ("⌘N", "A new song"),
                    ("Space", "Hear the selected song without opening it"), ("Return", "Open it"),
                    ("⌘⌫", "Move it to the Trash. ⌘Z brings it back"),
                ]
            ),
            (
                "Everything Else",
                [
                    ("⌘1, ⌘2, ⌘3, ⌘4", "Steps, piano roll, mixer, lyrics"), ("⌘5", "Versions: hear, compare and bring back"),
                    ("⌘6", "Automation"), ("⌃⌘S, ⌥⌘I", "Show or hide the browser and the inspector"),
                    ("⌘F", "Find a sound, or a song in the list of songs"),
                    ("⌥⌘N", "New region at the playhead"), ("⌘P", "Print the song as sheet music"),
                    (
                        "⌘B",
                        "Choose a sound: type what you’re after, ↓ to hear the next one, Return to keep it. \(Keys.stepKeys) steps through all of them"
                    ), ("Double-click a slider", "Put it back to where it normally is"), ("⌘K", "Musical typing: a keyboard on screen"),
                    ("⌘I", "Import audio or MIDI"), ("⌘E", "Export the song, stems or MIDI"),
                    ("⌘J, ⇧⌘J", ai ? "Ask Claude, start a new chat" : ""),
                    ("Control-click a slider", "Automate it, or assign a MIDI controller"),
                    ("⌘S", "Save a version you can come back to. The song itself is always saved"),
                ]
            ),
        ]
    }
    var body: some View {
        Form {
            ForEach(groups, id: \.0) { g in
                SwiftUI.Section(g.0) {
                    ForEach(g.1.filter { !$0.1.isEmpty }, id: \.0) { r in
                        // Two columns, so the eye finds the start of every line.
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            Text(r.0).frame(width: 190, alignment: .leading)
                            Text(r.1).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
        }.formStyle(.grouped).frame(width: 680).frame(minHeight: 420, idealHeight: 640)
    }
}

/// Above the message field, when the newest model needs a newer Claude Code than the one on this Mac.
private struct NewerClaude: View {
    var chat: Chat, version: ClaudeVersion
    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                if chat.updating {
                    ProgressView().controlSize(.small)
                    Text("Updating Claude Code…").foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                } else {
                    Image(systemName: chat.stuck ? "exclamationmark.triangle" : "arrow.down.circle").foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(
                        chat.stuck
                            ? "Claude Code couldn\u{2019}t be updated from here. Update it the way you installed it."
                            : "\(version.model) is available. It needs a newer Claude Code."
                    ).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(chat.stuck ? "Try Again" : "Update") { chat.update() }.buttonStyle(.bordered).controlSize(.small).help(
                        "Update Claude Code to version \(version.needs) or newer. Your chats stay")
                    Button("Not Now", systemImage: "xmark") { chat.skipVersion() }.labelStyle(.iconOnly).buttonStyle(.borderless).help(
                        "Hide this until there\u{2019}s another new model")
                }
            }.font(.callout).padding(.horizontal, 14).padding(.vertical, 8)
        }.accessibilityElement(children: .contain)
    }
}
