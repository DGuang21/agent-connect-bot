import Foundation

@main struct LocalShellTests {
    static func main() {
        let exists: (String) -> Bool = { ["/bin/zsh", "/bin/bash", "/opt/homebrew/bin/fish"].contains($0) }
        let dirs: (String) -> Bool = { ["/Users/me", "/Users/me/project"].contains($0) }
        precondition(LocalShellLaunch.shell(preferred: "/opt/homebrew/bin/fish", exists: exists) == "/opt/homebrew/bin/fish", "user's shell is used")
        precondition(LocalShellLaunch.shell(preferred: "fish", exists: exists) == "/bin/zsh", "relative shell paths are rejected")
        precondition(LocalShellLaunch.shell(preferred: "/missing/sh", exists: exists) == "/bin/zsh", "missing shell falls back")
        precondition(LocalShellLaunch.directory("/Users/me/project/../project", home: "/Users/me", isDirectory: dirs) == "/Users/me/project", "path is standardized")
        precondition(LocalShellLaunch.directory("relative", home: "/Users/me", isDirectory: dirs) == "/Users/me", "relative cwd falls back to home")
        precondition(LocalShellLaunch.directory("/gone", home: "/Users/me", isDirectory: dirs) == "/Users/me", "missing cwd falls back to home")
        let plan = LocalShellLaunch.plan(requestedDirectory: "/Users/me/project", environment: ["SHELL": "/bin/bash", "PATH": "/usr/bin", "CLAUDECODE": "1"], home: "/Users/me", exists: exists, isDirectory: dirs)
        precondition(plan.executable == "/bin/bash" && plan.execName == "-bash" && plan.arguments.isEmpty && plan.directory == "/Users/me/project", "login shell plan")
        precondition(plan.environment.contains("TERM=xterm-256color") && plan.environment.contains("PWD=/Users/me/project") && plan.environment.contains("PATH=/usr/bin"), "environment")
        precondition(!plan.environment.contains { $0.hasPrefix("CLAUDECODE=") }, "agent-only variables are removed")
        print("Local shell launch: shell resolution, cwd validation and environment passed")
    }
}
