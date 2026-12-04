import SwiftUI

struct ConnectionsView: View {
    @Environment(AppModel.self) var model
    @Environment(\.dismiss) private var dismiss
    private var tab: String { model.settingsTab }
    /// Settings panes: key, title, symbol, tile colour and the one-line description shown under the title.
    private static let panes: [(key: String, title: String, symbol: String, tint: Color, detail: String)] = [
        ("devices", "设备", "desktopcomputer", .blue, "接入 Codex、Kimi、DSH 与本机 Agent，管理手机访问"),
        ("appearance", "外观", "circle.lefthalf.filled", .indigo, "主题与布局，选择会自动保存"),
        ("quota", "额度", "gauge.with.dots.needle.67percent", .orange, "各设备账号的用量窗口与余额"),
        ("models", "AI 模型", "sparkles", .purple, "接入自己的 OpenAI 兼容模型，直接对话或调度设备"),
        ("ai", "AI 接入", "point.3.connected.trianglepath.dotted", .teal, "通过 MCP 让其他 Agent 读取对话、下发任务"),
        ("about", "关于", "info.circle", .gray, "版本、数据存放位置与说明")
    ]
    private var current: (key: String, title: String, symbol: String, tint: Color, detail: String) { Self.panes.first { $0.key == tab } ?? Self.panes[Self.panes.count - 1] }
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("设置").font(.system(size: 18, weight: .semibold)).padding(.horizontal, 10).padding(.top, 22).padding(.bottom, 14)
                ForEach(Self.panes, id: \.key) { pane in navigation(pane.title, pane.symbol, pane.key, pane.tint) }
                Spacer()
                HStack(spacing: 8) {
                    AgentMark(provider: "assistant", size: 18)
                    VStack(alignment: .leading, spacing: 1) { Text("Agent Connect").font(.system(size: 11, weight: .medium)); Text("版本 0.4.0").font(.system(size: 10)).foregroundStyle(.tertiary) }
                }.padding(.horizontal, 10).padding(.bottom, 16)
            }.padding(.horizontal, 10).frame(width: 196).background(Color.workspaceSidebar)
            Rectangle().fill(DS.hairline).frame(width: 1)
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: current.symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                        .frame(width: 32, height: 32).background(current.tint.gradient, in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(current.title).font(.system(size: 16, weight: .semibold))
                        Text(current.detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    HeaderIconButton(symbol: "xmark", title: "关闭设置") { dismiss() }.keyboardShortcut(.cancelAction)
                }.padding(.horizontal, 24).frame(height: 68)
                Rectangle().fill(DS.hairline).frame(height: 1)
                Group {
                    if tab == "devices" { DevicesSettingsView().environment(model) }
                    else if tab == "appearance" { AppearanceSettingsView() }
                    else if tab == "quota" { QuotaSettingsView().environment(model) }
                    else if tab == "models" { AIModelsSettingsView(store: model.directAI).environment(model) }
                    else if tab == "ai" { aiPanel }
                    else { aboutPanel }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.workspaceSidebar.opacity(0.55))
            }.frame(maxWidth: .infinity).background(Color.workspaceCanvas)
        }.frame(width: 900, height: 700).task { model.action("settings") }
    }
    private func navigation(_ name: String, _ icon: String, _ key: String, _ tint: Color) -> some View {
        SettingsNavRow(title: name, symbol: icon, tint: tint, selected: tab == key) { model.settingsTab = key }
    }
    private var aiPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 18)).foregroundStyle(Color.teal)
                            .frame(width: 40, height: 40).background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("让 Agent 调用你的 Agent").font(.system(size: 14, weight: .semibold))
                            Text("把 Agent Connect 加到支持 MCP 的客户端，读取设备与对话，并把任务交给指定设备。").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        ToneBadge(text: model.aiEnabled ? (model.aiTasks ? "读取与下发" : "仅读取") : "未开启", tone: model.aiEnabled ? .ok : .idle)
                    }
                    Divider().opacity(0.6)
                    SettingsToggleRow(title: "允许读取设备与对话", detail: "列出已接入设备、搜索并读取已连接的对话。", isOn: Binding(get: { model.aiEnabled }, set: { model.saveAI(enabled: $0, tasks: model.aiTasks) }))
                    SettingsToggleRow(title: "允许下发新任务", detail: "新建任务、查询进度与结果。工具审批仍由你确认。", isOn: Binding(get: { model.aiTasks }, set: { model.saveAI(enabled: model.aiEnabled, tasks: $0) })).disabled(!model.aiEnabled).opacity(model.aiEnabled ? 1 : 0.5)
                }.settingsCard()
                VStack(alignment: .leading, spacing: 10) {
                    SettingsToggleRow(title: "对话内调度（所有 Agent）", detail: "每个对话的 Agent 都能请求查看设备、读取其他对话，或把任务派给别的 Agent。查询自动执行，派任务前会在对话里请你确认。远程 Agent 同样可用。", isOn: Binding(get: { model.preferences["textDispatch"] as? Bool ?? true }, set: { model.action("saveSettings", ["textDispatch": $0]) }))
                }.settingsCard()
                VStack(alignment: .leading, spacing: 12) {
                    Text("连接信息").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Image(systemName: "link").font(.system(size: 12)).foregroundStyle(.secondary)
                        Text(model.aiAccess["endpoint"] as? String ?? "http://127.0.0.1:47821/mcp").font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        Button { model.action("copyAIConfig") } label: { Label("复制 MCP 配置", systemImage: "doc.on.doc") }.buttonStyle(.borderedProminent).controlSize(.small).disabled(!model.aiEnabled)
                    }.padding(12).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
                    Label("配置包含访问密钥，只粘贴到你信任的本机 Agent。密钥保存在 macOS 钥匙串，服务只监听本机，退出应用后停止。", systemImage: "lock.shield").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Label("请求需带 requestKey，同一次运行期间重复提交不会重复创建任务。", systemImage: "arrow.triangle.2.circlepath").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }.settingsCard()
                if let error = model.aiAccess["error"] as? String, !error.isEmpty { Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange) }
                if let error = model.error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption) }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private var aboutPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16).fill(LinearGradient(colors: [Color.agentAccent, Color.agentAccent.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 26)).foregroundStyle(.white)
                    }.frame(width: 64, height: 64).shadow(color: Color.agentAccent.opacity(0.3), radius: 10, y: 4)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Agent Connect").font(.system(size: 20, weight: .semibold))
                        Text("版本 0.4.0 · macOS 原生客户端").font(.system(size: 12)).foregroundStyle(.secondary)
                        Text("在一个工作台里管理本机与远程 Agent，按设备汇集对话，沿用各 Agent 自己的工具、技能与审批流程。").font(.system(size: 12.5)).padding(.top, 4)
                    }
                }.settingsCard(padding: 20)
                VStack(alignment: .leading, spacing: 12) {
                    Text("连接与数据").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    aboutRow("key.fill", "账号和 AI 模型凭据", "保存在 macOS 钥匙串")
                    aboutRow("internaldrive", "会话列表与设备描述", "保存在本机；最近三天打开过的对话缓存在本机 SQLite")
                    aboutRow("sparkles", "AI 调度对话", "单独保存在本机")
                    aboutRow("lock.desktopcomputer", "远程 Codex 主机", "需要逐台配对")
                }.settingsCard()
                VStack(alignment: .leading, spacing: 10) {
                    Text("品牌图标来自各产品的官方应用、官网或官方代码仓库，只用来标识对应的 Agent。Agent Connect 是独立客户端。").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    HStack(spacing: 14) { Link("Codex", destination: URL(string: "https://github.com/openai/codex")!); Link("MCP", destination: URL(string: "https://modelcontextprotocol.io")!) }.font(.system(size: 12, weight: .medium))
                }.settingsCard()
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func aboutRow(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(Color.agentAccent).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.system(size: 12.5, weight: .medium)); Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary) }
        }
    }
}

