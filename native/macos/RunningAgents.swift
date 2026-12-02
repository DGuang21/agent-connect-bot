import Foundation
import AppKit
import Darwin

// OS process metadata only. Never start a client, traverse installation folders,
// or inspect conversation files to decide whether a client is open.
enum RunningAgents {
    struct Entry { let pid: Int; let parent: Int; let executable: String; var arguments: [String] = [] }
    static let bundles = ["com.openai.codex": "codex-local", "com.kimi.code.desktop": "kimi-local", "com.deepseek.dsh": "deepseek"]
    static func identify(_ entry: Entry) -> String? {
        let name = URL(fileURLWithPath: entry.executable).lastPathComponent.lowercased()
        let binaries = ["codex": "codex-local", "kimi": "kimi-local", "kimi-code": "kimi-local", "claude": "claude", "hermes": "hermes", "hermes-acp": "hermes", "openclaw": "openclaw", "openclaw-gateway": "openclaw", "opencode": "opencode", "dsh": "deepseek", "qoder": "qoder", "qodercli": "qoder"]
        if let id = binaries[name] { return id }
        guard name.hasPrefix("python") || ["node", "bun", "deno"].contains(name) else { return nil }
        // Only the interpreter's launch target, never later prompt arguments.
        var args = Array(entry.arguments.dropFirst())
        while let flag = args.first, ["-I", "-u", "-E", "-s", "-S", "-B"].contains(flag) { args.removeFirst() }
        if args.first == "-c", args.count > 1, entry.executable.contains("/.hermes/"), args[1].contains("hermes_cli") || args[1].contains("/hermes-acp") { return "hermes" }
        if args.first == "-m", let module = args.dropFirst().first, module == "hermes_cli" || module.hasPrefix("hermes_cli.") { return "hermes" }
        guard let script = args.first, !script.hasPrefix("-") else { return nil }
        let target = URL(fileURLWithPath: script).lastPathComponent.lowercased()
        if let id = binaries[target] { return id }
        if script.contains("/hermes_cli/"), ["main.py", "__main__.py"].contains(target) { return "hermes" }
        if script.contains("/openclaw/"), ["openclaw.mjs", "index.js"].contains(target) { return "openclaw" }
        if script.contains("/@anthropic-ai/claude-code/"), target == "cli.js" { return "claude" }
        if script.contains("/deepseek-harness/"), ["cli.js", "index.js"].contains(target) { return "deepseek" }
        return nil
    }
    static func detect(_ entries: [Entry], bundleIDs: Set<String>, ownPID: Int) -> Set<String> {
        var ignored = Set(entries.filter { URL(fileURLWithPath: $0.executable).lastPathComponent == "Agent Connect" }.map(\.pid)); ignored.insert(ownPID)
        // ACP/app-server processes that we launched are not evidence that the
        // user opened that client. Exclude the complete descendant tree.
        var changed = true
        while changed { changed = false; for item in entries where ignored.contains(item.parent) && !ignored.contains(item.pid) { ignored.insert(item.pid); changed = true } }
        var result = Set(bundleIDs.compactMap { bundles[$0] })
        for entry in entries where !ignored.contains(entry.pid) { if let id = identify(entry) { result.insert(id) } }
        return result
    }
    static func read(bundleIDs: Set<String>, ownPID: Int = Int(ProcessInfo.processInfo.processIdentifier)) throws -> Set<String> {
        let text = try processOutput(["-axo", "pid=,ppid=,comm="])
        var entries = text.split(separator: "\n").compactMap { line -> Entry? in
            let parts = line.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 3, let pid = Int(parts[0]), let parent = Int(parts[1]) else { return nil }
            return Entry(pid: pid, parent: parent, executable: String(parts[2]))
        }
        // Fetch only launch argv for interpreters. Nothing is persisted/logged.
        for i in entries.indices {
            let name = URL(fileURLWithPath: entries[i].executable).lastPathComponent
            if name.hasPrefix("python") || ["node", "bun", "deno"].contains(name) { entries[i].arguments = launchArguments(entries[i].pid) }
        }
        return detect(entries, bundleIDs: bundleIDs, ownPID: ownPID)
    }
    private static func launchArguments(_ pid: Int) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, Int32(pid)], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4, size < 2 * 1024 * 1024 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        let status = bytes.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &size, nil, 0) }
        guard status == 0 else { return [] }
        let argc = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard argc > 0, argc < 10000 else { return [] }
        var offset = 4
        while offset < size && bytes[offset] != 0 { offset += 1 }
        while offset < size && bytes[offset] == 0 { offset += 1 }
        var arguments: [String] = []
        for _ in 0..<min(argc, 6) {
            let start = offset
            while offset < size && bytes[offset] != 0 { offset += 1 }
            guard offset < size, offset - start < 65536 else { break }
            arguments.append(String(decoding: bytes[start..<offset], as: UTF8.self)); offset += 1
        }
        return arguments
    }
    private static func processOutput(_ arguments: [String]) throws -> String {
        let task = Process(), output = Pipe(); task.executableURL = URL(fileURLWithPath: "/bin/ps"); task.arguments = arguments
        task.standardOutput = output; task.standardError = FileHandle.nullDevice
        try task.run(); let bytes = output.fileHandleForReading.readDataToEndOfFile(); task.waitUntilExit()
        guard task.terminationStatus == 0, bytes.count < 4 * 1024 * 1024, let text = String(data: bytes, encoding: .utf8) else { throw appError("暂时无法确认本机客户端是否运行") }
        return text
    }
    @MainActor static func bundleIDs() -> Set<String> { Set(NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.compactMap(\.bundleIdentifier)) }
}

enum TokenScope {
    static func includes(_ row: TokenRecord, running: Set<String>, remote: Set<String>) -> Bool {
        if row.channel == "AI 直连" { return true }
        if row.channel == "远程 Agent" { return remote.contains(row.agentID) }
        let provider = ["codex": "codex-local", "kimi": "kimi-local"][row.provider] ?? row.provider
        return running.contains(provider)
    }
}
