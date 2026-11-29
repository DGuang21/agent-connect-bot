import Foundation

// Explicit developer validation. Reads only this app's own MCP credential; never prints it.
@MainActor enum MCPProbe {
    static func run() {
        let selfTest = CommandLine.arguments.contains("--mcp-selftest")
        var host: ProtocolHost?
        if selfTest {
            var settings = ClientPreferences.load(); settings["aiAccess"] = ["enabled": true, "allowTasks": true]
            settings["localAgents"] = ["codex-local": ["enabled": true]]; ClientPreferences.testOverride = settings
            host = ProtocolHost(mcpPort: 47822)
        }
        let endpoint = selfTest ? "http://127.0.0.1:47822/mcp" : "http://127.0.0.1:47821/mcp"
        func finish(_ code: Int32) -> Never { host?.stopServices(); ClientPreferences.testOverride = nil; exit(code) }

        Task { @MainActor in
            do {
                if let host { _ = try await host.call("boot", ["localOnly": true]); try await Task.sleep(nanoseconds: 3_000_000_000) }
                guard let account = try AccountStore.load("ai-access") as? [String: Any], let token = account["token"] as? String else { throw appError("AI 接入尚未启用") }
                var sequence = 0
                func request(_ method: String, _ params: [String: Any] = [:], authenticated: Bool = true) async throws -> (Int, [String: Any]) {
                    sequence += 1
                    var req = URLRequest(url: URL(string: endpoint)!); req.httpMethod = "POST"; req.timeoutInterval = 60
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type"); req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
                    if authenticated { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
                    req.httpBody = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": sequence, "method": method, "params": params])
                    let (data, response) = try await URLSession.shared.data(for: req)
                    return ((response as? HTTPURLResponse)?.statusCode ?? 0, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
                }
                func tool(_ name: String, _ args: [String: Any] = [:]) async throws -> Any {
                    let (_, body) = try await request("tools/call", ["name": name, "arguments": args])
                    if let failure = body["error"] as? [String: Any] { throw appError(failure["message"] as? String ?? "MCP failed") }
                    let result = body["result"] as? [String: Any], content = result?["content"] as? [[String: Any]]
                    return try jsonObject(content?.first?["text"] as? String ?? "null")
                }
                let (unauthorized, _) = try await request("tools/list", authenticated: false)
                guard unauthorized == 401 else { throw appError("Unauthenticated access was not rejected") }
                let (_, initBody) = try await request("initialize", ["protocolVersion": "2025-03-26", "capabilities": [:], "clientInfo": ["name": "agent-connect-self-check", "version": "1"]])
                let (_, toolBody) = try await request("tools/list"), definitions = (toolBody["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
                let devices = try await tool("list_devices") as? [[String: Any]] ?? [], conversations = try await tool("list_conversations", ["limit": 1]) as? [[String: Any]] ?? []
                print(try jsonText(["unauthorizedDenied": true, "initialized": initBody["result"] != nil, "tools": definitions.count, "devices": devices.count, "listed": conversations.count])); fflush(stdout)
                if CommandLine.arguments.contains("--task") {
                    guard let d = devices.first(where: { $0["provider"] as? String == "codex-local" }), let deviceID = d["id"] as? String else { throw appError("Enable local Codex first") }
                    let args: [String: Any] = ["deviceId": deviceID, "cwd": FileManager.default.homeDirectoryForCurrentUser.path, "prompt": "Connection test. Do not use tools or modify files. Reply exactly AGENT_CONNECT_MCP_OK", "requestKey": UUID().uuidString]
                    let result = try await tool("create_task", args) as? [String: Any] ?? [:], repeated = try await tool("create_task", args) as? [String: Any] ?? [:]
                    guard let task = result["taskId"] as? String, task == repeated["taskId"] as? String else { throw appError("Task deduplication failed") }
                    for _ in 0..<60 {
                        let state = try await tool("get_task", ["taskId": task]) as? [String: Any] ?? [:]
                        let turns = state["turns"] as? [[String: Any]] ?? [], items = turns.flatMap { $0["items"] as? [[String: Any]] ?? [] }
                        if state["running"] as? Bool != true && items.contains(where: { $0["type"] as? String == "assistant_message" && ($0["text"] as? String ?? "").contains("AGENT_CONNECT_MCP_OK") }) {
                            print(try jsonText(["taskRoundTrip": true, "deduplicated": true])); finish(0)
                        }
                        try await Task.sleep(nanoseconds: 1_000_000_000)
                    }
                    throw appError("MCP task response timed out")
                }
                finish(0)
            } catch { print("MCP check failed: \(error.localizedDescription)"); finish(1) }
        }
        RunLoop.main.run()
    }
}
