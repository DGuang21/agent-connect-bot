import Foundation
import CryptoKit
import Security
import AppKit

func appError(_ message: String) -> NSError { NSError(domain: "AgentConnect", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
func jsonText(_ object: Any) throws -> String { String(data: try JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed, .sortedKeys]), encoding: .utf8)! }
func jsonObject(_ text: String) throws -> Any { try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) }

enum AccountStore {
    static func query(_ provider: String) throws -> [String: Any] {
        let codexProfile = provider.hasPrefix("codex-dsh-") && UUID(uuidString: String(provider.dropFirst("codex-dsh-".count))) != nil
        guard codexProfile || ["kimi", "codex", "codex-dsh-index", "ai-access", "ai-models", "relay", "dsh-remote", "qoder-web"].contains(provider) else { throw appError("未知 Agent") }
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

@MainActor final class ProtocolHost: NSObject {
    /// The JavaScript engine and all network and disk work run on its thread.
    private let engine = ProtocolEngine()
    private var continuations: [String: CheckedContinuation<Any, Error>] = [:]
    private var callTimers: [String: Timer] = [:]
    private let authorization = DeviceAuthorization()
    private let localRuntime = LocalRuntime()
    private var lifecycleObservers: [NSObjectProtocol] = []
    private let aiServer: AIAccessServer
    private let dispatchServer = AIAccessServer(port: 47823, internalDispatch: true)
    var event: ((String, [String: Any]) -> Void)?
    /// When set, list snapshots are decoded off the main thread and only
    /// changed ones arrive here instead of through `event`.
    var snapshot: ((HubState) -> Void)? { didSet { if snapshot != nil { engine.deliverTypedSnapshots() } } }
    override convenience init() { self.init(mcpPort: 47821) }
    init(mcpPort: UInt16) {
        aiServer = AIAccessServer(port: mcpPort)
        super.init()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.flushBeforeQuit(); self?.localRuntime.stopAll(); self?.aiServer.stop() } }
        localRuntime.event = { [weak self] id, value in self?.engine.process(id, value) }
        aiServer.changed = { [weak self] in guard let self else { return }; self.event?("aiAccess", self.aiServer.status()) }
        aiServer.invoke = { [weak self] method, params in guard let self else { throw appError("应用已关闭") }; return try await self.call(method, params) }
        dispatchServer.invoke = { [weak self] method, params in guard let self else { throw appError("应用已关闭") }; return try await self.call(method, params) }
        engine.onEvent = { [weak self] kind, body in self?.event?(kind, body) }
        engine.onSnapshot = { [weak self] state in self?.snapshot?(state) }
        engine.onResponse = { [weak self] id, result, error in self?.resolve(id, result, error) }
        engine.onRequest = { [weak self] id, kind, p in self?.request(id, kind, p) }
        engine.start(script: Bundle.main.url(forResource: "agent-protocol", withExtension: "js"))
        lifecycleObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in _ = try? await self?.call("resumeConnections") }
        })
        lifecycleObservers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in _ = try? await self?.call("resumeConnections") }
        })
    }
    nonisolated static func url64(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    /// The only relay this client talks to; there is no user-configurable address.
    nonisolated static let relayHost = "agent-connect-api.lixapi.cn"
    func call(_ method: String, _ params: [String: Any] = [:]) async throws -> Any {
        let input = try jsonText(params)
        return try await withCheckedThrowingContinuation { continuation in
            let id = UUID().uuidString; continuations[id] = continuation
            callTimers[id] = Timer.scheduledTimer(withTimeInterval: method == "verify" ? 700 : 100, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.callTimers.removeValue(forKey: id); self?.continuations.removeValue(forKey: id)?.resume(throwing: appError("操作等待超时。远端可能仍在处理，请先查看状态；不会自动重复提交。")) } }
            engine.dispatch(id, method, input)
        }
    }
    private func resolve(_ id: String, _ result: Any?, _ error: String?) {
        guard let continuation = continuations.removeValue(forKey: id) else { return }
        callTimers.removeValue(forKey: id)?.invalidate()
        if let error { continuation.resume(throwing: appError(error)) } else { continuation.resume(returning: result ?? NSNull()) }
    }
    /// Lets the protocol layer persist throttled caches, bounded to 1.5 s so quitting never hangs.
    private func flushBeforeQuit() {
        var finished = false
        Task { _ = try? await call("shutdown"); finished = true }
        let deadline = Date().addingTimeInterval(1.5)
        while !finished && Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
    }
    func stopServices() { localRuntime.stopAll(); aiServer.stop(); dispatchServer.stop() }
    /// Requests that drive main-actor services (local processes, MCP servers, sign-in).
    private func request(_ id: Int, _ kind: String, _ p: [String: Any]) {
        let engine = engine
        do {
            let string: (String) -> String = { p[$0] as? String ?? "" }
            switch kind {
            case "preferencesSave": try ClientPreferences.save(p); try aiServer.configure(); engine.complete(id)
            case "aiStatus": try aiServer.configure(); engine.complete(id, aiServer.status())
            case "aiCopyConfig": try aiServer.copyConfiguration(); engine.complete(id)
            case "dispatchConfig": engine.complete(id, try dispatchServer.dispatchConfiguration(source: p["source"] as? String ?? ""))
            case "dispatchBind": dispatchServer.bindDispatchScope(p["source"] as? String ?? "", to: p["conversation"] as? String ?? ""); engine.complete(id)
            case "processStart": engine.complete(id, try localRuntime.start(p))
            case "processWrite": try localRuntime.write(string("processId"), p["value"] ?? [:]) { error in if let error { engine.complete(id, NSNull(), error) } else { engine.complete(id) } }
            case "processStop": localRuntime.stop(string("processId")); engine.complete(id)
            case "authorize": authorization.start(string("url"), state: string("state")) { result in switch result { case .success(let url): engine.complete(id, url); case .failure(let error): engine.complete(id, NSNull(), error) } }
            case "cancelAuthorization": authorization.cancel(); engine.complete(id)
            case "qoderLoginOpen":
                QoderWeb.shared.openLogin(loggedIn: { [weak self] in
                    Task { @MainActor in
                        guard let self else { return }
                        do { _ = try await self.call("qoderLoginComplete") }
                        catch { self.event?("login", ["provider": "qoder-web", "error": error.localizedDescription]) }
                    }
                }, failed: { [weak self] message in self?.event?("login", ["provider": "qoder-web", "error": message]) })
                engine.complete(id)
            case "qoderLoginClose": QoderWeb.shared.closeLogin(); engine.complete(id)
            case "qoderLogout": Task { await QoderWeb.shared.logout(); engine.complete(id) }
            default: throw appError("未知原生操作")
            }
        } catch { engine.complete(id, NSNull(), error) }
    }
}
