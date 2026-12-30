import AppKit
import ComposrAssist
import ComposrCore
import ComposrReference
import SwiftUI
import UniformTypeIdentifiers

/// Listening to someone else's song: find it, let Composr take it apart, and see what it's made of.
struct ReferenceView: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var found: [Found] = []
    @State private var before: [Heard] = []
    @State private var pick: String?
    @State private var heard: Heard?
    @State private var doing: (what: String, share: Double)?
    @State private var problem: String?
    @State private var login = false
    @State private var work: Task<Void, Never>?
    /// The file somebody chose, for adding the recording itself afterwards.
    @State private var chosen: String?
    @FocusState private var typing: Bool
    init(_ h: Heard? = nil) { _heard = State(initialValue: h) }
    var body: some View {
        VStack(spacing: 0) {
            if let h = heard {
                result(h)
            } else if !Models.ready, before.isEmpty {
                ContentUnavailableView(
                    "Not in This Copy", systemImage: "waveform.badge.magnifyingglass",
                    description: Text("Composr was built without the models that take a song apart. The README says how to add them.")
                ).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                search
            }
            Divider()
            HStack {
                if let h = heard {
                    Button("Back") { heard = nil }
                    Spacer()
                    Menu("Add to Song") {
                        Button("Tempo and Key") { use(h) }
                        Divider()
                        Button("Instruments on Separate Tracks") { bring(h, .every) }
                        Button("Whole Recording") { bring(h, .whole) }
                    }.fixedSize().disabled(app.recording != nil || app.finishing != nil)
                    if app.usesClaude { Button("Ask Claude for a Beat Like This") { ask(h) }.disabled(Chat.claude == nil) }
                    Button("Done") { app.referencing = false }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Choose File…") { file() }.disabled(doing != nil || !Models.ready)
                    Spacer()
                    Button("Cancel") { if work != nil { stop() } else { app.referencing = false } }.keyboardShortcut(.cancelAction)
                    Button("Listen") { go() }.keyboardShortcut(.defaultAction).disabled(
                        pick == nil && query.trimmingCharacters(in: .whitespaces).isEmpty || doing != nil || !Models.ready)
                }
            }.padding(.horizontal, Look.edge).padding(.vertical, 14)
        }.frame(width: 580, height: 500).onAppear {
            before = References.recent()
            typing = true
        }.onDisappear { work?.cancel() }
    }
    private var search: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Reference Song").font(.headline)
                Text(
                    "Composr separates the instruments and writes down the tempo, key, chords, drums and layout. The recording isn’t kept unless you add it to your song."
                ).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                TextField("Song and artist, or a link", text: $query).textFieldStyle(.roundedBorder).focused($typing).onChange(of: query) {
                    found = []
                    pick = nil
                    problem = nil
                }.disabled(doing != nil).padding(.top, 4)
            }.padding(.horizontal, Look.edge).padding(.vertical, 16)
            if let d = doing {
                VStack(spacing: 10) {
                    if d.share > 0 { ProgressView(value: d.share).frame(width: 260) } else { ProgressView().controlSize(.small) }
                    Text(d.what + "…").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let p = problem {
                ContentUnavailableView {
                    Label("Couldn’t Listen", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(curled(p)).textSelection(.enabled)
                } actions: {
                    if login {
                        Button("Sign In to YouTube…") {
                            YouTube.shared.signIn {
                                login = false
                                go()
                            }
                        }
                    }
                }
            } else if !found.isEmpty {
                List(found, selection: $pick) { f in
                    LabeledContent {
                        if let s = f.seconds { Text(clock(s)).monospacedDigit() }
                    } label: {
                        Text(f.title).lineLimit(1)
                        Text(f.artist.isEmpty ? f.site : "\(f.artist), \(f.site)").lineLimit(1)
                    }.tag(f.id)
                }.contextMenu(forSelectionType: String.self) { _ in
                } primaryAction: { _ in
                    go()
                }
            } else if !before.isEmpty {
                List {
                    SwiftUI.Section("Listened To") {
                        ForEach(before.indices, id: \.self) { i in
                            let h = before[i]
                            Button {
                                chosen = nil
                                heard = h
                                app.assistant.listened(h)
                            } label: {
                                LabeledContent {
                                    Text(Score(h).summary)
                                } label: {
                                    Text(h.title).lineLimit(1)
                                    if !h.artist.isEmpty { Text(h.artist).lineLimit(1) }
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    "Learn from a Song You Like", systemImage: "waveform.badge.magnifyingglass",
                    description: Text("Search for it, paste a link, or choose a file.")
                ).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private func result(_ h: Heard) -> some View {
        let s = Score(h)
        return Form {
            SwiftUI.Section {
                LabeledContent("Tempo", value: "\(Notation.short(s.tempo, 1)) bpm")
                LabeledContent("Key", value: s.key.name)
                LabeledContent("Chords") { Text(s.chords).multilineTextAlignment(.trailing).textSelection(.enabled) }
            } header: {
                Text(h.name).lineLimit(2)
            }
            SwiftUI.Section("Layout") {
                ForEach(s.layout.indices, id: \.self) { i in
                    let p = s.layout[i]
                    LabeledContent(
                        p.bars.count == 1 ? "Bar \(p.bars.lowerBound + 1)" : "Bars \(p.bars.lowerBound + 1)–\(p.bars.upperBound)"
                    ) {
                        Text(p.plays.isEmpty ? "Nearly silent" : p.plays.map(Score.names).joined(separator: ", ").capitalized(first: true))
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
        }.formStyle(.grouped)
    }
    private func clock(_ s: Double) -> String { "\(Int(s) / 60):" + String(format: "%02d", Int(s) % 60) }
    private func stop() {
        work?.cancel()
        work = nil
        doing = nil
    }
    /// A name is searched first, so you can say which one you meant. A link or a chosen result is listened to at once.
    private func go() {
        let q = query.trimmingCharacters(in: .whitespaces)
        problem = nil
        login = false
        if let f = found.first(where: { $0.id == pick }) {
            run { try await References.shared.listen(to: f, say: $0) }
        } else if q.lowercased().hasPrefix("http") || q.hasPrefix("/") || q.hasPrefix("~") {
            chosen = q
            run { try await References.shared.listen(to: q, say: $0).heard }
        } else {
            doing = ("Searching", 0)
            work = Task {
                do {
                    let l = try await Finder.search(q)
                    guard !Task.isCancelled else { return }
                    found = l
                    pick = l.first?.id
                    if l.isEmpty { problem = "Nothing was found for \"\(q)\"." }
                } catch { if !Task.isCancelled { problem = words(error) } }
                doing = nil
                work = nil
            }
        }
    }
    private func file() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.prompt = "Listen"
        guard p.runModal() == .OK, let u = p.url else { return }
        problem = nil
        chosen = u.path
        run { try await References.shared.listen(to: u.path, say: $0).heard }
    }
    private func run(_ f: @escaping @Sendable (@escaping @Sendable (String, Double) -> Void) async throws -> Heard) {
        doing = ("Fetching the song", 0)
        work = Task {
            do {
                let h = try await f { w, p in Task { @MainActor in if doing != nil { doing = (w, p) } } }
                guard !Task.isCancelled else { return }
                heard = h
                app.assistant.listened(h)
                before = References.recent()
            } catch { if !Task.isCancelled { problem = words(error) } }
            doing = nil
            work = nil
        }
    }
    private func words(_ e: Error) -> String {
        if let r = e as? Refused {
            login = r.wantsLogin
            YouTube.shared.refused(r)
            YouTube.shared.wanted = false
        }
        return (e as? AssistError)?.message ?? e.localizedDescription
    }
    private func use(_ h: Heard) {
        let s = Score(h)
        app.edit(label: "Tempo and Key of \(h.title)") {
            $0.tempo = min(300, max(20, s.tempo))
            $0.key = s.key
        }
        app.referencing = false
    }
    /// The message at the bottom of the window shows how far it is, and stops it.
    private func bring(_ h: Heard, _ p: SongParts) {
        guard let what = h.link ?? chosen else {
            app.referencing = false
            app.notice = "\(h.title) was a file. Choose it again under Listen to a Reference Song to add it."
            return
        }
        app.referencing = false
        Task {
            do {
                let r = try await app.bring(song: what, p, at: app.isBlank ? 0 : app.barAtHead, follow: nil) { _, _ in }
                app.notice = "\(r.title) is in the song."
            } catch is CancellationError {
            } catch let e as Refused {
                YouTube.shared.refused(e)
                YouTube.shared.wanted = false
                app.notice = e.localizedDescription + (e.wantsLogin ? " You can sign in under Settings." : "")
            } catch { app.notice = (error as? AssistError)?.message ?? "It couldn’t be added: \(error.localizedDescription)" }
        }
    }
    private func ask(_ h: Heard) {
        app.referencing = false
        app.assistant.open = true
        app.assistant.chat.ask(
            "Make a beat that feels like \(h.name). Listen to it with the reference tool first (\(h.link ?? h.name)).",
            shown: "Make a beat that feels like \(h.name)")
    }
}
