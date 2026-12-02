import Foundation

/// Transcripts of the local Qoder CLI. Their location is documented:
/// `~/.qoder/projects/<processed-project-path>/<session-id>.jsonl`, with the
/// session state beside it in `<session-id>/state.json`. Lines follow the
/// Anthropic message shape that the stream protocol also uses.
enum QoderSessions {
    static var root: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".qoder/projects") }
    static func files() -> [URL] {
        let projects = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return projects.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] }
            .filter { $0.pathExtension == "jsonl" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
    }
    static func rows(_ file: URL, tail: Bool = false) throws -> [[String: Any]] {
        let handle = try FileHandle(forReadingFrom: file); defer { try? handle.close() }
        let size = try handle.seekToEnd(); let limit: UInt64 = tail ? 8 * 1024 * 1024 : 256 * 1024
        try handle.seek(toOffset: tail && size > limit ? size - limit : 0)
        let data = try handle.read(upToCount: Int(limit)) ?? Data()
        return data.split(separator: 10).compactMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    }
    static func state(_ file: URL) -> [String: Any] {
        let url = file.deletingPathExtension().appendingPathComponent("state.json")
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
    private static func text(_ row: [String: Any]) -> String {
        let content = (row["message"] as? [String: Any])?["content"]
        return content as? String ?? (content as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
    }
    /// Stamps in `state.json` are seconds, milliseconds or ISO 8601 strings.
    private static func stamp(_ value: Any?) -> Date? {
        if let number = value as? NSNumber { let raw = number.doubleValue; return raw > 0 ? Date(timeIntervalSince1970: raw > 1e12 ? raw / 1000 : raw) : nil }
        guard let text = value as? String, !text.isEmpty else { return nil }
        return ChatTimes.utc(text) ?? ISO8601DateFormatter().date(from: text)
    }
    static func list() -> [[String: Any]] {
        files().compactMap { file in
            guard let lines = try? rows(file), let first = lines.first(where: { $0["type"] as? String == "user" }) else { return nil }
            let info = state(file), prompt = text(first)
            let title = ["title", "name", "customTitle", "sessionTitle"].lazy.compactMap { info[$0] as? String }.first { !$0.isEmpty } ?? String(prompt.prefix(90))
            let date = ["updatedAt", "updated_at", "lastActiveAt", "lastModified"].lazy.compactMap { stamp(info[$0]) }.first
                ?? (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            return ["id": file.deletingPathExtension().lastPathComponent, "title": title.isEmpty ? "Qoder 对话" : title, "last_prompt": String(prompt.prefix(240)),
                    "cwd": first["cwd"] as? String ?? info["cwd"] as? String ?? "", "updated_at": ISO8601DateFormatter().string(from: date)]
        }.sorted { ($0["updated_at"] as? String ?? "") > ($1["updated_at"] as? String ?? "") }
    }
    static func read(_ session: String) throws -> [[String: Any]] {
        guard UUID(uuidString: session) != nil, let file = files().first(where: { $0.deletingPathExtension().lastPathComponent == session }) else { return [] }
        return try rows(file, tail: true).filter { ["user", "assistant"].contains($0["type"] as? String ?? "") }
    }
    /// Only deletion is offered: moving the transcript and its state folder to the Trash.
    static func manage(_ session: String, action: String) throws {
        guard action == "delete" else { throw NSError(domain: "QoderSessions", code: 400, userInfo: [NSLocalizedDescriptionKey: "Qoder 未提供此会话操作"]) }
        guard UUID(uuidString: session) != nil, let file = files().first(where: { $0.deletingPathExtension().lastPathComponent == session }) else { throw NSError(domain: "QoderSessions", code: 404, userInfo: [NSLocalizedDescriptionKey: "Qoder 会话不存在"]) }
        let folder = file.deletingPathExtension()
        for url in [file, folder] where FileManager.default.fileExists(atPath: url.path) { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
    }
}
