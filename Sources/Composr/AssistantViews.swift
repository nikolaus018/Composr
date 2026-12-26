import AppKit
import SwiftUI
import ComposrCore
import ComposrEngine
import ComposrAssist

/// Ideas from an assistant: try each over the music, keep one or none.
struct OfferBar: View {
    @Environment(AppModel.self) private var app
    var offer: Assistant.Offer
    var body: some View {
        let a = app.assistant, pick = Binding<Int?>(get: { offer.choice }, set: { a.tryOut($0) })
        HStack(spacing: 12) {
            Image(systemName: "sparkles").foregroundStyle(.tint).font(.title3)
            VStack(alignment: .leading, spacing: 1) { Text(offer.title).font(.headline).lineLimit(1); Text("From \(offer.by). Click one to hear it.").font(.caption).foregroundStyle(.secondary).lineLimit(1) }.layoutPriority(1)
            Spacer(minLength: 8)
            ViewThatFits(in: .horizontal) {
                Picker("Ideas", selection: pick) { Text("As It Was").tag(Int?.none); ForEach(offer.options.indices, id: \.self) { Text(offer.options[$0].name).tag(Int?.some($0)) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Picker("Ideas", selection: pick) { Text("As It Was").tag(Int?.none); ForEach(offer.options.indices, id: \.self) { Text(offer.options[$0].name).tag(Int?.some($0)) } }.pickerStyle(.menu).labelsHidden().fixedSize()
            }
            Button("Discard") { a.dismiss() }.help("Leave the song as it was")
            Button("Keep") { a.keep() }.buttonStyle(.borderedProminent).disabled(offer.choice == nil).help("Keep the idea you're hearing. Undo still takes it back.")
        }.padding(.horizontal, 16).padding(.vertical, 8).background(.bar).accessibilityElement(children: .contain).accessibilityLabel("Ideas from \(offer.by)")
    }
}
/// Something that needs attention and mustn't disappear by itself.
struct SaveWarning: View {
    @Environment(AppModel.self) private var app
    var why: String
    var body: some View { HStack(spacing: 12) { Label("Your song can't be saved. \(why)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.primary, .yellow).lineLimit(2); Spacer(); Button("Try Again") { app.retrySave() } }.padding(.horizontal, 16).padding(.vertical, 8).background(.yellow.opacity(0.15)) }
}

/// Producer beside the song: conversation, tools, suggestions and the composer.
struct AssistantPanel: View {
    @Environment(AppModel.self) private var app
    @State private var text = ""
    @State private var over = false
    @FocusState private var focus: Bool
    private enum Item: Identifiable { case line(Chat.Line), done(Assistant.Entry); var id: UUID { switch self { case .line(let l): l.id; case .done(let e): e.id } }; var at: Date { switch self { case .line(let l): l.at; case .done(let e): e.at } } }
    var body: some View {
        let a = app.assistant, chat = a.chat, items = (chat.lines.filter { !$0.internalContext }.map(Item.line) + a.log.filter { $0.at >= chat.since }.map(Item.done)).sorted { $0.at < $1.at }, ready = chat.ready
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Menu("Earlier Chats", systemImage: "clock.arrow.circlepath") { ForEach(chat.past) { o in Button { chat.goBack(to: o.id) } label: { Text(o.title); Text(o.at.formatted(.relative(presentation: .named))) } }; if chat.past.isEmpty { Text("No Earlier Chats") } else { Divider(); Button("Clear Earlier Chats", role: .destructive) { chat.forget() } }; Divider(); SettingsLink { Text("Producer Settings…") } }.menuStyle(.button).labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize().help("Earlier Producer conversations and settings")
                Spacer()
                Button("New Chat", systemImage: "square.and.pencil") { chat.startOver() }.labelStyle(.titleAndIcon).disabled(chat.lines.isEmpty && !chat.busy).help("Start a new chat (⇧⌘J). This one is kept, and the song stays as it is.")
            }.buttonStyle(.bordered).controlSize(.small).padding(.horizontal, 14).padding(.bottom, 8)
            if items.isEmpty, !chat.busy { Spacer(minLength: 0); if ready { welcome } else { setup(chat) }; Spacer(minLength: 0); if ready { Suggestions(text: $text) { toEnd() } } } else {
                ScrollViewReader { sv in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(items) { i in switch i { case .line(let l): bubble(l, last: l.id == chat.lines.last?.id); case .done(let e): done(e, last: e.id == a.log.last?.id) } }
                            if !chat.writing.isEmpty { words(chat.writing) }
                            if chat.busy { Working() }
                            if let o = a.offer { offer(o) }
                            if YouTube.shared.wanted, !chat.busy { SignInToYouTube { chat.ask("I'm signed in to YouTube now, so the song can be fetched. Go on with what I asked for.", shown: "Signed in to YouTube") } }
                            ForEach(Array(chat.waiting.enumerated()), id: \.0) { i, q in HStack(spacing: 6) { Text(q.shown ?? q.q).lineLimit(2); Button("Remove", systemImage: "xmark.circle.fill") { chat.unqueue(i) }.labelStyle(.iconOnly).buttonStyle(.borderless) }.foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 7).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Look.line) }.frame(maxWidth: .infinity, alignment: .trailing).help("Sent when Producer is done") }
                            Color.clear.frame(height: 1).id("end")
                        }.padding(.horizontal, 16).padding(.bottom, 12)
                    }.defaultScrollAnchor(.bottom).onChange(of: items.count) { withAnimation { sv.scrollTo("end") } }.onChange(of: chat.writing) { sv.scrollTo("end") }.onChange(of: chat.doing) { sv.scrollTo("end") }.onChange(of: a.offer?.id) { withAnimation { sv.scrollTo("end") } }.onChange(of: YouTube.shared.wanted) { withAnimation { sv.scrollTo("end") } }
                }
                if !ready { Divider(); setup(chat) }
            }
            if ready { input(chat) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).onAppear { if ready { toEnd() } }.onChange(of: chat.focus) { toEnd() }.onChange(of: ready) { if ready { toEnd() } else { focus = false } }
            .overlay { if over { RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: 2).padding(4) } }
            .onDrop(of: [.fileURL], isTargeted: $over) { l in for i in l { _ = i.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in text += (text.isEmpty ? "" : " ") + "\"\(u.path)\" "; toEnd() } } } }; return true }
    }
    private func toEnd() {
        focus = true
        Task {
            for d in [0.02, 0.08] {
                try? await Task.sleep(for: .seconds(d))
                if let v = (NSApp.keyWindow ?? NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true })?.firstResponder as? NSTextView, v.isFieldEditor {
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
                Menu { ForEach(ProducerProvider.allCases) { provider in Button { chat.selectProvider(provider) } label: { if chat.provider == provider { Label(provider.title, systemImage: "checkmark") } else { Text(provider.title) } } } } label: { Label(chat.provider.title, systemImage: "sparkles").labelStyle(.titleAndIcon) }.menuStyle(.borderlessButton).help("Choose Producer provider")
                Menu { ForEach(chat.provider.models, id: \.self) { model in Button { chat.model = model } label: { if chat.model == model { Label(model, systemImage: "checkmark") } else { Text(model) } } } } label: { Text(chat.model).lineLimit(1).frame(maxWidth: 105) }.menuStyle(.borderlessButton).help("Choose model")
                TextField(chat.busy ? "Add something for after this" : "Message Producer", text: $text, axis: .vertical).lineLimit(1...8).textFieldStyle(.plain).focused($focus).onSubmit(send).padding(.vertical, 3)
                if chat.busy, text.isEmpty { Button("Stop", systemImage: "stop.circle.fill") { chat.cancel() }.help("Stop") } else { Button("Send", systemImage: "arrow.up.circle.fill", action: send).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty).help("Send (Return)") }
            }.labelStyle(.iconOnly).buttonStyle(.borderless).imageScale(.large).padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 7).background(Look.well, in: RoundedRectangle(cornerRadius: 16)).overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Look.line) }.padding(.horizontal, 12).padding(.bottom, 12)
        }
    }
    private func send() { let t = text; guard !t.trimmingCharacters(in: .whitespaces).isEmpty else { return }; text = ""; app.assistant.chat.ask(t) }
    private func words(_ t: String) -> some View { Text((try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
    @ViewBuilder private func bubble(_ l: Chat.Line, last: Bool) -> some View {
        if l.mine { Text(l.text).textSelection(.enabled).padding(.horizontal, 12).padding(.vertical, 7).background(.quaternary, in: RoundedRectangle(cornerRadius: 14)).frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 36) } else if l.failed == true {
            HStack(alignment: .firstTextBaseline) { Label(l.text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.primary, .yellow); Spacer(minLength: 0); if last { Button("Try Again") { app.assistant.chat.retry() }.controlSize(.small) } }
        } else { words(l.text) }
    }
    /// One change, where it happened in the conversation. Click it to see the part.
    private func done(_ e: Assistant.Entry, last: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button { app.assistant.show(e) } label: { Label { Text(e.here ? e.what : "\(e.what), from \(e.by)").multilineTextAlignment(.leading) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }.contentShape(Rectangle()) }.buttonStyle(.plain).help("Show where")
            Spacer(minLength: 0)
            if last, app.undoingBy != nil { Button("Undo") { app.undo() }.buttonStyle(.borderless).help("Take this back") }
        }.font(.callout).foregroundStyle(.secondary)
    }
    /// The ideas on offer, to try without leaving the conversation.
    private func offer(_ o: Assistant.Offer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(o.title).font(.callout.weight(.semibold))
            ForEach([Int?.none] + o.options.indices.map { $0 }, id: \.self) { i in Button { app.assistant.tryOut(i) } label: { HStack { Image(systemName: o.choice == i ? "speaker.wave.2.fill" : "play.fill").foregroundStyle(o.choice == i ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).frame(width: 18); Text(i.map { o.options[$0].name } ?? "As it was"); Spacer(minLength: 0) }.padding(.horizontal, 10).padding(.vertical, 6).background(o.choice == i ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.quinary), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle()) }.buttonStyle(Plain()) }
            HStack { Button("Discard") { app.assistant.dismiss() }; Spacer(); Button("Keep") { app.assistant.keep() }.buttonStyle(.borderedProminent).disabled(o.choice == nil) }.controlSize(.small)
        }.padding(12).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line) }
    }
    private var welcome: some View {
        VStack(spacing: 8) {
            Image(systemName: "sparkles").font(.system(size: 30)).foregroundStyle(.tint)
            Text("Work with Producer").font(.title3.weight(.semibold)); Text("Choose a provider and ask for help with the song. Producer can use Composr’s music tools for you.").foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(.horizontal, 24)
    }
    @ViewBuilder private func setup(_ chat: Chat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Connect a provider").font(.headline)
            Text("Add an API key in Settings → Producer. Keys are stored in macOS Keychain.")
            SettingsLink { Text("Open Producer Settings…") }.buttonStyle(.borderedProminent)
        }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(16)
    }
}

