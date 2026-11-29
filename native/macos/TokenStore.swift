import Foundation
import SQLite3

/// SQLite storage for usage statistics. Saves write only changed and removed
/// records in one transaction instead of re-encoding the whole archive.
/// The legacy JSON archive is imported once and kept as a renamed backup.
final class TokenStore {
    let url: URL
    private var db: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    init(url: URL) { self.url = url }
    deinit { if let db { sqlite3_close(db) } }
    private func failure(_ what: String) -> NSError { NSError(domain: "TokenStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "统计数据库" + what + "失败"]) }
    private func exec(_ sql: String) throws { guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure("执行") } }
    private func open() throws {
        guard db == nil else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else { if let handle { sqlite3_close(handle) }; throw failure("打开") }
        db = handle; sqlite3_busy_timeout(handle, 1500)
        try exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA journal_size_limit=4194304; CREATE TABLE IF NOT EXISTS records (id TEXT PRIMARY KEY, json BLOB NOT NULL); CREATE TABLE IF NOT EXISTS meta (kind TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY(kind, key))")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    private func prepare(_ sql: String) throws -> OpaquePointer { var stmt: OpaquePointer?; guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw failure("读取") }; return stmt }
    private func bind(_ text: String, _ index: Int32, _ stmt: OpaquePointer) { sqlite3_bind_text(stmt, index, text, -1, transient) }
    var isEmpty: Bool { get throws {
        try open(); let stmt = try prepare("SELECT (SELECT COUNT(*) FROM records) + (SELECT COUNT(*) FROM meta)"); defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_int64(stmt, 0) == 0
    } }
    func load() throws -> TokenArchive {
        try open()
        var archive = TokenArchive()
        let decoder = JSONDecoder()
        let rows = try prepare("SELECT json FROM records"); defer { sqlite3_finalize(rows) }
        while sqlite3_step(rows) == SQLITE_ROW {
            guard let bytes = sqlite3_column_blob(rows, 0) else { continue }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(rows, 0)))
            if let row = try? decoder.decode(TokenRecord.self, from: data) { archive.records.append(row) }
        }
        let meta = try prepare("SELECT kind, key, value FROM meta"); defer { sqlite3_finalize(meta) }
        while sqlite3_step(meta) == SQLITE_ROW {
            let kind = String(cString: sqlite3_column_text(meta, 0)), key = String(cString: sqlite3_column_text(meta, 1)), value = String(cString: sqlite3_column_text(meta, 2))
            switch kind {
            case "file": archive.files[key] = value
            case "checkpoint": archive.checkpoints[key] = value
            case "model": if archive.sessionModels == nil { archive.sessionModels = [:] }; archive.sessionModels?[key] = value
            default: break
            }
        }
        return archive
    }
    /// Applies changed rows, removed ids and the full (small) metadata maps atomically.
    func save(changed: [TokenRecord], removed: [String], files: [String: String], checkpoints: [String: String], sessionModels: [String: String]?) throws {
        try open(); try exec("BEGIN IMMEDIATE")
        do {
            let encoder = JSONEncoder()
            let upsert = try prepare("INSERT INTO records(id, json) VALUES(?, ?) ON CONFLICT(id) DO UPDATE SET json=excluded.json"); defer { sqlite3_finalize(upsert) }
            for row in changed {
                let data = try encoder.encode(row)
                sqlite3_reset(upsert); bind(row.id, 1, upsert)
                _ = data.withUnsafeBytes { sqlite3_bind_blob(upsert, 2, $0.baseAddress, Int32($0.count), transient) }
                guard sqlite3_step(upsert) == SQLITE_DONE else { throw failure("写入") }
            }
            let delete = try prepare("DELETE FROM records WHERE id = ?"); defer { sqlite3_finalize(delete) }
            for id in removed { sqlite3_reset(delete); bind(id, 1, delete); guard sqlite3_step(delete) == SQLITE_DONE else { throw failure("删除") } }
            try exec("DELETE FROM meta")
            let meta = try prepare("INSERT INTO meta(kind, key, value) VALUES(?, ?, ?)"); defer { sqlite3_finalize(meta) }
            for (kind, values) in [("file", files), ("checkpoint", checkpoints), ("model", sessionModels ?? [:])] {
                for (key, value) in values { sqlite3_reset(meta); bind(kind, 1, meta); bind(key, 2, meta); bind(value, 3, meta); guard sqlite3_step(meta) == SQLITE_DONE else { throw failure("写入") } }
            }
            try exec("COMMIT")
        } catch { try? exec("ROLLBACK"); throw error }
    }
    /// One-time import of the legacy JSON archive. The original is renamed, never deleted.
    func migrate(from legacy: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: legacy.path), try isEmpty else { return false }
        let archive = try JSONDecoder().decode(TokenArchive.self, from: Data(contentsOf: legacy))
        guard archive.version == 1 else { throw appError("统计数据版本不兼容") }
        try save(changed: archive.records.filter(\.valid), removed: [], files: archive.files, checkpoints: archive.checkpoints, sessionModels: archive.sessionModels)
        let backup = legacy.appendingPathExtension("migrated-backup")
        if !FileManager.default.fileExists(atPath: backup.path) { try FileManager.default.moveItem(at: legacy, to: backup) }
        return true
    }
}
