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
            let info = state(file), prompt = visiblePrompt(text(first))
            let title = ["title", "name", "customTitle", "sessionTitle"].lazy.compactMap { info[$0] as? String }.first { !$0.isEmpty } ?? handoffTitle(text(first)) ?? String(prompt.prefix(90))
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

struct QoderChildFile: Sendable {
    let session: String
    let toolID: String
    let agentID: String
    let name: String
    let detail: String
    let url: URL
    var key: String { "subagent/" + toolID }
}

struct HistoryLine: Identifiable, Equatable, Sendable {
    let id: String
    let role: String
    let title: String
    let text: String
    var input: String = ""
}

extension QoderSessions {
    static func childFiles(_ session: String) -> [QoderChildFile] {
        guard UUID(uuidString: session) != nil,
              let parent = files().first(where: { $0.deletingPathExtension().lastPathComponent == session }) else { return [] }
        let folder = parent.deletingPathExtension().appendingPathComponent("subagents").standardizedFileURL
        guard folder.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/"),
              folder.resolvingSymlinksInPath().path == folder.path else { return [] }
        let children = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return children.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { file in
            let filename = file.lastPathComponent
            guard filename.hasPrefix("agent-"), filename.hasSuffix(".meta.json"), file.resolvingSymlinksInPath().path == file.path,
                  let data = try? Data(contentsOf: file), let meta = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let tool = meta["toolUseId"] as? String, !tool.isEmpty else { return nil }
            let stem = String(filename.dropLast(".meta.json".count))
            let url = folder.appendingPathComponent(stem + ".jsonl")
            guard url.resolvingSymlinksInPath().path == url.path, FileManager.default.fileExists(atPath: url.path) else { return nil }
            return QoderChildFile(session: session, toolID: tool, agentID: String(stem.dropFirst(6)), name: meta["agentType"] as? String ?? "子 Agent", detail: meta["description"] as? String ?? "", url: url)
        }
    }

    static func childMessages(_ source: QoderChildFile) throws -> [HistoryLine] {
        guard source.url.resolvingSymlinksInPath().path == source.url.path else { return [] }
        let bytes = try Data(contentsOf: source.url, options: .mappedIfSafe)
        var lines: [HistoryLine] = [], tools: [String: String] = [:]
        for (offset, data) in bytes.split(separator: 10).enumerated() {
            try Task.checkCancellation()
            guard let row = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  row["sessionId"] as? String == source.session, row["agentId"] as? String == source.agentID,
                  let role = row["type"] as? String, ["assistant", "user"].contains(role),
                  let message = row["message"] as? [String: Any] else { continue }
            let id = row["uuid"] as? String ?? String(offset)
            let blocks = message["content"] as? [[String: Any]] ?? (message["content"] as? String).map { [["type": "text", "text": $0]] } ?? []
            for (index, block) in blocks.enumerated() {
                let key = id + "/" + String(index)
                switch block["type"] as? String {
                case "text":
                    if let text = block["text"] as? String, !text.isEmpty { lines.append(.init(id: key, role: role, title: "", text: text)) }
                case "thinking":
                    if let text = block["thinking"] as? String, !text.isEmpty { lines.append(.init(id: key, role: "tool", title: "思考过程", text: text)) }
                case "tool_use":
                    let name = block["name"] as? String ?? "工具调用"
                    if let tool = block["id"] as? String { tools[tool] = name }
                    lines.append(.init(id: key, role: "tool", title: name, text: "", input: (try? jsonText(block["input"] ?? [:])) ?? ""))
                case "tool_result":
                    let name = tools[block["tool_use_id"] as? String ?? ""]
                    let text = block["content"] as? String ?? (block["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
                    lines.append(.init(id: key, role: "tool", title: (name.map { $0 + " · " } ?? "") + "工具结果", text: text))
                default: continue
                }
            }
        }
        return lines
    }
}
