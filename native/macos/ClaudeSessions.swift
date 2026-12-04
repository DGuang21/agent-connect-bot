import Foundation

/// The prompt as the user wrote it: context Agent Connect prepends is hidden, also when the file was read only in part.
func visiblePrompt(_ text: String) -> String {
    var clean = text
    for tag in ["agent_connect_dispatch_context", "system-reminder"] {
        guard let open = clean.range(of: "<" + tag + ">") else { continue }
        if let close = clean.range(of: "</" + tag + ">", options: .backwards), close.lowerBound > open.lowerBound { clean.removeSubrange(open.lowerBound..<close.upperBound) }
        else { clean.removeSubrange(open.lowerBound...) }
    }
    return clean.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// A handed-off conversation is titled after the one it continues.
func handoffTitle(_ raw: String) -> String? {
    guard raw.contains("你接手一段进行中的对话"), let open = raw.range(of: "原对话：「"), let close = raw.range(of: "」。", range: open.upperBound..<raw.endIndex) else { return nil }
    return "接手：" + raw[open.upperBound..<close.lowerBound]
}

enum ClaudeSessions {
    static var root: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects") }
    static func files() -> [URL] {
        let projects = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return projects.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] }.filter { $0.pathExtension == "jsonl" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
    }
    static func rows(_ file: URL, tail: Bool = false) throws -> [[String: Any]] {
        let handle = try FileHandle(forReadingFrom: file); defer { try? handle.close() }
        let size = try handle.seekToEnd(); let limit: UInt64 = tail ? 8 * 1024 * 1024 : 256 * 1024
        try handle.seek(toOffset: tail && size > limit ? size - limit : 0)
        let data = try handle.read(upToCount: Int(limit)) ?? Data()
        return data.split(separator: 10).compactMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    }
    static func list() -> [[String: Any]] {
        files().compactMap { file in
            guard let lines = try? rows(file), let first = lines.first(where: { $0["type"] as? String == "user" }) else { return nil }
            guard !ClaudeSessionLifecycle.isArchived(file, head: lines, tail: { try rows(file, tail: true) }) else { return nil }
            let message = first["message"] as? [String: Any] ?? [:], content = message["content"]
            let text = visiblePrompt(content as? String ?? (content as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n"))
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            return ["id": file.deletingPathExtension().lastPathComponent, "title": handoffTitle(content as? String ?? (content as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")) ?? String(text.prefix(90)), "last_prompt": String(text.prefix(240)), "cwd": first["cwd"] as? String ?? "", "updated_at": ISO8601DateFormatter().string(from: date)]
        }.sorted { ($0["updated_at"] as? String ?? "") > ($1["updated_at"] as? String ?? "") }
    }
    static func read(_ session: String) throws -> [[String: Any]] {
        guard UUID(uuidString: session) != nil, let file = files().first(where: { $0.deletingPathExtension().lastPathComponent == session }) else { return [] }
        return try rows(file, tail: true).filter { ["user", "assistant"].contains($0["type"] as? String ?? "") }
    }
    static func manage(_ session: String, action: String) throws {
        guard UUID(uuidString: session) != nil, let file = files().first(where: { $0.deletingPathExtension().lastPathComponent == session }) else { throw NSError(domain: "ClaudeSessions", code: 404, userInfo: [NSLocalizedDescriptionKey: "会话不存在，请刷新列表"]) }
        try ClaudeSessionLifecycle.manage(file, root: root, action: action)
    }
}