/// Always there while Claude works, also between two steps, with the time it has taken. Without it a long think looks like it got stuck.
struct Working: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let c = app.assistant.chat
        HStack(spacing: 8) { ProgressView().controlSize(.small); Text(c.doing.isEmpty ? "Answering…" : c.doing); TimelineView(.periodic(from: c.began, by: 1)) { t in let s = max(0, Int(t.date.timeIntervalSince(c.began))); if s >= 5 { Text("\(s / 60):\(String(format: "%02d", s % 60))").monospacedDigit().foregroundStyle(.tertiary) } } }.foregroundStyle(.secondary).help("Big changes can take a few minutes. You can go on working, or press Stop.")
    }
}
/// The line above the message box. On its own, so moving notes doesn't redraw the conversation.
private struct Sees: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let chat = app.assistant.chat
        HStack(spacing: 5) {
            Image(systemName: "eye").foregroundStyle(.tertiary); Text("Sees \(chat.about ?? seen)").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            if chat.about != nil { Button("Clear", systemImage: "xmark.circle.fill") { chat.about = nil }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary) }
        }.font(.caption).padding(.horizontal, 16).help("What Producer sees along with your message")
    }
    /// What's open, in a few words.
    private var seen: String { let n = app.picked.count; return [app.section?.name, app.track?.name, n > 0 ? "\(n) note\(n == 1 ? "" : "s") selected" : nil].compactMap { $0 }.joined(separator: ", ") }
}
/// Starting points, never the only way in. Ones that end in … go in the box for you to finish.
private struct Suggestions: View {
    @Environment(AppModel.self) private var app
    @Binding var text: String
    var ready: () -> Void
    var body: some View {
        Wrap(spacing: 6) {
            if app.isBlank { ForEach([("Make a Beat…", "Make a beat that feels like "), ("Write a Melody…", "Write a melody that "), ("Find a Sound…", "Find me a sound that's ")], id: \.0) { p in Button(p.0) { text = p.1; ready() } } } else { ForEach(Tools.prompts, id: \.name) { p in Button(p.title) { app.assistant.chat.ask(p.text, shown: p.title) } } }
        }.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small).padding(.horizontal, 14).padding(.bottom, 10).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Which assistants on this Mac can reach Composr.
@MainActor @Observable final class Connections {
    enum State: Equatable { case missing, off, on, stale, busy }
    struct Kind: Identifiable { var id: String, name: String, about: String }
    static let kinds = [Kind(id: "desktop", name: "Claude Desktop", about: "External MCP client"), Kind(id: "cursor", name: "Cursor", about: "External MCP client")]
    private(set) var state: [String: State] = [:]
    var problem: String?
    nonisolated private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static func file(_ k: String) -> URL? { switch k { case "desktop": home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json"); case "cursor": home.appendingPathComponent(".cursor/mcp.json"); default: nil } }
    /// Only reads the one entry that's ours.
    func refresh() {
        for k in Self.kinds { guard let f = Self.file(k.id) else { continue }; let there = FileManager.default.fileExists(atPath: f.deletingLastPathComponent().path)
            let p = (try? Data(contentsOf: f)).flatMap { JSON.parse($0) }?["mcpServers"]; let q = p?["composr"]["command"].text; state[k.id] = !there ? .missing : q == nil ? .off : p?["composr"]["command"].text == Chat.helper.path ? .on : .stale }
    }
    func connect(_ k: String, _ on: Bool) {
        problem = nil; state[k] = .busy; let helper = Chat.helper.path
        guard let f = Self.file(k) else { return }
        do {
            var j: [String: JSON] = [:]
            if let d = try? Data(contentsOf: f), !d.isEmpty { guard let o = JSON.parse(d)?.object else { throw AssistError("\(f.lastPathComponent) has a mistake in it, so it was left alone. Fix it, or add Composr by hand with Copy Setup.") }; j = o; try d.write(to: f.appendingPathExtension("before-composr"), options: .atomic) }
            var s = j["mcpServers"]?.object ?? [:]; s["composr"] = on ? .object(["command": .string(helper)]) : nil; j["mcpServers"] = .object(s)
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; try e.encode(JSON.object(j)).write(to: f, options: .atomic)
        } catch { problem = error.localizedDescription }
        refresh()
    }
    static var setup: String { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]; return (try? e.encode(JSON.object(["mcpServers": ["composr": ["command": .string(Chat.helper.path)]]]))).map { String(decoding: $0, as: UTF8.self) } ?? "" }
}
struct AssistantSettings: View {
    @Environment(AppModel.self) private var app
    @State private var c = Connections()
    @State private var copied = false
    @State private var you = ""
    @State private var keys: [ProducerProvider: String] = [:]
    @State private var message: String?
    @State private var validating = false
    var body: some View {
        let a = app.assistant, chat = a.chat
        Form {
            SwiftUI.Section { Picker("Provider", selection: Binding(get: { chat.provider }, set: { chat.selectProvider($0) })) { ForEach(ProducerProvider.allCases) { Text($0.title).tag($0) } }; Picker("Model", selection: Binding(get: { chat.model }, set: { chat.model = $0 })) { ForEach(chat.provider.models, id: \.self) { Text($0).tag($0) } }; SecureField("API key for \(chat.provider.title)", text: Binding(get: { keys[chat.provider] ?? "" }, set: { keys[chat.provider] = $0 })) .textContentType(.password); HStack { Text(chat.ready ? "API key stored in Keychain" : "No API key stored").foregroundStyle(.secondary); Spacer(); Button("Validate") { let raw = keys[chat.provider] ?? ""; validating = true; message = nil; Task { do { try await chat.validateKey(raw); message = "Provider connection works." } catch { message = error.localizedDescription }; validating = false } }.disabled(validating || (keys[chat.provider] ?? "").isEmpty); if validating { ProgressView().controlSize(.small) }; Button("Save Key") { do { try KeychainStore.shared.set(keys[chat.provider] ?? "", for: chat.provider); message = "Key saved in Keychain." } catch { message = error.localizedDescription }; chat.refreshCredentialState() }.disabled((keys[chat.provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty); if chat.ready { Button("Disconnect", role: .destructive) { do { try KeychainStore.shared.remove(chat.provider); message = "Key removed." } catch { message = error.localizedDescription }; chat.refreshCredentialState() } } }; if let message { Text(message).font(.caption).foregroundStyle(.secondary) } } header: { Text("Provider") } footer: { Text("Provider API keys are billed separately from consumer subscriptions. Keys stay in macOS Keychain. OAuth credentials can be added later through the same provider credential interface. Validation sends a short API request and may incur a small charge.") }
            SwiftUI.Section { TextEditor(text: $you).font(.body).scrollContentBackground(.hidden).padding(.vertical, 2).frame(minHeight: 72, maxHeight: 160).accessibilityLabel("What Producer knows about you").onChange(of: you) { if you != Remembered.you { Remembered.you = you } } } header: { Text("What Producer Knows About You") } footer: { Text("One note per line. Producer reads this in every song and adds what it learns about your voice, your taste and your gear.") }
            SwiftUI.Section { LabeledContent { if YouTube.shared.signedIn { Button("Sign Out") { YouTube.shared.signOut() } } else { Button("Sign In…") { YouTube.shared.signIn() } } } label: { Text("YouTube"); Text(YouTube.shared.signedIn ? "Signed in" : "Not signed in") } } footer: { Text("Used only to fetch songs you want Composr to listen to.") }
            SwiftUI.Section { Toggle("Let AI Assistants Help", isOn: Binding(get: { a.on }, set: { a.on = $0 })); if a.busyElsewhere { Label("Another copy of Composr is open, and assistants are talking to that one.", systemImage: "info.circle").foregroundStyle(.secondary) } } footer: { Text("Assistants on this Mac can read and change the open song while you work. They can't see your screen or move your pointer. Every change can be undone, and nothing changes while you're recording.") }
            SwiftUI.Section {
                Text("External assistants use the same local Composr tool broker over MCP. This connection is separate from the provider used in Producer.").foregroundStyle(.secondary)
                ForEach(Connections.kinds) { k in let s = c.state[k.id] ?? .off
                    if s != .missing { LabeledContent { switch s { case .busy: ProgressView().controlSize(.small); case .on: HStack { Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green, .primary); Button("Disconnect") { c.connect(k.id, false) } }; case .stale: Button("Connect Again") { c.connect(k.id, true) }; default: Button("Connect") { c.connect(k.id, true) } } } label: { Text(k.name); Text(k.about) } } }
                LabeledContent { Button(copied ? "Copied" : "Copy Setup") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Connections.setup, forType: .string); copied = true } } label: { Text("Another App"); Text("Paste this into the MCP settings of any app that supports it") }
                if let p = c.problem { Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.primary, .yellow) }
            } header: { Text("External Assistants / MCP") }.disabled(!a.on)
        }.formStyle(.grouped).onAppear { c.refresh(); you = Remembered.you }.onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in you = Remembered.you }
    }
}

