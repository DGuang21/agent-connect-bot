import SwiftUI
import AppKit

struct NewConversationView: View {
    @EnvironmentObject var model: AppModel
    @State private var height: CGFloat = 76
    @State private var focused = false
    @State private var showProjects = false
    private var device: RemoteDevice? { model.devices.first { $0.id == model.newTarget } }
    private var profile: DirectAIProfile? { model.directAI.profiles.first { "ai:" + $0.id == model.newTarget } }
    private var isAI: Bool { model.newTarget.hasPrefix("ai:") || model.newTarget == "assistant" }
    private var canSend: Bool {
        !model.creatingConversation && !model.newDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (isAI ? profile != nil : model.onlineDevices.contains { $0.id == model.newTarget } && model.newProject.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/"))
    }
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .center, spacing: 8) {
                        Text("想让 Agent 做什么？").font(.system(size: 24, weight: .semibold))
                        Text(isAI ? "AI 会帮你拆解任务，并调度已连接的设备。" : device.map { $0.remoteId == "localhost" ? "任务会在这台 Mac 上由 \(model.agentName($0.provider)) 执行。" : "任务会在 \(Self.hostLabel($0)) 上由 \(model.agentName($0.provider)) 执行。" } ?? "选择一个 Agent，描述任务即可开始。").font(.system(size: 13)).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity)
                    VStack(spacing: 10) {
                        ZStack(alignment: .topLeading) {
                            if model.newDraft.isEmpty { Text("描述任务，或问一个问题…").font(.system(size: 15)).foregroundStyle(.tertiary).padding(.leading, 5).padding(.top, 6).allowsHitTesting(false) }
                            NativeMessageEditor(text: $model.newDraft, height: $height, focused: $focused, onSend: submit).frame(height: max(76, height)).accessibilityLabel("新对话消息")
                        }.padding(.horizontal, 4)
                        HStack(spacing: 4) {
                            agentPicker
                                Button { showProjects.toggle() } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "folder").font(.system(size: 11))
                                        Text(model.newProject.isEmpty ? (isAI ? "项目（可选）" : "选择项目") : URL(fileURLWithPath: model.newProject).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary)
                                    }.padding(.horizontal, 8).frame(height: 28)
                                        .foregroundStyle(!isAI && model.newProject.isEmpty ? Color.orange : Color.secondary)
                                }.buttonStyle(QuietButtonStyle()).font(.system(size: 12)).help(model.newProject.isEmpty ? "选择执行任务的项目" : model.newProject)
                                    .popover(isPresented: $showProjects, arrowEdge: .bottom) { ProjectChooser(device: device, isPresented: $showProjects).environmentObject(model) }
                            if !isAI { modelPicker }
                            Spacer(minLength: 4)
                            if model.creatingConversation { ProgressView().controlSize(.small) }
                            Button(action: submit) { Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold)).foregroundStyle(canSend ? Color.white : Color.secondary.opacity(0.5)).frame(width: 32, height: 32).background(canSend ? Color.agentAccent : Color.primary.opacity(0.06), in: Circle()) }
                                .buttonStyle(.plain).disabled(!canSend).help("发送并开始对话 ⌘↩").accessibilityLabel("发送并开始对话")
                        }
                    }.padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 10).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(focused ? Color.agentAccent.opacity(0.35) : Color.primary.opacity(0.11), lineWidth: 1))
                        .shadow(color: .black.opacity(focused ? 0.07 : 0.04), radius: 16, y: 4)
                        .disabled(model.creatingConversation)
                    HStack(alignment: .center, spacing: 8) {
                        if !isAI, model.deviceFeatures[model.newTarget]?.dispatch == true {
                            Toggle("作为主 Agent 接入调度 MCP", isOn: $model.newDispatch).toggleStyle(.checkbox)
                        } else if isAI, profile == nil {
                            Button("配置 AI 模型") { configureAI() }.buttonStyle(.plain).foregroundStyle(Color.agentAccent)
                        } else if !isAI, model.newProject.isEmpty {
                            Label("请先选择项目目录", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                        }
                        Spacer(minLength: 8)
                        Text("⌘↩ 发送 · ↩ 换行").fixedSize()
                    }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 8)
                }.frame(maxWidth: 700).padding(.horizontal, 40)
                    .padding(.top, max(70, geometry.size.height * 0.32 - 70)).padding(.bottom, 70)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .top)
            }
        }.background(Color.workspaceCanvas)
            .onAppear { seedTarget() }
            .onChange(of: model.newTarget) { _, target in model.newModel = ""; model.newEffort = ""; model.newDispatch = false; if model.devices.contains(where: { $0.id == target }) { model.loadDeviceOptions(target) } }
            .onChange(of: model.onlineDevices.map(\.id)) { _, _ in seedTarget() }
    }
    private var newModels: [AgentOption] { model.deviceFeatures[model.newTarget]?.models ?? [] }
    private var newModelOption: AgentOption? { newModels.first { $0.id == model.newModel } }
    /// Grouped by provider like the chat composer, with the chosen model's reasoning levels below.
    private var modelPicker: some View {
        Menu {
            FlatMenuChoice(title: "Agent 默认模型", value: "", selection: $model.newModel)
            ModelMenuSections(models: newModels, selection: $model.newModel)
            if let efforts = newModelOption?.efforts, !efforts.isEmpty {
                Section("推理强度") {
                    FlatMenuChoice(title: "默认" + (newModelOption?.defaultEffort.map { "（\(effortLabel($0))）" } ?? ""), value: "", selection: $model.newEffort)
                    ForEach(efforts, id: \.self) { FlatMenuChoice(title: effortLabel($0), value: $0, selection: $model.newEffort) }
                }
            }
            Divider()
            if model.featureLoading.contains(model.newTarget) { Text("正在读取模型…") }
            else if newModels.isEmpty { Text("Agent 尚未提供模型列表") }
            Button("刷新模型列表") { model.loadDeviceOptions(model.newTarget, force: true) }.disabled(model.featureLoading.contains(model.newTarget))
        } label: {
            HStack(spacing: 4) {
                Text(newModelOption?.name ?? "默认模型").lineLimit(1)
                if !model.newEffort.isEmpty { Text("·").foregroundStyle(.tertiary); Text(effortLabel(model.newEffort)).foregroundStyle(Color.agentAccent) }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary)
            }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 8).frame(height: 28).frame(maxWidth: 220)
        }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("新对话模型")
            .onChange(of: model.newModel) { _, _ in if !(newModelOption?.efforts ?? []).contains(model.newEffort) { model.newEffort = "" } }
    }
    private var agentPicker: some View {
        Menu {
            Section("AI 调度") {
                ForEach(model.directAI.profiles) { profile in Button { model.newTarget = "ai:" + profile.id; model.newProject = ""; model.newProjectDeviceID = "" } label: { Label(profile.name + " · " + profile.model, systemImage: "sparkles") } }
                if model.directAI.profiles.isEmpty { Button("使用自己的 AI…") { model.newTarget = "assistant"; model.newProject = ""; model.newProjectDeviceID = ""; configureAI() } }
                else { Button("管理 AI 模型…", action: configureAI) }
            }
            ForEach(model.brandIDs.filter { $0 != "assistant" }, id: \.self) { brand in
                Section(model.agentName(brand)) {
                    ForEach(model.connectedDevices.filter { AppModel.brand($0.provider) == brand }) { device in
                        Button {
                            if model.newTarget != device.id { model.newTarget = device.id; model.newProject = ""; model.newProjectDeviceID = device.id }
                        } label: { Text(device.name + (device.online ? "" : " · 离线")) }.disabled(!model.onlineDevices.contains { $0.id == device.id })
                    }
                    ForEach(model.localAgents.filter { $0.installed && !$0.enabled && AppModel.brand($0.id) == brand }) { local in
                        Button("本机 · " + model.agentName(local.id)) {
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
                if let device, let icon = BrandIcons.menuImage(device.provider) { Image(nsImage: icon) } else { Image(systemName: "sparkles").foregroundStyle(Color.agentAccent) }
                Text(profile?.name ?? (isAI ? "AI 调度" : device.map { model.agentName($0.provider) + " · " + ($0.remoteId == "localhost" ? "本机" : Self.hostLabel($0)) } ?? "选择 Agent")).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary)
            }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 9).frame(height: 28).background(Color.primary.opacity(0.05), in: Capsule())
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
    @EnvironmentObject var model: AppModel
    let device: RemoteDevice?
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
        return (Array(saved.reversed()) + history).filter { device == nil ? ready.contains($0.deviceID) : $0.deviceID == device?.id }.filter { seen.insert($0.id).inserted }.filter { path.isEmpty || $0.path.localizedCaseInsensitiveContains(path) }.prefix(10).map { $0 }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("选择项目").font(.system(size: 13, weight: .semibold))
            TextField("搜索项目或输入绝对路径", text: $path).textFieldStyle(.roundedBorder).onSubmit { usePath() }.accessibilityLabel("搜索项目或输入路径")
            if !recent.isEmpty {
                ScrollView {
                    VStack(spacing: 3) { ForEach(recent) { project in
                        Button { model.newProject = project.path; model.newProjectDeviceID = project.deviceID; isPresented = false } label: {
                            HStack(spacing: 9) { Image(systemName: "folder").foregroundStyle(.secondary); VStack(alignment: .leading, spacing: 3) { Text(URL(fileURLWithPath: project.path).lastPathComponent).font(.system(size: 12, weight: .medium)); Text((device == nil ? model.deviceName(project.deviceID) + " · " : "") + project.path).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }; Spacer(minLength: 0); if model.newProject == project.path && model.newProjectDeviceID == project.deviceID { Image(systemName: "checkmark").font(.caption) } }.padding(9)
                        }.buttonStyle(QuietButtonStyle())
                    } }
                }.frame(maxHeight: 290)
            }
            if path.hasPrefix("/") { Button("使用此路径", action: usePath).buttonStyle(.borderedProminent).controlSize(.small) }
            if device?.remoteId == "localhost" { Button("选择本机文件夹…") { let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false; if panel.runModal() == .OK, let url = panel.url { model.newProject = url.path; model.newProjectDeviceID = device?.id ?? ""; isPresented = false } }.buttonStyle(.plain).foregroundStyle(.secondary) }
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
        }.padding(16).frame(width: 340)
    }
    private func createWorkspace() {
        creating = true; notice = ""
        Task { defer { creating = false }; do {
            let result = try await model.host.call("createWorkspace", ["deviceId": workspaceDevice, "path": workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)]) as? [String: Any]
            model.newProject = result?["path"] as? String ?? workspacePath; model.newProjectDeviceID = workspaceDevice; isPresented = false
        } catch { notice = error.localizedDescription } }
    }
    private func usePath() { let value = path.trimmingCharacters(in: .whitespacesAndNewlines); if value.hasPrefix("/") { model.newProject = value; model.newProjectDeviceID = device?.id ?? ""; isPresented = false } }
}
