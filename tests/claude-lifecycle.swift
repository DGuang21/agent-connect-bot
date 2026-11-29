import Foundation

// swiftc native/macos/ClaudeSessionLifecycle.swift tests/claude-lifecycle.swift -o build/claude-lifecycle-test
@main struct ClaudeLifecycleTests {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("agent-connect-lifecycle-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent(UUID().uuidString + ".jsonl")
        let content = Data("fixture transcript\n".utf8)
        try content.write(to: file)
        try ClaudeSessionLifecycle.manage(file, root: root, action: "archive")
        let marker = file.deletingPathExtension().appendingPathComponent("archived.json")
        let value = try JSONSerialization.jsonObject(with: Data(contentsOf: marker)) as! [String: Any]
        precondition(value["archived"] as? Bool == true && value["by"] as? String == "agent-connect")
        precondition(ClaudeSessionLifecycle.isArchived(file, head: [], tail: { [] }))
        precondition(fm.contents(atPath: file.path) == content)
        // A later tool result must not unarchive; a later user prompt must.
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(2)], ofItemAtPath: file.path)
        let timestamp = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3))
        let tool: [[String: Any]] = [["type": "user", "timestamp": timestamp, "message": ["content": [["type": "tool_result", "content": "done"]]]]]
        precondition(ClaudeSessionLifecycle.isArchived(file, head: [], tail: { tool }))
        let prompt: [[String: Any]] = [["type": "user", "timestamp": timestamp, "message": ["content": "continue"]]]
        precondition(!ClaudeSessionLifecycle.isArchived(file, head: [], tail: { prompt }))
        do {
            try ClaudeSessionLifecycle.manage(file, root: root, action: "delete", trash: { _ in throw NSError(domain: "test", code: 1) })
            fatalError("Expected trash failure")
        } catch { precondition(fm.fileExists(atPath: file.path) && fm.fileExists(atPath: marker.path)) }
        let restored = try Data(contentsOf: file); precondition(restored == content)
        let link = root.appendingPathComponent(UUID().uuidString + ".jsonl")
        try fm.createSymbolicLink(at: link, withDestinationURL: file)
        do { try ClaudeSessionLifecycle.manage(link, root: root, action: "archive"); fatalError("Expected symlink rejection") } catch {}
        var trashed: URL?
        try ClaudeSessionLifecycle.manage(file, root: root, action: "delete", trash: { folder in
            precondition(fm.fileExists(atPath: folder.appendingPathComponent(file.lastPathComponent).path))
            precondition(fm.fileExists(atPath: folder.appendingPathComponent(file.deletingPathExtension().lastPathComponent).appendingPathComponent("archived.json").path))
            trashed = folder
        })
        precondition(trashed != nil && !fm.fileExists(atPath: file.path))
        print("Claude archive, unarchive detection, trash bundle, rollback and symlink tests passed")
    }
}
