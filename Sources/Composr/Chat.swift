import AppKit
import Observation
import ComposrAssist

/// Producer's per-song conversation and provider-independent turn state.
@MainActor @Observable final class Chat {
    struct ToolCall: Codable { var id: String; var name: String; var arguments: JSON }
    struct Line: Identifiable, Codable { var id = UUID(); var mine: Bool; var text: String; var at = Date(); var failed: Bool?; var internalContext = false; var toolCalls: [ToolCall]?; var toolCallID: String?; var toolName: String? }
    struct Old: Codable, Identifiable { var id: UUID; var lines: [Line]; init(id: UUID = UUID(), lines: [Line]) { self.id = id; self.lines = lines }; var title: String { String((lines.first(where: \.mine) ?? lines.first)?.text.prefix(60) ?? "Chat") }; var at: Date { lines.last?.at ?? .distantPast } }
    private(set) var lines: [Line] = []
    private(set) var past: [Old] = []
    private(set) var writing = ""
    private(set) var busy = false
    private(set) var doing = ""
    private(set) var began = Date()
    private(set) var waiting: [(q: String, shown: String?)] = []
    private(set) var since = Date.distantPast
    var about: String?
    var focus = 0
    var provider: ProducerProvider { didSet { UserDefaults.standard.set(provider.rawValue, forKey: "producer.provider") } }
    private(set) var hasCredential = false
    private(set) var snapshots: [ProducerConversation.Snapshot] = []
    private(set) var activity: [ProducerConversation.Activity] = []
    var model: String { didSet { UserDefaults.standard.set(model, forKey: "producer.model.\(provider.rawValue)") } }
    @ObservationIgnored private var folder: URL?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var before: String?
    @ObservationIgnored private var lastQuestion: (q: String, shown: String?)?

