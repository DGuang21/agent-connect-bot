import SwiftUI

struct AIModelsSettingsView: View {
    @Environment(AppModel.self) var model
    var store: DirectAIStore
    @State private var form = DirectAIProfile()
    @State private var status = ""
    @State private var failed = false
    @State private var checking = false
    @State private var removing = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("在新对话里选这里的模型，可以直接对话，也可以让 AI 查找已接入的设备、项目和对话并下发任务。").font(.system(size: 12)).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    if !store.profiles.isEmpty {
                        Picker("已配置模型", selection: Binding(get: { form.id }, set: { id in if let value = store.profiles.first(where: { $0.id == id }) { form = value; status = "" } })) {
                            if !store.profiles.contains(where: { $0.id == form.id }) { Text("新模型").tag(form.id) }
                            ForEach(store.profiles) { Text($0.name).tag($0.id) }
                        }
                    }
                    Spacer()
                    Button("添加模型", systemImage: "plus") { form = DirectAIProfile(); status = "" }
                }
                VStack(alignment: .leading, spacing: 15) {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles").font(.system(size: 14)).foregroundStyle(Color.purple).frame(width: 32, height: 32).background(Color.purple.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(form.name.isEmpty ? "新模型" : form.name).font(.system(size: 14, weight: .semibold))
                            Text(form.model.isEmpty ? "填写 OpenAI 兼容接口的地址、模型 ID 和 API Key" : form.model).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ToneBadge(text: store.profiles.contains(where: { $0.id == form.id }) ? "已保存" : "未保存", tone: store.profiles.contains(where: { $0.id == form.id }) ? .ok : .idle)
                    }
                    Divider().opacity(0.6)
                    field("名称") { TextField("例如：我的 DeepSeek / 私有模型", text: $form.name) }
                    field("API 地址") { TextField("https://api.example.com/v1", text: $form.baseURL) }
                    Text("支持 OpenAI 兼容的 Chat Completions 接口与工具调用。本机服务可使用 localhost 地址。").font(.caption).foregroundStyle(.secondary)
                    field("模型 ID") { TextField("服务提供商的模型 ID", text: $form.model) }
                    field("API Key") { SecureField("仅保存在本机钥匙串", text: $form.apiKey) }
                    HStack { Text("上下文窗口（可选）").font(.callout); Spacer(); TextField("0", value: $form.contextWindow, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 120); Text("tokens").foregroundStyle(.secondary) }
                    Toggle("请求返回 Token 用量", isOn: Binding(get: { form.requestUsage != false }, set: { form.requestUsage = $0 })).font(.callout).help("用于统计实际消耗；不兼容 stream_options 的服务可关闭。")
                    Text("填 0 表示未知，不估算容量。仅在服务返回 token 用量后显示上下文比例。").font(.caption).foregroundStyle(.secondary)
                }.textFieldStyle(.roundedBorder).settingsCard()
                HStack {
                    if store.profiles.contains(where: { $0.id == form.id }) { Button("移除配置", role: .destructive) { removing = true }.disabled(checking) }
                    Spacer()
                    if checking { ProgressView().controlSize(.small) }
                    Button("测试连接") { check() }.disabled(checking)
                    Button("保存") { save() }.buttonStyle(.borderedProminent).disabled(checking)
                }
                if !status.isEmpty { Label(status, systemImage: failed ? "exclamationmark.circle" : "checkmark.circle").font(.callout).foregroundStyle(failed ? Color.orange : Color.secondary) }
                if let notice = store.notice { Text(notice).font(.caption).foregroundStyle(.orange) }
                Text("该模型会收到你在此模式下发送的消息，以及调度时所需的设备、项目或对话内容。AI 模型配置独立于 Codex / Kimi 等 Agent 账号。外部 MCP 访问仍由「AI 接入」设置控制。").font(.caption).foregroundStyle(.secondary)
                Text("调度记录保存在本机。任务执行与工具审批仍发生在目标 Agent 中，可以从任务卡片进入查看。").font(.caption).foregroundStyle(.secondary)
                if store.chats.contains(where: { $0.archived == true }) {
                    DisclosureGroup("已归档的 AI 对话") { ForEach(store.chats.filter { $0.archived == true }) { chat in HStack { Text(chat.title).lineLimit(1); Spacer(); Button("恢复") { do { _ = try store.manage(chat.id, action: "restore", value: "") } catch { status = error.localizedDescription; failed = true } } }.padding(.vertical, 5) } }
                }
            }.padding(.horizontal, 24).padding(.vertical, 18)
        }.onAppear { if let first = store.profiles.first { form = first } }
            .confirmationDialog("移除此模型配置？", isPresented: $removing) { Button("移除配置", role: .destructive) { do { try store.deleteProfile(form.id); form = store.profiles.first ?? DirectAIProfile(); status = "配置已移除，对话记录已保留。"; failed = false } catch { status = error.localizedDescription; failed = true } } }
    }
    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View { VStack(alignment: .leading, spacing: 7) { Text(label).font(.callout.weight(.medium)); content().accessibilityLabel(label) } }
    private func save() {
        do {
            form.name = form.name.trimmingCharacters(in: .whitespacesAndNewlines); form.baseURL = form.baseURL.trimmingCharacters(in: .whitespacesAndNewlines); form.model = form.model.trimmingCharacters(in: .whitespacesAndNewlines); form.apiKey = form.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            try store.saveProfile(form); status = "已保存，可在新对话的 Agent 选项中选择。"; failed = false
            if model.newTarget == "assistant" || model.newTarget.isEmpty { model.newTarget = "ai:" + form.id }
        } catch { status = error.localizedDescription; failed = true }
    }
    private func check() {
        checking = true; status = ""
        let profile = form
        Task { defer { checking = false }; do { try await store.check(profile); status = "模型已正常返回回复。"; failed = false } catch { status = error.localizedDescription; failed = true } }
    }
}

