import SwiftUI

struct ConnectionsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    private var tab: String { model.settingsTab }
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("设置").font(.title2.weight(.semibold)).padding(.bottom, 18)
                navigation("设备", "desktopcomputer", "devices")
                navigation("外观", "circle.lefthalf.filled", "appearance")
                navigation("额度", "chart.pie", "quota")
                navigation("AI 模型", "sparkles", "models")
                navigation("AI 接入", "point.3.connected.trianglepath.dotted", "ai")
                navigation("关于", "info.circle", "about")
                Spacer()
                Text("Agent Connect").font(.caption).foregroundStyle(.secondary)
            }.padding(20).frame(width: 160).background(.bar)
            Divider()
            VStack(spacing: 0) {
                HStack { Text(tab == "devices" ? "设备" : tab == "appearance" ? "外观" : tab == "quota" ? "额度" : tab == "models" ? "AI 模型" : tab == "ai" ? "AI 接入" : "关于").font(.headline); Spacer(); Button("完成") { dismiss() }.keyboardShortcut(.cancelAction) }.padding(20)
                Divider()
                if tab == "devices" { DevicesSettingsView().environmentObject(model) }
                else if tab == "appearance" { AppearanceSettingsView() }
                else if tab == "quota" { QuotaSettingsView().environmentObject(model) }
                else if tab == "models" { AIModelsSettingsView(store: model.directAI).environmentObject(model) }
                else if tab == "ai" { aiPanel }
                else { aboutPanel }
            }.frame(maxWidth: .infinity)
        }.frame(width: 880, height: 700).task { model.action("settings") }
    }
    private func navigation(_ name: String, _ icon: String, _ key: String) -> some View {
        Button { model.settingsTab = key } label: { Label(name, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading).padding(10).background(tab == key ? Color.agentAccent.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 8)) }.buttonStyle(.plain)
    }
    private var aiPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 34)).foregroundStyle(Color.agentAccent)
                Text("让 Agent 调用你的 Agent").font(.title2.weight(.semibold))
                Text("把 Agent Connect 加到支持 MCP 的客户端。它可以查看已接入设备、读取对话，并把新任务交给指定设备执行。").foregroundStyle(.secondary)
                Toggle("允许读取设备与对话", isOn: Binding(get: { model.aiEnabled }, set: { model.saveAI(enabled: $0, tasks: model.aiTasks) }))
                Toggle("允许下发新任务", isOn: Binding(get: { model.aiTasks }, set: { model.saveAI(enabled: model.aiEnabled, tasks: $0) })).disabled(!model.aiEnabled)
                Divider()
                LabeledContent("MCP 地址", value: model.aiAccess["endpoint"] as? String ?? "http://127.0.0.1:47821/mcp").textSelection(.enabled)
                Button("复制 MCP 配置") { model.action("copyAIConfig") }.buttonStyle(.borderedProminent).disabled(!model.aiEnabled)
                Text("配置包含访问密钥，仅粘贴到你信任的本机 Agent。密钥保存在 macOS 钥匙串；服务仅监听本机，退出应用后停止。").font(.caption).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 10) {
                    Label("读取设备与描述", systemImage: "desktopcomputer")
                    Label("搜索和读取已连接的对话", systemImage: "text.bubble")
                    Label("新建任务、查询进度与结果", systemImage: "arrow.up.forward.app")
                }.font(.callout).padding(18).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
                Text("任务执行中的工具审批仍由你确认。请求需提供 requestKey，同一次应用运行期间重复提交不会重复创建任务。").font(.caption).foregroundStyle(.secondary)
                if let error = model.aiAccess["error"] as? String, !error.isEmpty { Text(error).foregroundStyle(.orange) }
                if let error = model.error { Text(error).foregroundStyle(.orange).font(.caption) }
            }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private var aboutPanel: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 46)).foregroundStyle(Color.agentAccent)
            Text("Agent Connect").font(.largeTitle.weight(.semibold))
            Text("版本 0.4.0 · macOS 原生客户端").foregroundStyle(.secondary)
            Text("在一个工作台里管理本机与远程 Agent。按设备汇集对话，保留最近使用的连接，沿用各 Agent 的工具、技能与审批流程。")
            Divider()
            Text("连接与数据").font(.headline)
            Text("账号和 AI 模型凭据存储于钥匙串。远程会话列表和设备描述保存在本机，最近三天打开或连接的对话缓存在本机 SQLite；AI 调度对话单独保存在本机。远程 Codex 主机需要逐台配对。").font(.callout).foregroundStyle(.secondary)
            Text("品牌图标来自各产品的官方应用、官网或官方代码仓库，用于标识对应 Agent。Agent Connect 是独立客户端。").font(.caption).foregroundStyle(.secondary)
            HStack { Link("ACP", destination: URL(string: "https://agentclientprotocol.com")!); Link("Codex", destination: URL(string: "https://github.com/openai/codex")!); Link("MCP", destination: URL(string: "https://modelcontextprotocol.io")!) }
            Spacer()
        }.padding(32).frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct DeviceDescriptionEditor: View {
    @EnvironmentObject var model: AppModel
    let device: RemoteDevice
    @State private var value = ""
    @State private var group = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { HStack(spacing: 8) {
            TextField("设备描述，例如：工作 Mac · 后端项目", text: $value).textFieldStyle(.roundedBorder).font(.caption).accessibilityLabel("设备描述：" + device.name)
            if value != model.descriptionFor(device.id) { Button("保存") { model.saveDescription(device.id, value) }.controlSize(.small) }
        }
            if device.remoteId != "localhost" { HStack { TextField("归属设备名称（同一台设备填写相同名称）", text: $group).textFieldStyle(.roundedBorder).font(.caption); if group != model.groupName(device) { Button("合并归类") { model.saveHostGroup(device.id, name: group) }.controlSize(.small) } } }
        }.onAppear { value = model.descriptionFor(device.id); group = model.groupName(device) }
    }
}
struct LocalAgentRow: View {
    @EnvironmentObject var model: AppModel
    let agent: LocalAgent
    @State private var path = ""
    @State private var advanced = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                AgentMark(provider: agent.id, size: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.agentName(agent.id)).font(.headline)
                    Text(agent.installed ? agent.enabled ? "已启用 · 本机" : "已发现本机安装" : "未找到可执行文件").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("启用 " + model.agentName(agent.id), isOn: Binding(get: { agent.enabled }, set: { model.saveLocal(agent.id, enabled: $0, path: path) })).labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(!agent.installed)
            }
            ForEach(model.devices.filter { $0.provider == agent.id }) { device in
                if let error = device.error { Text(error).font(.caption).foregroundStyle(.orange) }
                DeviceDescriptionEditor(device: device).environmentObject(model)
            }
            if agent.id == "openclaw" { Text("使用 OpenClaw 配置中的 Gateway；请先启动本机 Gateway。").font(.caption).foregroundStyle(.secondary) }
            DisclosureGroup("可执行文件", isExpanded: $advanced) {
                HStack { TextField("自动发现，或填写绝对路径", text: $path).textFieldStyle(.roundedBorder); Button("保存") { model.saveLocal(agent.id, enabled: agent.enabled, path: path) } }.padding(.top, 8)
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(16).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.06)) }.onAppear { path = agent.path }
    }
}
