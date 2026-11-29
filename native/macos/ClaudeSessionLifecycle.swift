import Foundation

// Claude Code 2.1.332 uses <project>/<session>/archived.json, independently of
// the transcript. The official resume picker reads { archived, at, by } and
// treats a later user prompt as an unarchive. No transcript rewrite is needed.
enum ClaudeSessionLifecycle {
    private static func error(_ text: String) -> NSError { NSError(domain: "ClaudeSessions", code: 1, userInfo: [NSLocalizedDescriptionKey: text]) }
    private static func directory(_ file: URL) -> URL { file.deletingPathExtension() }
    static func isArchived(_ file: URL, head: [[String: Any]], tail: () throws -> [[String: Any]]) -> Bool {
        let marker = directory(file).appendingPathComponent("archived.json")
        guard let size = try? marker.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 4096,
              let data = try? Data(contentsOf: marker), let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], value["archived"] as? Bool == true,
              let at = value["at"] as? String, let archivedAt = date(at) else { return false }
        let modified = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date ?? .distantPast
        if modified <= archivedAt { return true }
        func laterPrompt(_ rows: [[String: Any]]) -> Bool {
            rows.contains { row in
                guard ["user", "queued_command"].contains(row["type"] as? String ?? ""), let time = row["timestamp"] as? String, let timestamp = date(time), timestamp > archivedAt else { return false }
                let queued = row["type"] as? String == "queued_command"
                let message = row[queued ? "attachment" : "message"] as? [String: Any] ?? [:]
                let origin = (queued ? message["origin"] : row["origin"]) as? [String: Any]
                if let kind = origin?["kind"] as? String, kind != "human" { return false }
                let content = message[queued ? "prompt" : "content"]
                if let text = content as? String { return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                let blocks = content as? [[String: Any]] ?? []
                if blocks.contains(where: { $0["type"] as? String == "tool_result" }) { return false }
                return blocks.contains { ["text", "image", "document"].contains($0["type"] as? String ?? "") }
            }
        }
        return !laterPrompt(head) && !laterPrompt((try? tail()) ?? [])
    }
    private static func date(_ text: String) -> Date? {
        let format = ISO8601DateFormatter(); format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
    static func manage(_ file: URL, root: URL, action: String, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        let fm = FileManager.default, canonical = file.resolvingSymlinksInPath().standardizedFileURL
        guard ["archive", "delete"].contains(action), file.pathExtension == "jsonl", UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil,
              canonical == file.standardizedFileURL, canonical.path.hasPrefix(root.resolvingSymlinksInPath().path + "/"),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { throw error("会话路径无效，请刷新后重试") }
        let sidecar = directory(file)
        guard sidecar.resolvingSymlinksInPath().standardizedFileURL == sidecar.standardizedFileURL else { throw error("会话元数据目录是符号链接，无法安全修改") }
        if action == "archive" {
            let marker = sidecar.appendingPathComponent("archived.json")
            guard marker.resolvingSymlinksInPath().standardizedFileURL == marker.standardizedFileURL else { throw error("归档标记是符号链接，无法安全修改") }
            try fm.createDirectory(at: sidecar, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let format = ISO8601DateFormatter(); format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let data = try JSONSerialization.data(withJSONObject: ["archived": true, "at": format.string(from: Date()), "by": "agent-connect"])
            try data.write(to: marker, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: marker.path)
        } else {
            // Keep transcript and companion files together for Finder restoration.
            let staging = file.deletingLastPathComponent().appendingPathComponent("Claude Code - " + UUID().uuidString)
            try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            var moved: [(URL, URL)] = []
            do {
                for source in [file, sidecar] where fm.fileExists(atPath: source.path) {
                    let destination = staging.appendingPathComponent(source.lastPathComponent)
                    try fm.moveItem(at: source, to: destination); moved.append((source, destination))
                }
                try trash(staging)
            } catch {
                for (source, destination) in moved.reversed() { try fm.moveItem(at: destination, to: source) }
                try? fm.removeItem(at: staging)
                throw error
            }
        }
    }
}
