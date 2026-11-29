import Foundation
import SQLite3

// Read the Agent's existing accounting index. Never enumerate conversation logs
// on the normal refresh path. Source schemas are checked before use.
enum TokenQuickSources {
    static func codex(_ file: URL) throws -> [TokenRecord] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { if db != nil { sqlite3_close(db) }; throw appError("Codex 用量索引暂不可读") }
        defer { sqlite3_close(db) }; sqlite3_busy_timeout(db, 500)
        var statement: OpaquePointer?
        var schema: OpaquePointer?, hasModel = false
        if sqlite3_prepare_v2(db, "PRAGMA table_info(threads)", -1, &schema, nil) == SQLITE_OK {
            while sqlite3_step(schema) == SQLITE_ROW { if sqlite3_column_text(schema, 1).map({ String(cString: $0) }) == "model" { hasModel = true } }
        }
        sqlite3_finalize(schema)
        let sql = "SELECT id, tokens_used, " + (hasModel ? "model" : "NULL") + " FROM threads WHERE tokens_used > 0"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw appError("Codex 用量索引版本不兼容") }
        defer { sqlite3_finalize(statement) }
        var rows: [TokenRecord] = [], status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            let id = String(cString: sqlite3_column_text(statement, 0)), total = sqlite3_column_double(statement, 1)
            let model = sqlite3_column_text(statement, 2).map { String(cString: $0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            rows.append(TokenRecord(id: "codex/\(id)/database", provider: "codex", session: id, agentID: "[\"codex-local\",\"localhost\"]", agentName: "本机 · Codex", channel: "本机 Agent", model: model.isEmpty ? "未归属模型" : model, input: 0, output: 0, cached: 0, total: total, source: "summary:codex-db", kind: "snapshot", modelBasis: model.isEmpty ? nil : "session"))
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw appError("Codex 用量索引读取中断") }
        return rows.filter(\.valid)
    }
    static func claude(_ file: URL) throws -> [TokenRecord] {
        guard let value = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any],
              let models = value["modelUsage"] as? [String: [String: Any]], let day = value["lastComputedDate"] as? String else { throw appError("Claude 统计缓存格式不兼容") }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: day), let end = Calendar.current.date(byAdding: .day, value: 1, to: date) else { throw appError("Claude 统计缓存缺少日期") }
        let cutoff = end.timeIntervalSince1970 - 0.001, start = TokenHistory.seconds(value["firstSessionDate"])
        return models.compactMap { model, usage in
            let cached = TokenHistory.count(usage["cacheReadInputTokens"]), input = TokenHistory.count(usage["inputTokens"]) + cached + TokenHistory.count(usage["cacheCreationInputTokens"]), output = TokenHistory.count(usage["outputTokens"])
            let row = TokenRecord(id: "claude/cache/" + model, provider: "claude", session: "summary:" + model, agentID: "[\"claude\",\"localhost\"]", agentName: "本机 · Claude Code", channel: "本机 Agent", model: model, input: input, output: output, cached: cached, total: input + output, timestamp: cutoff, start: start, source: "summary:claude-cache", kind: "snapshot", cacheWrite: TokenHistory.count(usage["cacheCreationInputTokens"]))
            return row.valid ? row : nil
        }
    }
}