/// Everything you can do with your hands, on one page.
struct HelpView: View {
    private var groups: [(String, [(String, String)])] { [
        ("How It Works", [("Pattern", "What every channel plays: steps for drums and samples, notes for the rest"), ("Playlist", "Where patterns play in the song. They can overlap, repeat and be cut"), ("Pattern or Song", "The switch in the toolbar: repeat the open pattern, or play the playlist")]),
        ("Play and Record", [("Space", "Play or stop, also a sound you're trying in the browser"), ("Esc", "Silence a sound that rings on"), ("Return", "Go to the beginning, or to the start of the loop"), ("← and →", "With nothing selected, move the playhead by a bar. ⌥ moves by a beat"), ("⌘L", "Switch between pattern and song"), ("⇧⌘L", "Loop part of the song. Drag across the bar numbers to choose which"), ("⇧⌘M", "Metronome"), ("⌘R", "Record on the selected channel. In a loop, every time round is a take"), ("⇧⌘R", "Capture what you just played, even if you weren't recording"), ("Letters", "Play the selected channel. On drums, the middle row is the kit"), ("\(Keys.octaveKeys.down) and \(Keys.octaveKeys.up)", "Octave down and up")]),
        ("Steps", [("Click", "Add or remove a step. Drag to paint a row"), ("Drag a step", "Up and down for velocity, sideways to move it"), ("Two-finger click", "Velocity, roll and probability"), ("M and S", "Mute and solo, for each drum too"), ("⌘C and ⌘V", "Take the selected row to another pattern or drum"), ("Drop a sound file", "On a drum to replace it, or below to add a channel"), ("Drag a name", "Put the channel somewhere else")]),
        ("Piano Roll", [("Double-click", "Add a note, or delete one. Keep holding and drag to set its length"), ("Drag", "Move a note, or pull either end. ⌥ copies, ⌘ ignores the grid"), ("⌘U", "Quantize: put notes exactly on the grid"), ("Velocity", "Drag across the bars at the bottom"), ("Arrow keys", "Move selected notes. ⇧ moves by an octave or a bar"), ("Delete", "Remove what's selected, or what's under the pointer"), ("Pinch", "Zoom")]),
        ("Playlist", [("Double-click", "Place the open pattern, or open a block"), ("Drag", "Move a block. ⌥ copies"), ("Pull the right edge", "Repeat a pattern, or cut it short"), ("Pull the left edge", "Cut off the front. The music stays in place"), ("⌘T", "Split at the playhead"), ("⌘D", "Duplicate"), ("Bar numbers", "Click to move the playhead, drag to loop")]),
        ("Singing", [("Red button", "Record that voice. The song plays along"), ("Sing it again", "Adds a take. Choose whether you hear the new one, the earlier one, or both at once"), ("Level and tuning", "Set once for a voice. Every later take has them"), ("Microphone", "Choose it and check its level under the voices"), ("Click a take", "Use that take there. Drag across it to use only a part"), ("The speaker on a take", "Play all of it together with the others, or silence it"), ("Noise Reduction", "In the channel settings, for hiss, hum and cheap microphones"), ("Save as Sample", "Two-finger click a block or a recording to have it in every song, like a producer tag")]),
        ("Your Songs", [("⌘O", "All songs, with when you last changed them. Click a column to sort"), ("⌘N", "A new song"), ("Space", "Hear the selected song without opening it"), ("Return", "Open it"), ("⌘⌫", "Move it to the Trash. ⌘Z brings it back")]),
        ("Everything Else", [("⌘1, ⌘2, ⌘3, ⌘4", "Steps, piano roll, mixer, lyrics"), ("⌘6, ⌘7", "Automation, channel settings"), ("⌘P, ⇧⌘P", "New pattern, duplicate this pattern"), ("⌘B", "Choose a sound. The Channel menu steps through them"), ("⌘K", "Musical typing: a keyboard on screen"), ("⌘I", "Import audio or MIDI"), ("⌘J", "Open Producer"), ("Two-finger click a slider", "Automate it, or assign a MIDI controller"), ("⌘S", "Save a version you can come back to. The song itself is always saved")]),
    ] }
    var body: some View { Form { ForEach(groups, id: \.0) { g in SwiftUI.Section(g.0) { ForEach(g.1, id: \.0) { r in LabeledContent(r.0) { Text(r.1).multilineTextAlignment(.trailing) } } } } }.formStyle(.grouped).frame(width: 680).frame(minHeight: 420, idealHeight: 640) }
}
