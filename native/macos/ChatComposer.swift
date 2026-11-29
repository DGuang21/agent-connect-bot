import SwiftUI
import AppKit

private struct ComposerCommand: Identifiable {
    let id: String
    let title: String
    let detail: String
    let icon: String
}

struct ComposerView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject private var chat: ConversationState
    var showHistory: () -> Void = {}
    var previousQuestion: () -> Void = {}
    var nextQuestion: () -> Void = {}
    @State private var editorHeight: CGFloat = 38
    @State private var editorFocused = false
    @State private var palette: String?
    @State private var query = ""
    @State private var selection = 0
    @State private var dismissedSlash: String?
    @State private var showGoal = false
    @State private var showMCP = false
    @State private var showReview = false
    @State private var confirmRollback = false
    @State private var recall = PromptRecall()
    @State private var focusToken = 0
    @FocusState private var paletteFocused: Bool
    private var permissions: [AgentOption] { model.capabilities.permissions ?? [] }
    private var canSend: Bool { !model.running && !model.sending && !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.connection == "已连接" }
    private var slash: String? { dismissedSlash == model.draft ? nil : SlashInput.query(model.draft) }
    private var panel: String? { palette ?? (slash != nil && editorFocused ? "commands" : nil) }
    private var filter: String { palette == nil ? slash ?? "" : query }
    private var commandRowsHeight: CGFloat { min(264, CGFloat(max(1, rows.count)) * 50 + 12) }
    private var commandPanelHeight: CGFloat { commandRowsHeight + 37 + (palette == nil ? 0 : 30) }
    private var modelLabel: String {
        let id = model.composer.model.isEmpty ? model.conversationModel : model.composer.model
        return model.availableModels.first { $0.id == id }?.name ?? (id.isEmpty ? "会话默认" : id)
    }
    private var permissionLabel: String { permissions.first { $0.id == model.composer.permission }?.name ?? model.capabilities.modes.first { $0.id == model.composer.mode }?.name ?? (permissions.isEmpty ? "默认模式" : "默认权限") }
    private var commands: [ComposerCommand] {
        var rows = [ComposerCommand(id: "history", title: "我的提问", detail: "查找、跳转或再次编辑之前的消息", icon: "clock.arrow.circlepath")]
        if !model.availableModels.isEmpty { rows.append(.init(id: "model", title: "切换模型", detail: "选择这个 Agent 提供的模型", icon: "cpu")) }
        if !permissions.isEmpty || !model.capabilities.modes.isEmpty { rows.append(.init(id: "permissions", title: "权限与模式", detail: "设置下一条任务的执行方式", icon: "slider.horizontal.3")) }
        if model.capabilities.images || model.capabilities.files { rows.append(.init(id: "attach", title: "添加附件", detail: "图片或文本文件", icon: "paperclip")) }
        if !model.capabilities.skills.isEmpty { rows.append(.init(id: "skills", title: "选择 Skill", detail: "搜索当前 Agent 的技能", icon: "wand.and.stars")) }
        if model.capabilities.plan { rows.append(.init(id: "plan", title: model.composer.plan ? "退出 Plan" : "先制定计划", detail: "先规划，再执行", icon: "list.bullet.clipboard")) }
        if model.capabilities.goal { rows.append(.init(id: "goal", title: "设定 Goal", detail: "持续推进一个明确的目标", icon: "scope")) }
        if model.capabilities.review == true && !model.running { rows.append(.init(id: "review", title: "代码审查", detail: "审查未提交改动、分支差异或某个 commit", icon: "checkmark.seal")) }
        if model.capabilities.rollback == true && !model.running && model.messages.contains(where: { $0.type == "user_message" }) { rows.append(.init(id: "rollback", title: "回退上一轮", detail: "从对话历史中移除最后一轮，不撤销文件改动", icon: "arrow.uturn.backward")) }
        rows.append(.init(id: "mcp", title: "MCP 工具", detail: "查看工具接入与调度能力", icon: "puzzlepiece.extension"))
        rows += model.capabilities.skills.map { .init(id: "skill:" + $0.id, title: $0.name, detail: $0.description, icon: "wand.and.stars") }
        return rows
    }
    private var rows: [ComposerCommand] {
        let all: [ComposerCommand]
        switch panel {
        case "models": all = [.init(id: "model:", title: "沿用会话模型", detail: "", icon: "cpu")] + model.availableModels.map { .init(id: "model:" + $0.id, title: $0.name, detail: $0.id, icon: "cpu") }
        case "skills": all = model.capabilities.skills.map { .init(id: "skill:" + $0.id, title: $0.name, detail: $0.description, icon: "wand.and.stars") }
        case "permissions":
            all = [.init(id: "permission:", title: "沿用 Agent 权限", detail: "保持当前会话的权限设置", icon: "shield")] + permissions.map { .init(id: "permission:" + $0.id, title: $0.name, detail: "从下一条消息生效", icon: "shield.lefthalf.filled") } + model.capabilities.modes.filter { $0.id != "plan" && $0.id != "default" }.map { .init(id: "mode:" + $0.id, title: $0.name, detail: "Agent 运行模式", icon: "slider.horizontal.3") }
        default: all = commands
        }
        return all.filter { filter.isEmpty || ($0.title + " " + $0.detail + " " + $0.id).localizedCaseInsensitiveContains(filter) }
    }
    var body: some View {
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                ComposerAttachments()
                ComposerSelections()
                ZStack(alignment: .topLeading) {
                    if model.draft.isEmpty { Text("发消息，或输入 / 选择技能与命令").font(.system(size: 14)).foregroundStyle(.tertiary).padding(.leading, 5).padding(.top, 7).allowsHitTesting(false) }
                    NativeMessageEditor(text: $model.draft, height: $editorHeight, focused: $editorFocused, onSend: submit, onKey: key, focusToken: focusToken)
                        .frame(height: editorHeight).accessibilityLabel("消息")
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) { toolControls; Spacer(minLength: 8); modelControls; sendControls }
                    VStack(spacing: 6) {
                        HStack(spacing: 4) { toolControls; Spacer(); ContextIndicator(usage: model.contextUsage) }
                        HStack(spacing: 4) { modelControls; Spacer(minLength: 2); sendButton }
                    }
                }
            }.padding(12).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(editorFocused ? Color.agentAccent.opacity(0.35) : Color.primary.opacity(0.10)))
                .shadow(color: .black.opacity(0.035), radius: 14, y: 4)
                .overlay(alignment: .topLeading) { if panel != nil { commandPanel.offset(y: -commandPanelHeight - 8) } }
                .zIndex(1)
            HStack(spacing: 10) {
                Button { open("commands") } label: { Label("快捷命令", systemImage: "slash.circle") }
                Divider().frame(height: 10)
                Button(action: showHistory) { Label("我的提问", systemImage: "text.bubble") }
                Button(action: previousQuestion) { Image(systemName: "chevron.up").frame(width: 20, height: 18) }.help("定位上一个提问").accessibilityLabel("定位上一个提问")
                Button(action: nextQuestion) { Image(systemName: "chevron.down").frame(width: 20, height: 18) }.help("下一个提问或回到最新").accessibilityLabel("定位下一个提问")
                Spacer()
                Text(model.running ? (model.capabilities.steer == true ? "正在执行 · ⌘↩ 追加指令" : "正在执行 · 可以继续编辑草稿") : "⌘↩ 发送 · ↩ 换行")
            }.buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(.secondary.opacity(0.75)).padding(.horizontal, 5)
        }.padding(.horizontal, 28).padding(.top, 10).padding(.bottom, 10).frame(maxWidth: 808).frame(maxWidth: .infinity)
            .popover(isPresented: $showGoal) { goalEditor }
            .sheet(isPresented: $showMCP) { ConversationMCPView() }
            .popover(isPresented: $showReview) { ReviewLauncher() }
            .confirmationDialog("回退最后一轮对话？", isPresented: $confirmRollback) { Button("回退一轮", role: .destructive) { model.rollback(turns: 1) } } message: { Text("只从对话历史中移除最后一轮。Agent 已经修改的文件不会被撤销。") }
            .onChange(of: model.composerFocusToken) { _, _ in focusToken += 1 }
            .onChange(of: model.draft) { _, _ in selection = 0 }
            .onChange(of: query) { _, _ in selection = 0 }
            .onChange(of: model.selectedID) { _, _ in palette = nil; dismissedSlash = nil; recall.reset() }
    }
    private var toolControls: some View {
        HStack(spacing: 2) {
            if model.capabilities.images || model.capabilities.files { toolButton("paperclip", "添加附件", label: "附件", action: model.addAttachments) }
            if !model.capabilities.skills.isEmpty { toolButton("wand.and.stars", "添加 Skill", label: "Skill") { open("skills") } }
            toolButton("puzzlepiece.extension", "MCP 工具", label: "MCP") { showMCP = true }
            if model.capabilities.plan { toolButton("list.bullet.clipboard", model.composer.plan ? "退出 Plan" : "Plan · 先制定计划", active: model.composer.plan) { model.composer.plan.toggle() } }
            if model.capabilities.goal { toolButton("scope", "设定 Goal", active: !model.composer.goal.isEmpty) { showGoal = true } }
        }
    }
    private func toolButton(_ icon: String, _ title: String, label: String? = nil, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { HStack(spacing: 5) { Image(systemName: icon).font(.system(size: 12)); if let label { Text(label).font(.system(size: 10, weight: .medium)) } }.foregroundStyle(active ? Color.agentAccent : .secondary).padding(.horizontal, label == nil ? 8 : 7).frame(height: 29).background(active ? Color.agentAccent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle()) }.buttonStyle(QuietButtonStyle()).help(title).accessibilityLabel(title)
    }
    private var modelControls: some View {
        HStack(spacing: 6) {
            if !model.availableModels.isEmpty {
                Menu {
                    FlatMenuChoice(title: "沿用会话模型", value: "", selection: $model.composer.model)
                    ForEach(model.availableModels) { FlatMenuChoice(title: $0.name, value: $0.id, selection: $model.composer.model) }
                } label: { controlLabel(modelLabel, icon: "cpu") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).tint(.primary).help("切换模型").accessibilityLabel("切换模型")
            }
            if !permissions.isEmpty || !model.capabilities.modes.isEmpty {
                Menu {
                    if !permissions.isEmpty {
                        FlatMenuChoice(title: "沿用 Agent 权限", value: "", selection: $model.composer.permission)
                        ForEach(permissions) { FlatMenuChoice(title: $0.name, value: $0.id, selection: $model.composer.permission) }
                    }
                    let modes = model.capabilities.modes.filter { $0.id != "plan" && $0.id != "default" }
                    if !modes.isEmpty { Divider(); ForEach(modes) { FlatMenuChoice(title: $0.name, value: $0.id, selection: $model.composer.mode) } }
                } label: { controlLabel(permissionLabel, icon: "shield") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).tint(.primary).help("执行权限 · 从下一条消息生效").accessibilityLabel("执行权限")
            }
        }
    }
    private var sendControls: some View { HStack(spacing: 8) { ContextIndicator(usage: model.contextUsage).fixedSize(); sendButton } }
    private var sendButton: some View {
        Group {
            if model.running {
                if model.capabilities.steer == true {
                    Button(action: model.steer) { Image(systemName: "arrow.turn.down.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(model.canSteer ? Color.white : Color.secondary.opacity(0.5)).frame(width: 30, height: 30).background(model.canSteer ? Color.agentAccent : Color.primary.opacity(0.055), in: Circle()) }.buttonStyle(.plain).disabled(!model.canSteer).help("追加指令到正在运行的任务 ⌘↩").accessibilityLabel("追加指令")
                }
                Button { if let key = model.selectedID { model.action("stop", ["key": key]) } } label: { Image(systemName: "stop.fill").font(.system(size: 11)).frame(width: 30, height: 30).background(Color.primary.opacity(0.075), in: Circle()) }.buttonStyle(.plain).help("停止任务").accessibilityLabel("停止任务")
            } else {
                Button(action: submit) { Group { if model.sending { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold)) } }.foregroundStyle(canSend ? Color.white : Color.secondary.opacity(0.5)).frame(width: 30, height: 30).background(canSend ? Color.agentAccent : Color.primary.opacity(0.055), in: Circle()) }.buttonStyle(.plain).disabled(!canSend).help("发送消息 ⌘↩").accessibilityLabel("发送消息")
            }
        }
    }
    private func controlLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 5) { Image(systemName: icon).font(.system(size: 11)); Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle); Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)) }.padding(.horizontal, 8).frame(height: 29).frame(maxWidth: 180).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
    }
    private var commandPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text(panel == "skills" ? "SKILLS" : panel == "models" ? "模型" : panel == "permissions" ? "权限与模式" : "快捷命令").font(.system(size: 10, weight: .semibold)); Spacer(); Text("↑ ↓ 选择   ↩ 确认   esc 关闭").font(.system(size: 10)) }.foregroundStyle(.secondary).padding(.horizontal, 12).frame(height: 36)
            if palette != nil { TextField("搜索…", text: $query).textFieldStyle(.plain).focused($paletteFocused).onAppear { paletteFocused = true }.padding(.horizontal, 12).frame(height: 30).onSubmit { chooseSelected() }.onMoveCommand { direction in move(direction == .up ? -1 : 1) } }
            Divider().opacity(0.5)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if rows.isEmpty { Text("没有匹配的命令").foregroundStyle(.secondary).font(.callout).padding(22) }
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            Button { choose(row) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: row.icon).font(.system(size: 14)).foregroundStyle(index == selection ? Color.agentAccent : .secondary).frame(width: 28, height: 30)
                                    VStack(alignment: .leading, spacing: 3) { Text(row.title).font(.system(size: 12, weight: .medium)); if !row.detail.isEmpty { Text(row.detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) } }
                                    Spacer(minLength: 0)
                                    if panel == "commands", !row.id.hasPrefix("skill:") { Text("/" + row.id).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary) }
                                    if index == selection { Image(systemName: "return").font(.system(size: 10)).foregroundStyle(.secondary) }
                                }.padding(.horizontal, 8).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading).background(index == selection ? Color.agentAccent.opacity(0.075) : .clear, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                            }.buttonStyle(.plain).id(row.id)
                        }
                    }.padding(6)
                }.frame(height: commandRowsHeight)
                    .onChange(of: selection) { _, value in if rows.indices.contains(value) { proxy.scrollTo(rows[value].id, anchor: .center) } }
            }
        }.frame(maxWidth: .infinity).frame(height: commandPanelHeight).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13)).overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.10))).shadow(color: .black.opacity(0.12), radius: 18, y: 5).onExitCommand { close() }
    }
    private var goalEditor: some View {
        VStack(alignment: .leading, spacing: 14) { Label("持续目标", systemImage: "scope").font(.headline); TextField("想要完成什么？", text: $model.composer.goal, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(3...6); Text("随下一条消息交给 Agent 持续推进。").font(.caption).foregroundStyle(.secondary); HStack { Button("清空") { model.composer.goal = "" }; Spacer(); Button("完成") { showGoal = false; focusToken += 1 }.buttonStyle(.borderedProminent) } }.padding(20).frame(width: 360)
    }
    private func open(_ kind: String) { palette = kind; query = ""; selection = 0; paletteFocused = true }
    private func close() { palette = nil; dismissedSlash = model.draft; focusToken += 1 }
    private func move(_ delta: Int) { selection = min(max(0, rows.count - 1), max(0, selection + delta)) }
    private func chooseSelected() { if rows.indices.contains(selection) { choose(rows[selection]) } }
    private func choose(_ command: ComposerCommand) {
        if SlashInput.query(model.draft) != nil { model.draft = "" }
        palette = nil; selection = 0
        if !["model", "permissions", "skills", "history"].contains(command.id) { focusToken += 1 }
        let id = command.id
        if id.hasPrefix("skill:") { model.composer.skill = String(id.dropFirst(6)); return }
        if id.hasPrefix("model:") { model.composer.model = String(id.dropFirst(6)); return }
        if id.hasPrefix("permission:") { model.composer.permission = String(id.dropFirst(11)); return }
        if id.hasPrefix("mode:") { model.composer.mode = String(id.dropFirst(5)); return }
        switch id {
        case "model": open("models")
        case "permissions": open("permissions")
        case "skills": open("skills")
        case "attach": model.addAttachments()
        case "plan": model.composer.plan.toggle()
        case "goal": showGoal = true
        case "mcp": showMCP = true
        case "review": showReview = true
        case "rollback": confirmRollback = true
        case "history": showHistory()
        default: break
        }
    }
    private func key(_ event: NSEvent) -> Bool {
        if panel != nil {
            if event.keyCode == 53 { close(); return true }
            if event.keyCode == 125 || event.keyCode == 126 { move(event.keyCode == 126 ? -1 : 1); return true }
            if (event.keyCode == 36 || event.keyCode == 48) && !rows.isEmpty { chooseSelected(); return true }
        }
        if [125, 126].contains(event.keyCode), event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty,
           let value = recall.move(event.keyCode == 126 ? -1 : 1, draft: model.draft, messages: model.messages.filter { $0.type == "user_message" }.map(\.text)) { model.draft = value; return true }
        return false
    }
    private func submit() {
        if let parsed = SlashInput.parts(model.draft), let command = commands.first(where: { $0.id.lowercased() == parsed.command || ($0.id.hasPrefix("skill:") && "skill:" + $0.title.lowercased() == parsed.command) }) {
            model.draft = ""; choose(command); model.draft = parsed.argument
            if parsed.command == "goal", !parsed.argument.isEmpty { model.composer.goal = parsed.argument; model.draft = "" }
            return
        }
        if model.canSteer { close(); recall.reset(); model.steer(); return }
        guard canSend else { return }; close(); recall.reset(); model.send()
    }
}
