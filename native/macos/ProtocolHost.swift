import Foundation
import JavaScriptCore
import CryptoKit
import Security
import AppKit

func appError(_ message: String) -> NSError { NSError(domain: "AgentConnect", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
func jsonText(_ object: Any) throws -> String { String(data: try JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed, .sortedKeys]), encoding: .utf8)! }
func jsonObject(_ text: String) throws -> Any { try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) }

enum AccountStore {
    static func query(_ provider: String) throws -> [String: Any] {
        guard ["kimi", "codex", "ai-access", "ai-models", "relay", "dsh-remote"].contains(provider) else { throw appError("未知 Agent") }
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.daguang.agentconnect.accounts", kSecAttrAccount as String: provider, kSecUseDataProtectionKeychain as String: true]
    }
    static func load(_ provider: String) throws -> Any {
        var q = try query(provider); q[kSecReturnData as String] = true
        var value: CFTypeRef?; let status = SecItemCopyMatching(q as CFDictionary, &value)
        if status == errSecItemNotFound { return NSNull() }
        guard status == errSecSuccess, let data = value as? Data else { throw appError("无法读取钥匙串（\(status)）") }
        return try JSONSerialization.jsonObject(with: data)
    }
    static func save(_ provider: String, _ value: Any) throws {
        let q = try query(provider)
        if value is NSNull { let status = SecItemDelete(q as CFDictionary); guard [errSecSuccess, errSecItemNotFound].contains(status) else { throw appError("无法移除账号") }; return }
        let data = try JSONSerialization.data(withJSONObject: value)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(q as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = q; add[kSecValueData as String] = data; add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw appError("无法保存账号到钥匙串") }
        } else if status != errSecSuccess { throw appError("无法更新钥匙串（\(status)）") }
    }
}

