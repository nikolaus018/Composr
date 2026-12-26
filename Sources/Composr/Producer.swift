import Foundation
import Security
import Observation
import ComposrAssist

enum ProducerProvider: String, CaseIterable, Identifiable {
    case openAI, anthropic, gemini
    var id: String { rawValue }
    var title: String { switch self { case .openAI: "OpenAI"; case .anthropic: "Anthropic / Claude"; case .gemini: "Google Gemini" } }
    var defaultModel: String { switch self { case .openAI: "gpt-6.2-sol"; case .anthropic: "claude-sonnet-5-6"; case .gemini: "gemini-3.8-flash" } }
    var models: [String] { switch self { case .openAI: ["gpt-6.2-sol", "gpt-6-luna", "gpt-6.3-astra"]; case .anthropic: ["claude-sonnet-5-6", "claude-opus-5-6", "claude-haiku-5-5"]; case .gemini: ["gemini-3.8-flash", "gemini-3.1-pro-preview", "gemini-3-flash-preview"] } }
}

/// Credential-source seam allows OAuth token providers to be added later without changing adapters.
protocol ProducerCredentialProviding { func credential(for provider: ProducerProvider) throws -> String }
enum ProducerCredentials { static var source: ProducerCredentialProviding = KeychainStore.shared }
final class KeychainStore: ProducerCredentialProviding {
    static let shared = KeychainStore()
    private let service = "com.composr.provider-key"
    func hasKey(for provider: ProducerProvider) -> Bool { (try? credential(for: provider)) != nil }
    func credential(for provider: ProducerProvider) throws -> String {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: provider.rawValue, kSecReturnData as String: true]
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?; let status = SecItemCopyMatching(q as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty else { throw ProducerError.missingKey(provider) }
        return value
    }
    func set(_ value: String, for provider: ProducerProvider) throws {
        let account = provider.rawValue
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        let data = Data(value.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query; add[kSecValueData as String] = data; add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(add as CFDictionary, nil); guard added == errSecSuccess else { throw ProducerError.keychain(added) }
        } else if status != errSecSuccess { throw ProducerError.keychain(status) }
    }
    func remove(_ provider: ProducerProvider) throws {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: provider.rawValue]
        let status = SecItemDelete(q as CFDictionary); guard status == errSecSuccess || status == errSecItemNotFound else { throw ProducerError.keychain(status) }
    }
}

enum ProducerError: LocalizedError {
    case missingKey(ProducerProvider), keychain(OSStatus), http(Int, String), malformed(String)
    var errorDescription: String? { switch self { case .missingKey(let p): "No API key is saved for \(p.title). Add one in Settings → Producer."; case .keychain(let s): "Keychain error (\(s))."; case .http(let s, let m): "Provider returned HTTP \(s): \(m)"; case .malformed(let m): "Provider response could not be read: \(m)" } }
}

struct ProducerConversation {
    struct Snapshot: Codable { var at: Date; var summary: String }
    struct Activity: Codable { var at: Date; var tool: String; var summary: String }
    struct File: Codable {
        var lines: [Chat.Line]; var past: [Chat.Old]; var before: String?; var snapshots: [Snapshot]; var activity: [Activity]
        enum CodingKeys: String, CodingKey { case lines, past, before, snapshots, activity }
        init(lines: [Chat.Line], past: [Chat.Old], before: String?, snapshots: [Snapshot] = [], activity: [Activity] = []) { self.lines = lines; self.past = past; self.before = before; self.snapshots = snapshots; self.activity = activity }
        init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); lines = try c.decode([Chat.Line].self, forKey: .lines); past = try c.decodeIfPresent([Chat.Old].self, forKey: .past) ?? []; before = try c.decodeIfPresent(String.self, forKey: .before); snapshots = try c.decodeIfPresent([Snapshot].self, forKey: .snapshots) ?? []; activity = try c.decodeIfPresent([Activity].self, forKey: .activity) ?? [] }
    }
}
struct ToolBroker {
    /// Schema catalogue shared with MCP and in-app providers.
    var tools: [Tools.Tool] { Tools.all }
    @MainActor func call(_ name: String, arguments: JSON) async throws -> String {
        guard Tools.all.contains(where: { $0.name == name }) else { throw ProducerError.malformed("Unknown tool: \(name)") }
        guard let app = AppModel.shared else { throw ProducerError.malformed("Composr is not ready.") }
        let reply = await app.assistant.handle(name, arguments, "Producer")
        if reply.failed { throw ProducerError.malformed(reply.text) }
        app.assistant.chat.recordActivity(name, reply.text)
        return reply.text
    }
}

struct ProviderResult { var text: String; var calls: [(id: String, name: String, arguments: JSON)] }
@MainActor protocol ProviderAdapter {
    var provider: ProducerProvider { get }
    func send(model: String, system: String, history: [Chat.Line], credential: String, onText: @MainActor (String) -> Void) async throws -> ProviderResult
}

