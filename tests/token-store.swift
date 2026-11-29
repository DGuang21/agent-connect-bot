import Foundation

@main struct TokenStoreTests {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agent-connect-token-store-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func row(_ id: String, _ total: Double) -> TokenRecord { TokenRecord(id: id, provider: "codex", session: "s", agentID: "a", agentName: "A", channel: "本机 Agent", model: "m", input: total, output: 0, cached: 0, total: total, source: "protocol", kind: "event") }
        let legacy = directory.appendingPathComponent("token-usage-v1.json")
        var archive = TokenArchive(); archive.records = [row("one", 10), row("two", 20)]; archive.files = ["src": "stamp"]; archive.checkpoints = ["k": "r"]; archive.sessionModels = ["a/codex/s": "gpt"]
        try JSONEncoder().encode(archive).write(to: legacy)
        let url = directory.appendingPathComponent("token-usage-v1.sqlite")
        let store = TokenStore(url: url)
        let imported = try store.migrate(from: legacy)
        precondition(imported, "Legacy archive is imported")
        precondition(!FileManager.default.fileExists(atPath: legacy.path) && FileManager.default.fileExists(atPath: legacy.path + ".migrated-backup"), "Original JSON is kept as a backup")
        let again = try store.migrate(from: legacy)
        precondition(!again, "Migration runs once")
        var loaded = try TokenStore(url: url).load()
        precondition(Set(loaded.records.map(\.id)) == ["one", "two"] && loaded.files == ["src": "stamp"] && loaded.checkpoints == ["k": "r"] && loaded.sessionModels == ["a/codex/s": "gpt"], "Records and metadata survive reopening")
        try store.save(changed: [row("two", 25), row("three", 5)], removed: ["one"], files: ["src": "stamp2"], checkpoints: [:], sessionModels: nil)
        loaded = try TokenStore(url: url).load()
        let totals = Dictionary(uniqueKeysWithValues: loaded.records.map { ($0.id, $0.total) })
        precondition(totals == ["two": 25, "three": 5], "Incremental upsert and delete apply")
        precondition(loaded.files == ["src": "stamp2"] && loaded.checkpoints.isEmpty, "Metadata replaced atomically")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        precondition(mode == 0o600, "Database is private to the user")
        print("Token store: migration with backup, reopen, incremental upsert/delete and metadata passed")
    }
}
