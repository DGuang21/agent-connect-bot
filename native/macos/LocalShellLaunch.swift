import Foundation

/// Pure launch configuration for local shells: shell resolution, cwd
/// validation and environment. No user value is interpolated into a command.
enum LocalShellLaunch {
    struct Plan: Equatable { let executable: String; let arguments: [String]; let execName: String; let directory: String; let environment: [String] }
    static let allowedShells = ["/bin/zsh", "/bin/bash", "/bin/sh", "/opt/homebrew/bin/fish", "/usr/local/bin/fish", "/opt/homebrew/bin/bash", "/usr/local/bin/bash", "/opt/homebrew/bin/zsh"]
    static func shell(preferred: String?, exists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> String {
        if let preferred, preferred.hasPrefix("/"), !preferred.contains("\0"), exists(preferred) { return preferred }
        return ["/bin/zsh", "/bin/bash", "/bin/sh"].first(where: exists) ?? "/bin/sh"
    }
    static func directory(_ requested: String?, home: String, isDirectory: (String) -> Bool) -> String {
        guard let requested, requested.hasPrefix("/"), !requested.contains("\0") else { return home }
        let standard = (requested as NSString).standardizingPath
        return isDirectory(standard) ? standard : home
    }
    static func environment(base: [String: String], shell: String, directory: String) -> [String] {
        var env = base.filter { key, _ in !["CLAUDECODE", "AGENT_CONNECT_PROTOCOL_TRACE", "TERM_PROGRAM", "TERM_SESSION_ID"].contains(key) }
        env["TERM"] = "xterm-256color"; env["COLORTERM"] = "truecolor"; env["SHELL"] = shell; env["PWD"] = directory
        env["TERM_PROGRAM"] = "AgentConnect"
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        return env.map { $0.key + "=" + $0.value }.sorted()
    }
    static func plan(requestedDirectory: String?, environment base: [String: String] = ProcessInfo.processInfo.environment, home: String = FileManager.default.homeDirectoryForCurrentUser.path, loginShell: String? = nil,
                     exists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
                     isDirectory: (String) -> Bool = { var dir: ObjCBool = false; return FileManager.default.fileExists(atPath: $0, isDirectory: &dir) && dir.boolValue }) -> Plan {
        let shell = shell(preferred: loginShell ?? base["SHELL"], exists: exists), dir = directory(requestedDirectory, home: home, isDirectory: isDirectory)
        // argv[0] prefixed with "-" makes the shell a login shell, loading the user's profile.
        return Plan(executable: shell, arguments: [], execName: "-" + (shell as NSString).lastPathComponent, directory: dir, environment: environment(base: base, shell: shell, directory: dir))
    }
}
