import AppKit
import SwiftTerm

/// `--shell-selftest`: starts a real PTY shell in a temporary directory, runs
/// `pwd` and a marker echo, then verifies the output and clean termination.
@MainActor enum ShellSelfTest {
    static func run() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agent-connect-shell-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let resolved = (directory.path as NSString).resolvingSymlinksInPath
        let store = LocalShellStore()
        guard let session = store.shell(forConversation: "selftest", directory: directory.path, title: "selftest") else { print("Shell selftest failed: no session"); exit(1) }
        precondition(store.shell(forConversation: "selftest", directory: "/", title: "x") === session, "conversation shell is reused")
        let marker = "AC_SHELL_OK_" + String(UUID().uuidString.prefix(8))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            // The shell writes its own cwd and a marker; no user data is involved.
            session.terminal.send(txt: "pwd > .ac-shell-check && echo " + marker + " >> .ac-shell-check\r")
        }
        var ticks = 0
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { timer in
            MainActor.assumeIsolated {
                ticks += 1
                let text = (try? String(contentsOf: directory.appendingPathComponent(".ac-shell-check"), encoding: .utf8)) ?? ""
                let ready = text.contains(marker) && (text.contains(resolved) || text.contains(directory.path))
                if ready || ticks > 60 {
                    timer.invalidate()
                    store.closeAll()
                    try? FileManager.default.removeItem(at: directory)
                    print(ready ? "{\"shellSelftest\":true,\"cwd\":true,\"reuse\":true}" : "Shell selftest failed: marker or cwd not seen")
                    exit(ready ? 0 : 1)
                }
            }
        }
        NSApplication.shared.run()
    }
}
