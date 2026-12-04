import SwiftUI
import AppKit

struct NewConversationView: View {
    @Environment(AppModel.self) var model
    @State private var height: CGFloat = 76
    @State private var focused = false
    @State private var showProjects = false
    @State private var showAllAgents = true
    private struct RecentProject: Identifiable {
        let path: String; let deviceID: String; var count: Int; var date: Date
        var id: String { deviceID + "\n" + path }
    }
    private var device: RemoteDevice? { model.devices.first { $0.id == model.newTarget } }
    private var profile: DirectAIProfile? { model.directAI.profiles.first { "ai:" + $0.id == model.newTarget } }
    private var isAI: Bool { model.newTarget.hasPrefix("ai:") || model.newTarget == "assistant" }
    private var canSend: Bool {
        !model.creatingConversation && !model.newDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (showAllAgents ? model.onlineDevices.contains { $0.id == model.newTarget } && model.newProject.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/") : isAI ? profile != nil : model.onlineDevices.contains { $0.id == model.newTarget } && model.newProject.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/"))
    }
    /// A greeting by the time of day, like the desktop Agents' start pages.
    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        return hour < 5 ? "夜深了，还在忙？" : hour < 11 ? "早上好" : hour < 14 ? "中午好" : hour < 18 ? "下午好" : "晚上好"
    }
    private var subtitle: String {
        if showAllAgents { return "全部 Agent 的项目与最近对话，选择项目后开始" }
        if isAI { return "AI 会拆解任务，并调度已连接的设备执行" }
        guard let device else { return "选择一个 Agent，描述任务即可开始" }
        return (device.remoteId == "localhost" ? "在这台 Mac 上" : "在 " + Self.hostLabel(device) + " 上") + "由 " + model.agentName(device.provider) + " 执行"
    }
    /// Projects across all Agents by default; choosing an Agent narrows both lists.
    private var recentProjects: [RecentProject] {
        var rows: [String: RecentProject] = [:], deviceIDs = Set(model.devices.map(\.id))
        for item in model.conversations where item.cwd.hasPrefix("/") && deviceIDs.contains(item.deviceId) && (showAllAgents || isAI || item.deviceId == model.newTarget) {
            let key = item.deviceId + "\n" + item.cwd
            if var row = rows[key] { row.count += 1; row.date = max(row.date, item.date); rows[key] = row }
            else { rows[key] = RecentProject(path: item.cwd, deviceID: item.deviceId, count: 1, date: item.date) }
        }
        return rows.values.sorted { $0.date > $1.date }
    }
    private var recentConversations: [AgentConversation] {
        model.conversations.filter { showAllAgents || isAI || $0.deviceId == model.newTarget }
    }
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero.padding(.bottom, 26)
                    composerCard
                    footnote.padding(.top, 10).padding(.horizontal, 6)
                    if !recentProjects.isEmpty && (showAllAgents || !isAI) { projectsSection.padding(.top, 34) }
                    if !recentConversations.isEmpty { conversationsSection.padding(.top, 30) }
                }.frame(maxWidth: 720).padding(.horizontal, 40)
                    .padding(.top, max(56, geometry.size.height * 0.22 - 40)).padding(.bottom, 60)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .top)
            }.scrollIndicators(.hidden)
        }.background(Color.workspaceCanvas)
            .onAppear { showAllAgents = true; seedTarget() }
            .onChange(of: model.newTarget) { _, target in model.newModel = ""; model.newEffort = ""; model.newDispatch = false; if model.devices.contains(where: { $0.id == target }) { model.loadDeviceOptions(target) } }
            .onChange(of: model.onlineDevices.map(\.id)) { _, _ in seedTarget() }
    }
    private var hero: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Color.agentAccent.opacity(0.08)).frame(width: 64, height: 64)
                Circle().strokeBorder(Color.agentAccent.opacity(0.14), lineWidth: 1).frame(width: 64, height: 64)
                if let device, !showAllAgents { AgentMark(provider: device.provider, size: 34) } else { Image(systemName: "sparkles").font(.system(size: 24, weight: .medium)).foregroundStyle(Color.agentAccent) }
            }
            VStack(spacing: 6) {
                Text(greeting + "，想让 Agent 做什么？").font(.system(size: 24, weight: .semibold)).foregroundStyle(Color.primary.opacity(0.9))
                HStack(spacing: 6) {
                    if let device, !showAllAgents { Circle().fill(device.online ? Color.green : Color.secondary).frame(width: 6, height: 6) }
                    Text(subtitle)
                }.font(.system(size: 13)).foregroundStyle(DS.textMuted)
            }
        }.frame(maxWidth: .infinity)
    }
    private var composerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            @Bindable var model = model
            ZStack(alignment: .topLeading) {
                if model.newDraft.isEmpty { Text("描述任务，或问一个问题…").font(.system(size: 15)).foregroundStyle(DS.textFaint).padding(.leading, 5).padding(.top, 6).allowsHitTesting(false) }
                NativeMessageEditor(text: $model.newDraft, height: $height, focused: $focused, onSend: submit).frame(height: max(84, height)).accessibilityLabel("新对话消息")
            }.padding(.horizontal, 6)
            HStack(spacing: 6) {
                agentPicker
                projectButton
                if !showAllAgents && !isAI { modelPicker }
                Spacer(minLength: 4)
                if model.creatingConversation { ProgressView().controlSize(.small) }
                Button(action: submit) {
                    Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold)).foregroundStyle(canSend ? Color.white : Color.secondary.opacity(0.5))
                        .frame(width: 34, height: 34).background(canSend ? Color.agentAccent : Color.primary.opacity(0.06), in: Circle())
                }.buttonStyle(.plain).disabled(!canSend).help("发送并开始对话 ⌘↩").accessibilityLabel("发送并开始对话")
            }
        }.padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 10)
            .background(DS.composer, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(focused ? Color.primary.opacity(0.25) : Color.primary.opacity(0.13), lineWidth: 0.5))
            .shadow(color: .black.opacity(focused ? 0.09 : 0.06), radius: 12, y: 6)
            .disabled(model.creatingConversation)
            .animation(.easeOut(duration: 0.15), value: focused)
    }
    private var projectButton: some View {
        Button { showProjects.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: model.newProject.isEmpty ? "folder.badge.plus" : "folder").font(.system(size: 11.5))
                Text(model.newProject.isEmpty ? (!showAllAgents && isAI ? "项目（可选）" : "选择项目") : URL(fileURLWithPath: model.newProject).lastPathComponent).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary)
            }.font(.system(size: 12.5)).padding(.horizontal, 10).frame(height: 30)
                .foregroundStyle((showAllAgents || !isAI) && model.newProject.isEmpty ? Color.orange : Color.primary.opacity(0.75))
                .background((showAllAgents || !isAI) && model.newProject.isEmpty ? Color.orange.opacity(0.08) : Color.primary.opacity(0.045), in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(.plain).help(model.newProject.isEmpty ? "选择执行任务的项目" : model.newProject)
            .popover(isPresented: $showProjects, arrowEdge: .bottom) { ProjectChooser(device: showAllAgents ? nil : device, showAllAgents: $showAllAgents, isPresented: $showProjects).environment(model) }
    }
    private var footnote: some View {
        HStack(alignment: .center, spacing: 8) {
            @Bindable var model = model
            if showAllAgents {
                if model.newProject.isEmpty { Label("先选一个项目，Agent 会在该目录下工作", systemImage: "info.circle").foregroundStyle(DS.textFaint) }
            } else if !isAI, model.deviceFeatures[model.newTarget]?.dispatch == true {
                Toggle("作为主 Agent 接入调度 MCP", isOn: $model.newDispatch).toggleStyle(.checkbox)
            } else if isAI, profile == nil {
                Button("配置 AI 模型") { configureAI() }.buttonStyle(.plain).foregroundStyle(Color.agentAccent)
            } else if !isAI, model.newProject.isEmpty {
                Label("先选一个项目，Agent 会在该目录下工作", systemImage: "info.circle").foregroundStyle(DS.textFaint)
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) { KeyCap("⌘"); KeyCap("↩"); Text("发送") ; Text("·").padding(.horizontal, 2); KeyCap("↩"); Text("换行") }.fixedSize()
        }.font(.system(size: 11.5)).foregroundStyle(DS.textFaint)
    }
    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("最近项目", detail: "点击即选中")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 360), spacing: 10)], spacing: 10) {
                ForEach(recentProjects) { project in
                    let selected = model.newProject == project.path && model.newProjectDeviceID == project.deviceID
                    let agent = model.devices.first { $0.id == project.deviceID }.map { model.agentName($0.provider) } ?? model.deviceName(project.deviceID)
                    Button { showAllAgents = false; model.newTarget = project.deviceID; model.newProject = project.path; model.newProjectDeviceID = project.deviceID } label: {
                        HStack(spacing: 10) {
                            Image(systemName: selected ? "folder.fill" : "folder").font(.system(size: 15)).foregroundStyle(selected ? Color.agentAccent : DS.textMuted)
                                .frame(width: 32, height: 32).background((selected ? Color.agentAccent : Color.primary).opacity(selected ? 0.1 : 0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(URL(fileURLWithPath: project.path).lastPathComponent).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.primary.opacity(0.88)).lineLimit(1)
                                Text(agent + " · \(project.count) 个对话 · " + ChatFormatting.relativeTime(project.date)).font(.system(size: 11.5)).foregroundStyle(DS.textFaint).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if selected { Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(Color.agentAccent) }
                        }.padding(.horizontal, 10).padding(.vertical, 9)
                            .background(DS.composer, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? Color.agentAccent.opacity(0.45) : DS.hairline, lineWidth: selected ? 1 : 0.5))
                            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }.buttonStyle(HoverLift()).help(project.path)
                }
            }
        }
    }
    private var conversationsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("继续最近的对话", detail: nil)
            LazyVStack(spacing: 0) {
                ForEach(recentConversations) { item in
                    Button { model.select(item.id) } label: {
                        HStack(spacing: 10) {
                            AgentMark(provider: item.provider, size: 16)
                            Text(item.title.isEmpty ? "新对话" : item.title).font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.85)).lineLimit(1)
                            Text(item.project).font(.system(size: 12)).foregroundStyle(DS.textFaint).lineLimit(1)
                            Spacer(minLength: 8)
                            if item.isRunning { RunningRing() } else { Text(ChatFormatting.relativeTime(item.date)).font(.system(size: 11.5)).foregroundStyle(DS.textFaint) }
                            Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(DS.textFaint)
                        }.padding(.horizontal, 12).frame(height: 40).contentShape(Rectangle())
                    }.buttonStyle(QuietButtonStyle())
                }
            }.padding(4).background(Color.primary.opacity(0.022), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
    private func sectionTitle(_ title: String, detail: String?) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(DS.textMuted)
            if let detail { Text(detail).font(.system(size: 11.5)).foregroundStyle(Color.primary.opacity(0.3)) }
            Spacer()
        }.padding(.horizontal, 4)
    }
    private var newModels: [AgentOption] { model.deviceFeatures[model.newTarget]?.models ?? [] }
    private var newDefaults: DeviceDefaults? { model.deviceFeatures[model.newTarget]?.defaults }
    /// The host default model when nothing is picked, so the label is a real model, not "default".
    private var effectiveNewModel: String { model.newModel.isEmpty ? newDefaults?.model ?? "" : model.newModel }
    private var newModelOption: AgentOption? { newModels.first { $0.id == effectiveNewModel } }
    private var effectiveNewEffort: String {
        if !model.newEffort.isEmpty { return model.newEffort }
        if model.newModel.isEmpty || model.newModel == newDefaults?.model, let effort = newDefaults?.effort, newModelOption?.efforts?.contains(effort) == true { return effort }
        return newModelOption?.defaultEffort ?? ""
    }
    /// Grouped by provider like the chat composer, with the chosen model's reasoning levels below.
    private var modelPicker: some View {
        Menu {
            ModelMenuSections(models: newModels, selection: Binding(get: { effectiveNewModel }, set: { model.newModel = $0 == newDefaults?.model ? "" : $0 }), current: newDefaults?.model ?? "")
            if let efforts = newModelOption?.efforts, !efforts.isEmpty {
                Section("推理强度") {
                    ForEach(efforts, id: \.self) { effort in
                        MenuCheck(effortLabel(effort), on: effectiveNewEffort == effort) { model.newEffort = effort }
                    }
                }
            }
            Divider()
            if model.featureLoading.contains(model.newTarget) { Text("正在读取模型…") }
            else if newModels.isEmpty { Text("Agent 尚未提供模型列表") }
            Button("刷新模型列表") { model.loadDeviceOptions(model.newTarget, force: true) }.disabled(model.featureLoading.contains(model.newTarget))
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "cpu").font(.system(size: 11))
                Text(newModelOption?.name ?? (effectiveNewModel.isEmpty ? "选择模型" : effectiveNewModel)).lineLimit(1).truncationMode(.middle)
                if !effectiveNewEffort.isEmpty { Text("·").foregroundStyle(.tertiary); Text(effortLabel(effectiveNewEffort)).foregroundStyle(Color.agentAccent) }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary)
            }.font(.system(size: 12.5)).foregroundStyle(Color.primary.opacity(0.75)).padding(.horizontal, 10).frame(height: 30).frame(maxWidth: 260)
                .background(Color.primary.opacity(0.045), in: Capsule()).contentShape(Capsule())
        }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("新对话模型")
            .onChange(of: model.newModel) { _, _ in if !(newModelOption?.efforts ?? []).contains(model.newEffort) { model.newEffort = "" } }
            .onAppear { if !model.newTarget.isEmpty, model.devices.contains(where: { $0.id == model.newTarget }) { model.loadDeviceOptions(model.newTarget) } }
    }
    private var agentPicker: some View {
        Menu {
            Section {
                Button { showAllAgents = true; model.newTarget = ""; model.newProject = ""; model.newProjectDeviceID = "" } label: { Label("全部 Agent", systemImage: "square.grid.2x2") }
            }
            Section("AI 调度") {
                ForEach(model.directAI.profiles) { profile in Button { showAllAgents = false; model.newTarget = "ai:" + profile.id; model.newProject = ""; model.newProjectDeviceID = "" } label: { Label(profile.name + " · " + profile.model, systemImage: "sparkles") } }
                if model.directAI.profiles.isEmpty { Button("使用自己的 AI…") { showAllAgents = false; model.newTarget = "assistant"; model.newProject = ""; model.newProjectDeviceID = ""; configureAI() } }
                else { Button("管理 AI 模型…", action: configureAI) }
            }
            ForEach(model.brandIDs.filter { $0 != "assistant" }, id: \.self) { brand in
                Section(model.agentName(brand)) {
                    ForEach(model.connectedDevices.filter { AppModel.brand($0.provider) == brand }) { device in
                        Button {
                            showAllAgents = false
                            if model.newTarget != device.id { model.newTarget = device.id; model.newProject = ""; model.newProjectDeviceID = device.id }
                        } label: { Text(device.name + (device.online ? "" : " · 离线")) }.disabled(!model.onlineDevices.contains { $0.id == device.id })
                    }
                    ForEach(model.localAgents.filter { $0.installed && !$0.enabled && AppModel.brand($0.id) == brand }) { local in
                        Button("本机 · " + model.agentName(local.id)) {
                            showAllAgents = false
                            model.newTarget = "[\"" + local.id + "\",\"localhost\"]"; model.newProject = ""; model.newProjectDeviceID = model.newTarget
                            model.saveLocal(local.id, enabled: true, path: local.path)
                        }
                    }
                }
            }
            Divider()
            Button("管理设备…") { model.settingsTab = "devices"; model.connectionsPresented = true }
        } label: {
            HStack(spacing: 6) {
                if let device, !showAllAgents, let icon = BrandIcons.menuImage(device.provider) { Image(nsImage: icon) } else { Image(systemName: showAllAgents ? "square.grid.2x2" : "sparkles").foregroundStyle(Color.agentAccent) }
                Text(showAllAgents ? "全部 Agent" : (profile?.name ?? (isAI ? "AI 调度" : device.map { device in
                    let agent = model.agentName(device.provider)
                    return device.provider == "qoder" && device.remoteId == "localhost" ? agent : agent + " · " + (device.remoteId == "localhost" ? "本机" : Self.hostLabel(device))
                } ?? "选择 Agent"))).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary)
            }.font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.primary.opacity(0.85)).padding(.horizontal, 10).frame(height: 30).background(Color.primary.opacity(0.045), in: Capsule()).contentShape(Capsule())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("选择 Agent 或 AI 模型")
    }
    /// Device names can already carry the Agent ("m1 · Codex"); keep only the host part.
    static func hostLabel(_ device: RemoteDevice) -> String {
        let name = device.name.replacingOccurrences(of: ".local", with: "")
        return name.components(separatedBy: " · ").first.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 } ?? name
    }
    private func seedTarget() {
        guard model.newTarget.isEmpty else { return }
        if let device = model.onlineDevices.first { model.newTarget = device.id }
        else if let profile = model.directAI.profiles.first { model.newTarget = "ai:" + profile.id }
    }
    private func configureAI() { model.settingsTab = "models"; model.connectionsPresented = true }
    private func submit() { if canSend { model.submitNewConversation() } }
}

