import Foundation
@MainActor enum ManagementProbe {
    static func run() {
        let host = ProtocolHost(mcpPort: 47828)
        Task {
            do {
                if CommandLine.arguments.contains("--qoder") {
                    let result = try await host.call("qoderRemoteProbe")
                    print(try jsonText(result)); host.stopServices(); exit(0)
                }
                _ = try await host.call("boot")
                try await Task.sleep(nanoseconds: 6_000_000_000)
                let method = CommandLine.arguments.contains("--connections") ? "connectionCheck" : CommandLine.arguments.contains("--lifecycle") ? "managementLifecycleCheck" : CommandLine.arguments.contains("--codex-usage") ? "codexUsageProtocolProbe" : CommandLine.arguments.contains("--usage") ? "usageSummaryProbe" : CommandLine.arguments.contains("--actions") ? "managementActionsSmoke" : CommandLine.arguments.contains("--smoke") ? "managementSmoke" : CommandLine.arguments.contains("--capabilities") ? "managementCheck" : "managementProbe"
                var params: [String: Any] = ["cwd": FileManager.default.currentDirectoryPath + "/build/smoke-workspace/management-check"]
                if method == "connectionCheck" { params["cwd"] = FileManager.default.currentDirectoryPath }
                if method == "usageSummaryProbe" {
                    let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Agent Connect Native/token-usage-v1.json")
                    let database = file.deletingPathExtension().appendingPathExtension("sqlite")
                    let stored = FileManager.default.fileExists(atPath: database.path) ? try? TokenStore(url: database).load() : (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(TokenArchive.self, from: $0) }
                    if let saved = stored {
                        params["kimiSessions"] = TokenStatistics.kimiModelTargets(saved.records)
                        if (try? RunningAgents.read(bundleIDs: RunningAgents.bundleIDs()))?.contains("codex-local") == true {
                            params["localCodexRows"] = saved.records.filter { $0.source == "summary:codex-db" }.map { ["session": $0.session, "total": $0.total, "model": $0.model] as [String: Any] }
                        }
                    }
                }
                let result = try await host.call(method, params)
                print(try jsonText(result)); host.stopServices(); exit(0)
            } catch { print("Management probe failed: " + error.localizedDescription); host.stopServices(); exit(1) }
        }
        Timer.scheduledTimer(withTimeInterval: 100, repeats: false) { _ in print("Management probe timed out"); exit(1) }
        RunLoop.main.run()
    }
}
