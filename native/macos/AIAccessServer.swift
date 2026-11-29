import Foundation
import Network
import Security
import CryptoKit
import AppKit

@MainActor final class AIAccessServer {
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private var token = ""
    private var dispatchScopes: [String: String] = [:]
    private(set) var error: String?
    var changed: (() -> Void)?
    var invoke: ((String, [String: Any]) async throws -> Any)?
    let port: UInt16
    let internalDispatch: Bool
    init(port: UInt16 = 47821, internalDispatch: Bool = false) { self.port = port; self.internalDispatch = internalDispatch }
    var endpoint: String { "http://127.0.0.1:\(port)/mcp" }
    func configure() throws {
        let settings = ClientPreferences.load()["aiAccess"] as? [String: Any] ?? [:]
        if !internalDispatch && settings["enabled"] as? Bool != true { stop(); return }
        if listener != nil { return }
        if !internalDispatch, let saved = try AccountStore.load("ai-access") as? [String: Any], let value = saved["token"] as? String { token = value }
        else { var bytes = [UInt8](repeating: 0, count: 32); guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw appError("无法生成 AI 接入密钥") }; token = Data(bytes).base64EncodedString(); if !internalDispatch { try AccountStore.save("ai-access", ["token": token]) } }
        let parameters = NWParameters.tcp; parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        let server = try NWListener(using: parameters)
        server.newConnectionHandler = { [weak self] connection in Task { @MainActor in self?.accept(connection) } }
        server.stateUpdateHandler = { [weak self] state in Task { @MainActor in if case .failed(let failure) = state { self?.error = failure.localizedDescription; self?.stop() }; self?.changed?() } }
        listener = server; error = nil; server.start(queue: .main)
    }
    func dispatchConfiguration(source: String = "") throws -> [String: Any] {
        guard internalDispatch else { throw appError("不是内部调度服务") }
        try configure()
        let credential = source.isEmpty ? token : UUID().uuidString + UUID().uuidString
        if !source.isEmpty { dispatchScopes[credential] = source }
        return ["name": "agent-connect", "type": "http", "url": endpoint, "headers": [["name": "Authorization", "value": "Bearer " + credential]]]
    }
    func bindDispatchScope(_ source: String, to conversation: String) { for (key, value) in dispatchScopes where value == source { dispatchScopes[key] = conversation } }
    func status() -> [String: Any] { ["enabled": listener != nil, "allowTasks": (ClientPreferences.load()["aiAccess"] as? [String: Any])?["allowTasks"] as? Bool ?? false, "endpoint": endpoint, "error": error ?? ""] }
    func copyConfiguration() throws {
        guard listener != nil else { throw appError("请先开启 AI 接入") }
        let value: [String: Any] = ["mcpServers": ["agent-connect": ["type": "http", "url": endpoint, "headers": ["Authorization": "Bearer " + token]]]]
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(try jsonText(value), forType: .string)
    }
    func stop() { listener?.cancel(); listener = nil; for c in connections.values { c.cancel() }; connections.removeAll(); changed?() }
    private func accept(_ connection: NWConnection) {
        guard connections.count < 20 else { connection.cancel(); return }
        let id = UUID(); connections[id] = connection; connection.start(queue: .main)
        receive(connection, id: id, bytes: Data())
        Task { @MainActor [weak self, weak connection] in try? await Task.sleep(nanoseconds: 60_000_000_000); if self?.connections.removeValue(forKey: id) != nil { connection?.cancel() } }
    }
    private func receive(_ connection: NWConnection, id: UUID, bytes: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, failure in
            Task { @MainActor in
                guard let self else { return }; var all = bytes; all.append(data ?? Data())
                if all.count > 1_048_576 { self.reply(connection, id: id, status: 413, body: ["error": "Request too large"]); return }
                guard let divider = all.range(of: Data("\r\n\r\n".utf8)) else { if done || failure != nil { self.connections.removeValue(forKey: id); connection.cancel() } else { self.receive(connection, id: id, bytes: all) }; return }
                let header = String(data: all.prefix(upTo: divider.lowerBound), encoding: .utf8) ?? "", lines = header.components(separatedBy: "\r\n"), first = lines.first?.components(separatedBy: " ") ?? []
                var headers: [String: String] = [:]
                for line in lines.dropFirst() { let parts = line.split(separator: ":", maxSplits: 1); if parts.count == 2 { headers[String(parts[0]).lowercased()] = parts[1].trimmingCharacters(in: .whitespaces) } }
                guard first.count >= 2, first[0] == "POST", first[1] == "/mcp", headers["transfer-encoding"] == nil else { self.reply(connection, id: id, status: 405, body: ["error": "Use POST /mcp"]); return }
                guard ["127.0.0.1:\(self.port)", "localhost:\(self.port)"].contains(headers["host"] ?? ""), headers["origin"] == nil else { self.reply(connection, id: id, status: 403, body: ["error": "Local agent clients only"]); return }
                let expected = Data(("Bearer " + self.token).utf8), received = Data((headers["authorization"] ?? "").utf8)
                let scopedSource = (self.internalDispatch && (headers["authorization"] ?? "").hasPrefix("Bearer ")) ? self.dispatchScopes[String((headers["authorization"] ?? "").dropFirst(7))] : nil
                guard scopedSource != nil || SHA256.hash(data: expected) == SHA256.hash(data: received) else { self.reply(connection, id: id, status: 401, body: ["error": "Authentication required"]); return }
                guard let length = Int(headers["content-length"] ?? ""), length >= 0, length <= 1_000_000 else { self.reply(connection, id: id, status: 400, body: ["error": "Invalid content length"]); return }
                let body = all.suffix(from: divider.upperBound)
                if body.count < length { if done { self.reply(connection, id: id, status: 400, body: ["error": "Incomplete body"]) } else { self.receive(connection, id: id, bytes: all) }; return }
                guard let request = (try? JSONSerialization.jsonObject(with: body.prefix(length))) as? [String: Any] else { self.reply(connection, id: id, status: 400, body: ["error": "Invalid JSON"]); return }
                let requestID = request["id"] ?? NSNull(), method = request["method"] as? String ?? "", params = request["params"] as? [String: Any] ?? [:]
                if request["id"] == nil { self.reply(connection, id: id, status: 202, body: nil); return }
                do {
                    let result: Any
                    if method == "initialize" { result = ["protocolVersion": "2025-03-26", "serverInfo": ["name": "Agent Connect", "version": "0.4.0"], "capabilities": ["tools": ["listChanged": false]], "instructions": "Route tasks only to ready devices. Task submission requires an explicit requestKey. Tool approvals are handled in the Agent Connect UI."] as [String: Any] }
                    else if method == "ping" { result = [:] as [String: Any] }
                    else if method == "tools/list" { result = try await self.invoke?("aiTools", [:]) ?? [:] }
                    else if method == "tools/call" {
                        let name = params["name"] as? String ?? ""
                        let allowTasks = (ClientPreferences.load()["aiAccess"] as? [String: Any])?["allowTasks"] as? Bool ?? false
                        if name == "create_task" && !allowTasks && !self.internalDispatch { throw appError("Task access is disabled in Agent Connect settings") }
                        var scopedParams = params; scopedParams["source"] = scopedSource ?? ""
                        let value = try await self.invoke?(self.internalDispatch ? "dispatchTool" : "aiTool", scopedParams) ?? NSNull()
                        result = ["content": [["type": "text", "text": try jsonText(value)]], "isError": false] as [String: Any]
                    } else { self.reply(connection, id: id, status: 200, body: ["jsonrpc": "2.0", "id": requestID, "error": ["code": -32601, "message": "Method not found"]]); return }
                    self.reply(connection, id: id, status: 200, body: ["jsonrpc": "2.0", "id": requestID, "result": result])
                } catch { self.reply(connection, id: id, status: 200, body: ["jsonrpc": "2.0", "id": requestID, "error": ["code": -32000, "message": error.localizedDescription]]) }
            }
        }
    }
    private func reply(_ connection: NWConnection, id: UUID, status: Int, body: Any?) {
        let data = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data()
        var response = Data("HTTP/1.1 \(status) Response\r\nContent-Type: application/json\r\nContent-Length: \(data.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n".utf8); response.append(data)
        connection.send(content: response, completion: .contentProcessed { [weak self] _ in connection.cancel(); Task { @MainActor in self?.connections.removeValue(forKey: id) } })
    }
}
