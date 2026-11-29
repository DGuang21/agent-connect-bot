import SwiftUI

struct AgentConnectApp: App {
    @StateObject private var model = AppModel()
    @AppStorage("appearance.mode") private var appearance = AppAppearance.system.rawValue
    var body: some Scene {
        Window("Agent Connect", id: "main") {
            ContentView().environmentObject(model)
                .preferredColorScheme((AppAppearance(rawValue: appearance) ?? .system).scheme)
                .onAppear { (AppAppearance(rawValue: appearance) ?? .system).apply() }
                .onChange(of: appearance) { _, value in (AppAppearance(rawValue: value) ?? .system).apply() }
        }
            .defaultSize(width: 1280, height: 850)
            .windowStyle(.hiddenTitleBar)
            .commands {
                CommandGroup(replacing: .newItem) { Button("新建对话", action: model.newConversation).keyboardShortcut("n", modifiers: .command) }
                CommandGroup(replacing: .appSettings) { Button("设置…") { model.connectionsPresented = true }.keyboardShortcut(",", modifiers: .command) }
                CommandGroup(after: .sidebar) {
                    Button(model.dualColumnMode ? "展开完整侧栏" : "切换双栏模式") { model.setDualColumnMode(!model.dualColumnMode) }.keyboardShortcut("s", modifiers: [.command, .option])
                }
                CommandMenu("对话") {
                    Button("搜索对话") { model.browse("all"); model.compactConversationList = false; model.focusSearch = true }.keyboardShortcut("f", modifiers: .command)
                    Button(model.compactConversationList ? "显示对话列表" : "收起对话列表") { model.compactConversationList.toggle() }.keyboardShortcut("\\", modifiers: .command)
                    Divider()
                    Button("刷新所有设备", action: model.refresh).keyboardShortcut("r", modifiers: .command)
                    Button("全部对话") { model.browse("all") }.keyboardShortcut("1", modifiers: .command)
                    Button("进行中") { model.browse("running") }.keyboardShortcut("2", modifiers: .command)
                    Divider()
                    Button(model.showingTerminal ? "关闭本机终端" : "本机终端") { model.showingTerminal.toggle() }.keyboardShortcut("`", modifiers: .control)
                }
            }
    }
}

@main @MainActor enum Entry {
    static func main() {
        if CommandLine.arguments.contains("--desktop-selftest") { DesktopChecks.run(); return }
        if CommandLine.arguments.contains("--shell-selftest") { ShellSelfTest.run(); return }
        if CommandLine.arguments.contains("--statistics-selftest") || CommandLine.arguments.contains("--statistics-probe") || CommandLine.arguments.contains("--statistics-pricing-probe") { TokenStatisticsProbe.run(); return }
        if CommandLine.arguments.contains("--management-probe") { ManagementProbe.run(); return }
        if CommandLine.arguments.contains("--dispatch-selftest") { DirectAIProbe.run(); return }
        if CommandLine.arguments.contains("--experience-probe") { ExperienceProbe.run(); return }
        if CommandLine.arguments.contains("--import-credentials-stdin") {
            do {
                guard let data = try JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile()) as? [String: Any] else { throw appError("Invalid migration data") }
                var imported: [String] = []
                for provider in ["kimi", "codex"] {
                    if let value = data[provider] as? [String: Any] {
                        if provider == "codex", let key = value["key"] as? [String: Any], let id = key["keyId"] as? String { _ = try DeviceKeys.get(id) }
                        try AccountStore.save(provider, value); imported.append(provider)
                    }
                }
                print(try jsonText(["imported": imported])); exit(0)
            } catch { fputs("Credential migration failed: \(error.localizedDescription)\n", stderr); exit(1) }
        }
        if CommandLine.arguments.contains("--mcp-check") || CommandLine.arguments.contains("--mcp-selftest") { MCPProbe.run(); return }
        if CommandLine.arguments.contains("--probe") { NativeProbe.run(); return }
        AgentConnectApp.main()
    }
}

@MainActor enum NativeProbe {
    static func run() {
        let host = ProtocolHost()
        var didInspect = false
        host.event = { kind, body in
            if kind == "fatal" { print("Protocol engine failed"); exit(1) }
            guard kind == "snapshot", let sessions = body["sessions"] as? [[String: Any]], let devices = body["devices"] as? [[String: Any]] else { return }
            let providers = Set(sessions.filter { $0["cached"] as? Bool == false }.compactMap { $0["provider"] as? String })
            if providers.contains("codex") && providers.contains("kimi") && !didInspect {
                didInspect = true
                print((try? jsonText(["nativeProtocol": true, "providers": providers.sorted(), "sessions": sessions.count, "devices": devices.count])) ?? "{}"); fflush(stdout)
                if let target = sessions.first(where: { ($0["preview"] as? String ?? "").contains("AGENT_CONNECT_MAC_UI_OK") }), let key = target["id"] as? String {
                    host.event = { kind, value in
                        if kind == "chat" { print((try? jsonText(["chatStatus": value["status"] as? String ?? "", "matches": value["key"] as? String == key])) ?? "{}"); fflush(stdout) }
                        if kind == "chat", value["key"] as? String == key, value["status"] as? String == "已连接", let chat = value["conversation"] as? [String: Any], let turns = chat["turns"] as? [[String: Any]], !turns.isEmpty {
                            print((try? jsonText(["nativeHistory": true, "turns": turns.count])) ?? "{}"); exit(0)
                        }
                    }
                    Task { @MainActor in _ = try? await host.call("select", ["key": key]) }
                } else { exit(0) }
            }
        }
        Task { @MainActor in do { _ = try await host.call("boot") } catch { print("Native boot failed: \(error.localizedDescription)"); exit(1) } }
        Timer.scheduledTimer(withTimeInterval: 75, repeats: false) { _ in print("Native probe timed out"); exit(1) }
        RunLoop.main.run()
    }
}
