import AppKit
import WebKit

/// Uses the same sessions entry point and web API as the Qoder web client.
@MainActor final class QoderWeb: NSObject, WKNavigationDelegate, NSWindowDelegate {
    static let shared = QoderWeb()
    static let origin = "https://qoder.com"
    static let sessionsURL = URL(string: origin + "/m/sessions")!
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"
    private override init() { super.init() }
    private var window: NSWindow?
    private var web: WKWebView?
    private var poll: Timer?
    private var loginCheck: Task<Void, Never>?
    private var loggedIn: (() -> Void)?
    private var failed: ((String) -> Void)?
    private var streams: [String: Task<Void, Never>] = [:]
    private var streamTokens: [String: UUID] = [:]
    private let session: URLSession = { let configuration = URLSessionConfiguration.ephemeral; configuration.timeoutIntervalForRequest = 15; configuration.timeoutIntervalForResource = 3600; return URLSession(configuration: configuration) }()

    // MARK: Sign-in window

    func openLogin(loggedIn: @escaping () -> Void, failed: @escaping (String) -> Void) {
        if let window { window.makeKeyAndOrderFront(nil); return }
        closeLogin()
        self.loggedIn = loggedIn; self.failed = failed
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 720, height: 820), configuration: configuration)
        web.customUserAgent = Self.userAgent
        web.navigationDelegate = self
        self.web = web
        let window = NSWindow(contentRect: web.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "登录 Qoder 在线"; window.contentView = web; window.delegate = self; window.isReleasedWhenClosed = false
        window.center(); window.setFrameAutosaveName("QoderLogin")
        self.window = window
        web.load(URLRequest(url: Self.sessionsURL))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let poll = Timer(timeInterval: 2, repeats: true) { [weak self] _ in Task { @MainActor in self?.checkLoggedIn() } }
        RunLoop.main.add(poll, forMode: .common); self.poll = poll
    }
    func closeLogin() {
        poll?.invalidate(); poll = nil
        loginCheck?.cancel(); loginCheck = nil
        window?.delegate = nil
        window?.close(); window = nil
        loggedIn = nil; failed = nil
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === web && window != nil { checkLoggedIn() }
    }
    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        poll?.invalidate(); poll = nil
        window = nil
        loginCheck?.cancel(); loginCheck = nil
        // The user can close the website after signing in, before the next poll.
        checkLoggedIn(afterClose: true)
    }
    private func checkLoggedIn(afterClose: Bool = false) {
        guard loginCheck == nil, loggedIn != nil else { return }
        loginCheck = Task { [weak self] in
            guard let self else { return }
            do {
                let (status, text) = try await request(method: "GET", path: "/api/v1/me", deviceId: nil, body: nil)
                guard !Task.isCancelled else { return }
                loginCheck = nil
                let me = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
                if status == 200, let me, !(me["errorCode"] is String && me["errorMessage"] is String) {
                    let callback = loggedIn
                    closeLogin(); callback?()
                } else if afterClose {
                    let unauthenticated = status == 401 || (me?["errorCode"] as? String)?.lowercased() == "unauthorized"
                    finishLoginFailure(unauthenticated ? "Qoder 登录已取消" : "无法确认 Qoder 在线登录状态（HTTP \(status)）")
                }
            } catch {
                guard !Task.isCancelled else { return }
                loginCheck = nil
                if afterClose { finishLoginFailure("无法确认 Qoder 在线登录状态：\(error.localizedDescription)") }
            }
        }
    }
    private func finishLoginFailure(_ reason: String) {
        let callback = failed
        closeLogin(); callback?(reason)
    }

    // MARK: Requests

    private static func qoderCookie(_ cookie: HTTPCookie) -> Bool {
        let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return domain == "qoder.com" || domain.hasSuffix(".qoder.com")
    }
    private func cookieHeader(deviceId: String? = nil) async -> String {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        var values = cookies.filter(Self.qoderCookie).filter { deviceId == nil || $0.name != "qoder_mobile_device_id" }.map { "\($0.name)=\($0.value)" }
        if let deviceId, !deviceId.isEmpty { values.append("qoder_mobile_device_id=\(deviceId)") }
        return values.joined(separator: "; ")
    }
    /// Only the Qoder web API is reachable through this bridge.
    static func checked(path: String) throws -> URL {
        guard path.hasPrefix("/api/v1/") || path.hasPrefix("/api/v2/"), !path.contains(".."), !path.contains("://"), let url = URL(string: origin + path), url.scheme == "https", url.host == "qoder.com" else { throw appError("不支持的 Qoder 接口") }
        return url
    }
    private func request(method: String, path: String, deviceId: String?, body: Any?) async throws -> (Int, String) {
        var request = URLRequest(url: try Self.checked(path: path))
        request.httpMethod = method
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue(Self.origin, forHTTPHeaderField: "Origin")
        request.setValue(Self.sessionsURL.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "x-requested-with")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(path.hasPrefix("/api/v1/remote/") || path.hasPrefix("/api/v1/qcloud/") ? "6" : "4", forHTTPHeaderField: "X-Qoder-Remote-Api-Version")
        if let deviceId, !deviceId.isEmpty { request.setValue(deviceId, forHTTPHeaderField: "X-Qoder-Mobile-Device-Id") }
        let cookies = await cookieHeader(deviceId: deviceId); if !cookies.isEmpty { request.setValue(cookies, forHTTPHeaderField: "Cookie") }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, String(data: data, encoding: .utf8) ?? "")
    }
    func request(_ p: [String: Any]) async throws -> [String: Any] {
        let (status, text) = try await request(method: (p["method"] as? String ?? "GET").uppercased(), path: p["path"] as? String ?? "", deviceId: p["deviceId"] as? String, body: p["body"])
        return ["status": status, "text": text]
    }

    // MARK: Server-sent events

    func streamOpen(id: String, path: String, deviceId: String?, onOpen: @escaping () -> Void, onChunk: @escaping (String) -> Void, onClose: @escaping (String) -> Void) async throws {
        streamClose(id: id)
        let token = UUID(); streamTokens[id] = token
        var request = URLRequest(url: try Self.checked(path: path))
        request.timeoutInterval = 3600
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(Self.origin, forHTTPHeaderField: "Origin")
        request.setValue(Self.sessionsURL.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "x-requested-with")
        request.setValue("6", forHTTPHeaderField: "X-Qoder-Remote-Api-Version")
        if let deviceId, !deviceId.isEmpty { request.setValue(deviceId, forHTTPHeaderField: "X-Qoder-Mobile-Device-Id") }
        let baseRequest = request
        streams[id] = Task { [weak self] in
            do {
                var request = baseRequest
                let cookies = await self?.cookieHeader(deviceId: deviceId) ?? ""; if !cookies.isEmpty { request.setValue(cookies, forHTTPHeaderField: "Cookie") }
                if Task.isCancelled { return }
                guard let session = self?.session, self?.streamTokens[id] == token else { return }
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw appError("Qoder 事件流连接失败（\((response as? HTTPURLResponse)?.statusCode ?? 0)）") }
                guard response.mimeType?.lowercased() == "text/event-stream" else { throw appError("Qoder 未返回事件流") }
                guard !Task.isCancelled, self?.streamTokens[id] == token else { return }
                onOpen()
                try await forwardQoderEventLines(bytes) { chunk in
                    guard !Task.isCancelled, self?.streamTokens[id] == token else { return }
                    onChunk(chunk)
                }
                self?.finishStream(id: id, token: token, message: "事件流已结束", onClose: onClose)
            } catch {
                if !Task.isCancelled { self?.finishStream(id: id, token: token, message: "事件流已断开", onClose: onClose) }
            }
        }
    }
    private func finishStream(id: String, token: UUID, message: String, onClose: (String) -> Void) {
        guard streamTokens[id] == token else { return }
        streams.removeValue(forKey: id); streamTokens.removeValue(forKey: id); onClose(message)
    }
    func streamClose(id: String) {
        streamTokens.removeValue(forKey: id)
        streams.removeValue(forKey: id)?.cancel()
    }

    func logout() async {
        closeLogin()
        for id in Array(streams.keys) { streamClose(id: id) }
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in await store.allCookies() where Self.qoderCookie(cookie) {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in store.delete(cookie) { continuation.resume() } }
        }
    }
}