private struct ProjectChooser: View {
    @Environment(AppModel.self) var model
    let device: RemoteDevice?
    @Binding var showAllAgents: Bool
    @Binding var isPresented: Bool
    @State private var path = ""
    @State private var wantsNew = false
    @State private var workspacePath = ""
    @State private var workspaceDevice = ""
    @State private var creating = false
    @State private var notice = ""
    private struct Project: Identifiable { let deviceID: String; let path: String; var id: String { deviceID + "\n" + path } }
    private var recent: [Project] {
        var seen = Set<String>()
        let ready = Set(model.connectedDevices.map(\.id))
        let saved = (model.preferences["workspaces"] as? [[String: String]] ?? []).compactMap { row -> Project? in guard let id = row["deviceId"], let path = row["path"] else { return nil }; return Project(deviceID: id, path: path) }
        let history = model.conversations.filter { $0.cwd.hasPrefix("/") }.map { Project(deviceID: $0.deviceId, path: $0.cwd) }
        return (Array(saved.reversed()) + history).filter { device == nil ? ready.contains($0.deviceID) : $0.deviceID == device?.id }.filter { seen.insert($0.id).inserted }.filter { path.isEmpty || $0.path.localizedCaseInsensitiveContains(path) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("选择项目").font(.system(size: 13, weight: .semibold))
            TextField("搜索项目或输入绝对路径", text: $path).textFieldStyle(.roundedBorder).onSubmit { usePath() }.accessibilityLabel("搜索项目或输入路径")
            if !recent.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 3) { ForEach(recent) { project in
                        Button { showAllAgents = false; model.newTarget = project.deviceID; model.newProject = project.path; model.newProjectDeviceID = project.deviceID; isPresented = false } label: {
                            HStack(spacing: 9) { Image(systemName: "folder").foregroundStyle(.secondary); VStack(alignment: .leading, spacing: 3) { Text(URL(fileURLWithPath: project.path).lastPathComponent).font(.system(size: 12, weight: .medium)); Text((device == nil ? model.deviceName(project.deviceID) + " · " : "") + project.path).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }; Spacer(minLength: 0); if model.newProject == project.path && model.newProjectDeviceID == project.deviceID { Image(systemName: "checkmark").font(.caption) } }.padding(9)
                        }.buttonStyle(QuietButtonStyle())
                    } }
                }.frame(maxHeight: 290)
            }
            if device == nil && path.hasPrefix("/") {
                Picker("执行 Agent", selection: $workspaceDevice) { ForEach(model.onlineDevices) { Text($0.name + " · " + model.agentName($0.provider)).tag($0.id) } }
            }
            if path.hasPrefix("/") { Button("使用此路径", action: usePath).buttonStyle(.borderedProminent).controlSize(.small) }
            if device?.remoteId == "localhost" { Button("选择本机文件夹…") { let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false; if panel.runModal() == .OK, let url = panel.url { showAllAgents = false; model.newTarget = device?.id ?? ""; model.newProject = url.path; model.newProjectDeviceID = device?.id ?? ""; isPresented = false } }.buttonStyle(.plain).foregroundStyle(.secondary) }
            if device == nil && !model.newProject.isEmpty { Button("不指定项目") { model.newProject = ""; model.newProjectDeviceID = ""; isPresented = false }.buttonStyle(.plain) }
            Divider()
            Button(wantsNew ? "收起新建工作区" : "新建工作区…", systemImage: "folder.badge.plus") { wantsNew.toggle(); workspaceDevice = device?.id ?? model.onlineDevices.first?.id ?? "" }.buttonStyle(.plain)
            if wantsNew {
                if device == nil { Picker("目标设备", selection: $workspaceDevice) { ForEach(model.onlineDevices) { Text($0.name + " · " + model.agentName($0.provider)).tag($0.id) } } }
                TextField("目标设备上的绝对路径", text: $workspacePath).textFieldStyle(.roundedBorder).accessibilityLabel("新工作区路径")
                HStack { Text("创建目录并选为当前项目").font(.caption).foregroundStyle(.secondary); Spacer(); if creating { ProgressView().controlSize(.small) }; Button("创建") { createWorkspace() }.disabled(creating || !workspacePath.hasPrefix("/") || workspaceDevice.isEmpty) }
            }
            if !notice.isEmpty { Text(notice).font(.caption).foregroundStyle(.orange) }
            Text(device.map { "项目位于 " + $0.name } ?? "选择项目时也会确定它所在的设备").font(.system(size: 10)).foregroundStyle(.secondary)
        }.padding(16).frame(width: 340).onAppear { if workspaceDevice.isEmpty { workspaceDevice = device?.id ?? (model.onlineDevices.contains { $0.id == model.newTarget } ? model.newTarget : model.onlineDevices.first?.id ?? "") } }
    }
    private func createWorkspace() {
        creating = true; notice = ""
        Task { defer { creating = false }; do {
            let result = try await model.host.call("createWorkspace", ["deviceId": workspaceDevice, "path": workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)]) as? [String: Any]
            model.newProject = result?["path"] as? String ?? workspacePath; model.newTarget = workspaceDevice; model.newProjectDeviceID = workspaceDevice; showAllAgents = false; isPresented = false
        } catch { notice = error.localizedDescription } }
    }
    private func usePath() {
        let value = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("/") {
            showAllAgents = false
            if let device { model.newTarget = device.id; model.newProjectDeviceID = device.id }
            else { model.newTarget = workspaceDevice; model.newProjectDeviceID = workspaceDevice }
            model.newProject = value; isPresented = false
        }
    }
}

/// A small keyboard key, as in Kimi Code's composer hints.
struct KeyCap: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key).font(.system(size: 10.5, weight: .medium)).foregroundStyle(DS.textMuted)
            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 17)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(DS.hairline, lineWidth: 0.5))
    }
}

/// Cards that rise slightly on hover and press, for tappable tiles.
struct HoverLift: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { LiftBody(configuration: configuration) }
    private struct LiftBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .shadow(color: .black.opacity(hovering ? 0.07 : 0), radius: 8, y: 3)
                .scaleEffect(configuration.isPressed ? 0.985 : 1)
                .offset(y: hovering && !configuration.isPressed ? -1 : 0)
                .animation(.easeOut(duration: 0.14), value: hovering)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
                .onHover { hovering = $0 }
        }
    }
}

