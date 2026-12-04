import SwiftUI
import AppKit

private struct ComposerCommand: Identifiable {
    let id: String
    let title: String
    let detail: String
    let icon: String
}

struct ComposerView: View {
    @Environment(AppModel.self) var model
    @Environment(ConversationState.self) private var chat
    /// The only observer of the draft: keystrokes re-render the composer, not the transcript.
    @Bindable var draftStore: DraftStore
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
    private var canSend: Bool { !model.running && !model.sending && (!model.currentExcerpts.isEmpty || !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) && model.connection == "已连接" && model.capabilities.readOnly == nil }
    private var slash: String? { dismissedSlash == model.draft ? nil : SlashInput.query(model.draft) }
    private var panel: String? { palette ?? (slash != nil && editorFocused ? "commands" : nil) }
    private var filter: String { palette == nil ? slash ?? "" : query }
    private var commandRowsHeight: CGFloat { min(264, CGFloat(max(1, rows.count)) * 50 + 12) }
    private var commandPanelHeight: CGFloat { commandRowsHeight + 37 + (palette == nil ? 0 : 30) }
    /// The host's own defaults for this device, shown when the conversation has not reported its settings yet.
    private var hostDefaults: DeviceDefaults? { model.selected.flatMap { model.deviceFeatures[$0.deviceId]?.defaults } }
    /// What the conversation runs with right now: the host-reported model, else the host default.
    private var currentModelID: String { model.conversationModel.isEmpty ? hostDefaults?.model ?? "" : model.conversationModel }
    private var activeModelID: String { model.composer.model.isEmpty ? currentModelID : model.composer.model }
    private var activeModel: AgentOption? { model.availableModels.first { $0.id == activeModelID } }
    private var modelLabel: String { activeModel?.name ?? (activeModelID.isEmpty ? "选择模型" : activeModelID) }
    private func modelName(_ id: String) -> String { model.availableModels.first { $0.id == id }?.name ?? id }
    /// Levels the active model advertises; Kimi Code also offers switching thinking off for toggleable models.
    private var effortChoices: [String] {
        guard let current = activeModel, let efforts = current.efforts, !efforts.isEmpty else { return [] }
        return current.thinking == "toggle" && model.selected.map({ AppModel.brand($0.provider) }) == "kimi" ? ["off"] + efforts : efforts
    }
    /// The level in effect when nothing is picked: the session's own level while its model is kept,
    /// the host default, else the model's advertised default.
    private var currentEffort: String {
        let reported = model.conversationEffort.isEmpty ? hostDefaults?.effort ?? "" : model.conversationEffort
        if model.composer.model.isEmpty || model.composer.model == currentModelID, effortChoices.contains(reported) { return reported }
        return activeModel?.defaultEffort ?? ""
    }
    private var effortLabelText: String? {
        guard !effortChoices.isEmpty else { return nil }
        let effort = model.composer.effort.isEmpty ? currentEffort : model.composer.effort
        return effort.isEmpty ? nil : effortLabel(effort)
    }
    /// Permission in effect: the conversation's reported mode, else the host default.
    private var currentPermission: String { model.conversationPermission.isEmpty ? hostDefaults?.permission ?? "" : model.conversationPermission }
    private var activePermission: String { model.composer.permission.isEmpty ? currentPermission : model.composer.permission }
    private var permissionLabel: String { permissions.first { $0.id == activePermission }?.name ?? model.capabilities.modes.first { $0.id == model.composer.mode }?.name ?? (activePermission.isEmpty ? "权限" : activePermission) }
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
        case "models": all = model.availableModels.map { .init(id: "model:" + $0.id, title: $0.name + ($0.id == currentModelID ? " · 当前" : ""), detail: $0.group.map(modelGroupTitle) ?? $0.id, icon: "cpu") }
        case "skills": all = model.capabilities.skills.map { .init(id: "skill:" + $0.id, title: $0.name, detail: $0.description, icon: "wand.and.stars") }
        case "permissions":
            all = permissions.map { .init(id: "permission:" + $0.id, title: $0.name + ($0.id == currentPermission ? " · 当前" : ""), detail: $0.detail ?? "从下一条消息生效", icon: "shield.lefthalf.filled") } + model.capabilities.modes.filter { $0.id != "plan" && $0.id != "default" }.map { .init(id: "mode:" + $0.id, title: $0.name, detail: "Agent 运行模式", icon: "slider.horizontal.3") }
        default: all = commands
        }
        return all.filter { filter.isEmpty || ($0.title + " " + $0.detail + " " + $0.id).localizedCaseInsensitiveContains(filter) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ComposerStatusPills().environment(model).environment(chat).padding(.leading, 14)
            VStack(alignment: .leading, spacing: 6) {
                MainExcerptTray()
                ComposerAttachments()
                ComposerSelections()
                ZStack(alignment: .topLeading) {
                    if model.draft.isEmpty { Text(placeholder).font(DS.Font.reading).foregroundStyle(DS.textFaint).lineLimit(1).padding(.leading, 5).padding(.top, 6).allowsHitTesting(false) }
                    NativeMessageEditor(text: $draftStore.text, height: $editorHeight, focused: $editorFocused, onSend: submit, onKey: key, focusToken: focusToken)
                        .frame(height: editorHeight).accessibilityLabel("消息")
                }.padding(.horizontal, 4)
                // A narrow composer (inspector or side panel open) drops the Agent and permission
                // labels to their icons instead of pushing the columns past the window.
                ViewThatFits(in: .horizontal) {
                    controls(compact: false)
                    controls(compact: true)
                }
            }.padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 10)
                // Kimi Code composer: white card, hairline border that darkens on focus, soft drop shadow.
                .background(DS.composer, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(editorFocused ? Color.primary.opacity(0.25) : Color.primary.opacity(0.13), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.07), radius: 8, y: 5)
                .overlay(alignment: .topLeading) { if panel != nil { commandPanel.offset(y: -commandPanelHeight - 8) } }
                .zIndex(1)
        }.padding(.horizontal, 32).padding(.top, 8).padding(.bottom, 14).frame(maxWidth: DS.readingWidth + 64).frame(maxWidth: .infinity)
            .background { Group { Button("") { model.stop() }.keyboardShortcut(".", modifiers: .command).disabled(!model.running); Button("", action: previousQuestion).keyboardShortcut(.upArrow, modifiers: [.command, .option]); Button("", action: nextQuestion).keyboardShortcut(.downArrow, modifiers: [.command, .option]); Button("", action: showHistory).keyboardShortcut("h", modifiers: [.command, .shift]) }.opacity(0).allowsHitTesting(false).accessibilityHidden(true) }
            .popover(isPresented: $showGoal) { goalEditor }
            .sheet(isPresented: $showMCP) { ConversationMCPView() }
            .popover(isPresented: $showReview) { ReviewLauncher() }
            .confirmationDialog("回退最后一轮对话？", isPresented: $confirmRollback) { Button("回退一轮", role: .destructive) { model.rollback(turns: 1) } } message: { Text("只从对话历史中移除最后一轮。Agent 已经修改的文件不会被撤销。") }
            .onChange(of: model.composerFocusToken) { _, _ in focusToken += 1 }
            .onChange(of: model.draft) { _, _ in selection = 0 }
            .onChange(of: query) { _, _ in selection = 0 }
            .onChange(of: model.selectedID) { _, _ in palette = nil; dismissedSlash = nil; recall.reset() }
    }
    private func controls(compact: Bool) -> some View {
        HStack(spacing: 6) {
            addMenu
            if let conversation = model.selected, conversation.provider != "assistant" { ComposerAgentButton(conversation: conversation, compact: compact) }
            permissionChip(compact: compact)
            modeChips
            Spacer(minLength: 8)
            ContextIndicator(usage: model.contextUsage, working: model.running).fixedSize()
            modelControls
            sendButton
        }
    }
    /// The current permission, red when it lets the Agent act without asking.
    @ViewBuilder private func permissionChip(compact: Bool) -> some View {
        @Bindable var model = model
        if !permissions.isEmpty || !model.capabilities.modes.isEmpty {
            let risky = ["never", "yolo", "auto", "bypassPermissions", "danger-full-access", "full-access"].contains(activePermission) || ["yolo", "bypassPermissions"].contains(model.composer.mode)
            Menu {
                if !permissions.isEmpty {
                    Section("执行权限") {
                        ForEach(permissions) { option in
                            Toggle(isOn: Binding(get: { activePermission == option.id }, set: { _ in model.composer.permission = option.id == currentPermission ? "" : option.id })) {
                                Text(option.name + (option.id == currentPermission ? " · 当前" : ""))
                                if let detail = option.detail { Text(detail) }
                            }
                        }
                    }
                }
                let modes = model.capabilities.modes.filter { $0.id != "plan" && $0.id != "default" }
                if !modes.isEmpty { Divider(); ForEach(modes) { FlatMenuChoice(title: $0.name, value: $0.id, selection: $model.composer.mode) } }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: risky ? "exclamationmark.shield" : "shield").font(.system(size: 12))
                    if !compact { Text(permissionLabel).font(.system(size: 12.5, weight: risky ? .medium : .regular)).lineLimit(1) }
                }.foregroundStyle(risky ? Color(red: 0.84, green: 0.18, blue: 0.16) : DS.textMuted).padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("执行权限 · 从下一条消息生效").accessibilityLabel("执行权限")
        }
    }
    private var placeholder: String {
        if model.running { return model.capabilities.steer == true ? "输入会立即插入运行中的回合 · ⌘↩ 发送" : "\(agentDisplayName(model.selected?.provider ?? "")) 正在执行，可以先写好下一条" }
        return "给 \(agentDisplayName(model.selected?.provider ?? "")) 发消息，输入 / 使用命令或技能"
    }
    private var addMenu: some View {
        Menu {
            @Bindable var model = model
            if model.capabilities.images || model.capabilities.files { Button("添加图片或文件…", systemImage: "paperclip", action: model.addAttachments) }
            if !model.capabilities.skills.isEmpty { Button("选择 Skill…", systemImage: "wand.and.stars") { open("skills") } }
            Button("MCP 工具…", systemImage: "puzzlepiece.extension") { showMCP = true }
            if model.capabilities.plan || model.capabilities.goal { Divider() }
            if model.capabilities.plan { Toggle(isOn: $model.composer.plan) { Label("先制定计划（Plan）", systemImage: "list.bullet.clipboard") } }
            if model.capabilities.goal { Button(model.composer.goal.isEmpty ? "设定持续目标（Goal）…" : "编辑持续目标…", systemImage: "scope") { showGoal = true } }
            if model.capabilities.review == true && !model.running { Divider(); Button("代码审查…", systemImage: "checkmark.seal") { showReview = true } }
            if model.capabilities.rollback == true && !model.running && model.messages.contains(where: { $0.type == "user_message" }) { Button("回退上一轮…", systemImage: "arrow.uturn.backward") { confirmRollback = true } }
            Divider()
            Button("所有命令", systemImage: "command") { open("commands") }
            Button("我的提问 ⇧⌘H", systemImage: "text.bubble", action: showHistory)
        } label: {
            Image(systemName: "plus").font(.system(size: 16, weight: .regular)).foregroundStyle(Color.primary.opacity(0.7)).frame(width: 32, height: 32).contentShape(Circle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("附件、Skill、MCP 与更多命令").accessibilityLabel("更多操作")
    }
    @ViewBuilder private var modeChips: some View {
        if model.composer.plan { chip("Plan", symbol: "list.bullet.clipboard") { model.composer.plan = false } }
        if !model.composer.goal.isEmpty { chip("Goal", symbol: "scope", detail: model.composer.goal) { model.composer.goal = "" } }
    }
    private func chip(_ title: String, symbol: String, detail: String? = nil, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 10))
            Text(title).font(.system(size: 11, weight: .medium))
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 7, weight: .bold)).frame(width: 12, height: 12) }.buttonStyle(.plain).accessibilityLabel("关闭 " + title)
        }.foregroundStyle(Color.agentAccent).padding(.leading, 8).padding(.trailing, 5).frame(height: 24).background(Color.agentAccent.opacity(0.09), in: Capsule()).help(detail ?? title)
    }
    /// Kimi Code style: "模型 · High" with the level in the accent colour. Models are grouped by
    /// provider, and the levels the selected model advertises sit in their own section.
    private var modelControls: some View {
        Group {
            if !model.availableModels.isEmpty {
                Menu {
                    // Real values only: the current model is checked in the list, no abstract "keep" entry.
                    ModelMenuSections(models: model.availableModels, selection: Binding(get: { activeModelID }, set: { model.composer.model = $0 == currentModelID ? "" : $0 }), current: currentModelID)
                    if !effortChoices.isEmpty {
                        Section("推理强度") {
                            ForEach(effortChoices, id: \.self) { effort in
                                MenuCheck(effortLabel(effort) + (effort == currentEffort ? " · 当前" : ""), on: (model.composer.effort.isEmpty ? currentEffort : model.composer.effort) == effort) { model.composer.effort = effort == currentEffort ? "" : effort }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(modelLabel).foregroundStyle(Color.primary.opacity(0.85)).lineLimit(1).truncationMode(.middle)
                        if let effort = effortLabelText { Text("·").foregroundStyle(DS.textFaint); Text(effort).foregroundStyle(Color.agentAccent).fixedSize() }
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.textFaint)
                    }.font(.system(size: 13, weight: .medium)).padding(.horizontal, 8).frame(height: 28).frame(maxWidth: 260).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("模型与推理强度").accessibilityLabel("切换模型")
                // A level only applies to the model it was picked for.
                .onChange(of: model.composer.model) { _, _ in if !model.composer.effort.isEmpty, !effortChoices.contains(model.composer.effort) { model.composer.effort = "" } }
            }
        }
    }
    /// While a turn runs: the primary button steers the draft into it (when the
    /// Agent supports it) and a separate stop button interrupts. Idle: send.
    private var sendButton: some View {
        HStack(spacing: 6) {
            // Kimi Code keeps stop and send side by side while a turn runs: a red stop square, then send.
            if model.running {
                Button { model.stop() } label: {
                    Group { if model.stopping { ProgressView().controlSize(.mini) } else { RoundedRectangle(cornerRadius: 2.5).fill(Color(red: 0.9, green: 0.22, blue: 0.2)).frame(width: 11, height: 11) } }
                        .frame(width: 32, height: 32).background(Color.primary.opacity(0.06), in: Circle()).contentShape(Circle())
                }.buttonStyle(.plain).disabled(model.stopping).help("停止当前任务 ⌘.").accessibilityLabel("停止任务")
            }
            if model.running && model.capabilities.steer == true {
                Button(action: submit) {
                    Group { if model.sending { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold)) } }
                        .foregroundStyle(model.canSteer ? Color.white : Color.secondary.opacity(0.5)).frame(width: 32, height: 32).background(model.canSteer ? Color.agentAccent : Color.primary.opacity(0.06), in: Circle())
                }.buttonStyle(.plain).disabled(!model.canSteer).help("追加到正在运行的任务 ⌘↩").accessibilityLabel("追加指令")
            } else {
                Button(action: submit) {
                    Group { if model.sending { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold)) } }
                        .foregroundStyle(canSend ? Color.white : Color.secondary.opacity(0.5)).frame(width: 32, height: 32).background(canSend ? Color.agentAccent : Color.primary.opacity(0.06), in: Circle())
                }.buttonStyle(.plain).disabled(!canSend).help("发送消息 ⌘↩").accessibilityLabel("发送消息")
            }
        }
    }
    private func controlLabel(_ title: String) -> some View {
        HStack(spacing: 4) { Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.primary.opacity(0.85)).lineLimit(1).truncationMode(.middle); Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.textFaint) }.padding(.horizontal, 8).frame(height: 28).frame(maxWidth: 200).contentShape(Rectangle())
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
        VStack(alignment: .leading, spacing: 14) { @Bindable var model = model; Label("持续目标", systemImage: "scope").font(.headline); TextField("想要完成什么？", text: $model.composer.goal, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(3...6); Text("随下一条消息交给 Agent 持续推进。").font(.caption).foregroundStyle(.secondary); HStack { Button("清空") { model.composer.goal = "" }; Spacer(); Button("完成") { showGoal = false; focusToken += 1 }.buttonStyle(.borderedProminent) } }.padding(20).frame(width: 360)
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
        if id.hasPrefix("model:") { let value = String(id.dropFirst(6)); model.composer.model = value == currentModelID ? "" : value; return }
        if id.hasPrefix("permission:") { let value = String(id.dropFirst(11)); model.composer.permission = value == currentPermission ? "" : value; return }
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
