import Foundation
import SQLite3

/// A rolling local cache of conversations actually opened or connected here.
/// All disk work runs on this actor, outside the UI's main actor.
actor ConversationCache {
    static let retention: TimeInterval = 3 * 24 * 60 * 60
    private let url: URL
    private var database: OpaquePointer?
    // Last written payload digest per key: identical snapshots are not rewritten.
    private var written: [String: Int] = [:]
    private var prunedAt: TimeInterval = -.infinity
    private var touched: [String: TimeInterval] = [:]
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    init(url: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Agent Connect Native/conversations.sqlite")) { self.url = url }
    deinit { if let database { sqlite3_close(database) } }
    private func failure() -> NSError { NSError(domain: "ConversationCache", code: 1, userInfo: [NSLocalizedDescriptionKey: "对话缓存暂不可用"]) }
    private func open() throws {
        guard database == nil else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else { if let db { sqlite3_close(db) }; throw failure() }
        database = db
        do {
            sqlite3_busy_timeout(db, 1500)
            // secure_delete zero-filled every replaced page; explicit removals still use it.
            try execute("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA secure_delete=OFF; PRAGMA journal_size_limit=4194304; PRAGMA wal_autocheckpoint=1000; CREATE TABLE IF NOT EXISTS conversations (key TEXT PRIMARY KEY, payload TEXT NOT NULL, touched REAL NOT NULL); CREATE INDEX IF NOT EXISTS conversation_touched ON conversations(touched)")
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch { sqlite3_close(db); database = nil; throw error }
    }
    private func execute(_ sql: String) throws { guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw failure() } }
    private func statement(_ sql: String) throws -> OpaquePointer {
        var value: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &value, nil) == SQLITE_OK, let value else { throw failure() }
        return value
    }
    private func bind(_ value: String, _ index: Int32, _ stmt: OpaquePointer) { sqlite3_bind_text(stmt, index, value, -1, transient) }
    func prune(now: TimeInterval = Date().timeIntervalSince1970) throws {
        try open()
        // Expiry is in days; scanning on every read/write only churned the WAL.
        guard abs(now - prunedAt) >= 600 else { return }
        prunedAt = now
        let stmt = try statement("DELETE FROM conversations WHERE touched < ?"); defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, now - Self.retention)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure() }
    }
    func read(_ key: String, now: TimeInterval = Date().timeIntervalSince1970) throws -> String? {
        try prune(now: now)
        let stmt = try statement("SELECT payload, touched FROM conversations WHERE key = ?"); defer { sqlite3_finalize(stmt) }
        bind(key, 1, stmt)
        let result = sqlite3_step(stmt)
        // Expired rows are ignored even between throttled prunes.
        guard result == SQLITE_ROW else { if result != SQLITE_DONE { throw failure() }; return nil }
        guard let text = sqlite3_column_text(stmt, 0) else { return nil }
        guard sqlite3_column_double(stmt, 1) >= now - Self.retention else { return nil }
        let payload = String(cString: text)
        try touch(key, now: now)
        return payload
    }
    func write(_ key: String, payload: String, now: TimeInterval = Date().timeIntervalSince1970) throws {
        try prune(now: now)
        var hasher = Hasher(); hasher.combine(payload); let digest = hasher.finalize()
        if written[key] == digest { try touch(key, now: now); return }
        let stmt = try statement("INSERT INTO conversations(key,payload,touched) VALUES(?,?,?) ON CONFLICT(key) DO UPDATE SET payload=excluded.payload,touched=excluded.touched"); defer { sqlite3_finalize(stmt) }
        bind(key, 1, stmt); bind(payload, 2, stmt); sqlite3_bind_double(stmt, 3, now)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure() }
        written[key] = digest; touched[key] = now
    }
    func touch(_ key: String, now: TimeInterval = Date().timeIntervalSince1970) throws {
        try open()
        if let last = touched[key], now - last < 300, now >= last { return }
        touched[key] = now
        let stmt = try statement("UPDATE conversations SET touched=? WHERE key=?"); defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, now); bind(key, 2, stmt)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure() }
    }
    func remove(_ keys: [String]) throws {
        try open()
        for key in keys { written.removeValue(forKey: key); touched.removeValue(forKey: key) }
        try execute("PRAGMA secure_delete=ON"); defer { try? execute("PRAGMA secure_delete=OFF") }
        let stmt = try statement("DELETE FROM conversations WHERE key=?"); defer { sqlite3_finalize(stmt) }
        for key in keys { sqlite3_reset(stmt); bind(key, 1, stmt); guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure() } }
    }
}
