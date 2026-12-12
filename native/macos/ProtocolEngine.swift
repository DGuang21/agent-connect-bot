import Foundation
import JavaScriptCore
import CryptoKit
import Security

/// Runs the JavaScript protocol engine on a thread of its own.
///
/// JavaScriptCore guards a context with one VM lock, and a garbage collection
/// holds it while marking, which takes seconds once the heap has been paged
/// out. When the engine lived on the main thread every socket frame, timer
/// tick and native reply took that lock there, so one collection froze clicks
/// and animation. Now the main thread never touches the context: timers and
/// sockets run on this thread, outbound JSON is built here, and events are
/// parsed on a serial queue before they reach the main thread in order.
final class ProtocolEngine: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private var runLoop: CFRunLoop!
    private var context: JSContext?
    private var timers: [Int: Timer] = [:]
    private var sockets: [String: URLSessionWebSocketTask] = [:]
    private var socketIDs: [Int: String] = [:]
    /// WebSocket-level keep-alive. Idle sockets through local proxies and load
    /// balancers are closed after 30–180 s of silence; a ping every 20 s keeps
    /// them open, and a failed ping surfaces the dead socket immediately so the
    /// protocol layer's backoff reconnects instead of waiting on a watchdog.
    private var keepAlive: Timer?
    private var network: URLSession!
    private var socketNetwork: URLSession!
    private let inbound = DispatchQueue(label: "Agent Connect protocol events", qos: .userInitiated)
    private let disk = DispatchQueue(label: "Agent Connect protocol storage", qos: .utility)
    private let conversationCache = ConversationCache()
    private let cacheURL = ClientPreferences.directory.appendingPathComponent("conversations.json")
    private let settings = NSLock()
    private var typedSnapshots = false
    /// Only read on `inbound`: an unchanged snapshot is dropped before decoding.
    private var lastSnapshot = ""
    // Main-thread receivers, assigned once before `start`.
    var onRequest: ((Int, String, [String: Any]) -> Void)?
    var onEvent: ((String, [String: Any]) -> Void)?
    var onSnapshot: ((HubState) -> Void)?
    var onResponse: ((String, Any?, String?) -> Void)?

    override init() {
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30; configuration.timeoutIntervalForResource = 90
        network = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        // WebSocket tasks inherit `timeoutIntervalForResource` as a hard lifetime: every socket
        // was torn down 90 s after it opened (Kimi showed 连接中断 every ~90 s). Sockets get
        // their own session with no lifetime cap; liveness is the 20 s ping below.
        let sockets = URLSessionConfiguration.ephemeral
        sockets.timeoutIntervalForRequest = 30; sockets.timeoutIntervalForResource = 7 * 24 * 3600
        socketNetwork = URLSession(configuration: sockets, delegate: self, delegateQueue: nil)
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            runLoop = CFRunLoopGetCurrent()
            RunLoop.current.add(NSMachPort(), forMode: .default)
            ready.signal()
            while true { autoreleasepool { _ = RunLoop.current.run(mode: .default, before: .distantFuture) } }
        }
        thread.name = "Agent Connect protocol"; thread.qualityOfService = .userInitiated; thread.stackSize = 16 << 20
        thread.start(); ready.wait()
    }
    /// Snapshots are decoded off the main thread and delivered to `onSnapshot`.
    func deliverTypedSnapshots() { settings.lock(); typedSnapshots = true; settings.unlock() }
    private var typed: Bool { settings.lock(); defer { settings.unlock() }; return typedSnapshots }
    func perform(_ block: @escaping () -> Void) { CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue, block); CFRunLoopWakeUp(runLoop) }
    private func main(_ block: @escaping () -> Void) { DispatchQueue.main.async(execute: block) }

    /// Loads the protocol script. The receivers above must already be set.
    func start(script url: URL?) {
        perform { [self] in
            let context = JSContext()!
            self.context = context
            context.exceptionHandler = { [weak self] _, exception in
                let message = exception?.toString() ?? "协议引擎异常"
                self?.main { MainActor.assumeIsolated { self?.onEvent?("fatal", ["message": message]) } }
            }
            let request: @convention(block) (Int, String, String) -> Void = { [weak self] id, kind, input in
                // Avoid reentering JavaScript while it is creating a Promise.
                self?.perform { self?.request(id, kind, input) }
            }
            let event: @convention(block) (String, String) -> Void = { [weak self] kind, data in self?.inbound.async { self?.receive(kind, data) } }
            let timer: @convention(block) (Int, Double, Bool) -> Void = { [weak self] id, milliseconds, repeating in
                guard let self else { return }
                let scheduled = Timer(timeInterval: max(0.001, milliseconds / 1000), repeats: repeating) { [weak self] _ in
                    guard let self else { return }
                    if !repeating { self.timers.removeValue(forKey: id) }
                    self.context?.objectForKeyedSubscript("__nativeTick")?.call(withArguments: [id])
                }
                if milliseconds >= 1000 { scheduled.tolerance = min(1, milliseconds / 10000) }
                self.timers.removeValue(forKey: id)?.invalidate()
                self.timers[id] = scheduled
                RunLoop.current.add(scheduled, forMode: .common)
            }
            let clear: @convention(block) (Int) -> Void = { [weak self] id in self?.timers.removeValue(forKey: id)?.invalidate() }
            let uuid: @convention(block) () -> String = { UUID().uuidString }
            let random: @convention(block) () -> String = { var bytes = [UInt8](repeating: 0, count: 32); precondition(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess); return ProtocolHost.url64(Data(bytes)) }
            let decodeChunks: @convention(block) ([String], Int) -> String? = { CodexPayload.decode($0, size: $1) }
            let parseURL: @convention(block) (String) -> String = { value in
                guard let parts = URLComponents(string: value), let scheme = parts.scheme, let host = parts.host else { return "{}" }
                return (try? jsonText(["href": value, "protocol": scheme + ":", "hostname": host, "origin": scheme + "://" + host + (parts.port.map { ":\($0)" } ?? ""), "pathname": parts.path, "search": parts.percentEncodedQuery.map { "?" + $0 } ?? ""])) ?? "{}"
            }
            for (name, block) in [("nativeRequest", request as Any), ("nativeEvent", event as Any), ("nativeTimer", timer as Any), ("nativeClearTimer", clear as Any), ("nativeUUID", uuid as Any), ("nativeRandom", random as Any), ("nativeDecodeChunks", decodeChunks as Any), ("nativeParseURL", parseURL as Any)] { context.setObject(block, forKeyedSubscript: name as NSString) }
            if let url, let script = try? String(contentsOf: url, encoding: .utf8) { context.evaluateScript(script, withSourceURL: url) }
        }
    }
    /// Starts a dispatch on the engine thread; the reply arrives through `onResponse`.
    func dispatch(_ id: String, _ method: String, _ input: String) {
        perform { [self] in
            guard let function = context?.objectForKeyedSubscript("agentDispatch"), !function.isUndefined else {
                main { MainActor.assumeIsolated { self.onResponse?(id, nil, "无法启动协议引擎") } }; return
            }
            function.call(withArguments: [id, method, input])
        }
    }
    func process(_ id: String, _ value: [String: Any]) {
        let text = (try? jsonText(value)) ?? "{}"
        perform { [self] in _ = context?.objectForKeyedSubscript("__nativeProcess")?.call(withArguments: [id, text]) }
    }
    /// Resolves a native request; callable from any thread.
    func complete(_ id: Int, _ value: Any = NSNull(), _ error: Error? = nil) {
        let text = (try? jsonText(value)) ?? "null", message = error?.localizedDescription ?? ""
        perform { [self] in _ = context?.objectForKeyedSubscript("__nativeComplete")?.call(withArguments: [id, text, message]) }
    }
    private func complete(_ id: Int, json text: String) {
        perform { [self] in _ = context?.objectForKeyedSubscript("__nativeComplete")?.call(withArguments: [id, text, ""]) }
    }
    private func receive(_ kind: String, _ text: String) {
        if kind == "snapshot", typed {
            guard text != lastSnapshot else { return }
            lastSnapshot = text
            guard let state = try? JSONDecoder().decode(HubState.self, from: Data(text.utf8)) else { return }
            main { MainActor.assumeIsolated { self.onSnapshot?(state) } }
            return
        }
        guard let body = try? jsonObject(text) as? [String: Any] else { return }
        if kind == "response", let id = body["id"] as? String {
            let result = body["result"], error = body["error"] as? String
            main { MainActor.assumeIsolated { self.onResponse?(id, result, error) } }
        } else { main { MainActor.assumeIsolated { self.onEvent?(kind, body) } } }
    }
    /// Kinds that drive main-actor services; everything else runs here or on `disk`.
    private static let mainKinds: Set<String> = ["preferencesSave", "aiStatus", "aiCopyConfig", "dispatchConfig", "dispatchBind", "processStart", "processWrite", "processStop", "authorize", "cancelAuthorization", "qoderLoginOpen", "qoderLoginClose", "qoderLogout"]
    private func onDisk(_ id: Int, _ work: @escaping () throws -> Any) {
        disk.async { [self] in do { complete(id, try work()) } catch { complete(id, NSNull(), error) } }
    }
    private func request(_ id: Int, _ kind: String, _ text: String) {
        do {
            let p = (try jsonObject(text) as? [String: Any]) ?? [:]
            if Self.mainKinds.contains(kind) { main { MainActor.assumeIsolated { self.onRequest?(id, kind, p) } }; return }
            let string: (String) -> String = { p[$0] as? String ?? "" }
            switch kind {
            case "load": let provider = string("provider"); onDisk(id) { try AccountStore.load(provider) }
            case "save": let provider = string("provider"), value = p["value"] ?? NSNull(); onDisk(id) { try AccountStore.save(provider, value); return NSNull() }
            case "preferencesLoad": onDisk(id) { ClientPreferences.load() }
            case "conversationCacheRead":
                let key = string("key"), cache = conversationCache
                Task { do { if let payload = try await cache.read(key) { self.complete(id, json: payload) } else { self.complete(id) } } catch { self.complete(id, NSNull(), error) } }
            case "conversationCacheWrite":
                let key = string("key"), payload = try jsonText(p["value"] ?? [:]), cache = conversationCache
                Task { do { try await cache.write(key, payload: payload); self.complete(id) } catch { self.complete(id, NSNull(), error) } }
            case "conversationCacheTouch":
                let keys = p["keys"] as? [String] ?? [], cache = conversationCache
                Task { do { try await cache.prune(); for key in keys { try await cache.touch(key) }; self.complete(id) } catch { self.complete(id, NSNull(), error) } }
            case "conversationCacheRemove":
                let keys = p["keys"] as? [String] ?? [], cache = conversationCache
                Task { do { try await cache.remove(keys); self.complete(id) } catch { self.complete(id, NSNull(), error) } }
            case "localCatalog": main { MainActor.assumeIsolated { self.complete(id, LocalRuntime.catalog()) } }
            case "deepseekQuota": Task { do { self.complete(id, try await DeepSeekBalance.read()) } catch { self.complete(id, NSNull(), error) } }
            case "localArtifact": let path = string("path"), cwd = string("cwd"); onDisk(id) { try ArtifactFiles.local(path: path, cwd: cwd) }
            case "binaryHTTP":
                var request = URLRequest(url: try checkedURL(string("url"))); request.allHTTPHeaderFields = p["headers"] as? [String: String]
                ArtifactDownload().start(request) { [self] result in switch result { case .success(let data): complete(id, data); case .failure(let error): complete(id, NSNull(), error) } }
            case "claudeSessions": DispatchQueue.global(qos: .utility).async { self.complete(id, ClaudeSessions.list()) }
            case "claudeManage":
                let session = string("session"), action = string("action")
                DispatchQueue.global(qos: .utility).async { do { try ClaudeSessions.manage(session, action: action); self.complete(id) } catch { self.complete(id, NSNull(), error) } }
            case "qoderSessions": DispatchQueue.global(qos: .utility).async { self.complete(id, QoderSessions.list()) }
            case "qoderHistory":
                let session = string("session")
                DispatchQueue.global(qos: .utility).async { do { self.complete(id, try QoderSessions.read(session)) } catch { self.complete(id, NSNull(), error) } }
            case "qoderManage":
                let session = string("session"), action = string("action")
                DispatchQueue.global(qos: .utility).async { do { try QoderSessions.manage(session, action: action); self.complete(id) } catch { self.complete(id, NSNull(), error) } }
            case "qoderRequest":
                Task { do { complete(id, try await QoderWeb.shared.request(p)) } catch { complete(id, NSNull(), error) } }
            case "qoderStreamOpen":
                let stream = string("id"), path = string("path"), device = p["deviceId"] as? String
                Task { do {
                    try await QoderWeb.shared.streamOpen(id: stream, path: path, deviceId: device,
                        onOpen: { [self] in perform { _ = self.context?.objectForKeyedSubscript("__nativeQoderStream")?.call(withArguments: [stream, "open", ""]) } },
                        onChunk: { [self] text in perform { _ = self.context?.objectForKeyedSubscript("__nativeQoderStream")?.call(withArguments: [stream, "chunk", text]) } },
                        onClose: { [self] message in perform { _ = self.context?.objectForKeyedSubscript("__nativeQoderStream")?.call(withArguments: [stream, "close", message]) } })
                    complete(id)
                } catch { complete(id, NSNull(), error) } }
            case "qoderStreamClose": Task { await QoderWeb.shared.streamClose(id: string("id")); complete(id) }
            case "claudeHistory":
                let session = string("session")
                DispatchQueue.global(qos: .utility).async { do { self.complete(id, try ClaudeSessions.read(session)) } catch { self.complete(id, NSNull(), error) } }
            case "createLocalWorkspace":
                let path = string("path")
                guard path.hasPrefix("/"), !path.contains("\0") else { throw appError("请输入项目的绝对路径") }
                onDisk(id) { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true); return NSNull() }
            case "sha256": complete(id, ProtocolHost.url64(Data(SHA256.hash(data: Data(string("text").utf8)))))
            case "key":
                let operation = string("operation"), keyID = string("keyId"), payload = string("payload")
                onDisk(id) {
                    switch operation {
                    case "create": return try DeviceKeys.create()
                    case "get": return try DeviceKeys.get(keyID)
                    case "delete": try DeviceKeys.delete(keyID); return [String: String]()
                    case "sign":
                        guard let data = Data(base64Encoded: payload), let body = try JSONSerialization.jsonObject(with: data) as? [String: Any], body["domain"] as? String == "codex-device-key-sign-payload/v1" else { throw appError("无效签名请求") }
                        return try DeviceKeys.sign(keyID, payload)
                    default: throw appError("不支持的设备操作")
                    }
                }
            case "desktopLogin":
                onDisk(id) {
                    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json")
                    let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
                    guard let tokens = raw?["tokens"] as? [String: Any], let token = tokens["access_token"] as? String else { throw appError("请先在 Codex 桌面端登录") }
                    let tokenParts = token.split(separator: ".")
                    guard tokenParts.count == 3 else { throw appError("本机 Codex 登录已失效，请在 Codex 桌面端重新登录") }
                    var payload = tokenParts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/"); payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
                    guard let data = Data(base64Encoded: payload), let claims = try JSONSerialization.jsonObject(with: data) as? [String: Any], let exp = claims["exp"] as? Double else { throw appError("Codex 登录状态无效") }
                    return ["source": "desktop", "accessToken": token, "refreshToken": "", "expiresAt": exp * 1000] as [String: Any]
                }
            case "http", "relayHttp":
                var req = URLRequest(url: try kind == "relayHttp" ? checkedRelayURL(string("url")) : checkedURL(string("url")))
                let options = p["options"] as? [String: Any] ?? [:]; req.httpMethod = options["method"] as? String ?? "GET"
                guard ["GET", "POST"].contains(req.httpMethod!) else { throw appError("不支持的请求") }
                req.allHTTPHeaderFields = options["headers"] as? [String: String]; req.httpBody = (options["body"] as? String).map { Data($0.utf8) }
                if let file = options["file"] as? [String: String] {
                    guard kind == "http", req.url?.host == "code-rc.kimi.com",
                          req.url?.path.hasSuffix("/api/v1/files") == true,
                          let boundary = file["boundary"], boundary.range(of: "^agentconnect-[a-zA-Z0-9-]+$", options: .regularExpression) != nil,
                          let name = file["name"], name.rangeOfCharacter(from: .controlCharacters) == nil,
                          let data = Data(base64Encoded: file["data"] ?? ""), data.count <= 8 * 1024 * 1024 else { throw appError("附件无效") }
                    let safe = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                    let mime = ["image/png", "image/jpeg", "image/gif", "image/webp"].first { $0 == file["mime"] } ?? "application/octet-stream"
                    var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safe)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8)
                    body.append(data)
                    body.append(Data("\r\n--\(boundary)--\r\n".utf8))
                    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
                    req.httpBody = body
                }
                network.dataTask(with: req) { [self] data, response, error in
                    if let error { complete(id, NSNull(), error); return }
                    let http = response as? HTTPURLResponse
                    complete(id, ["status": http?.statusCode ?? 0, "text": data.flatMap { String(data: $0, encoding: .utf8) } ?? "", "retryAfter": http?.value(forHTTPHeaderField: "Retry-After") ?? ""])
                }.resume()
            case "socketOpen", "relaySocketOpen":
                let socketID = string("id"); guard sockets.count < 24 else { throw appError("连接过多，请稍后重试") }
                var req = URLRequest(url: try kind == "relaySocketOpen" ? checkedRelayURL(string("url"), websocket: true) : checkedURL(string("url"), websocket: true)); req.allHTTPHeaderFields = p["headers"] as? [String: String]
                let task = socketNetwork.webSocketTask(with: req); task.maximumMessageSize = 16 * 1024 * 1024
                sockets[socketID] = task; socketIDs[task.taskIdentifier] = socketID; task.resume(); receiveNext(socketID, task); startKeepAlive(); complete(id)
            case "socketSend":
                // A send to a socket that already closed is answered at once
                // instead of queuing work and an error string per frame.
                guard let task = sockets[string("id")], task.state == .running else { throw appError("连接已关闭") }
                let data = string("data"); traceWire("out", data)
                task.send(.string(data)) { [self] error in complete(id, NSNull(), error) }
            case "socketClose":
                drop(string("id"), code: .normalClosure); complete(id)
            case "cacheLoad": let url = cacheURL; onDisk(id) { (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) ?? [String: Any]() }
            case "cacheSave":
                let url = cacheURL
                onDisk(id) {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    try JSONSerialization.data(withJSONObject: p).write(to: url, options: [.atomic]); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                    return NSNull()
                }
            default: throw appError("未知原生操作")
            }
        } catch { complete(id, NSNull(), error) }
    }
    func checkedURL(_ input: String, websocket: Bool = false) throws -> URL {
        guard let url = URL(string: input), let host = url.host, ["auth.kimi.com", "code-rc.kimi.com", "auth.openai.com", "chatgpt.com"].contains(host), url.scheme == (websocket ? "wss" : "https"), url.user == nil, url.password == nil, url.port == nil else { throw appError("不支持的远程地址") }
        let consumerUsage = !websocket && url.path == "/backend-api/wham/usage/thread_usage/query_v2" && url.query == nil
        if host == "chatgpt.com" && !url.path.hasPrefix("/backend-api/wham/remote/control/") && !consumerUsage { throw appError("不支持的远程接口") }
        if host == "auth.openai.com" && !["/oauth/token", "/api/accounts/deviceauth/usercode", "/api/accounts/deviceauth/token"].contains(url.path) { throw appError("不支持的登录接口") }
        if websocket && !(host == "code-rc.kimi.com" && url.path.hasSuffix("/api/v1/ws") || host == "chatgpt.com" && url.path == "/backend-api/wham/remote/control/client") { throw appError("不支持的消息通道") }
        return url
    }
    private func checkedRelayURL(_ input: String, websocket: Bool = false) throws -> URL {
        guard let url = URL(string: input), url.user == nil, url.password == nil, url.query == nil, url.fragment == nil, url.port == nil,
              url.host == ProtocolHost.relayHost, url.scheme == (websocket ? "wss" : "https"),
              (websocket ? url.path == "/v1/socket" : ["/v1/hosts", "/v1/hosts/auto"].contains(url.path)) else { throw appError("不支持的中转地址") }
        return url
    }
    /// Forgets and cancels a socket. A task left uncancelled after a failed
    /// receive kept its TCP connection in CLOSE_WAIT and its slot in the 24
    /// socket budget, so reconnects eventually failed with "连接过多".
    private func drop(_ id: String, code: URLSessionWebSocketTask.CloseCode) {
        guard let task = sockets.removeValue(forKey: id) else { return }
        socketIDs.removeValue(forKey: task.taskIdentifier)
        task.cancel(with: code, reason: nil)
    }
    private func startKeepAlive() {
        guard keepAlive == nil else { return }
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in self?.pingSockets() }
        timer.tolerance = 4; RunLoop.current.add(timer, forMode: .common); keepAlive = timer
    }
    private func pingSockets() {
        guard !sockets.isEmpty else { keepAlive?.invalidate(); keepAlive = nil; return }
        for (id, task) in sockets where task.state == .running {
            task.sendPing { [weak self] error in
                guard error != nil else { return }
                self?.perform {
                    guard let self, self.sockets[id] === task else { return }
                    self.drop(id, code: .goingAway)
                    self.socketEvent(id, "error"); self.socketEvent(id, "close")
                }
            }
        }
    }
    private func socketEvent(_ id: String, _ type: String, _ text: String = "") { _ = context?.objectForKeyedSubscript("__nativeSocket")?.call(withArguments: [id, type, text]) }
    private func receiveNext(_ id: String, _ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in self?.perform {
            guard let self, self.sockets[id] === task else { return }
            switch result {
            case .success(let message):
                switch message { case .string(let text): self.traceWire("in", text); self.socketEvent(id, "message", text); case .data(let data): self.socketEvent(id, "message", String(data: data, encoding: .utf8) ?? ""); @unknown default: break }
                if self.sockets[id] === task { self.receiveNext(id, task) }
            case .failure:
                self.drop(id, code: .abnormalClosure)
                self.socketEvent(id, "error"); self.socketEvent(id, "close")
            }
        } }
    }
    private func traceWire(_ direction: String, _ text: String) {
        guard ProcessInfo.processInfo.environment["AGENT_CONNECT_PROTOCOL_TRACE"] == "1", let envelope = try? jsonObject(text) as? [String: Any], let message = envelope["message"] as? [String: Any] else { return }
        if message["id"] != nil || (message["method"] as? String ?? "").hasPrefix("thread/") {
            print((try? jsonText(["direction": direction, "rpc": message["id"] ?? NSNull(), "method": message["method"] ?? NSNull(), "error": (message["error"] as? [String: Any])?["message"] ?? NSNull(), "resultKeys": (message["result"] as? [String: Any]).map { Array($0.keys).sorted() } ?? []])) ?? "{}"); fflush(stdout)
        }
    }
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        let task = webSocketTask.taskIdentifier
        perform { [self] in if let id = socketIDs[task] { socketEvent(id, "open") } }
    }
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let task = webSocketTask.taskIdentifier
        perform { [self] in if let id = socketIDs.removeValue(forKey: task) { sockets.removeValue(forKey: id)?.cancel(); socketEvent(id, "close") } }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
