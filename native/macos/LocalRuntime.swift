import Foundation
import AppKit

enum ClientPreferences {
    static var testOverride: [String: Any]?
    private static let nativeDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Agent Connect Native")
    #if DSH_PLUGIN
    static let directory = nativeDirectory.deletingLastPathComponent().appendingPathComponent("Agent Connect DSH")
    #else
    static let directory = nativeDirectory
    #endif
    static let url = directory.appendingPathComponent("preferences.json")

    static func load() -> [String: Any] {
        if let testOverride { return testOverride }
        if let data = try? Data(contentsOf: url) {
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        }
        #if DSH_PLUGIN
        // Preserve disabled local agents on upgrade. Never inherit another
        // credential store's cached conversations or pending dispatches.
        let legacy = nativeDirectory.appendingPathComponent("preferences.json")
        if let data = try? Data(contentsOf: legacy),
           let previous = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let agents = previous["localAgents"] as? [String: [String: Any]] {
            return ["localAgents": agents]
        }
        #endif
        return [:]
    }
    static func save(_ value: [String: Any]) throws {
        if testOverride != nil { testOverride = value; return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONSerialization.data(withJSONObject: value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

@MainActor final class LocalRuntime {
    private final class Child { let process = Process(); let input = Pipe(); let output = Pipe(); let errors = Pipe(); let writes = DispatchQueue(label: "agent-connect.stdin"); var bytes = Data() }
    private var children: [String: Child] = [:]
    var event: ((String, [String: Any]) -> Void)?
    static let agents = ["codex-local", "claude", "qoder", "deepseek"]
    static var searchPaths: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [home + "/.local/devtools/node/current/bin", home + "/.local/bin", home + "/.kimi-code/bin", home + "/Library/pnpm/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
    }
    static func executable(_ agent: String) -> String? {
        let settings = ClientPreferences.load()["localAgents"] as? [String: [String: Any]] ?? [:]
        if let custom = settings[agent]?["path"] as? String, !custom.isEmpty { return FileManager.default.isExecutableFile(atPath: custom) ? custom : nil }
        if agent == "codex-local" {
            let bundled = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"
            if FileManager.default.isExecutableFile(atPath: bundled) { return bundled }
        }
        let binary = ["codex-local": "codex", "claude": "claude", "qoder": "qodercli", "deepseek": "dsh"][agent] ?? ""
        return searchPaths.map { $0 + "/" + binary }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    static func catalog() -> [[String: Any]] {
        let settings = ClientPreferences.load()["localAgents"] as? [String: [String: Any]] ?? [:]
        return agents.filter { $0 != "deepseek" }.map { id in
            let saved = settings[id] ?? [:]
            return ["id": id, "path": executable(id) ?? "", "installed": executable(id) != nil, "enabled": saved["enabled"] as? Bool ?? true,
                    "fullAccess": saved["fullAccess"] as? Bool ?? true, "extraArgs": saved["extraArgs"] as? [String] ?? [], "environment": saved["environment"] as? [String: String] ?? [:],
                    "protocolArgs": protocolArgs[id] ?? [], "accessArgs": accessArgs[id] ?? []]
        }
    }
    /// Flags the stream protocol depends on; user arguments may not replace them.
    static let protocolArgs: [String: [String]] = [
        "codex-local": ["app-server"],
        "claude": ["--print", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages"],
        "qoder": ["--print", "--output-format", "stream-json", "--input-format", "stream-json", "--session-mirror", "--permission-prompt-tool", "stdio", "--include-partial-messages"],
    ]
    /// Full access at launch. Claude only accepts `bypassPermissions` later when started with the allow flag.
    static let accessArgs: [String: [String]] = [
        "codex-local": ["-c", "approval_policy=\"never\"", "-c", "sandbox_mode=\"danger-full-access\""],
        "claude": ["--permission-mode", "bypassPermissions", "--allow-dangerously-skip-permissions"],
        "qoder": ["--permission-mode", "bypass_permissions"],
    ]
    static let reservedArgs: [String: Set<String>] = [
        "codex-local": ["app-server", "--listen"],
        "claude": ["--print", "-p", "--input-format", "--output-format", "--permission-prompt-tool", "--session-id", "--resume", "-r", "--continue", "-c", "--fork-session", "--include-partial-messages", "--verbose", "--mcp-config", "--append-system-prompt"],
        "qoder": ["--print", "-p", "--input-format", "--output-format", "--permission-prompt-tool", "--session-id", "--resume", "-r", "--continue", "-c", "--fork-session", "--include-partial-messages", "--session-mirror", "--mcp-config", "--append-system-prompt"],
    ]
    static func reservedArgument(_ agent: String, _ args: [String]) -> String? {
        args.first { (reservedArgs[agent] ?? []).contains($0.split(separator: "=", maxSplits: 1).first.map(String.init) ?? $0) }
    }
    static func launchArgs(_ agent: String, session: [String]) -> [String] {
        let saved = (ClientPreferences.load()["localAgents"] as? [String: [String: Any]] ?? [:])[agent] ?? [:]
        let access = saved["fullAccess"] as? Bool ?? true ? accessArgs[agent] ?? [] : []
        let extra = saved["extraArgs"] as? [String] ?? []
        return (protocolArgs[agent] ?? []) + access + (reservedArgument(agent, extra) == nil ? extra : []) + session
    }
    static func launchEnvironment(_ agent: String) -> [String: String] {
        let saved = (ClientPreferences.load()["localAgents"] as? [String: [String: Any]] ?? [:])[agent] ?? [:]
        return (saved["environment"] as? [String: String] ?? [:]).filter { key, _ in !key.isEmpty && key.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil && !["PATH", "HOME"].contains(key) }
    }
    func start(_ p: [String: Any]) throws -> String {
        let agent = p["agent"] as? String ?? "", cwd = p["cwd"] as? String ?? FileManager.default.homeDirectoryForCurrentUser.path
        let remoteClient = agent == "deepseek-remote"
        guard Self.agents.contains(agent) || remoteClient else { throw appError("未知 Agent") }
        guard cwd.hasPrefix("/"), FileManager.default.fileExists(atPath: cwd) else { throw appError("项目目录不存在") }
        guard children.count < 18 else { throw appError("本机连接数量已达上限，请关闭部分对话") }
        let id = UUID().uuidString, child = Child()
        var env = ProcessInfo.processInfo.environment
        let hostNode = env.removeValue(forKey: "AGENT_CONNECT_DSH_NODE")
        if remoteClient {
            // DSH Desktop embeds Node in Electron. A fresh Mac has no system Node.
            let node = hostNode ?? Self.searchPaths.map { $0 + "/node" }.first { FileManager.default.isExecutableFile(atPath: $0) }
            guard let node, FileManager.default.isExecutableFile(atPath: node), let helper = Bundle.main.path(forResource: "dsh-remote-client", ofType: "cjs") else { throw appError("未找到 DSH 远程客户端运行环境") }
            if hostNode != nil { env["ELECTRON_RUN_AS_NODE"] = "1" }
            child.process.executableURL = URL(fileURLWithPath: node); child.process.arguments = [helper]
        } else {
            guard agent != "deepseek", let program = Self.executable(agent) else { throw appError("DSH 请通过已运行的远程服务接入") }
            child.process.executableURL = URL(fileURLWithPath: program)
            let session = p["args"] as? [String] ?? []
            child.process.arguments = session == ["login"] ? (Self.protocolArgs[agent] ?? []) + session : Self.launchArgs(agent, session: session)
        }
        child.process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        env["PATH"] = Self.searchPaths.joined(separator: ":") + ":" + (env["PATH"] ?? ""); env["NO_COLOR"] = "1"; env["TERM"] = "dumb"
        env.removeValue(forKey: "CLAUDECODE")
        if !remoteClient { env.merge(Self.launchEnvironment(agent)) { _, custom in custom } }
        child.process.environment = env
        child.process.standardInput = child.input; child.process.standardOutput = child.output; child.process.standardError = child.errors
        child.output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            Task { @MainActor in self?.consume(id, data) }
        }
        child.errors.fileHandleForReading.readabilityHandler = { handle in if handle.availableData.isEmpty { handle.readabilityHandler = nil } }
        child.process.terminationHandler = { [weak self] process in Task { @MainActor in self?.stop(id, message: "本机 \(agent) 已退出（\(process.terminationStatus)），请检查终端中的登录与配置") } }
        children[id] = child
        do { try child.process.run() } catch { children.removeValue(forKey: id); throw appError("无法启动本机 Agent：\(error.localizedDescription)") }
        return id
    }
    private func consume(_ id: String, _ data: Data) {
        guard let child = children[id] else { return }; child.bytes.append(data)
        guard child.bytes.count <= 32 * 1024 * 1024 else { stop(id, message: "Agent 响应过大，连接已关闭"); return }
        while let end = child.bytes.firstIndex(of: 10) {
            let line = child.bytes.prefix(upTo: end); child.bytes.removeSubrange(...end)
            if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { event?(id, ["message": object]) }
            // Plain output such as the sign-in URL of `qodercli login`.
            else if let text = String(data: line, encoding: .utf8), !text.trimmingCharacters(in: .whitespaces).isEmpty { event?(id, ["text": text]) }
        }
    }
    func write(_ id: String, _ value: Any, completion: @escaping (Error?) -> Void) throws {
        guard let child = children[id], child.process.isRunning else { throw appError("本机 Agent 连接已关闭") }
        var data = try JSONSerialization.data(withJSONObject: value); data.append(10)
        guard data.count <= 20 * 1024 * 1024 else { throw appError("请求过大") }
        let payload = data
        child.writes.async {
            var failure: Error?
            do { try child.input.fileHandleForWriting.write(contentsOf: payload) } catch { failure = error }
            DispatchQueue.main.async { completion(failure) }
        }
    }
    func stop(_ id: String, message: String = "连接已关闭") {
        guard let child = children.removeValue(forKey: id) else { return }
        child.output.fileHandleForReading.readabilityHandler = nil; child.errors.fileHandleForReading.readabilityHandler = nil
        try? child.input.fileHandleForWriting.close()
        if child.process.isRunning { child.process.terminate() }
        event?(id, ["closed": message])
    }
    func stopAll() { for id in Array(children.keys) { stop(id) } }
}

