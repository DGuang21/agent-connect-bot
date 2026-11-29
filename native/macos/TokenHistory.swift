import Foundation
import SQLite3
import CryptoKit

struct TokenHistoryResult {
    var records: [TokenRecord] = []
    var files: [String: String] = [:]
    var sources = Set<String>()
    var errors: [String] = []
    var statuses: [TokenSourceState] = []
}
enum TokenHistory {
    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let iso: ISO8601DateFormatter = { let value = ISO8601DateFormatter(); value.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return value }()
    private static let plain = ISO8601DateFormatter()
    static func seconds(_ value: Any?) -> Double? {
        if let value = value as? Double { return value > 1e12 ? value / 1000 : value }
        if let value = value as? String { return (iso.date(from: value) ?? plain.date(from: value))?.timeIntervalSince1970 }
        return nil
    }
    static func count(_ value: Any?) -> Double { guard let value = value as? Double, value.isFinite, value >= 0 else { return 0 }; return value.rounded(.down) }
    static func hash(_ value: String) -> String { SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined() }
    static func source(_ url: URL) -> String { "local:" + hash(url.path) }
    private static func fingerprint(_ file: URL) -> String {
        let info = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return "\(info?.fileSize ?? 0):\(info?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
    }
    static func readSummaries(previous: [String: String], running: Set<String>) -> TokenHistoryResult {
        var result = TokenHistoryResult()
        let env = ProcessInfo.processInfo.environment
        let codexRoot = env["CODEX_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".codex")
        let claudeRoot = env["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".claude")
        let hermesRoot = env["HERMES_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".hermes")
        // One directory listing to choose the versioned index, no recursive walk.
        let databases = running.contains("codex-local") ? (try? FileManager.default.contentsOfDirectory(at: codexRoot, includingPropertiesForKeys: nil))?.filter { $0.lastPathComponent.range(of: #"^state_\d+\.sqlite$"#, options: .regularExpression) != nil }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending } ?? [] : []
        let sources: [(String, String, URL?, String, (URL) throws -> [TokenRecord])] = [
            ("codex-local", "Codex", databases.first, "summary:codex-db", TokenQuickSources.codex),
            ("claude", "Claude Code", claudeRoot.appendingPathComponent("stats-cache.json"), "summary:claude-cache", TokenQuickSources.claude),
            ("hermes", "Hermes", hermesRoot.appendingPathComponent("state.db"), source(hermesRoot.appendingPathComponent("state.db")), hermes)
        ]
        for (provider, name, file, key, read) in sources where running.contains(provider) {
            let exists = file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            var status = TokenSourceState(id: "[\"\(provider)\",\"localhost\"]", provider: provider, name: name, state: "unavailable", detail: "客户端正在运行 · 尚无用量摘要", remote: false)
            if let file, exists {
                let stamp = "summary-v4:" + fingerprint(file) + (["sqlite", "db"].contains(file.pathExtension) ? fingerprint(URL(fileURLWithPath: file.path + "-wal")) : "")
                do {
                    if previous[key] != stamp { result.records += try read(file); result.sources.insert(key); result.files[key] = stamp }
                    status.state = "ready"; status.detail = provider == "claude" ? "客户端统计缓存" : "直接读取用量数据库"; status.updated = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970
                } catch { status.detail = error.localizedDescription; result.errors.append(error.localizedDescription) }
            }
            result.statuses.append(status)
        }
        for (provider, name, detail) in [("kimi-local", "Kimi Code", "原生协议有逐轮用量，未提供全局 Token 汇总"), ("openclaw", "OpenClaw", "原生汇总可能触发历史回填，未启用"), ("opencode", "OpenCode", "未提供独立累计摘要，已停用逐消息 SQL 汇总")] where running.contains(provider) {
            result.statuses.append(TokenSourceState(id: "[\"\(provider)\",\"localhost\"]", provider: provider, name: name, state: "unsupported", detail: detail, remote: false))
        }
        return result
    }
    private static func hermes(_ file: URL) throws -> [TokenRecord] {
        var db: OpaquePointer?; guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { if db != nil { sqlite3_close(db) }; throw appError("无法读取 Hermes 用量") }; defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 1000)
        let sql = "SELECT session_id, model, billing_provider, billing_base_url, task, input_tokens, output_tokens, cache_read_tokens, first_seen, last_seen, cache_write_tokens FROM session_model_usage"
        var statement: OpaquePointer?; guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw appError("Hermes 未提供按模型用量") }; defer { sqlite3_finalize(statement) }
        var result: [TokenRecord] = []
        func text(_ index: Int32) -> String { sqlite3_column_text(statement, index).map { String(cString: $0) } ?? "" }
        while sqlite3_step(statement) == SQLITE_ROW {
            // Hermes stores canonical disjoint buckets, including for OpenAI.
            let session = text(0), model = text(1), input = sqlite3_column_double(statement, 5) + sqlite3_column_double(statement, 7) + sqlite3_column_double(statement, 10), output = sqlite3_column_double(statement, 6)
            let row = TokenRecord(id: "hermes/" + hash((0...4).map { text(Int32($0)) }.joined(separator: "\u{0}")), provider: "hermes", session: session, agentID: "[\"hermes\",\"localhost\"]", agentName: "本机 · Hermes", channel: "本机 Agent", model: model.isEmpty ? "未归属模型" : model, input: input, output: output, cached: min(input, sqlite3_column_double(statement, 7)), total: input + output, timestamp: seconds(sqlite3_column_double(statement, 9)), start: seconds(sqlite3_column_double(statement, 8)), source: source(file), kind: "snapshot", cacheWrite: sqlite3_column_double(statement, 10))
            if row.valid { result.append(row) }
        }
        return result
    }
}