struct DirectAIChatView: View {
    @Environment(AppModel.self) var model
    var store: DirectAIStore
    let chatID: String
    var windowControls = false
    @State private var height: CGFloat = 38
    @State private var showHistory = false
    @State private var jumpID: String?
    @State private var highlightedID: String?
    @State private var focused = false
    @State private var followsBottom = true
    private var chat: DirectAIChat? { store.chat(chatID) }
    private var profile: DirectAIProfile? { store.profiles.first { $0.id == chat?.profileID } }
    private var active: Bool { store.running.contains(chatID) }
    private var draft: Binding<String> { Binding(get: { store.drafts[chatID] ?? "" }, set: { store.drafts[chatID] = $0 }) }
    private var messages: [ChatMessage] { (chat?.items ?? []).filter { !$0.text.isEmpty || $0.role != "assistant" }.map(\.message) }
    private var blocks: [ChatBlock] { ChatBlock.group(messages) }
    private var canSend: Bool { !active && profile != nil && (!model.currentExcerpts.isEmpty || !draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
    var body: some View {
        if let chat {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    if !windowControls && model.compactConversationList { HeaderIconButton(symbol: "sidebar.left", title: "显示对话列表 ⌘\\") { model.compactConversationList = false } }
                    AgentMark(provider: "assistant", size: 24)
                    VStack(alignment: .leading, spacing: 4) { Text(chat.title).font(.system(size: 13, weight: .semibold)).lineLimit(1); Text(chat.profileName + " · " + chat.model).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                    Spacer()
                    SideChatButton()
                    DispatchTasksButton(source: chatID)
                    Button { showHistory = true } label: { Label("查找", systemImage: "magnifyingglass").font(.system(size: 11)) }.buttonStyle(QuietButtonStyle()).keyboardShortcut("f", modifiers: [.command, .shift]).popover(isPresented: $showHistory) { ChatHistoryView(messages: messages) { id in showHistory = false; followsBottom = false; jumpID = id }.environment(model).environment(model.chat) }
                    QuietIconButton(symbol: "slider.horizontal.3", title: "AI 模型设置") { model.settingsTab = "models"; model.connectionsPresented = true }
                }.padding(.leading, windowControls ? DS.trafficLightInset : model.dualColumnMode && model.compactConversationList ? DS.trafficLightInset - DS.Rail.width : 24).padding(.trailing, 24).frame(height: DS.headerHeight).windowDragArea()
                Divider().opacity(0.45)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 26) {
                            ForEach(blocks) { block in
                                Group {
                                    if block.isUser, let item = block.items.first { MessageView(item: item, provider: "assistant").equatable().chatHighlight(highlightedID == item.id).id(item.id) }
                                    else { AgentResponseView(block: block, provider: "assistant", running: active && block.id == blocks.last?.id, revealID: highlightedID).equatable() }
                                }.id("block/" + block.id)
                            }
                            DispatchInlineSummary(source: chatID)
                            ForEach(chat.items.filter { $0.taskID != nil }) { item in
                                if let taskID = item.taskID { Button { model.select(taskID) } label: { Label("打开执行对话", systemImage: "arrow.up.right.square").font(.system(size: 11)) }.buttonStyle(.plain).foregroundStyle(Color.agentAccent) }
                            }
                            if active { HStack(spacing: 8) { ProgressView().controlSize(.mini); Text(store.stopping.contains(chatID) ? "正在停止调度…" : "AI 正在处理…").font(.caption).foregroundStyle(.secondary) } }
                            if let error = chat.error { HStack(alignment: .top) { Label(error, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.orange); Spacer(); QuietIconButton(symbol: "xmark", title: "关闭提示") { store.clearError(chatID) } }.padding(12).background(Color.orange.opacity(0.045), in: RoundedRectangle(cornerRadius: 9)) }
                            Color.clear.frame(height: 1).id("bottom")
                        }.padding(28).frame(maxWidth: 808).frame(maxWidth: .infinity)
                            .background(ChatScrollSensor { atBottom in if followsBottom != atBottom { followsBottom = atBottom } })
                    }.transcriptSelection(conversation: chatID, activity: { if $0 { followsBottom = false } })
                        .onChange(of: chat.items.last?.text) { _, _ in if followsBottom { proxy.scrollTo("bottom", anchor: .bottom) } }
                        .onChange(of: chat.items.count) { _, _ in if followsBottom { proxy.scrollTo("bottom", anchor: .bottom) } }
                        .onChange(of: jumpID) { _, id in
                            if id == "bottom" { followsBottom = true; highlightedID = nil; proxy.scrollTo("bottom", anchor: .bottom); jumpID = nil; return }
                            guard let id, let block = blocks.first(where: { $0.items.contains { $0.id == id } }) else { return }
                            followsBottom = false; highlightedID = id; proxy.scrollTo("block/" + block.id, anchor: .top)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { if highlightedID == id { proxy.scrollTo(id, anchor: .top) } }; jumpID = nil
                        }
                        .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
                        .overlay(alignment: .bottomTrailing) { if !followsBottom { QuietIconButton(symbol: "arrow.down", title: "回到最新消息") { followsBottom = true; proxy.scrollTo("bottom", anchor: .bottom) }.padding(16) } }
                }
                VStack(spacing: 8) {
                    VStack(spacing: 10) {
                        MainExcerptTray()
                        ZStack(alignment: .topLeading) { if draft.wrappedValue.isEmpty { Text("继续对话，或让 AI 调度任务…").font(.system(size: 14)).foregroundStyle(.tertiary).padding(.leading, 5).padding(.top, 6).allowsHitTesting(false) }; NativeMessageEditor(text: draft, height: $height, focused: $focused, onSend: send, focusToken: model.composerFocusToken).frame(height: height) }
                        HStack(spacing: 12) {
                            Label("AI 调度", systemImage: "sparkles").font(.system(size: 11)).foregroundStyle(.secondary)
                            Spacer()
                            ContextIndicator(usage: (profile?.contextWindow ?? 0) > 0 ? chat.tokens.map { ContextUsage(used: $0, total: Double(profile!.contextWindow), estimated: false) } : nil)
                            if active { QuietIconButton(symbol: "stop.fill", title: "停止调度") { store.stop(chatID) }.disabled(store.stopping.contains(chatID)) }
                            else { Button(action: send) { Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold)).foregroundStyle(canSend ? Color.white : Color.secondary.opacity(0.5)).frame(width: 30, height: 30).background(canSend ? Color.agentAccent : Color.primary.opacity(0.055), in: Circle()) }.buttonStyle(.plain).disabled(!canSend).accessibilityLabel("发送给 AI") }
                        }
                    }.padding(13).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 17)).overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(focused ? Color.agentAccent.opacity(0.35) : Color.primary.opacity(0.12)))
                    HStack(spacing: 10) {
                        Button { showHistory = true } label: { Label("我的提问", systemImage: "text.bubble") }
                        Button { navigateQuestion(-1) } label: { Image(systemName: "chevron.up").frame(width: 20, height: 18) }.help("定位上一个提问")
                        Button { navigateQuestion(1) } label: { Image(systemName: "chevron.down").frame(width: 20, height: 18) }.help("下一个提问或回到最新")
                        Spacer(); Text("⌘↩ 发送 · ↩ 换行")
                    }.buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 5)
                }.padding(.horizontal, 28).padding(.bottom, 10).padding(.top, 10).frame(maxWidth: 808).frame(maxWidth: .infinity)
            }.background(Color.workspaceCanvas).onChange(of: chatID) { _, _ in followsBottom = true; highlightedID = nil; jumpID = nil; showHistory = false }
        }
    }
    private func navigateQuestion(_ direction: Int) {
        let questions = messages.filter { $0.type == "user_message" }; guard !questions.isEmpty else { return }
        let current = questions.firstIndex { $0.id == highlightedID }
        let next = current.map { $0 + direction } ?? (direction < 0 ? questions.count - 1 : questions.count)
        jumpID = next >= questions.count ? "bottom" : questions[max(0, next)].id
    }
    private func send() {
        guard canSend else { return }
        let excerpts = model.currentExcerpts
        store.send(ChatExcerpt.prompt(draft.wrappedValue, excerpts: excerpts), to: chatID)
        guard store.running.contains(chatID) else { return }
        model.removeExcerpts(excerpts, from: chatID)
        draft.wrappedValue = ""
        followsBottom = true
    }
}
