import Foundation

@main struct CacheTests {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agent-connect-cache-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("cache.sqlite"), now = Date().timeIntervalSince1970
        let cache = ConversationCache(url: url)
        try await cache.write("codex-device-a/session", payload: "{\"turns\":[\"cached\"]}", now: now)
        try await cache.write("codex-device-b/session", payload: "{\"turns\":[\"other device\"]}", now: now)
        let reopened = ConversationCache(url: url)
        let original = try await reopened.read("codex-device-a/session", now: now + 2 * 86400)
        precondition(original?.contains("cached") == true, "Cache survives opening a second connection")
        // Reading renews the three-day window, without renewing other chats.
        let kept = try await cache.read("codex-device-a/session", now: now + 4 * 86400)
        let expired = try await cache.read("codex-device-b/session", now: now + 4 * 86400)
        precondition(kept != nil && expired == nil, "Retention follows each conversation's last access")
        try await cache.write("codex-device-a/session", payload: "{\"turns\":[]}", now: now + 4 * 86400)
        let empty = try await reopened.read("codex-device-a/session", now: now + 4 * 86400)
        precondition(empty == "{\"turns\":[]}", "Empty authoritative data replaces stale messages")
        try await cache.remove(["codex-device-a/session"])
        let removed = try await reopened.read("codex-device-a/session", now: now + 4 * 86400)
        precondition(removed == nil)
        // Identical snapshots are skipped; a changed payload still replaces it.
        let dedupe = ConversationCache(url: directory.appendingPathComponent("dedupe.sqlite"))
        try await dedupe.write("k", payload: "{\"v\":1}", now: now)
        let walURL = URL(fileURLWithPath: directory.appendingPathComponent("dedupe.sqlite").path + "-wal")
        let before = (try? FileManager.default.attributesOfItem(atPath: walURL.path)[.size] as? Int) ?? 0
        for offset in 0..<20 { try await dedupe.write("k", payload: "{\"v\":1}", now: now + Double(offset)) }
        let after = (try? FileManager.default.attributesOfItem(atPath: walURL.path)[.size] as? Int) ?? 0
        precondition(after == before, "Identical payload writes do not grow the WAL (\(before) -> \(after))")
        try await dedupe.write("k", payload: "{\"v\":2}", now: now + 30)
        let changed = try await dedupe.read("k", now: now + 31)
        precondition(changed == "{\"v\":2}", "Changed payload is stored")
        // Expired rows are hidden even before the throttled prune runs again.
        let stale = try await dedupe.read("k", now: now + 31 + 3 * 86400 + 1)
        precondition(stale == nil, "Expired rows are not returned")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        precondition(mode == 0o600)
        print("SQLite cache: persistence, device isolation, rolling 3-day expiry, replacement, deletion, write de-duplication passed")
    }
}