/// Settings sidebar entry: coloured icon tile, title, soft selection.
struct SettingsNavRow: View {
    let title: String
    let symbol: String
    let tint: Color
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 24, height: 24).background(tint.gradient, in: RoundedRectangle(cornerRadius: 7))
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular)).foregroundStyle(.primary)
                Spacer(minLength: 0)
            }.padding(.horizontal, 8).frame(height: 36)
                .background(selected ? Color.primary.opacity(0.07) : hovering ? Color.primary.opacity(0.035) : .clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).onHover { hovering = $0 }.accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Switch row with a title and one line of explanation.
struct SettingsToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.system(size: 13, weight: .medium)); Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary) }
            Spacer(minLength: 12)
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}
/// Device description and host group: shown as one quiet line, expanded into fields on 编辑.
struct DeviceDescriptionEditor: View {
    @Environment(AppModel.self) var model
    let device: RemoteDevice
    @State private var value = ""
    @State private var group = ""
    @State private var editing = false
    private var remote: Bool { device.remoteId != "localhost" }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if editing {
                TextField("设备描述，例如：工作 Mac · 后端项目", text: $value).textFieldStyle(.roundedBorder).font(.caption).accessibilityLabel("设备描述：" + device.name)
                if remote { TextField("归属设备名称（同一台设备填写相同名称）", text: $group).textFieldStyle(.roundedBorder).font(.caption) }
                HStack(spacing: 8) {
                    Spacer()
                    Button("取消") { value = model.descriptionFor(device.id); group = model.groupName(device); editing = false }.controlSize(.small)
                    Button("保存") {
                        if value != model.descriptionFor(device.id) { model.saveDescription(device.id, value) }
                        if remote && group != model.groupName(device) { model.saveHostGroup(device.id, name: group) }
                        editing = false
                    }.controlSize(.small).buttonStyle(.borderedProminent)
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "text.alignleft").font(.system(size: 10)).foregroundStyle(.tertiary)
                    Text(value.isEmpty ? "添加描述，帮助 Agent 选择执行设备" : value).font(.system(size: 11.5)).foregroundStyle(value.isEmpty ? .tertiary : .secondary).lineLimit(1)
                    if remote && !group.isEmpty && group != device.name { Text("· 归属 " + group).font(.system(size: 11.5)).foregroundStyle(.tertiary).lineLimit(1) }
                    Spacer(minLength: 6)
                    Button("编辑") { editing = true }.buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.agentAccent).accessibilityLabel("编辑设备描述：" + device.name)
                }
            }
        }.onAppear { value = model.descriptionFor(device.id); group = model.groupName(device) }
    }
}
struct LocalAgentRow: View {
    @Environment(AppModel.self) var model
    let agent: LocalAgent
    @State private var path = ""
    @State private var advanced = false
    @State private var fullAccess = true
    @State private var args = ""
    @State private var environment = ""
    @State private var launchError: String?
    @State private var saving = false
    private var dirty: Bool { path != agent.path || fullAccess != agent.fullAccess || args != agent.argsText || environment != agent.environmentText }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                AgentMark(provider: agent.id, size: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.agentName(agent.id)).font(.headline)
                    Text(agent.installed ? "本机安装 · 复用本机登录和配置" : "没有找到可执行文件，可在下方填写路径").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                ToneBadge(text: agent.installed ? agent.enabled ? "已启用" : "未启用" : "未安装", tone: agent.installed ? agent.enabled ? .ok : .idle : .warn)
                Toggle("启用 " + model.agentName(agent.id), isOn: Binding(get: { agent.enabled }, set: { model.saveLocal(agent.id, enabled: $0, path: path) })).labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(!agent.installed)
            }
            ForEach(model.devices.filter { $0.provider == agent.id }) { device in
                if let error = device.error { Text(error).font(.caption).foregroundStyle(.orange) }
                DeviceDescriptionEditor(device: device).environment(model)
            }
            if agent.id == "qoder" {
                // `qodercli login` prints a device-authorization link and waits for the browser.
                if let login = model.loginPrompt, login.provider == "qoder" {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("在浏览器里完成 Qoder 授权，完成后自动同步").font(.caption)
                        HStack {
                            Button("打开授权页面") { if let url = URL(string: login.url) { NSWorkspace.shared.open(url) } }.buttonStyle(.borderedProminent).controlSize(.small)
                            Button("取消") { model.action("cancelLogin"); model.loginPrompt = nil }.controlSize(.small)
                        }
                    }
                } else {
                    HStack { Spacer(); Button("登录 Qoder 本机…") { model.accountBusy = "qoder"; model.action("login", ["provider": "qoder"]) }.controlSize(.small).disabled(!agent.installed) }
                }
            }
            Rectangle().fill(DS.hairline).frame(height: 0.5)
            // Full access is the only switch here; everything else lives in the launch panel below.
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: fullAccess ? "lock.open" : "lock").font(.system(size: 13, weight: .medium))
                    .foregroundStyle(fullAccess ? Color.orange : DS.textMuted).frame(width: 28, height: 28)
                    .background((fullAccess ? Color.orange : Color.primary).opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text("完全访问").font(.system(size: 13, weight: .medium))
                    Text(fullAccess ? "不弹审批、不进沙箱，Agent 可直接改文件、执行命令" : "按 Agent 自己的规则逐项请你确认").font(.system(size: 11.5)).foregroundStyle(DS.textMuted)
                }
                Spacer(minLength: 8)
                if fullAccess != agent.fullAccess, !advanced { Button(saving ? "保存中…" : "保存", action: save).controlSize(.small).disabled(saving) }
                Toggle("完全访问", isOn: $fullAccess).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            launchPanel
            if let launchError, !advanced { Label(launchError, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11.5)).foregroundStyle(.orange) }
        }.settingsCard(padding: 16).onAppear(perform: load).onChange(of: agent.fullAccess) { _, _ in load() }.onChange(of: agent.extraArgs) { _, _ in load() }.onChange(of: agent.environment) { _, _ in load() }
    }
    private func load() { path = agent.path; fullAccess = agent.fullAccess; args = agent.argsText; environment = agent.environmentText }
    private var customised: Bool { !agent.extraArgs.isEmpty || !agent.environment.isEmpty }
    /// Collapsed: one line with the command summary. Expanded: labelled fields and the exact command.
    private var launchPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.16)) { advanced.toggle() } } label: {
                HStack(spacing: 12) {
                    Image(systemName: "terminal").font(.system(size: 13, weight: .medium)).foregroundStyle(DS.textMuted)
                        .frame(width: 28, height: 28).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("启动方式").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.primary.opacity(0.88))
                        Text(customised ? "已自定义 · \(agent.extraArgs.count) 个参数 · \(agent.environment.count) 个环境变量" : "默认参数").font(.system(size: 11.5)).foregroundStyle(DS.textMuted)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(DS.textFaint).rotationEffect(.degrees(advanced ? 90 : 0))
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("启动方式").accessibilityValue(advanced ? "已展开" : "已收起")
            if advanced {
                VStack(alignment: .leading, spacing: 14) {
                    field("可执行文件", hint: "留空则自动查找") { TextField("自动发现", text: $path).textFieldStyle(.plain).font(.system(size: 12.5, design: .monospaced)) }
                    field("附加参数", hint: "像在终端里一样书写，支持引号") { TextField("例如 --model sonnet --add-dir ~/notes", text: $args).textFieldStyle(.plain).font(.system(size: 12.5, design: .monospaced)) }
                    field("环境变量", hint: "每行一个 KEY=VALUE") {
                        TextEditor(text: $environment).font(.system(size: 12.5, design: .monospaced)).scrollContentBackground(.hidden).frame(height: 56)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("实际启动命令").font(.system(size: 11.5, weight: .medium)).foregroundStyle(DS.textMuted)
                        Text(agent.preview(args: args)).font(.system(size: 11.5, design: .monospaced)).lineSpacing(2).textSelection(.enabled).foregroundStyle(Color.primary.opacity(0.75))
                            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(DS.codeSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.hairline, lineWidth: 0.5))
                        Text("会话、续聊、输出格式和调度相关的参数由 App 管理，写在这里会被拒绝。").font(.system(size: 11)).foregroundStyle(DS.textFaint)
                    }
                    if let launchError {
                        Label(launchError, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                    HStack(spacing: 8) {
                        Button("恢复默认") { path = ""; fullAccess = true; args = ""; environment = ""; launchError = nil }.buttonStyle(.borderless).foregroundStyle(DS.textMuted)
                        Spacer()
                        if dirty { Text("保存后重新连接这个 Agent").font(.system(size: 11)).foregroundStyle(DS.textFaint) }
                        Button(saving ? "正在保存…" : "保存", action: save).buttonStyle(.borderedProminent).disabled(!dirty || saving)
                    }.controlSize(.small)
                }.padding(.top, 14).padding(.leading, 40).transition(.opacity)
            }
        }
    }
    private func field<Content: View>(_ title: String, hint: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) { Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(DS.textMuted); Text(hint).font(.system(size: 11)).foregroundStyle(DS.textFaint) }
            content().padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.hairline, lineWidth: 0.5))
        }
    }
    private func save() {
        saving = true; launchError = nil
        Task { launchError = await model.saveLocalLaunch(agent, path: path, fullAccess: fullAccess, args: args, environment: environment); saving = false }
    }
}
