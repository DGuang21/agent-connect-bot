import Foundation

// DSH's own materialized projection, also exposed by session/list. This reads
// only existing checkpoint documents, never session logs or cache hydration.
enum DSHUsage {
    static let source = "summary:dsh-projections"
    static func read(_ directory: URL, previous: [String: String]) throws -> TokenHistoryResult {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)).filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard files.count <= 20000 else { throw appError("DSH 统计缓存超出读取上限") }
        var signature = "dsh-projection-v1", checked: [URL] = []
        for file in files {
            let info = try file.resourceValues(forKeys: keys)
            guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size < 2 * 1024 * 1024 else { throw appError("DSH 统计缓存格式异常") }
            signature += "|\(file.lastPathComponent):\(size):\(info.contentModificationDate?.timeIntervalSince1970 ?? 0)"; checked.append(file)
        }
        let stamp = TokenHistory.hash(signature)
        if previous[source] == stamp { return TokenHistoryResult() }
        var result = TokenHistoryResult()
        for file in checked {
            if let row = try record(Data(contentsOf: file), session: file.deletingPathExtension().lastPathComponent) { result.records.append(row) }
        }
        result.files[source] = stamp; result.sources.insert(source)
        return result
    }
    static func record(_ data: Data, session: String) throws -> TokenRecord? {
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any], let version = value["version"] as? Int, (3...7).contains(version),
              let record = value["record"] as? [String: Any], let identity = record["identity"] as? [String: Any], let format = identity["formatVersion"] as? Int, (3...4).contains(format),
              let rows = record["rows"] as? [String: [String: Any]] else { throw appError("DSH 统计缓存版本不兼容") }
        // Fork projections can include their parent's counters. Do not count
        // inherited spend a second time without a separate own-usage counter.
        if identity["isSeeded"] as? Bool == true || TokenHistory.count(identity["inheritedEventCount"]) > 0 { return nil }
        guard let usage = rows["tokenUsage"] else { return nil }
        guard usage["ver"] as? Int == 2, let state = usage["val"] as? [String: Any], let totals = state["totals"] as? [String: Any] else { throw appError("DSH Token 投影版本不兼容") }
        func count(_ key: String) throws -> Double {
            guard let n = totals[key] as? Double, n.isFinite, n >= 0, n < 1e16, n.rounded(.down) == n else { throw appError("DSH Token 投影数据异常") }; return n
        }
        let cached = try count("cacheReadTokens"), write = try count("cacheWriteTokens"), input = try count("uncachedInputTokens") + cached + write, output = try count("outputTokens")
        guard input + output > 0 else { return nil }
        let selection = rows["modelSelection"]
        let modelState = selection?["ver"] as? Int == 3 ? selection?["val"] as? [String: Any] : nil
        let model = (modelState?["lastUsed"] as? [String: Any])?["model"] as? String
        let named = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        return TokenRecord(id: "deepseek/\(session)/projection", provider: "deepseek", session: session, agentID: "[\"deepseek\",\"localhost\"]", agentName: "本机 · DeepSeek Harness", channel: "本机 Agent", model: named?.isEmpty == false ? named! : "未归属模型", input: input, output: output, cached: cached, total: input + output, source: source, kind: "snapshot", cacheWrite: write, modelBasis: named?.isEmpty == false ? "session" : nil)
    }
}
