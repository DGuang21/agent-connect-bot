import AppKit

/// A private stdio worker owned by the DSH plugin. AppKit supplies only the
/// authorization surfaces. The conversation UI lives in the DSH browser.
@main @MainActor enum Worker {
    static func write(_ value: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: value) else { return }
        data.append(0x0a)
        FileHandle.standardOutput.write(data)
    }

    static func main() {
        signal(SIGPIPE, SIG_IGN)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let host = ProtocolHost()
        _ = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in _ = try? await host.call("resumeConnections") }
        }
        let statistics = TokenStatistics()
        statistics.start()
        let tools = DesktopTools(host: host, stats: statistics)
        host.event = { kind, data in
            switch kind {
            case "usageRecords", "usageModel", "usageModels", "usageSources", "usageSummaryStatus":
                statistics.receive(kind, data)
            case "settings":
                let settings = (data["preferences"] as? [String: Any])?["localAgents"] as? [String: [String: Any]] ?? [:]
                let catalog = data["localAgents"] as? [[String: Any]] ?? []
                let flags = Dictionary(uniqueKeysWithValues: catalog.compactMap { row -> (String, Bool)? in
                    guard let id = row["id"] as? String else { return nil }
                    return (id, settings[id]?["enabled"] as? Bool ?? row["enabled"] as? Bool ?? false)
                })
                write(["event": "agentSettings", "data": ["localAgents": flags]])
            case "relay": tools.phone = data
            case "login":
                if let value = data["url"] as? String, let url = URL(string: value), url.scheme == "https" {
                    NSWorkspace.shared.open(url)
                }
                write(["event": kind, "data": ["provider": data["provider"] ?? "", "code": data["code"] ?? "", "error": data["error"] ?? "", "complete": data["complete"] ?? false]])
            case "snapshot", "dshChat", "dshInteraction", "dshReady", "fatal": write(["event": kind, "data": data])
            default: break
            }
        }
        let commands: Set<String> = ["boot", "index", "watch", "unwatch", "history", "send", "steer", "stop", "answer",
                                      "features", "dshDispatch", "workspaceDiff", "quotas", "tokenStats", "refresh", "more", "create", "sessionAction", "login", "desktopLogin", "verify", "pair",
                                      "studio", "phoneState", "directAI", "mapModel", "codexAccounts", "cancelLogin", "dshRemoteSave", "localAgent", "shutdown"]
        DispatchQueue.global(qos: .userInitiated).async {
            while let line = readLine() {
                guard let frame = try? jsonObject(line) as? [String: Any],
                      let id = frame["id"] as? String, let method = frame["method"] as? String,
                      commands.contains(method) else { continue }
                let params = frame["params"] as? [String: Any] ?? [:]
                DispatchQueue.main.async {
                    Task { @MainActor in
                        do {
                            if method == "directAI" {
                                write(["id": id, "result": try tools.request(params)])
                            } else if method == "phoneState" {
                                write(["id": id, "result": tools.phoneInfo()])
                            } else if method == "mapModel" {
                                guard let provider = params["provider"] as? String, let raw = params["raw"] as? String, let target = params["target"] as? String else { throw appError("无效模型映射") }
                                statistics.mapModel(provider: provider, raw: raw, target: target.isEmpty ? nil : target)
                                write(["id": id, "result": true])
                            } else if method == "tokenStats" {
                                await statistics.waitUntilLoaded()
                                if params["refresh"] as? Bool == true {
                                    statistics.refresh()
                                    while statistics.scanning { try await Task.sleep(for: .milliseconds(60)) }
                                    _ = try await host.call("usageSummary", statistics.usageRequest)
                                }
                                let records = statistics.records, aliases = statistics.aliases
                                let period = TokenPeriod(rawValue: params["period"] as? String ?? "") ?? .all
                                var result = await Task.detached(priority: .utility) { DesktopTools.usage(records, period, aliases) }.value
                                result["refreshing"] = statistics.remoteRunning
                                result["notice"] = statistics.notice ?? ""
                                write(["id": id, "result": result])
                            } else {
                                let result = try await host.call(method, params)
                                write(["id": id, "result": result])
                            }
                        }
                        catch { write(["id": id, "error": error.localizedDescription]) }
                    }
                }
            }
            DispatchQueue.main.async {
                Task { @MainActor in
                    _ = try? await host.call("shutdown")
                    host.stopServices()
                    exit(0)
                }
            }
        }
        NSApp.run()
    }
}
