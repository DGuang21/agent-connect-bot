import Foundation

// Explicit, read-only protocol check against the user's already-paired devices.
@MainActor enum ExperienceProbe {
    static func run() {
        let host = ProtocolHost(mcpPort: 47823)
        var preferences = ClientPreferences.load(); preferences["aiAccess"] = ["enabled": false, "allowTasks": false]; ClientPreferences.testOverride = preferences
        var devices: [[String: Any]] = [], sessions: [[String: Any]] = [], accounts: [[String: Any]] = [], context: [String: Any]?
        host.event = { kind, body in
            if kind == "snapshot" { devices = body["devices"] as? [[String: Any]] ?? []; sessions = body["sessions"] as? [[String: Any]] ?? []; accounts = body["accounts"] as? [[String: Any]] ?? [] }
            if kind == "chat" { context = (body["conversation"] as? [String: Any])?["context"] as? [String: Any] }
        }
        Task { @MainActor in
            do {
                _ = try await host.call("boot")
                for _ in 0..<45 { if Set(devices.filter { $0["status"] as? String == "online" && $0["access"] as? String == "ready" }.compactMap { $0["provider"] as? String }).isSuperset(of: ["codex", "kimi", "deepseek"]) { break }; try await Task.sleep(nanoseconds: 1_000_000_000) }
                let result = try await host.call("quotas", ["refresh": true]) as? [String: Any] ?? [:]
                for account in accounts where account["error"] != nil { print(try jsonText(["account": account["id"] ?? "", "error": account["error"] ?? ""])); fflush(stdout) }
                for row in result["rows"] as? [[String: Any]] ?? [] {
                    print(try jsonText(["quotaProvider": row["provider"] ?? "", "device": row["deviceName"] ?? "", "status": row["status"] ?? "", "windows": (row["windows"] as? [Any])?.count ?? 0, "balances": (row["balances"] as? [Any])?.count ?? 0, "error": row["error"] ?? ""])); fflush(stdout)
                }
                let root = FileManager.default.currentDirectoryPath
                for provider in ["codex", "kimi"] {
                    let candidates = sessions.filter { s in let cwd = s["cwd"] as? String ?? ""; return s["provider"] as? String == provider && s["cached"] as? Bool == false && !cwd.isEmpty && cwd != "/" && root.hasPrefix(cwd) }
                    guard let s = candidates.first(where: { row in devices.contains { $0["id"] as? String == row["deviceId"] as? String && ($0["name"] as? String == "m1" || provider == "kimi") } }), let key = s["id"] as? String else { print("No matching workspace for \(provider)"); continue }
                    do {
                        let file = try await host.call("artifact", ["key": key, "path": root + "/build/smoke-workspace/artifact-check.html"]) as? [String: Any] ?? [:]
                        let raw = file["dataBase64"] as? String ?? "", text = Data(base64Encoded: raw).flatMap { String(data: $0, encoding: .utf8) } ?? ""
                        guard text.contains("ARTIFACT_PREVIEW_OK") else { throw appError("Artifact contents did not match") }
                        print(try jsonText(["artifactProvider": provider, "readVerified": true])); fflush(stdout)
                    } catch { print(try jsonText(["artifactProvider": provider, "error": error.localizedDescription])); fflush(stdout) }
                    context = nil; _ = try await host.call("select", ["key": key])
                    for _ in 0..<8 { if context != nil { break }; try await Task.sleep(nanoseconds: 1_000_000_000) }
                    print(try jsonText(["contextProvider": provider, "available": context != nil])); fflush(stdout)
                }
                host.stopServices(); ClientPreferences.testOverride = nil; exit(0)
            } catch { print("Experience probe failed: \(error.localizedDescription)"); host.stopServices(); exit(1) }
        }
        Timer.scheduledTimer(withTimeInterval: 120, repeats: false) { _ in print("Experience probe timed out"); exit(1) }
        RunLoop.main.run()
    }
}
