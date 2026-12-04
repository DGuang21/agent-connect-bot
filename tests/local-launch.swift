import Foundation

// Compiled with native/macos/LocalRuntime.swift by tests/local-launch.test.ts.
func check(_ ok: Bool, _ message: @autoclosure () -> String) { if !ok { FileHandle.standardError.write(Data((message() + "\n").utf8)); exit(1) } }
@main struct Probe {
    static func main() {
        ClientPreferences.testOverride = ["localAgents": ["claude": ["extraArgs": ["--model", "opus"], "environment": ["FOO": "1", "PATH": "/x", "1BAD": "y"]], "qoder": ["fullAccess": false, "extraArgs": ["--resume", "x"]]]]
        let claude = LocalRuntime.launchArgs("claude", session: ["--session-id", "S"])
        check(claude == LocalRuntime.protocolArgs["claude"]! + ["--permission-mode", "bypassPermissions", "--allow-dangerously-skip-permissions", "--model", "opus", "--session-id", "S"], "\(claude)")
        let qoder = LocalRuntime.launchArgs("qoder", session: ["--resume", "R"])
        check(qoder == LocalRuntime.protocolArgs["qoder"]! + ["--resume", "R"], "\(qoder)")
        let codex = LocalRuntime.launchArgs("codex-local", session: [])
        check(codex == ["app-server", "-c", "approval_policy=\"never\"", "-c", "sandbox_mode=\"danger-full-access\""], "\(codex)")
        check(LocalRuntime.launchEnvironment("claude") == ["FOO": "1"], "\(LocalRuntime.launchEnvironment("claude"))")
        check(LocalRuntime.reservedArgument("codex-local", ["-c", "model=\"o3\""]) == nil, "codex -c is allowed")
        check(LocalRuntime.reservedArgument("claude", ["--output-format=text"]) == "--output-format=text", "claude output format is reserved")
        print("local-launch ok")
    }
}
