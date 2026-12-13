import Foundation

/// Only qoder.com's own cookies can accompany API calls. Do not copy cookies
/// from SSO providers, sibling hosts, or the separately registered device.
struct QoderCookies: Codable, Equatable {
    private struct Entry: Codable, Equatable {
        let name, value, domain, path: String
        let expires: Date
        let secure, httpOnly: Bool
        init?(_ cookie: HTTPCookie, now: Date) {
            let host = cookie.domain.lowercased()
            guard host == "qoder.com" || host == ".qoder.com",
                  cookie.name != "qoder_mobile_device_id", !cookie.value.isEmpty,
                  cookie.path.hasPrefix("/") else { return nil }
            name = cookie.name; value = cookie.value; domain = host; path = cookie.path
            secure = cookie.isSecure; httpOnly = cookie.isHTTPOnly
            // Don't extend a server expiry, or renew a session just by reading it.
            expires = cookie.expiresDate ?? now.addingTimeInterval(7 * 86400)
            guard expires > now else { return nil }
        }
        var cookie: HTTPCookie? {
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: name, .value: value, .domain: domain, .path: path, .expires: expires
            ]
            if secure { properties[.secure] = "TRUE" }
            if httpOnly { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
            return HTTPCookie(properties: properties)
        }
    }
    private var entries: [Entry] = []
    var isEmpty: Bool { entries.isEmpty }
    init(_ cookies: [HTTPCookie] = [], now: Date = Date()) {
        entries = cookies.compactMap { Entry($0, now: now) }
    }
    mutating func prune(now: Date = Date()) { entries.removeAll { $0.expires <= now } }
    func cookies(now: Date = Date()) -> [HTTPCookie] {
        entries.filter { $0.expires > now }.compactMap(\.cookie)
    }
    func header(for url: URL, deviceId: String?, now: Date = Date()) -> String {
        guard url.scheme == "https", url.host == "qoder.com" else { return "" }
        let path = url.path
        var parts = entries.filter {
            $0.expires > now && (path == $0.path || path.hasPrefix($0.path.hasSuffix("/") ? $0.path : $0.path + "/"))
        }.sorted { $0.path.count > $1.path.count }.map { $0.name + "=" + $0.value }
        if let deviceId, UUID(uuidString: deviceId) != nil { parts.append("qoder_mobile_device_id=" + deviceId) }
        return parts.joined(separator: "; ")
    }
    mutating func receive(_ response: URLResponse, sent: QoderCookies? = nil, now: Date = Date()) {
        guard let http = response as? HTTPURLResponse, let url = http.url,
              url.scheme == "https", url.host == "qoder.com",
              let header = http.value(forHTTPHeaderField: "Set-Cookie") else { return }
        prune(now: now)
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: url) {
            let matches: (Entry) -> Bool = { $0.name == cookie.name && $0.domain == cookie.domain.lowercased() && $0.path == cookie.path }
            // A late response from an older request must not undo a newer
            // rotation. Independent cookie updates still merge.
            if let sent, sent.entries.first(where: matches) != entries.first(where: matches) { continue }
            entries.removeAll(where: matches)
            if let value = Entry(cookie, now: now) { entries.append(value) }
        }
    }
}
