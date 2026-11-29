import Foundation

@MainActor enum DirectAIProbe {
    static func run() {
        guard let index = CommandLine.arguments.firstIndex(of: "--dispatch-selftest"), CommandLine.arguments.count > index + 1 else { print("Missing fixture URL"); exit(1) }
        let baseURL = CommandLine.arguments[index + 1]
        Task { @MainActor in
            do {
                func require(_ value: Bool, _ message: String) throws { if !value { throw appError(message) } }
                var profile = DirectAIProfile(name: "Fixture", baseURL: baseURL, model: "fixture-dispatch", apiKey: "test-only")
                let store = DirectAIStore(inMemory: true)
                var taskKeys = [String](), accepted = Set<String>(), methods = [String](), sources = Set<String>()
                store.invoke = { method, args in
                    methods.append(method); sources.insert(args["_sourceConversation"] as? String ?? "")
                    switch method {
                    case "list_devices": return [["id": "fixture-device", "status": "online", "access": "ready"]]
                    case "list_projects": return [["deviceId": "fixture-device", "cwd": "/fixture/project"]]
                    case "create_task":
                        try require(args["deviceId"] as? String == "fixture-device" && args["cwd"] as? String == "/fixture/project", "Wrong routing")
                        let key = args["requestKey"] as? String ?? ""; taskKeys.append(key); accepted.insert(key)
                        return ["accepted": true, "taskId": "fixture-task"]
                    case "get_task": return ["taskId": "fixture-task", "taskStatus": "running"]
                    default: throw appError("Unexpected tool")
                    }
                }
                try store.saveProfile(profile)
                let id = try store.create(profileID: profile.id, project: "")
                store.send("Dispatch fixture", to: id)
                while store.running.contains(id) { try await Task.sleep(nanoseconds: 20_000_000) }
                let chat = store.chat(id)!
                try require(sources == [id], "Tool calls lost their source conversation")
                try require(chat.error == nil, chat.error ?? "Dispatch failed")
                try require(chat.items.last?.text == "DISPATCH_FIXTURE_OK", "Missing final stream content")
                try require(taskKeys.count == 2 && accepted.count == 1 && !accepted.contains(""), "Task deduplication identity changed")
                try require(chat.items.contains { $0.taskID == "fixture-task" }, "Missing task navigation card")
                try require(methods.contains("list_devices") && methods.contains("list_projects") && methods.contains("get_task"), "Missing tool loop")
                try require(chat.tokens == 123, "Missing usage")
                let previousCreates = methods.filter { $0 == "create_task" }.count
                let scoped = try store.create(profileID: profile.id, project: "/selected/project", deviceID: "selected-device")
                store.send("Dispatch only to selected project", to: scoped)
                while store.running.contains(scoped) { try await Task.sleep(nanoseconds: 20_000_000) }
                try require(methods.filter { $0 == "create_task" }.count == previousCreates, "Selected project restriction was bypassed")
                try require(store.chat(scoped)!.items.contains { $0.role == "tool" && $0.text.contains("当前对话所选") }, "Missing project mismatch result")
                let client = DirectAIClient()
                profile.model = "fixture-json"
                let json = try await client.complete(profile: profile, messages: [.init(role: "user", content: "fixture")], tools: [], onText: { _ in })
                try require(json.message.content == "JSON_FIXTURE_OK", "JSON fallback failed")
                profile.model = "fixture-error"
                do { _ = try await client.complete(profile: profile, messages: [.init(role: "user", content: "fixture")], tools: [], onText: { _ in }); throw appError("Expected HTTP failure") }
                catch { try require(error.localizedDescription.contains("401") && !error.localizedDescription.contains("server-secret"), "HTTP failure was not sanitized") }
                profile.model = "fixture-slow"
                let slow = Task { try await client.complete(profile: profile, messages: [.init(role: "user", content: "fixture")], tools: [], onText: { _ in }) }
                try await Task.sleep(nanoseconds: 200_000_000); slow.cancel()
                do { _ = try await slow.value; throw appError("Expected cancellation") } catch { try require(error is CancellationError || (error as NSError).code == NSURLErrorCancelled, "Cancellation did not propagate") }
                for bad in ["http://example.com/v1", "https://user:secret@example.com", "https://example.com/v1?key=secret", "file:///tmp/model"] {
                    profile.baseURL = bad
                    do { _ = try profile.endpoint(); throw appError("Accepted invalid endpoint") } catch { try require(error.localizedDescription != "Accepted invalid endpoint", "Endpoint validation failed") }
                }
                let interrupted = [AIWireMessage(role: "assistant", tool_calls: [AIWireCall(id: "pending", function: .init(name: "create_task", arguments: "{}"))]), AIWireMessage(role: "user", content: "continue")]
                let fixed = AIWireMessage.normalized(interrupted)
                try require(fixed.count == 3 && fixed[1].role == "tool" && fixed[1].tool_call_id == "pending", "Interrupted transcript not repaired")
                let internalMCP = AIAccessServer(port: 47829, internalDispatch: true)
                var invokedInternal = false, mcpSource = ""
                internalMCP.invoke = { method, params in mcpSource = params["source"] as? String ?? ""; invokedInternal = method == "dispatchTool"; return ["fixture": true] }
                let config = try internalMCP.dispatchConfiguration(source: "pending-fixture")
                internalMCP.bindDispatchScope("pending-fixture", to: "source-fixture")
                defer { internalMCP.stop() }
                try await Task.sleep(nanoseconds: 150_000_000)
                var request = URLRequest(url: URL(string: config["url"] as! String)!); request.httpMethod = "POST"
                let header = (config["headers"] as! [[String: String]])[0]
                request.setValue(header["value"], forHTTPHeaderField: "Authorization"); request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "list_devices", "arguments": [:]]] as [String: Any])
                let (mcpData, response) = try await URLSession.shared.data(for: request)
                try require((response as? HTTPURLResponse)?.statusCode == 200 && invokedInternal && mcpSource == "source-fixture", "Internal MCP did not route in-process")
                try require((try JSONSerialization.jsonObject(with: mcpData) as? [String: Any])?["result"] != nil, "Internal MCP result missing")
                print("{\"dispatchSelftest\":true,\"streaming\":true,\"tools\":true,\"stableTaskKeys\":true,\"cancellation\":true,\"jsonFallback\":true,\"validation\":true}")
                exit(0)
            } catch { fputs("Dispatch selftest failed: \(error.localizedDescription)\n", stderr); exit(1) }
        }
        Timer.scheduledTimer(withTimeInterval: 40, repeats: false) { _ in print("Dispatch selftest timed out"); exit(1) }
        RunLoop.main.run()
    }
}
