import Foundation

struct DirectAIProfile: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name = ""
    var baseURL = ""
    var model = ""
    var apiKey = ""
    var contextWindow = 0
    var requestUsage: Bool?
    func endpoint() throws -> URL {
        guard var parts = URLComponents(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.scheme == "https" || parts.scheme == "http" && ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host) else { throw appError("请输入 HTTPS API 地址；本机服务可使用 localhost HTTP。") }
        var path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.isEmpty { path = "v1" }
        if !path.hasSuffix("chat/completions") { path += "/chat/completions" }
        parts.path = "/" + path
        guard let url = parts.url else { throw appError("API 地址无效") }; return url
    }
    func validate() throws {
        _ = try endpoint()
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, !model.trimmingCharacters(in: .whitespaces).isEmpty else { throw appError("请填写名称和模型 ID。") }
        guard !apiKey.contains("\n"), !apiKey.contains("\r"), contextWindow >= 0 else { throw appError("API Key 或上下文窗口无效。") }
    }
}
struct AIWireCall: Codable {
    struct Function: Codable { var name: String; var arguments: String }
    var id: String
    var type = "function"
    var function: Function
}
struct AIWireMessage: Codable {
    var role: String
    var content: String?
    var tool_calls: [AIWireCall]?
    var tool_call_id: String?
    var reasoning_content: String?
    static func normalized(_ messages: [AIWireMessage]) -> [AIWireMessage] {
        var result: [AIWireMessage] = [], pending = Set<String>()
        for message in messages {
            if message.role != "tool" && !pending.isEmpty { for id in pending.sorted() { result.append(AIWireMessage(role: "tool", content: "{\"error\":\"Previous run was interrupted; do not resubmit automatically.\"}", tool_call_id: id)) }; pending.removeAll() }
            if message.role == "tool" { guard let id = message.tool_call_id, pending.remove(id) != nil else { continue } }
            result.append(message)
            if let calls = message.tool_calls { pending.formUnion(calls.map(\.id)) }
        }
        for id in pending.sorted() { result.append(AIWireMessage(role: "tool", content: "{\"error\":\"Previous run was interrupted; check task status before resubmitting.\"}", tool_call_id: id)) }
        return result
    }
}
struct AICompletion { var message: AIWireMessage; var tokens: Double?; var tokenUsage: [String: Any]? = nil; var resolvedModel: String? = nil }

// The configured model is separate from vendor Agent sessions and their credentials.
final class DirectAIClient: NSObject, URLSessionTaskDelegate {
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90; configuration.timeoutIntervalForResource = 240
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()
    deinit { session.invalidateAndCancel() }
    func complete(profile: DirectAIProfile, messages: [AIWireMessage], tools: [[String: Any]], onText: @escaping @MainActor (String) -> Void) async throws -> AICompletion {
        try profile.validate()
        var request = URLRequest(url: try profile.endpoint()); request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if !profile.apiKey.isEmpty { request.setValue("Bearer " + profile.apiKey, forHTTPHeaderField: "Authorization") }
        var body: [String: Any] = ["model": profile.model, "messages": try JSONSerialization.jsonObject(with: JSONEncoder().encode(AIWireMessage.normalized(messages))), "stream": true]
        if !tools.isEmpty { body["tools"] = tools; body["tool_choice"] = "auto" }
        if profile.requestUsage != false { body["stream_options"] = ["include_usage": true] }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw appError(status == 401 || status == 403 ? "AI 鉴权失败（\(status)），请检查模型配置中的 API Key。" : "AI 请求失败（HTTP \(status)），请检查地址、模型和服务状态。")
        }
        if response.value(forHTTPHeaderField: "Content-Type")?.contains("application/json") == true {
            var data = Data(); for try await byte in bytes { try Task.checkCancellation(); data.append(byte); if data.count > 4_000_000 { throw appError("AI 回复超过大小限制") } }
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            guard let raw = (object["choices"] as? [[String: Any]])?.first?["message"], let message = try? JSONDecoder().decode(AIWireMessage.self, from: JSONSerialization.data(withJSONObject: raw)) else { throw appError("AI 返回的消息格式不兼容") }
            if let text = message.content { await onText(text) }
            return AICompletion(message: message, tokens: (object["usage"] as? [String: Any])?["total_tokens"] as? Double, tokenUsage: object["usage"] as? [String: Any], resolvedModel: object["model"] as? String)
        }
        var accumulator = AIStreamAccumulator(), lastPublished = Date.distantPast
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let data = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" { accumulator.finished = true; break }
            guard !data.isEmpty else { continue }
            try accumulator.consume(data)
            if Date().timeIntervalSince(lastPublished) > 0.06 { await onText(accumulator.text); lastPublished = Date() }
        }
        try Task.checkCancellation()
        guard accumulator.finished else { throw appError("AI 连接中断，已显示收到的内容。请检查后继续，不会自动重发任务。") }
        await onText(accumulator.text)
        return try accumulator.completion()
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
struct AIStreamAccumulator {
    var text = "", reasoning = ""
    var calls: [Int: AIWireCall] = [:]
    var tokens: Double?
    var tokenUsage: [String: Any]?
    var resolvedModel: String?
    var finished = false
    var bytes = 0
    mutating func consume(_ line: String) throws {
        bytes += line.utf8.count; guard bytes <= 4_000_000 else { throw appError("AI 回复超过大小限制") }
        guard let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], object["error"] == nil else { throw appError("AI 返回了错误事件") }
        if let model = object["model"] as? String { resolvedModel = model }
        if let usage = object["usage"] as? [String: Any] { tokens = usage["total_tokens"] as? Double; tokenUsage = usage }
        guard let choice = (object["choices"] as? [[String: Any]])?.first else { return }
        if let reason = choice["finish_reason"] as? String, !reason.isEmpty { finished = true }
        let delta = choice["delta"] as? [String: Any] ?? [:]
        text += delta["content"] as? String ?? ""; reasoning += delta["reasoning_content"] as? String ?? ""
        for item in delta["tool_calls"] as? [[String: Any]] ?? [] {
            guard let index = item["index"] as? Int, index >= 0, index < 16 else { throw appError("AI 工具调用数量无效") }
            let fn = item["function"] as? [String: Any] ?? [:]
            var call = calls[index] ?? AIWireCall(id: "", function: .init(name: "", arguments: ""))
            if let id = item["id"] as? String { call.id = id }
            if let name = fn["name"] as? String { call.function.name += name }
            call.function.arguments += fn["arguments"] as? String ?? ""; calls[index] = call
        }
    }
    func completion() throws -> AICompletion {
        let ordered = calls.keys.sorted().compactMap { calls[$0] }
        guard ordered.allSatisfy({ !$0.id.isEmpty && !$0.function.name.isEmpty }), Set(ordered.map(\.id)).count == ordered.count, !text.isEmpty || !ordered.isEmpty else { throw appError("AI 未返回有效回复或工具调用") }
        return AICompletion(message: AIWireMessage(role: "assistant", content: text.isEmpty ? nil : text, tool_calls: ordered.isEmpty ? nil : ordered, reasoning_content: reasoning.isEmpty ? nil : reasoning), tokens: tokens, tokenUsage: tokenUsage, resolvedModel: resolvedModel)
    }
}