struct OpenAIAdapter: ProviderAdapter {
    let provider: ProducerProvider = .openAI
    func send(model: String, system: String, history: [Chat.Line], credential: String, onText: @MainActor (String) -> Void) async throws -> ProviderResult {
        var messages: [[String: Any]] = [["role": "system", "content": system]]
        messages += history.map { line in
            if let id = line.toolCallID { return ["role": "tool", "tool_call_id": id, "content": line.text] }
            if let calls = line.toolCalls { return ["role": "assistant", "content": line.text, "tool_calls": calls.map { ["id": $0.id, "type": "function", "function": ["name": $0.name, "arguments": String(decoding: $0.arguments.data, as: UTF8.self)]] as [String: Any] }] }
            return ["role": line.mine ? "user" : "assistant", "content": line.text]
        }
        let defs = Tools.all.map { ["type": "function", "function": ["name": $0.name, "description": $0.about, "parameters": $0.input.foundation]] as [String: Any] }
        let body: [String: Any] = ["model": model, "messages": messages, "tools": defs, "stream": true]
        let events = try await streamRequest("https://api.openai.com/v1/chat/completions", body: body, headers: ["Authorization": "Bearer \(credential)"])
        var text = "", callParts: [Int: (String, String, String)] = [:]
        for event in events { guard let delta = ((event["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any]) else { continue }; if let chunk = delta["content"] as? String { text += chunk; onText(chunk) }; for c in delta["tool_calls"] as? [[String: Any]] ?? [] { let i = c["index"] as? Int ?? 0; var old = callParts[i] ?? ("", "", ""); if let id = c["id"] as? String { old.0 += id }; if let fn = c["function"] as? [String: Any] { old.1 += fn["name"] as? String ?? ""; old.2 += fn["arguments"] as? String ?? "" }; callParts[i] = old } }
        let calls = callParts.values.compactMap { id, name, args -> (id: String, name: String, arguments: JSON)? in guard let j = JSON.parse(args) else { return nil }; return (id, name, j) }
        return ProviderResult(text: text, calls: calls)
    }
}

struct AnthropicAdapter: ProviderAdapter {
    let provider: ProducerProvider = .anthropic
    func send(model: String, system: String, history: [Chat.Line], credential: String, onText: @MainActor (String) -> Void) async throws -> ProviderResult {
        let messages: [[String: Any]] = history.map { line in
            if let id = line.toolCallID { return ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": line.text]]] }
            if let calls = line.toolCalls { var content: [[String: Any]] = []; if !line.text.isEmpty { content.append(["type": "text", "text": line.text]) }; content += calls.map { ["type": "tool_use", "id": $0.id, "name": $0.name, "input": $0.arguments.foundation] }; return ["role": "assistant", "content": content] }
            return ["role": line.mine ? "user" : "assistant", "content": line.text]
        }
        let defs = Tools.all.map { ["name": $0.name, "description": $0.about, "input_schema": $0.input.foundation] as [String: Any] }
        let body: [String: Any] = ["model": model, "max_tokens": 4096, "system": system, "messages": messages, "tools": defs, "stream": true]
        let events = try await streamRequest("https://api.anthropic.com/v1/messages", body: body, headers: ["x-api-key": credential, "anthropic-version": "2023-06-01"])
        var text = "", ids: [Int: String] = [:], names: [Int: String] = [:], args: [Int: String] = [:]
        for event in events { switch event["type"] as? String { case "content_block_start": if let i = event["index"] as? Int, let b = event["content_block"] as? [String: Any], b["type"] as? String == "tool_use" { ids[i] = b["id"] as? String ?? UUID().uuidString; names[i] = b["name"] as? String ?? "" }; case "content_block_delta": guard let i = event["index"] as? Int, let d = event["delta"] as? [String: Any] else { continue }; if let chunk = d["text"] as? String { text += chunk; onText(chunk) }; if let partial = d["partial_json"] as? String { args[i, default: ""] += partial }; default: break } }
        let calls = names.keys.sorted().compactMap { i -> (id: String, name: String, arguments: JSON)? in guard let name = names[i], let j = JSON.parse(args[i] ?? "{}") else { return nil }; return (ids[i] ?? UUID().uuidString, name, j) }
        return ProviderResult(text: text, calls: calls)
    }
}

struct GeminiAdapter: ProviderAdapter {
    let provider: ProducerProvider = .gemini
    func send(model: String, system: String, history: [Chat.Line], credential: String, onText: @MainActor (String) -> Void) async throws -> ProviderResult {
        let contents: [[String: Any]] = history.map { line in
            if let id = line.toolCallID { return ["role": "user", "parts": [["functionResponse": ["name": line.toolName ?? "tool", "response": ["result": line.text], "id": id]]]] }
            if let calls = line.toolCalls { var parts: [[String: Any]] = []; if !line.text.isEmpty { parts.append(["text": line.text]) }; parts += calls.map { ["functionCall": ["name": $0.name, "args": $0.arguments.foundation]] }; return ["role": "model", "parts": parts] }
            return ["role": line.mine ? "user" : "model", "parts": [["text": line.text]]]
        }
        let funcs = Tools.all.map { ["name": $0.name, "description": $0.about, "parameters": $0.input.foundation] as [String: Any] }
        let body: [String: Any] = ["systemInstruction": ["parts": [["text": system]]], "contents": contents, "tools": [["functionDeclarations": funcs]]]
        let url = "https://generativelanguage.googleapis.com/v1beta/models/\(model):streamGenerateContent?alt=sse"
        let events = try await streamRequest(url, body: body, headers: ["x-goog-api-key": credential])
        var parts: [[String: Any]] = []
        for event in events { let ps = (((event["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? []; for part in ps { if let chunk = part["text"] as? String { onText(chunk) }; parts.append(part) } }
        let text = parts.compactMap { $0["text"] as? String }.joined()
        let calls = parts.compactMap { p -> (id: String, name: String, arguments: JSON)? in guard let fn = p["functionCall"] as? [String: Any], let name = fn["name"] as? String, let args = fn["args"], let bytes = try? JSONSerialization.data(withJSONObject: args), let j = JSON.parse(bytes) else { return nil }; return (UUID().uuidString, name, j) }
        return ProviderResult(text: text, calls: calls)
    }
}

private func request(_ url: String, body: [String: Any], headers: [String: String]) async throws -> [String: Any] {
    guard let u = URL(string: url) else { throw ProducerError.malformed("Invalid provider URL.") }
    var req = URLRequest(url: u); req.httpMethod = "POST"; req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    for (key, value) in headers { req.setValue(value, forHTTPHeaderField: key) }
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    let (data, response) = try await URLSession.shared.data(for: req)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else { let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]; throw ProducerError.http(status, (j?["error"] as? [String: Any])?["message"] as? String ?? String(decoding: data.prefix(500), as: UTF8.self)) }
    guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ProducerError.malformed("Expected JSON object.") }; return j
}

private func streamRequest(_ url: String, body: [String: Any], headers: [String: String]) async throws -> [[String: Any]] {
    guard let u = URL(string: url) else { throw ProducerError.malformed("Invalid provider URL.") }
    var req = URLRequest(url: u); req.httpMethod = "POST"; req.setValue("application/json", forHTTPHeaderField: "Content-Type"); req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    for (key, value) in headers { req.setValue(value, forHTTPHeaderField: key) }
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    let (bytes, response) = try await URLSession.shared.bytes(for: req)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else { throw ProducerError.http(status, "Streaming request failed.") }
    var events: [[String: Any]] = []
    for try await line in bytes.lines {
        try Task.checkCancellation()
        guard line.hasPrefix("data:") else { continue }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" || payload.isEmpty { continue }
        guard let data = payload.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
        if let error = object["error"] as? [String: Any] { throw ProducerError.malformed(error["message"] as? String ?? "Provider stream failed.") }
        events.append(object)
    }
    return events
}

@MainActor struct ProducerTurnLoop {
    let chat: Chat
    var broker = ToolBroker()
    static let instructions = "You are Producer, the beatmaker and audio engineer inside Composr. The person is the artist. Use Composr's tools for requested edits. Keep replies concise and music-focused.\n\n" + Tools.instructions + "\n\n" + Tools.how
    func run(question: String) async {
        chat.begin()
        do {
            let credential = try ProducerCredentials.source.credential(for: chat.provider)
            let adapter: ProviderAdapter = switch chat.provider { case .openAI: OpenAIAdapter(); case .anthropic: AnthropicAdapter(); case .gemini: GeminiAdapter() }
            let context = AppModel.shared.map { $0.isOpen ? "\nCurrent song: \($0.assistant.glance)" : "\nNo song is open." } ?? ""
            var history = chat.lines
            if let i = history.lastIndex(where: \.mine) { history[i].text = question + context }
            var finalText = ""
            for _ in 0..<12 {
                try Task.checkCancellation()
                let result = try await adapter.send(model: chat.model, system: chat.prompt, history: history, credential: credential) { chat.append($0) }
                if result.calls.isEmpty { finalText = result.text; break }
                history.append(Chat.Line(mine: false, text: result.text, internalContext: true, toolCalls: result.calls.map { Chat.ToolCall(id: $0.id, name: $0.name, arguments: $0.arguments) }))
                for call in result.calls {
                    chat.setDoing("Using \(call.name)…")
                    let output = try await broker.call(call.name, arguments: call.arguments)
                    history.append(Chat.Line(mine: true, text: output, internalContext: true, toolCallID: call.id, toolName: call.name))
                }
            }
            chat.finish(finalText)
        } catch is CancellationError { chat.fail("Stopped.") } catch { chat.fail(error.localizedDescription) }
    }
}

private extension JSON {
    var foundation: Any { switch self { case .string(let s): s; case .number(let n): n; case .bool(let b): b; case .array(let a): a.map(\.foundation); case .object(let o): o.mapValues(\.foundation); case .null: NSNull() } }
}