@MainActor final class ProtocolHost: NSObject, URLSessionWebSocketDelegate {
    private var context: JSContext!
    private var timers: [Int: Timer] = [:]
    private var sockets: [String: URLSessionWebSocketTask] = [:]
    /// WebSocket-level keep-alive. Idle sockets through local proxies and load
    /// balancers are closed after 30–180 s of silence; a ping every 20 s keeps
    /// them open, and a failed ping surfaces the dead socket immediately so the
    /// protocol layer's backoff reconnects instead of waiting on a watchdog.
    private var keepAlive: Timer?
    private var socketIDs: [Int: String] = [:]
    private var continuations: [String: CheckedContinuation<Any, Error>] = [:]
    private var callTimers: [String: Timer] = [:]
    private lazy var network: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30; configuration.timeoutIntervalForResource = 90
        return URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    }()
    private let authorization = DeviceAuthorization()
    private let localRuntime = LocalRuntime()
    private let conversationCache = ConversationCache()
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var relayBase: URL?
    private let aiServer: AIAccessServer
    private let dispatchServer = AIAccessServer(port: 47823, internalDispatch: true)
    var event: ((String, [String: Any]) -> Void)?
    private let cacheURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Agent Connect Native/conversations.json")
    override convenience init() { self.init(mcpPort: 47821) }
    init(mcpPort: UInt16) {
        aiServer = AIAccessServer(port: mcpPort)
        super.init()
        context = JSContext()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.flushBeforeQuit(); self?.localRuntime.stopAll(); self?.aiServer.stop() } }
        localRuntime.event = { [weak self] id, value in self?.context.objectForKeyedSubscript("__nativeProcess")?.call(withArguments: [id, (try? jsonText(value)) ?? "{}"]) }
        aiServer.changed = { [weak self] in guard let self else { return }; self.event?("aiAccess", self.aiServer.status()) }
        aiServer.invoke = { [weak self] method, params in guard let self else { throw appError("应用已关闭") }; return try await self.call(method, params) }
        dispatchServer.invoke = { [weak self] method, params in guard let self else { throw appError("应用已关闭") }; return try await self.call(method, params) }
        context.exceptionHandler = { [weak self] _, exception in
            self?.event?("fatal", ["message": exception?.toString() ?? "协议引擎异常"])
        }
        let request: @convention(block) (Int, String, String) -> Void = { [weak self] id, kind, input in
            // Avoid reentering JavaScript while it is creating a Promise.
            DispatchQueue.main.async { self?.request(id, kind, input) }
        }
        let event: @convention(block) (String, String) -> Void = { [weak self] kind, data in self?.receive(kind, data) }
        let timer: @convention(block) (Int, Double, Bool) -> Void = { [weak self] id, milliseconds, repeating in
            let scheduled = Timer(timeInterval: max(0.001, milliseconds / 1000), repeats: repeating) { [weak self] _ in
                Task { @MainActor in
                    if !repeating { self?.timers.removeValue(forKey: id) }
                    self?.context.objectForKeyedSubscript("__nativeTick")?.call(withArguments: [id])
                }
            }
            self?.timers[id] = scheduled
            RunLoop.main.add(scheduled, forMode: .common)
        }
        let clear: @convention(block) (Int) -> Void = { [weak self] id in self?.timers.removeValue(forKey: id)?.invalidate() }
        let uuid: @convention(block) () -> String = { UUID().uuidString }
        let random: @convention(block) () -> String = { var bytes = [UInt8](repeating: 0, count: 32); precondition(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess); return Self.url64(Data(bytes)) }
        let decodeChunks: @convention(block) ([String], Int) -> String? = { CodexPayload.decode($0, size: $1) }
        context.setObject(decodeChunks, forKeyedSubscript: "nativeDecodeChunks" as NSString)
        let parseURL: @convention(block) (String) -> String = { value in
            guard let parts = URLComponents(string: value), let scheme = parts.scheme, let host = parts.host else { return "{}" }
            return (try? jsonText(["href": value, "protocol": scheme + ":", "hostname": host, "origin": scheme + "://" + host + (parts.port.map { ":\($0)" } ?? ""), "pathname": parts.path, "search": parts.percentEncodedQuery.map { "?" + $0 } ?? ""])) ?? "{}"
        }
        for (name, block) in [("nativeRequest", request as Any), ("nativeEvent", event as Any), ("nativeTimer", timer as Any), ("nativeClearTimer", clear as Any), ("nativeUUID", uuid as Any), ("nativeRandom", random as Any), ("nativeParseURL", parseURL as Any)] { context.setObject(block, forKeyedSubscript: name as NSString) }
        if let url = Bundle.main.url(forResource: "agent-protocol", withExtension: "js"), let script = try? String(contentsOf: url, encoding: .utf8) { context.evaluateScript(script, withSourceURL: url) }
        lifecycleObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in _ = try? await self?.call("resumeConnections") }
        })
        lifecycleObservers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in _ = try? await self?.call("resumeConnections") }
        })
    }
    static func url64(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    func call(_ method: String, _ params: [String: Any] = [:]) async throws -> Any {
        let input = try jsonText(params)
        return try await withCheckedThrowingContinuation { continuation in
            let id = UUID().uuidString; continuations[id] = continuation
            callTimers[id] = Timer.scheduledTimer(withTimeInterval: 100, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.callTimers.removeValue(forKey: id); self?.continuations.removeValue(forKey: id)?.resume(throwing: appError("操作等待超时。远端可能仍在处理，请先查看状态；不会自动重复提交。")) } }
            guard let function = context.objectForKeyedSubscript("agentDispatch"), !function.isUndefined else { continuations.removeValue(forKey: id)?.resume(throwing: appError("无法启动协议引擎")); return }
            function.call(withArguments: [id, method, input])
        }
    }
    private func receive(_ kind: String, _ text: String) {
        guard let body = try? jsonObject(text) as? [String: Any] else { return }
        if kind == "response", let id = body["id"] as? String, let continuation = continuations.removeValue(forKey: id) {
            callTimers.removeValue(forKey: id)?.invalidate()
            if let error = body["error"] as? String { continuation.resume(throwing: appError(error)) } else { continuation.resume(returning: body["result"] ?? NSNull()) }
        } else { event?(kind, body) }
    }
    private func complete(_ id: Int, _ value: Any = NSNull(), _ error: Error? = nil) {
        context.objectForKeyedSubscript("__nativeComplete")?.call(withArguments: [id, (try? jsonText(value)) ?? "null", error?.localizedDescription ?? ""])
    }
    private func checkedURL(_ input: String, websocket: Bool = false) throws -> URL {
        guard let url = URL(string: input), let host = url.host, ["auth.kimi.com", "code-rc.kimi.com", "auth.openai.com", "chatgpt.com"].contains(host), url.scheme == (websocket ? "wss" : "https"), url.user == nil, url.password == nil, url.port == nil else { throw appError("不支持的远程地址") }
        let consumerUsage = !websocket && url.path == "/backend-api/wham/usage/thread_usage/query_v2" && url.query == nil
        if host == "chatgpt.com" && !url.path.hasPrefix("/backend-api/wham/remote/control/") && !consumerUsage { throw appError("不支持的远程接口") }
        if host == "auth.openai.com" && !["/oauth/token", "/api/accounts/deviceauth/usercode", "/api/accounts/deviceauth/token"].contains(url.path) { throw appError("不支持的登录接口") }
        if websocket && !(host == "code-rc.kimi.com" && url.path.hasSuffix("/api/v1/ws") || host == "chatgpt.com" && url.path == "/backend-api/wham/remote/control/client") { throw appError("不支持的消息通道") }
        return url
    }
    private func setRelayOrigin(_ input: String, allowLocal: Bool) throws {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)), let host = url.host,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil, ["", "/"].contains(url.path) else { throw appError("请输入服务器根地址") }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        let privateIP = parts.count == 4 && parts.allSatisfy { (0...255).contains($0) } && (parts[0] == 10 || parts[0] == 192 && parts[1] == 168 || parts[0] == 172 && (16...31).contains(parts[1]))
        let local = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) || privateIP
        guard url.scheme == "https" || allowLocal && local && url.scheme == "http" else { throw appError("请使用 HTTPS；本地联调仅允许局域网 HTTP 地址") }
        relayBase = url
    }
    private func checkedRelayURL(_ input: String, websocket: Bool = false) throws -> URL {
        guard let base = relayBase, let url = URL(string: input), url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.host == base.host, url.port == base.port,
              url.scheme == (websocket ? (base.scheme == "https" ? "wss" : "ws") : base.scheme),
              url.path == (websocket ? "/v1/socket" : "/v1/hosts") else { throw appError("不支持的中转地址") }
        return url
    }
    /// Lets the protocol layer persist throttled caches, bounded to 1.5 s so quitting never hangs.
    private func flushBeforeQuit() {
        var finished = false
        Task { _ = try? await call("shutdown"); finished = true }
        let deadline = Date().addingTimeInterval(1.5)
        while !finished && Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
    }
    func stopServices() { localRuntime.stopAll(); aiServer.stop(); dispatchServer.stop() }
    private func request(_ id: Int, _ kind: String, _ text: String) {
        do {
            let p = (try jsonObject(text) as? [String: Any]) ?? [:]
            let string: (String) -> String = { p[$0] as? String ?? "" }
            switch kind {
            case "load": complete(id, try AccountStore.load(string("provider")))
            case "relayOrigin": try setRelayOrigin(string("server"), allowLocal: p["allowLocal"] as? Bool == true); complete(id)
            case "preferencesLoad": complete(id, ClientPreferences.load())
            case "conversationCacheRead":
                let key = string("key")
                Task { do { let payload = try await conversationCache.read(key); complete(id, try payload.map(jsonObject) ?? NSNull()) } catch { complete(id, NSNull(), error) } }
            case "conversationCacheWrite":
                let key = string("key"), payload = try jsonText(p["value"] ?? [:])
                Task { do { try await conversationCache.write(key, payload: payload); complete(id) } catch { complete(id, NSNull(), error) } }
            case "conversationCacheTouch":
                let keys = p["keys"] as? [String] ?? []
                Task { do { try await conversationCache.prune(); for key in keys { try await conversationCache.touch(key) }; complete(id) } catch { complete(id, NSNull(), error) } }
            case "conversationCacheRemove":
                let keys = p["keys"] as? [String] ?? []
                Task { do { try await conversationCache.remove(keys); complete(id) } catch { complete(id, NSNull(), error) } }
            case "preferencesSave": try ClientPreferences.save(p); try aiServer.configure(); complete(id)
            case "aiStatus": try aiServer.configure(); complete(id, aiServer.status())
            case "aiCopyConfig": try aiServer.copyConfiguration(); complete(id)
            case "dispatchConfig": complete(id, try dispatchServer.dispatchConfiguration(source: p["source"] as? String ?? ""))
            case "dispatchBind": dispatchServer.bindDispatchScope(p["source"] as? String ?? "", to: p["conversation"] as? String ?? ""); complete(id)
            case "localCatalog": complete(id, LocalRuntime.catalog())
            case "processStart": complete(id, try localRuntime.start(p))
            case "processWrite": try localRuntime.write(string("processId"), p["value"] ?? [:]) { [weak self] error in if let error { self?.complete(id, NSNull(), error) } else { self?.complete(id) } }
            case "processStop": localRuntime.stop(string("processId")); complete(id)
            case "dshMetadata": DispatchQueue.global(qos: .utility).async { let value = DSHMetadata.list(); DispatchQueue.main.async { self.complete(id, value) } }
            case "deepseekQuota": Task { do { complete(id, try await DeepSeekBalance.read()) } catch { complete(id, NSNull(), error) } }
            case "localArtifact": complete(id, try ArtifactFiles.local(path: string("path"), cwd: string("cwd")))
            case "localReadText": complete(id, try ArtifactFiles.readText(path: string("path"), cwd: string("cwd"), line: p["line"] as? Int, limit: p["limit"] as? Int))
            case "binaryHTTP":
                var request = URLRequest(url: try checkedURL(string("url"))); request.allHTTPHeaderFields = p["headers"] as? [String: String]
                ArtifactDownload().start(request) { [weak self] result in DispatchQueue.main.async { switch result { case .success(let data): self?.complete(id, data); case .failure(let error): self?.complete(id, NSNull(), error) } } }
            case "claudeSessions": DispatchQueue.global(qos: .utility).async { let value = ClaudeSessions.list(); DispatchQueue.main.async { self.complete(id, value) } }
            case "claudeManage":
                let session = string("session"), action = string("action")
                DispatchQueue.global(qos: .utility).async { let value = Result { try ClaudeSessions.manage(session, action: action) }; DispatchQueue.main.async { switch value { case .success: self.complete(id); case .failure(let error): self.complete(id, NSNull(), error) } } }
            case "claudeHistory":
                let session = string("session")
                DispatchQueue.global(qos: .utility).async { let value = Result { try ClaudeSessions.read(session) }; DispatchQueue.main.async { switch value { case .success(let rows): self.complete(id, rows); case .failure(let error): self.complete(id, NSNull(), error) } } }
            case "createLocalWorkspace":
                let path = string("path")
                guard path.hasPrefix("/"), !path.contains("\0") else { throw appError("请输入项目的绝对路径") }
                try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true); complete(id)
            case "save": try AccountStore.save(string("provider"), p["value"] ?? NSNull()); complete(id)
            case "sha256": complete(id, Self.url64(Data(SHA256.hash(data: Data(string("text").utf8)))))
            case "key":
                let result: [String: String]
                switch string("operation") {
                case "create": result = try DeviceKeys.create()
                case "get": result = try DeviceKeys.get(string("keyId"))
                case "delete": try DeviceKeys.delete(string("keyId")); result = [:]
                case "sign":
                    guard let data = Data(base64Encoded: string("payload")), let body = try JSONSerialization.jsonObject(with: data) as? [String: Any], body["domain"] as? String == "codex-device-key-sign-payload/v1" else { throw appError("无效签名请求") }
                    result = try DeviceKeys.sign(string("keyId"), string("payload"))
                default: throw appError("不支持的设备操作")
                }
                complete(id, result)
            case "desktopLogin":
                let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json")
                let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
                guard let tokens = raw?["tokens"] as? [String: Any], let token = tokens["access_token"] as? String else { throw appError("请先在 Codex 桌面端登录") }
                let tokenParts = token.split(separator: ".")
                guard tokenParts.count == 3 else { throw appError("本机 Codex 登录已失效，请在 Codex 桌面端重新登录") }
                var payload = tokenParts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/"); payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
                guard let data = Data(base64Encoded: payload), let claims = try JSONSerialization.jsonObject(with: data) as? [String: Any], let exp = claims["exp"] as? Double else { throw appError("Codex 登录状态无效") }
                complete(id, ["source": "desktop", "accessToken": token, "refreshToken": "", "expiresAt": exp * 1000])
            case "http", "relayHttp":
                var req = URLRequest(url: try kind == "relayHttp" ? checkedRelayURL(string("url")) : checkedURL(string("url")))
                let options = p["options"] as? [String: Any] ?? [:]; req.httpMethod = options["method"] as? String ?? "GET"
                guard ["GET", "POST"].contains(req.httpMethod!) else { throw appError("不支持的请求") }
                req.allHTTPHeaderFields = options["headers"] as? [String: String]; req.httpBody = (options["body"] as? String).map { Data($0.utf8) }
                network.dataTask(with: req) { [weak self] data, response, error in
                    DispatchQueue.main.async {
                        if let error { self?.complete(id, NSNull(), error); return }
                        let http = response as? HTTPURLResponse
                        self?.complete(id, ["status": http?.statusCode ?? 0, "text": data.flatMap { String(data: $0, encoding: .utf8) } ?? "", "retryAfter": http?.value(forHTTPHeaderField: "Retry-After") ?? ""])
                    }
                }.resume()
            case "socketOpen", "relaySocketOpen":
                let socketID = string("id"); guard sockets.count < 24 else { throw appError("连接过多，请稍后重试") }
                var req = URLRequest(url: try kind == "relaySocketOpen" ? checkedRelayURL(string("url"), websocket: true) : checkedURL(string("url"), websocket: true)); req.allHTTPHeaderFields = p["headers"] as? [String: String]
                let task = network.webSocketTask(with: req); task.maximumMessageSize = 16 * 1024 * 1024
                sockets[socketID] = task; socketIDs[task.taskIdentifier] = socketID; task.resume(); receiveNext(socketID, task); startKeepAlive(); complete(id)
            case "socketSend":
                guard let task = sockets[string("id")] else { throw appError("连接已关闭") }
                traceWire("out", string("data"))
                task.send(.string(string("data"))) { [weak self] error in DispatchQueue.main.async { self?.complete(id, NSNull(), error) } }
            case "socketClose":
                if let task = sockets.removeValue(forKey: string("id")) { socketIDs.removeValue(forKey: task.taskIdentifier); task.cancel(with: .normalClosure, reason: nil) }; complete(id)
            case "authorize": authorization.start(string("url"), state: string("state")) { [weak self] result in switch result { case .success(let url): self?.complete(id, url); case .failure(let error): self?.complete(id, NSNull(), error) } }
            case "cancelAuthorization": authorization.cancel(); complete(id)
            case "cacheLoad": complete(id, (try? JSONSerialization.jsonObject(with: Data(contentsOf: cacheURL))) ?? [:])
            case "cacheSave":
                try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try JSONSerialization.data(withJSONObject: p).write(to: cacheURL, options: [.atomic]); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cacheURL.path); complete(id)
            default: throw appError("未知原生操作")
            }
        } catch { complete(id, NSNull(), error) }
    }
    private func startKeepAlive() {
        guard keepAlive == nil else { return }
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in Task { @MainActor in self?.pingSockets() } }
        timer.tolerance = 4; RunLoop.main.add(timer, forMode: .common); keepAlive = timer
    }
    private func pingSockets() {
        guard !sockets.isEmpty else { keepAlive?.invalidate(); keepAlive = nil; return }
        for (id, task) in sockets where task.state == .running {
            task.sendPing { [weak self] error in
                guard error != nil else { return }
                DispatchQueue.main.async {
                    guard let self, self.sockets[id] === task else { return }
                    self.sockets.removeValue(forKey: id); self.socketIDs.removeValue(forKey: task.taskIdentifier)
                    task.cancel(with: .goingAway, reason: nil)
                    self.socketEvent(id, "error"); self.socketEvent(id, "close")
                }
            }
        }
    }
    private func socketEvent(_ id: String, _ type: String, _ text: String = "") { context.objectForKeyedSubscript("__nativeSocket")?.call(withArguments: [id, type, text]) }
    private func receiveNext(_ id: String, _ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in DispatchQueue.main.async {
            guard let self, self.sockets[id] === task else { return }
            switch result {
            case .success(let message):
                switch message { case .string(let text): self.traceWire("in", text); self.socketEvent(id, "message", text); case .data(let data): self.socketEvent(id, "message", String(data: data, encoding: .utf8) ?? ""); @unknown default: break }
                if self.sockets[id] === task { self.receiveNext(id, task) }
            case .failure: self.sockets.removeValue(forKey: id); self.socketIDs.removeValue(forKey: task.taskIdentifier); self.socketEvent(id, "error"); self.socketEvent(id, "close")
            }
        } }
    }
    private func traceWire(_ direction: String, _ text: String) {
        guard ProcessInfo.processInfo.environment["AGENT_CONNECT_PROTOCOL_TRACE"] == "1", let envelope = try? jsonObject(text) as? [String: Any], let message = envelope["message"] as? [String: Any] else { return }
        if message["id"] != nil || (message["method"] as? String ?? "").hasPrefix("thread/") {
            print((try? jsonText(["direction": direction, "rpc": message["id"] ?? NSNull(), "method": message["method"] ?? NSNull(), "error": (message["error"] as? [String: Any])?["message"] ?? NSNull(), "resultKeys": (message["result"] as? [String: Any]).map { Array($0.keys).sorted() } ?? []])) ?? "{}"); fflush(stdout)
        }
    }
    nonisolated func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) { Task { @MainActor in if let id = socketIDs[webSocketTask.taskIdentifier] { socketEvent(id, "open") } } }
    nonisolated func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) { Task { @MainActor in if let id = socketIDs.removeValue(forKey: webSocketTask.taskIdentifier) { sockets.removeValue(forKey: id); socketEvent(id, "close") } } }
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