    init() {
        let selected = ProducerProvider(rawValue: UserDefaults.standard.string(forKey: "producer.provider") ?? "") ?? .openAI
        provider = selected
        model = UserDefaults.standard.string(forKey: "producer.model.\(selected.rawValue)") ?? selected.defaultModel
        hasCredential = KeychainStore.shared.hasKey(for: selected)
    }
    private struct LegacyFile: Decodable { struct Past: Decodable { var lines: [Line] }; var lines: [Line]; var past: [Past]?; var before: String? }
    var ready: Bool { hasCredential }
    func refreshCredentialState() { hasCredential = KeychainStore.shared.hasKey(for: provider) }
    func selectProvider(_ value: ProducerProvider) { provider = value; model = UserDefaults.standard.string(forKey: "producer.model.\(value.rawValue)") ?? value.defaultModel; refreshCredentialState() }
    func validateKey(_ raw: String) async throws {
        let adapter: ProviderAdapter = switch provider { case .openAI: OpenAIAdapter(); case .anthropic: AnthropicAdapter(); case .gemini: GeminiAdapter() }
        _ = try await adapter.send(model: model, system: "Reply with OK.", history: [Line(mine: true, text: "Reply with OK.")], credential: raw) { _ in }
    }
    func setDoing(_ text: String) { doing = text }
    func recordActivity(_ tool: String, _ summary: String) { activity.append(.init(at: Date(), tool: tool, summary: String(summary.prefix(500)))); if activity.count > 200 { activity.removeFirst(activity.count - 200) }; save() }
    static var helper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/composr-mcp") }
    func step(_ message: String) { if busy { doing = message } }
    func linesForTesting(_ text: String) { lines = [Line(mine: false, text: text)]; save() }
    func open(_ song: URL?) {
        cancel(); folder = song; lines = []; past = []; waiting = []; writing = ""; about = nil; before = nil; snapshots = []; activity = []
        guard let song else { return }
        if let data = try? Data(contentsOf: song.appendingPathComponent("producer.json")), let file = try? JSONDecoder().decode(ProducerConversation.File.self, from: data) {
            lines = file.lines; past = file.past; before = file.before; snapshots = file.snapshots; activity = file.activity; return
        }
        if let data = try? Data(contentsOf: song.appendingPathComponent("chat.json")), let old = try? JSONDecoder().decode(LegacyFile.self, from: data) {
            lines = old.lines; past = (old.past ?? []).map { Old(lines: $0.lines) }; before = old.before; save()
        }
    }
    func renamed(to url: URL) { folder = url }
    static func split(_ song: URL) { }
    func carry(to url: URL?) { save(); folder = url; before = "Conversation continued from another song."; save() }
    func startOver() { since = Date(); if !lines.isEmpty { past.insert(Old(lines: lines), at: 0) }; if past.count > 40 { past.removeLast() }; lines = []; waiting = []; about = nil; before = nil; save(); focus += 1 }
    func goBack(to id: UUID) { guard let i = past.firstIndex(where: { $0.id == id }) else { return }; let old = past.remove(at: i); if !lines.isEmpty { past.insert(Old(lines: lines), at: 0) }; lines = old.lines; save(); focus += 1 }
    func forget() { past = []; save() }
    func ask(_ prompt: String, shown: String? = nil) {
        let q = prompt.trimmingCharacters(in: .whitespacesAndNewlines); guard !q.isEmpty else { return }
        guard ready else { fail("Add an API key for \(provider.title) in Settings → Producer first."); return }
        if busy { waiting.append((q, shown)); return }
        lastQuestion = (q, shown); let pointer = about; about = nil; lines.append(Line(mine: true, text: (shown ?? q) + (pointer.map { "\n→ \($0)" } ?? "")))
        let context = AppModel.shared.map { $0.isOpen ? $0.assistant.glance : "No song is open." } ?? "No song is open."
        snapshots.append(.init(at: Date(), summary: String(context.prefix(6000)))); if snapshots.count > 200 { snapshots.removeFirst(snapshots.count - 200) }; save()
        task = Task { await ProducerTurnLoop(chat: self).run(question: pointer.map { "About \($0): \(q)" } ?? q) }
    }
    func unqueue(_ i: Int) { if waiting.indices.contains(i) { waiting.remove(at: i) } }
    func cancel() { task?.cancel(); task = nil; if busy { busy = false; writing = ""; doing = "" } }
    func retry() { guard let retry = lastQuestion, !busy else { return }; if lines.last?.failed == true { lines.removeLast() }; if lines.last?.mine == true { lines.removeLast() }; ask(retry.q, shown: retry.shown) }
    func begin() { busy = true; began = Date(); writing = ""; doing = "Thinking…" }
    func append(_ text: String) { writing += text }
    func finish(_ text: String) {
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines); if !result.isEmpty { lines.append(Line(mine: false, text: result)) }
        busy = false; writing = ""; doing = ""; save()
        if !waiting.isEmpty { let next = waiting.removeFirst(); ask(next.q, shown: next.shown) }
    }
    func fail(_ message: String) { lines.append(Line(mine: false, text: message, failed: true)); busy = false; writing = ""; doing = ""; save() }
    var prompt: String { ProducerTurnLoop.instructions + (before.map { "\n\n\($0)" } ?? "") }
    private func save() { guard let folder else { return }; let file = ProducerConversation.File(lines: Array(lines.suffix(200)), past: past, before: before, snapshots: snapshots, activity: activity); try? JSONEncoder().encode(file).write(to: folder.appendingPathComponent("producer.json"), options: .atomic) }
}

/// Byte framing used by MCP self-tests and stdio transport.
final class LineBox: @unchecked Sendable {
    private var rest = Data(); private let f: @Sendable (Data) -> Void
    init(_ f: @escaping @Sendable (Data) -> Void) { self.f = f }
    func add(_ d: Data) { rest.append(d); while let i = rest.firstIndex(of: 10) { f(Data(rest[rest.startIndex..<i])); rest = Data(rest[rest.index(after: i)...]) } }
}
