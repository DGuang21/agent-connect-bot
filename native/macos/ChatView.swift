import SwiftUI
import AppKit

extension ChatMessage {
    private static let questionReply = try! NSRegularExpression(pattern: #"<send_user_message_question_reply>\s*([\s\S]*?)\s*</send_user_message_question_reply>"#)
    /// Codex records answers to `request_user_input` as a tagged JSON user message.
    var questionAnswers: [(question: String, answer: String)]? {
        guard type == "user_message", let match = Self.questionReply.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range(at: 1), in: text),
              let data = String(text[range]).data(using: .utf8), let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        let answers = rows.compactMap { row -> (String, String)? in
            let answer = row["answer"] as? String ?? (row["answers"] as? [String])?.joined(separator: "、") ?? ""
            return answer.isEmpty ? nil : (row["question"] as? String ?? "问题", answer)
        }
        return answers.isEmpty ? nil : answers
    }
    private static let browserDirective = try! NSRegularExpression(pattern: #"^::browser-complete\{title="([^"\n]*)"\}\s*$"#)
    var browserCompletion: String? {
        guard type == "assistant_message", let match = Self.browserDirective.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
    var isChildAgent: Bool { type == "subagent" || (type == "tool_call" && ["Agent", "Task", "spawn_agent"].contains(name)) }
    var isActivity: Bool { !isChildAgent && (!["assistant_message", "user_message"].contains(type) || browserCompletion != nil) }
    private static let dispatchFence = try! NSRegularExpression(pattern: #"\n?```agent-connect[ \t]*\n[\s\S]*?\n```[ \t]*"#)
    /// The reply as the person reads it: `agent-connect` blocks are shown as a request card instead.
    var proseWithoutDispatch: String {
        guard !dispatchRequests.isEmpty else { return text }
        return Self.dispatchFence.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
typealias ChatBlock = TranscriptBlock<ChatMessage>

struct ChatDetail: View {
    @Environment(AppModel.self) var model
    @Environment(ConversationState.self) private var chat
    /// The chat is the leftmost pane while a preview is open, so it sits under the traffic lights.
    var windowControls: Bool { model.artifact != nil && !model.artifactExpanded }
    /// Clears the traffic lights when the chat starts under them (preview open, or only the 56 pt rail beside it).
    private var headerLeading: CGFloat {
        if windowControls { return DS.trafficLightInset }
        if model.dualColumnMode && model.compactConversationList { return DS.trafficLightInset - DS.Rail.width }
        return 16
    }
    @State private var followsBottom = true
    @State private var showHistory = false
    @State private var inspectorTab: ConversationInspector.Tab = .changes
    @State private var inspectorWidth: CGFloat = CGFloat(UserDefaults.standard.object(forKey: "chat.inspectorWidth") as? Double ?? 320)
    @State private var followTask: Task<Void, Never>?
    @State private var selectingText = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var jumpID: String?
    @State private var highlightedID: String?
    /// Only the newest blocks are laid out. Switching to a long conversation
    /// used to measure and typeset every block before the first frame.
    @State private var shownBlocks = ChatDetail.blockPage
    static let blockPage = 40
    /// Conversation the window belongs to; blocks that arrive later in it widen
    /// the window so the rows being read never shift out from under the reader.
    @State private var windowKey: String?
    private var windowStart: Int { max(0, model.chatBlocks.count - shownBlocks) }
    private func jump(to id: String?, _ proxy: ScrollViewProxy) {
        if id == "bottom" { followsBottom = true; highlightedID = nil; proxy.scrollTo("bottom", anchor: .bottom); jumpID = nil; return }
        guard let id, let index = model.chatBlocks.firstIndex(where: { $0.items.contains { $0.id == id } }) else { return }
        let block = model.chatBlocks[index], hidden = index < windowStart
        followsBottom = false; highlightedID = id
        if hidden { revealEarlier(through: index) }
        // A revealed block needs one layout pass before it can be scrolled to.
        DispatchQueue.main.asyncAfter(deadline: .now() + (hidden ? 0.05 : 0)) { guard highlightedID == id else { return }; proxy.scrollTo("block/" + block.id, anchor: .top) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (hidden ? 0.2 : 0.15)) { if highlightedID == id { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .top) } } }
        jumpID = nil
    }
    private func showEarlier(_ proxy: ScrollViewProxy) {
        followsBottom = false
        let blocks = model.chatBlocks, start = windowStart
        guard blocks.indices.contains(start) else { return }
        let anchor = blocks[start].id
        revealEarlier()
        DispatchQueue.main.async { proxy.scrollTo("block/" + anchor, anchor: .top) }
    }
    private func trackBlocks(_ old: Int, _ new: Int) {
        if windowKey != model.selectedID { windowKey = model.selectedID; shownBlocks = Self.blockPage }
        else if new > old { shownBlocks += new - old }
    }
    private func revealEarlier(through index: Int? = nil) {
        let blocks = model.chatBlocks
        let target = index.map { blocks.count - $0 + 4 } ?? shownBlocks + Self.blockPage
        shownBlocks = max(shownBlocks, min(blocks.count, target))
    }
    var body: some View {
        GeometryReader { area in
            let parent = model.selected
            let thread = parent.flatMap { model.sideParent == $0.id ? model.sideThreads[$0.id] : nil }
            let child = thread == nil ? model.childPanel : nil
            let panel = thread != nil || child != nil
            let wide = area.size.width >= 800
            let width = wide ? min(440, max(310, area.size.width * 0.36)) : min(area.size.width, 400)
            ZStack(alignment: .trailing) {
                mainConversation.padding(.trailing, wide && panel ? width : 0)
                    .accessibilityHidden(!wide && panel)
                if panel, let parent {
                    if !wide {
                        Color.black.opacity(0.12).onTapGesture { model.closeSideChat(); model.childPanel = nil }.accessibilityHidden(true)
                    }
                    if let thread { SideChatPane(parent: parent, thread: thread).frame(width: width).id(parent.id) }
                    else if let child { SubagentPane(key: child, parent: parent.id).frame(width: width).id(child) }
                }
            }.animation(.easeOut(duration: 0.18), value: panel)
        }
    }
    @ViewBuilder private var mainConversation: some View {
        if let id = model.selectedID, model.directAI.chat(id) != nil {
            DirectAIChatView(store: model.directAI, chatID: id, windowControls: windowControls)
        } else if let selected = model.selected {
            GeometryReader { area in
                let minimumChat: CGFloat = 560, minimumInspector = InspectorResizeHandle.minimum
                let maximumInspector = area.size.width - minimumChat - 1
                let sideBySide = maximumInspector >= minimumInspector
                HStack(spacing: 0) {
                    if !model.inspectorOpen || model.sideParent != nil || model.childPanel != nil || sideBySide { transcript(selected).historyNavigation(parent: selected.id, leading: headerLeading) }
                    if model.inspectorOpen && model.sideParent == nil && model.childPanel == nil {
                        if sideBySide { InspectorResizeHandle(width: $inspectorWidth, maximum: maximumInspector) }
                        ConversationInspector(selected: selected, tab: $inspectorTab, leadingInset: !sideBySide && windowControls ? DS.trafficLightInset - Floating.inset : 8) { model.inspectorOpen = false }
                            .environment(model).environment(model.chat)
                            .frame(width: sideBySide ? min(maximumInspector, max(minimumInspector, inspectorWidth)) : area.size.width)
                    }
                }
            }.navigationTitle("")
            .onChange(of: inspectorWidth) { _, width in UserDefaults.standard.set(Double(width), forKey: "chat.inspectorWidth") }
        } else {
            NewConversationView()
        }
    }
    /// Floating title and action capsules over the transcript, which scrolls underneath (Telegram-style).
    private func header(_ selected: AgentConversation) -> some View {
        HStack(spacing: 6) {
            // The collapse button lives in the sidebar's own title row; once the list is hidden it moves here.
            if !windowControls && model.compactConversationList { HeaderIconButton(symbol: "sidebar.left", title: "显示对话列表 ⌘\\") { model.compactConversationList = false } }
            // Breadcrumb like Kimi Code: project / conversation, then a menu of conversation actions.
            HStack(spacing: 6) {
                if !selected.project.isEmpty {
                    Text(selected.project).font(.system(size: 14)).foregroundStyle(DS.textMuted).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180, alignment: .leading).fixedSize(horizontal: true, vertical: false).layoutPriority(-1)
                    Text("/").font(.system(size: 14)).foregroundStyle(DS.textFaint)
                }
                Text(selected.title.isEmpty ? "新对话" : selected.title).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.primary.opacity(0.9)).lineLimit(1).help(selected.title)
                Menu { ConversationMenu(item: selected).environment(model) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).foregroundStyle(DS.textMuted).frame(width: 26, height: 26).contentShape(Rectangle())
                }.menuStyle(.button).buttonStyle(QuietButtonStyle()).menuIndicator(.hidden).fixedSize().help("对话操作")
                if model.connection != "已连接" { StatusPill(text: model.connection.isEmpty ? "正在连接" : model.connection, color: .orange, spinning: model.connection.contains("连接")).lineLimit(1) }
            }.padding(.leading, 14).padding(.trailing, 4).frame(height: 36).glassCapsule().layoutPriority(1)
            Spacer(minLength: 8)
            HStack(spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    AgentMark(provider: selected.provider, size: 14)
                    Text(model.deviceName(selected.deviceId).replacingOccurrences(of: ".local", with: "")).lineLimit(1).fixedSize()
                }.font(.system(size: 12)).foregroundStyle(DS.textMuted).padding(.horizontal, 8).frame(height: 26).background(Color.primary.opacity(0.04), in: Capsule())
                AgentMark(provider: selected.provider, size: 16).frame(width: 26, height: 26)
            }.help(model.agentName(selected.provider) + " · " + model.deviceName(selected.deviceId)).layoutPriority(-1)
            if let issue = model.readSyncIssues[selected.id] {
                HeaderIconButton(symbol: "icloud.slash", title: "已读状态尚未同步，点击重试。\n" + issue, tint: .orange) { model.retryReadSync(selected) }
            }
            if model.connection != "已连接" {
                HeaderIconButton(symbol: "arrow.clockwise", title: "重新连接当前对话") { model.action("select", ["key": selected.id, "force": true]) }
            } else {
                HeaderIconButton(symbol: "arrow.clockwise", title: "刷新会话状态") { model.action("retryDevice", ["id": selected.deviceId]); if model.readSyncIssues[selected.id] != nil { model.retryReadSync(selected) } }
            }
            SideChatButton()
            HeaderIconButton(symbol: "magnifyingglass", title: "搜索与定位消息 ⇧⌘F") { showHistory.toggle() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .popover(isPresented: $showHistory, arrowEdge: .bottom) {
                    ChatHistoryView(messages: model.messages) { id in showHistory = false; followsBottom = false; jumpID = id }.environment(model).environment(model.chat)
                }
            // One toggle opens the inspector (改动 / 终端 / 工件 / 调度) beside the chat.
            if !model.inspectorOpen {
                let pending = model.chat.changedFileCount
                Button { withAnimation(.easeOut(duration: 0.18)) { model.inspectorOpen = true } } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sidebar.right").font(.system(size: 13))
                        if pending > 0 { Text("\(pending)").font(.system(size: 11, weight: .medium)).monospacedDigit() }
                    }.foregroundStyle(.secondary).padding(.horizontal, pending > 0 ? 8 : 0).frame(minWidth: 28, minHeight: 28)
                }.buttonStyle(QuietButtonStyle()).help(pending > 0 ? "\(pending) 个文件有改动 · 改动、终端、工件与调度 ⌥⌘I" : "改动、终端、工件与调度 ⌥⌘I")
                    .accessibilityLabel("打开检查器").keyboardShortcut("i", modifiers: [.command, .option])
            }
            }.padding(.horizontal, 5).frame(height: 36).glassCapsule()
        }.padding(.leading, headerLeading).padding(.trailing, 12).frame(height: DS.headerHeight).windowDragArea()
    }
    private func transcript(_ selected: AgentConversation) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if windowStart > 0 {
                            EarlierBlocksButton(count: min(windowStart, Self.blockPage)) { showEarlier(proxy) }
                        } else if model.hasMoreHistory { HStack { Spacer(); Button { followsBottom = false; model.older() } label: { HStack(spacing: 6) { if model.olderBusy { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.up").font(.system(size: 10, weight: .semibold)) }; Text(model.olderBusy ? "正在加载…" : "查看更早的消息") }.font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 12).frame(height: 28).background(Color.primary.opacity(0.045), in: Capsule()).overlay(Capsule().strokeBorder(Color.primary.opacity(0.06))) }.buttonStyle(.plain).disabled(model.olderBusy); Spacer() }.padding(.top, 4) }
                        if model.messages.isEmpty {
                            if model.connection == "正在连接" || model.connection == "正在重连" { ChatSkeleton() } else {
                            VStack(spacing: 10) {
                                AgentMark(provider: selected.provider, size: 40).padding(.bottom, 4)
                                Text(model.connection == "已连接" ? (model.capabilities.note == nil ? "开始和 \(model.agentName(selected.provider)) 对话" : "已连接到原会话") : "正在同步消息").font(.system(size: 17, weight: .semibold))
                                Text(model.connection == "已连接" ? model.capabilities.note ?? "任务会在 \(model.deviceName(selected.deviceId).replacingOccurrences(of: ".local", with: "")) 上执行。" : model.connection).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            }.frame(maxWidth: .infinity).padding(.vertical, 90)
                            }
                        }
                        // A copied window: rows still being torn down after the
                        // transcript shrank must never index into the live array.
                        let window = Array(model.chatBlocks.suffix(shownBlocks)), firstID = window.first?.id, lastID = window.last?.id
                        ForEach(window) { block in
                            Group {
                                if block.isUser, let item = block.items.first {
                                    MessageView(item: item, provider: selected.provider).equatable().id(item.id)
                                        .chatHighlight(highlightedID == item.id)
                                        .padding(.top, block.id == firstID ? 0 : 12)
                                } else {
                                    AgentResponseView(block: block, provider: selected.provider, running: model.running && block.id == lastID, revealID: highlightedID,
                                                      turnDiff: model.turnDiffs[block.items.first?.turnID ?? ""], openChanges: { inspectorTab = .changes; model.inspectorOpen = true },
                                                      turnTime: model.turnTimes[block.items.first?.turnID ?? ""]).equatable()
                                }
                            }.id("block/" + block.id)
                        }
                        DispatchInlineSummary(source: selected.id)
                        ForEach(model.interactions) { interaction in InteractionView(interaction: interaction).environment(model) }
                        if model.running && model.interactions.isEmpty { ThinkingIndicator(provider: selected.provider) }
                        Color.clear.frame(height: 1).id("bottom")
                    }.padding(.horizontal, 32).padding(.top, DS.headerHeight + 20).padding(.bottom, 28).frame(maxWidth: DS.readingWidth + 64).frame(maxWidth: .infinity)
                        .background(ChatScrollSensor { atBottom in if followsBottom != atBottom { followsBottom = atBottom } })
                }
                // A fresh scroll view per conversation: reusing one kept the previous
                // transcript's offset, which can land past the end of a shorter one (blank chat).
                .id(selected.id)
                .scrollIndicators(.hidden)
                // Selected text highlights in the web's light blue, not the purple accent.
                .tint(DS.textSelection)
                .transcriptSelection(conversation: selected.id) { active in
                    if selectingText != active { selectingText = active }
                }
                // Bottom anchoring applies to the initial offset only. Anchoring size changes
                // too makes the lazy stack lay out backwards from its end on every pass; rows at
                // the viewport edge then flip between estimated and measured heights and the
                // transcript oscillates while scrolled to the bottom. New output is followed
                // explicitly below, at most once per frame.
                .initialBottomAnchor()
                .overlay(alignment: .top) {
                    header(selected)
                        .background(alignment: .top) { LinearGradient(colors: [Color.workspaceCanvas, Color.workspaceCanvas.opacity(0.85), Color.workspaceCanvas.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: DS.headerHeight + 16).allowsHitTesting(false) }
                }
                .overlay(alignment: .bottom) { if !followsBottom && !model.messages.isEmpty { Button { followsBottom = true; withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) } } label: { Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary).frame(width: 38, height: 38).contentShape(Circle()).glassCapsule() }.buttonStyle(.plain).help("回到最新消息").padding(.bottom, 12).transition(.opacity.combined(with: .scale(scale: 0.9))) } }
                // Opening or closing a side panel rewraps every paragraph and changes the content height;
                // a reader at the latest message stays there instead of drifting into older text.
                .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { _ in
                    guard followsBottom else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { if followsBottom { proxy.scrollTo("bottom", anchor: .bottom) } }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if followsBottom { proxy.scrollTo("bottom", anchor: .bottom) } }
                }
                .onChange(of: model.messages.last?.text) { _, _ in scheduleFollow(selected.id, proxy) }
                .onChange(of: model.messages.count) { _, _ in scheduleFollow(selected.id, proxy) }
                .onChange(of: model.running) { _, _ in scheduleFollow(selected.id, proxy) }
                .onChange(of: model.interactions.count) { _, _ in scheduleFollow(selected.id, proxy) }
                .onDisappear { followTask?.cancel(); followTask = nil }
                .modifier(TranscriptWindowTracking(blockCount: model.chatBlocks.count, selectedID: model.selectedID, jumpID: jumpID,
                                                   blocksChanged: trackBlocks, selectionChanged: { followTask?.cancel(); followTask = nil; selectingText = false; followsBottom = true; jumpID = nil; highlightedID = nil; showHistory = false; shownBlocks = Self.blockPage },
                                                   jump: { jump(to: $0, proxy) }, appear: { scheduleFollow(selected.id, proxy) }))
            }
            // Text fades out into the composer instead of being cut at its edge.
            LinearGradient(colors: [Color.workspaceCanvas.opacity(0), Color.workspaceCanvas], startPoint: .top, endPoint: .bottom)
                .frame(height: 28).padding(.top, -28).allowsHitTesting(false)
            if let reason = model.capabilities.readOnly {
                Label(reason, systemImage: "eye").font(.system(size: 13)).foregroundStyle(DS.textMuted)
                    .padding(.horizontal, 16).frame(height: 40).background(.regularMaterial, in: Capsule()).overlay(Capsule().strokeBorder(DS.hairline))
                    .padding(.bottom, 18).padding(.top, 4)
            } else {
                ComposerView(draftStore: model.draftStore, showHistory: { showHistory = true }, previousQuestion: { navigateQuestion(-1) }, nextQuestion: { navigateQuestion(1) }).environment(model).environment(model.chat)
            }
        }.frame(maxWidth: .infinity)
            // The transcript is a sheet of paper on the coloured backdrop: rounded, lifted, white.
            .background(Color.workspaceCanvas, in: Floating.shape)
            .clipShape(Floating.shape)
            .shadow(color: .black.opacity(0.04), radius: 18, y: 6)
            .padding(.vertical, Floating.inset).padding(.horizontal, 4)
    }
    private func scheduleFollow(_ key: String, _ proxy: ScrollViewProxy) {
        guard followsBottom, !selectingText, model.sideParent == nil, followTask == nil else { return }
        followTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
            followTask = nil
            guard followsBottom, !selectingText, model.selectedID == key, model.sideParent == nil else { return }
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }
    private func navigateQuestion(_ direction: Int) {
        let questions = model.messages.filter { $0.type == "user_message" }
        guard !questions.isEmpty else { return }
        let current = questions.firstIndex { $0.id == highlightedID }
        let next = current.map { $0 + direction } ?? (direction < 0 ? questions.count - 1 : questions.count)
        if next >= questions.count { jumpID = "bottom" }
        else { followsBottom = false; jumpID = questions[max(0, next)].id }
    }
}
/// Selection, jump and window bookkeeping for the transcript, kept out of the
/// chat body so its modifier chain stays within the type checker's budget.
struct TranscriptWindowTracking: ViewModifier {
    let blockCount: Int
    let selectedID: String?
    let jumpID: String?
    let blocksChanged: (Int, Int) -> Void
    let selectionChanged: () -> Void
    let jump: (String?) -> Void
    let appear: () -> Void
    func body(content: Content) -> some View {
        content
            .onChange(of: blockCount) { old, new in blocksChanged(old, new) }
            .onChange(of: selectedID) { _, _ in selectionChanged() }
            .onChange(of: jumpID) { _, id in jump(id) }
            .onAppear(perform: appear)
    }
}
/// Reveals blocks already loaded but outside the rendered window.
struct EarlierBlocksButton: View {
    let count: Int
    let action: () -> Void
    var body: some View {
        HStack {
            Spacer()
            Button(action: action) {
                HStack(spacing: 6) { Image(systemName: "arrow.up").font(.system(size: 10, weight: .semibold)); Text("显示更早的 \(count) 段") }
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 12).frame(height: 28)
                    .background(Color.primary.opacity(0.045), in: Capsule()).overlay(Capsule().strokeBorder(Color.primary.opacity(0.06)))
            }.buttonStyle(.plain)
            Spacer()
        }
    }
}
struct MessageView: View, Equatable {
    @Environment(AppModel.self) var model
    let item: ChatMessage
    let provider: String
    var showHeader = true
    @State private var expanded = false
    @State private var hovering = false
    @State private var copied = false
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.item == rhs.item && lhs.provider == rhs.provider && lhs.showHeader == rhs.showHeader }
    var body: some View {
        if let result = item.dispatchResult {
            DispatchResultRow(result: result)
        } else if let title = item.browserCompletion {
            Label("浏览器操作已完成", systemImage: "checkmark.circle").font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 7).help(title)
        } else if let answers = item.questionAnswers {
            HStack { Spacer(minLength: 80); QuestionAnswerCard(answers: answers) }
        } else if item.type == "user_message", let brief = item.handoff {
            VStack(alignment: .leading, spacing: 10) {
                HandoffBanner(brief: brief)
                if !item.text.isEmpty { HStack { Spacer(minLength: 72); PromptText(text: item.text).padding(.horizontal, 12).padding(.vertical, 10).background(DS.userBubble, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).frame(maxWidth: 600, alignment: .trailing) } }
            }
        } else if item.type == "user_message" {
            VStack(alignment: .trailing, spacing: 2) {
                HStack(alignment: .top, spacing: 0) {
                    Spacer(minLength: 72)
                    VStack(alignment: .leading, spacing: 8) {
                        if !item.attachmentNames.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(Array(item.attachmentNames.enumerated()), id: \.offset) { _, name in
                                    Label(name, systemImage: "paperclip").font(.system(size: 12)).foregroundStyle(DS.textMuted).lineLimit(1).padding(.horizontal, 8).frame(height: 24).background(DS.panel, in: Capsule())
                                }
                            }
                        }
                        PromptText(text: item.text, folded: collapsible && !expanded)
                            .fixedSize(horizontal: false, vertical: true)
                    }.padding(.horizontal, 12).padding(.top, 10).padding(.bottom, collapsible ? 44 : 10)
                        // Long prompts fold like Kimi Code: the last lines fade out above a centred 展开 capsule.
                        .overlay(alignment: .bottom) {
                            if collapsible {
                                VStack(spacing: 0) {
                                    if !expanded { LinearGradient(colors: [DS.userBubble.opacity(0), DS.userBubble], startPoint: .top, endPoint: .bottom).frame(height: 36).allowsHitTesting(false) }
                                    Button { withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() } } label: {
                                        HStack(spacing: 4) { Text(expanded ? "收起" : "展开"); Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(expanded ? 180 : 0)) }
                                            .font(.system(size: 12.5)).foregroundStyle(Color.primary.opacity(0.8)).padding(.horizontal, 14).frame(height: 28)
                                            .background(DS.panel, in: Capsule()).overlay(Capsule().strokeBorder(DS.hairline)).shadow(color: .black.opacity(0.06), radius: 3, y: 1)
                                    }.buttonStyle(.plain).padding(.bottom, 8).frame(maxWidth: .infinity).background(expanded ? Color.clear : DS.userBubble)
                                }
                            }
                        }
                        .background(DS.userBubble, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .frame(maxWidth: 600, alignment: .trailing)
                }
                messageActions(user: true)
            }.onHover { hovering = $0 }.contextMenu { Button("复制提问") { copy() }; Button("再次编辑") { model.reuseMessage(item.text) }; Button("引用到输入框") { model.reuseMessage(item.text, quote: true) }; TranscriptSelectionMenuItem() }
        } else if item.isChildAgent {
            SubagentRecord(item: item)
        } else if item.type == "assistant_message" {
            VStack(alignment: .leading, spacing: 10) {
                if showHeader { HStack(spacing: 8) { AgentMark(provider: provider, size: 20); Text(agentDisplayName(provider)).font(.system(size: 13, weight: .semibold)) } }
                if !item.proseWithoutDispatch.isEmpty { MarkdownContent(text: item.proseWithoutDispatch, fileCards: item.artifacts).foregroundStyle(Color.primary.opacity(0.9)) }
                if !item.dispatchRequests.isEmpty { DispatchRequestsRow(requests: item.dispatchRequests) }
                if !item.artifacts.isEmpty { ArtifactList(references: item.artifacts) }
            }.frame(maxWidth: .infinity, alignment: .leading).contextMenu { Button("复制回复") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.text, forType: .string) }; Button("引用到输入框") { model.reuseMessage(item.text, quote: true) }; TranscriptSelectionMenuItem() }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ChatToolRecord(item: item)
                if !item.artifacts.isEmpty { ArtifactList(references: item.artifacts) }
            }
        }
    }
    private var collapsible: Bool { item.text.prefix(601).count > 600 || item.text.filter { $0 == "\n" }.count > 9 }
    private func copy() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.text, forType: .string); copied = true }
    /// Under a prompt, right-aligned: edit, copy and the send time, revealed on hover.
    private func messageActions(user: Bool) -> some View {
        HStack(spacing: 0) {
            actionButton("pencil", "再次编辑") { model.reuseMessage(item.text) }
            actionButton(copied ? "checkmark" : "doc.on.doc", copied ? "已复制" : "复制", action: copy)
            if let sent = item.startedAt { Text(ChatFormatting.stamp(sent)).font(.system(size: 12)).monospacedDigit().padding(.leading, 4).padding(.trailing, 5).help(sent.formatted(date: .complete, time: .standard)) }
        }.foregroundStyle(DS.textFaint).padding(.trailing, -5).opacity(hovering || copied ? 1 : 0).animation(.easeOut(duration: 0.12), value: hovering)
            .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(1.5)); copied = false } }
    }
    private func actionButton(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 12)).frame(width: 24, height: 22).contentShape(Rectangle()) }.buttonStyle(QuietButtonStyle()).help(title).accessibilityLabel(title)
    }


}
struct MarkdownContent: View {
    @Environment(AppModel.self) var model
    let text: String
    var fileCards: [ArtifactReference] = []
    var body: some View {
        let parts = Self.parts(text)
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                Part(part: part, fileCards: fileCards).equatable()
            }
        }.environment(\.openURL, OpenURLAction { url in
            if url.isFileURL || url.scheme == nil || url.scheme == "sandbox" { let path = url.isFileURL ? url.path : url.absoluteString; model.previewFile(.init(path: path, title: URL(fileURLWithPath: path).lastPathComponent)); return .handled }
            return .systemAction
        })
    }
    private static let cache: NSCache<NSString, MarkdownParseBox<[ChatMarkdownBlock]>> = { let c = NSCache<NSString, MarkdownParseBox<[ChatMarkdownBlock]>>(); c.countLimit = 256; c.totalCostLimit = 8 * 1024 * 1024; return c }()
    // Whitespace-only prose renders nothing, so it is dropped with the cached parse.
    private static func parts(_ text: String) -> [ChatMarkdownBlock] {
        if let found = cache.object(forKey: text as NSString) { return found.value }
        let parts = ChatMarkdownBlock.parse(text).filter { if case let .prose(value) = $0 { return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }; return true }
        if text.utf8.count < 1 << 20 { cache.setObject(MarkdownParseBox(parts), forKey: text as NSString, cost: max(128, text.utf8.count * 2)) }
        return parts
    }
    // Finished code blocks and paragraphs compare equal while the reply streams, so only the tail re-renders.
    private struct Part: View, Equatable {
        let part: ChatMarkdownBlock
        let fileCards: [ArtifactReference]
        var body: some View {
            switch part {
            case let .code(language, text, complete): CodeBlock(part: language + "\n" + text, complete: complete)
            case let .prose(text): SelectableProse(text: prose(text)).equatable()
            }
        }
        private func prose(_ part: String) -> String {
            // Standalone file links already have a native card directly below the reply.
            part.components(separatedBy: "\n").filter { line in
                let value = line.trimmingCharacters(in: .whitespaces)
                return !fileCards.contains { value == "[\($0.title)](\($0.path))" || value == "[\($0.title)](<\($0.path)>)" }
            }.joined(separator: "\n")
        }
    }
}
struct CodeBlock: View {
    @Environment(AppModel.self) var model
    let part: String
    let complete: Bool
    @State private var expanded = false
    @State private var wrap = false
    @State private var copied = false
    @State private var hovering = false
    var body: some View {
        let split = part.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let language = String(split.first ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        let code = split.count > 1 ? String(split[1]).trimmingCharacters(in: .newlines) : part
        let lines = code.filter { $0 == "\n" }.count + 1
        // Kimi Code card: white surface, 0.5 pt border, 16 pt radius, no shadow,
        // header with the language and quiet icon actions, no divider under it.
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: CodeLanguage.symbol(language)).font(.system(size: 11)).foregroundStyle(CodeLanguage.tint(language))
                Text(CodeLanguage.title(language)).font(.system(size: 12.5)).foregroundStyle(Color.primary.opacity(0.85))
                if !complete { Text("正在生成…").font(.system(size: 11)).foregroundStyle(DS.textFaint) }
                Spacer()
                codeButton("text.word.spacing", wrap ? "取消自动换行" : "自动换行", active: wrap) { wrap.toggle() }
                if complete { codeButton("arrow.up.right.square", "在侧栏预览") { model.previewCode(code, language: language) } }
                codeButton(copied ? "checkmark" : "doc.on.doc", copied ? "已复制" : "复制代码") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string); copied = true }
            }.padding(.leading, 16).padding(.trailing, 8).frame(height: 40)
            ChatCodeView(text: String(code.prefix(100000)), language: language, wrap: wrap).frame(height: min(expanded ? 560 : 300, max(34, CGFloat(lines) * 21 + 10)))
                .padding(.leading, 3).padding(.bottom, 8)
            if lines > 14 {
                Button { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } } label: {
                    HStack(spacing: 5) { Text(expanded ? "收起" : "展开全部 \(lines) 行"); Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(expanded ? 180 : 0)) }
                        .font(.system(size: 12)).foregroundStyle(DS.textMuted).frame(maxWidth: .infinity).frame(height: 30).contentShape(Rectangle())
                }.buttonStyle(.plain).overlay(alignment: .top) { Rectangle().fill(DS.hairline).frame(height: 0.5) }
            }
        }.background(DS.codeSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(DS.strongLine, lineWidth: 0.5)).onHover { hovering = $0 }
            .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(1.5)); copied = false } }
    }
    private func codeButton(_ symbol: String, _ title: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 12)).frame(width: 26, height: 26) }.buttonStyle(QuietButtonStyle(selected: active))
            .foregroundStyle(active ? Color.agentAccent : DS.textMuted).help(title).accessibilityLabel(title)
    }
}
final class MessageTextView: NSTextView {
    var onSend: (() -> Void)?
    var onFocus: ((Bool) -> Void)?
    var onLayout: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?
    var focusToken = 0
    override func becomeFirstResponder() -> Bool { let accepted = super.becomeFirstResponder(); if accepted { onFocus?(true) }; return accepted }
    override func resignFirstResponder() -> Bool { let accepted = super.resignFirstResponder(); if accepted { onFocus?(false) }; return accepted }
    override func setFrameSize(_ newSize: NSSize) { let changed = frame.width != newSize.width; super.setFrameSize(newSize); if changed { onLayout?() } }
    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), onKey?(event) == true { return }
        if event.keyCode == 36 && event.modifierFlags.contains(.command) && !hasMarkedText() { onSend?() } else { super.keyDown(with: event) }
    }
}
struct NativeMessageEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    @Binding var focused: Bool
    let onSend: () -> Void
    var onKey: ((NSEvent) -> Bool)? = nil
    var focusToken = 0
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(); scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        let view = MessageTextView(); view.isRichText = false; view.drawsBackground = false; view.font = .systemFont(ofSize: 14); view.textColor = .labelColor; view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = NSSize(width: 0, height: 6); view.textContainer?.widthTracksTextView = true; view.isHorizontallyResizable = false; view.isVerticallyResizable = true; view.autoresizingMask = [.width]; view.delegate = context.coordinator; view.onSend = onSend
        view.onFocus = { [weak coordinator = context.coordinator] value in DispatchQueue.main.async { coordinator?.parent.focused = value } }
        view.onLayout = { [weak coordinator = context.coordinator, weak view] in guard let view else { return }; coordinator?.measure(view) }
        view.onKey = onKey
        view.setAccessibilityLabel("消息"); scroll.documentView = view; return scroll
    }
    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if let view = nsView.documentView as? MessageTextView {
            if view.string != text && !view.hasMarkedText() {
                view.string = text
                view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
                context.coordinator.measure(view)
            }
            view.onSend = onSend; view.onKey = onKey
            if view.focusToken != focusToken { view.focusToken = focusToken; DispatchQueue.main.async { [weak view] in if let view { view.window?.makeFirstResponder(view) } } }
        }
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeMessageEditor
        init(_ parent: NativeMessageEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) { if let view = notification.object as? NSTextView { parent.text = view.string; measure(view) } }
        func measure(_ view: NSTextView) {
            guard let container = view.textContainer, let layout = view.layoutManager, view.frame.width > 0 else { return }
            layout.ensureLayout(for: container)
            let height = min(220, max(38, ceil(layout.usedRect(for: container).height) + 14))
            DispatchQueue.main.async { [weak self] in guard let self, abs(self.parent.height - height) > 0.5 else { return }; self.parent.height = height }
        }
    }
}
/// Pending approval or question. Questions use Kimi's question card; approvals share
/// the same hairline card with 拒绝 · 本会话内批准 · 允许并记住 · 批准 and an optional rejection note.
/// Codex requests may set `title`, `session_scope`, `can_approve`, `approve_label`,
/// `remember_label`/`remember_detail`, `link` and `permissions_text`.
struct InteractionView: View {
    @Environment(AppModel.self) var model
    let interaction: AgentInteraction
    var body: some View {
        if interaction.request["dispatch_task"] != nil { DispatchTaskCard(interaction: interaction) }
        else if interaction.kind == "approval" { ApprovalCard(interaction: interaction) } else { QuestionCard(interaction: interaction) }
    }
}

struct ApprovalCard: View {
    @Environment(AppModel.self) var model
    let interaction: AgentInteraction
    @State private var feedback = ""
    @State private var writing = false
    @FocusState private var feedbackFocused: Bool
    private var tool: String { interaction.request["tool_name"] as? String ?? "" }
    /// Kimi and Codex accept a session-wide approval; Claude only answers once.
    private var sessionScope: Bool { ["kimi", "codex"].contains(model.selected.map { AppModel.brand($0.provider) } ?? "") && interaction.request["session_scope"] as? Bool ?? true }
    private var canApprove: Bool { interaction.request["can_approve"] as? Bool ?? true }
    private var remember: String? { (interaction.request["remember_label"] as? String).flatMap { $0.isEmpty ? nil : $0 } }
    private var link: URL? { (interaction.request["link"] as? String).flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil } }
    private var extraPermissions: [String] { tool == "权限" ? [] : interaction.request["permissions_text"] as? [String] ?? [] }
    private var title: String {
        if let title = interaction.request["title"] as? String, !title.isEmpty { return title }
        let name = tool.lowercased()
        if name.contains("shell") || name.contains("bash") || name.contains("命令") || name.contains("command") { return "运行命令？" }
        if name.contains("edit") || name.contains("write") || name.contains("patch") || name.contains("文件") || name.contains("diff") { return "应用修改？" }
        if name.contains("fetch") || name.contains("url") || name.contains("web") { return "抓取网页？" }
        if name.contains("plan") { return "按这份计划开始实现？" }
        return "批准这次操作？"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "exclamationmark.shield").font(.system(size: 14)).foregroundStyle(.orange).frame(width: 22, height: 22)
                Text(title).font(.system(size: 14, weight: .medium))
                if !tool.isEmpty { Text(tool).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).padding(.horizontal, 6).frame(height: 20).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5)) }
                Spacer(minLength: 0)
            }
            if let action = interaction.request["action"] as? String, !action.isEmpty, action != tool {
                Text(action).font(.system(size: 13.5)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            ApprovalPreview(value: interaction.request["tool_input_display"])
            if !extraPermissions.isEmpty {
                Label("同时需要：" + extraPermissions.joined(separator: "；"), systemImage: "lock.open").font(DS.Font.caption).foregroundStyle(DS.textMuted).fixedSize(horizontal: false, vertical: true)
            }
            if let link { Link(destination: link) { Label("在浏览器中打开", systemImage: "arrow.up.right.square") }.font(DS.Font.caption) }
            if writing {
                TextField("说明拒绝原因…", text: $feedback, axis: .vertical).textFieldStyle(.plain).font(.system(size: 13.5)).lineLimit(1...4).focused($feedbackFocused)
                    .padding(.horizontal, 10).padding(.vertical, 8).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                    .onSubmit { send("rejected") }
            }
            HStack(spacing: 8) {
                if writing {
                    Spacer()
                    Button("取消") { writing = false; feedback = "" }
                    Button { send("rejected") } label: { Text("提交并拒绝") }.buttonStyle(.borderedProminent).tint(.red).disabled(feedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Button { writing = true; feedbackFocused = true } label: { Label("反馈", systemImage: "text.bubble") }.buttonStyle(.borderless).foregroundStyle(.secondary)
                    Spacer()
                    Button { send("rejected") } label: { HStack(spacing: 6) { Text("拒绝"); QuestionKeyCap(text: "Esc") } }.keyboardShortcut(.cancelAction)
                    if sessionScope && canApprove { Button("本会话内批准") { send("approved", scope: "session") } }
                    if let remember, canApprove { Button(remember) { send("approved", scope: "remember") }.help(interaction.request["remember_detail"] as? String ?? remember) }
                    if canApprove { Button(interaction.request["approve_label"] as? String ?? "批准") { send("approved") }.buttonStyle(.borderedProminent) }
                }
            }.controlSize(.regular)
        }.padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.composer, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.07), radius: 10, y: 5)
            .animation(.easeOut(duration: 0.15), value: writing)
    }
    private func send(_ decision: String, scope: String? = nil) {
        var body: [String: Any] = ["decision": decision]
        if let scope { body["scope"] = scope }
        let note = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
        if decision == "rejected", !note.isEmpty { body["feedback"] = note }
        model.answer(interaction, body)
    }
}

/// One answer in progress, shaped like Kimi's: single option, several options,
/// free text, options plus free text, or skipped.
enum QuestionDraft: Equatable {
    case single(String), multi([String]), other(String), multiWithOther([String], String), skipped
    var payload: [String: Any] {
        switch self {
        case .single(let id): ["kind": "single", "option_id": id]
        case .multi(let ids): ["kind": "multi", "option_ids": ids]
        case .other(let text): ["kind": "other", "text": text]
        case .multiWithOther(let ids, let text): ["kind": "multiWithOther", "option_ids": ids, "other_text": text]
        case .skipped: ["kind": "skipped"]
        }
    }
    var complete: Bool {
        switch self {
        case .single: true
        case .multi(let ids): !ids.isEmpty
        case .other(let text): !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .multiWithOther(let ids, let text): !ids.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .skipped: true
        }
    }
}

/// Question payload normalised from Kimi (`multi_select`, `allow_other`) and Codex (`options` with labels).
struct AgentQuestion {
    struct Option { let id: String; let label: String; let detail: String? }
    let id: String; let title: String; let body: String?; let options: [Option]; let multi: Bool; let allowOther: Bool; let otherLabel: String?
    init(_ raw: [String: Any]) {
        id = raw["id"] as? String ?? ""
        title = raw["question"] as? String ?? raw["title"] as? String ?? raw["header"] as? String ?? "问题"
        body = (raw["body"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        options = (raw["options"] as? [[String: Any]] ?? []).map { o in
            let label = o["label"] as? String ?? o["title"] as? String ?? ""
            return Option(id: o["id"] as? String ?? label, label: label, detail: (o["description"] as? String).flatMap { $0.isEmpty ? nil : $0 })
        }
        multi = raw["multi_select"] as? Bool ?? raw["multiSelect"] as? Bool ?? false
        allowOther = raw["allow_other"] as? Bool ?? raw["allowOther"] as? Bool ?? true
        otherLabel = raw["other_label"] as? String ?? raw["otherLabel"] as? String
    }
}

/// Kimi Code's question card: hairline card, one question at a time, full-width
/// option rows with number keys, an inline "其他" field, and 上一题 / 放弃 / 下一题·提交.
struct QuestionCard: View {
    @Environment(AppModel.self) var model
    let interaction: AgentInteraction
    @State private var index = 0
    @State private var drafts: [String: QuestionDraft] = [:]
    @State private var other: [String: String] = [:]
    @State private var minimized = false
    @FocusState private var otherFocused: Bool
    private var questions: [AgentQuestion] { (interaction.request["questions"] as? [[String: Any]] ?? []).map(AgentQuestion.init) }
    private var current: AgentQuestion? { questions.indices.contains(index) ? questions[index] : nil }
    private func done(_ q: AgentQuestion) -> Bool { drafts[q.id]?.complete == true }
    private var allDone: Bool { questions.allSatisfy(done) }
    private var last: Bool { index >= questions.count - 1 }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let q = current {
                header(q)
                if !minimized {
                    VStack(alignment: .leading, spacing: 8) {
                        if let body = q.body { MarkdownContent(text: body).padding(.bottom, 2) }
                        VStack(spacing: 0) {
                            ForEach(Array(q.options.enumerated()), id: \.offset) { n, option in
                                QuestionOptionRow(label: option.label, detail: option.detail, key: n < 9 ? n + 1 : nil, multi: q.multi, selected: selected(q, option.id)) { pick(q, option.id) }
                            }
                            if q.allowOther { otherRow(q, key: q.options.count < 9 ? q.options.count + 1 : nil) }
                        }
                    }.padding(.horizontal, 12).padding(.top, 10)
                    footer(q)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.composer, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.07), radius: 10, y: 5)
        .background(QuestionKeys(enabled: !otherFocused && !minimized, count: current.map { $0.options.count + ($0.allowOther ? 1 : 0) } ?? 0) { n in
            guard let q = current else { return }
            if n < q.options.count { pick(q, q.options[n].id) } else if q.allowOther { otherFocused = true; markOther(q) }
        } onEnter: { advance() } onEscape: { dismiss() })
        .animation(.easeOut(duration: 0.18), value: minimized)
        .animation(.easeOut(duration: 0.18), value: index)
    }
    private func header(_ q: AgentQuestion) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 14)).foregroundStyle(.primary).frame(width: 22, height: 22).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            if questions.count > 1 {
                Text("\(index + 1)").font(.system(size: 11, weight: .medium)).monospacedDigit().frame(width: 20, height: 20).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5)).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            }
            Text(q.title).font(.system(size: 14, weight: .medium)).lineLimit(minimized ? 1 : nil).fixedSize(horizontal: false, vertical: !minimized)
            Spacer(minLength: 6)
            QuietIconButton(symbol: minimized ? "chevron.up" : "minus", title: minimized ? "展开" : "最小化") { minimized.toggle() }
            QuietIconButton(symbol: "xmark", title: "放弃") { dismiss() }
        }.padding(.horizontal, 12).padding(.top, 12).padding(.bottom, minimized ? 12 : 0)
            .contentShape(Rectangle()).onTapGesture { if minimized { minimized = false } }
    }
    private func otherRow(_ q: AgentQuestion, key: Int?) -> some View {
        let on: Bool = { if case .other = drafts[q.id] { return true }; if case .multiWithOther = drafts[q.id] { return true }; return false }()
        return HStack(spacing: 8) {
            if q.multi { QuestionCheck(on: on) }
            Text(q.otherLabel ?? "其他").font(.system(size: 13.5))
            TextField(q.otherLabel ?? "说说你的想法…", text: Binding(get: { other[q.id] ?? "" }, set: { other[q.id] = $0; markOther(q) }))
                .textFieldStyle(.plain).font(.system(size: 13.5)).focused($otherFocused).onSubmit { advance() }
            if let key { QuestionKeyCap(key: key) }
        }.padding(.horizontal, 8).frame(minHeight: 34)
            .background(on && !q.multi ? Color.primary.opacity(0.03) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle()).onTapGesture { otherFocused = true; markOther(q) }
    }
    private func footer(_ q: AgentQuestion) -> some View {
        HStack(spacing: 8) {
            Text("数字键选择 · Enter 确认").font(.system(size: 11)).foregroundStyle(.tertiary)
            Spacer()
            if questions.count > 1 { Button("上一题") { index -= 1 }.disabled(index == 0) }
            Button { dismiss() } label: { HStack(spacing: 6) { Text("放弃"); QuestionKeyCap(text: "Esc") } }
            Button { advance() } label: { HStack(spacing: 6) { Text(last ? "提交" : "下一题"); QuestionKeyCap(text: "↩", inverted: true) } }
                .buttonStyle(.borderedProminent).disabled(last ? !allDone : !done(q))
        }.controlSize(.regular).padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 12)
    }
    private func selected(_ q: AgentQuestion, _ id: String) -> Bool {
        switch drafts[q.id] {
        case .single(let v): v == id
        case .multi(let ids), .multiWithOther(let ids, _): ids.contains(id)
        default: false
        }
    }
    private func pick(_ q: AgentQuestion, _ id: String) {
        otherFocused = false
        guard q.multi else { drafts[q.id] = .single(id); return }
        var ids: [String] = { switch drafts[q.id] { case .multi(let v), .multiWithOther(let v, _): v; default: [] } }()
        if let at = ids.firstIndex(of: id) { ids.remove(at: at) } else { ids.append(id) }
        if case .multiWithOther(_, let text) = drafts[q.id] { drafts[q.id] = .multiWithOther(ids, text) } else { drafts[q.id] = .multi(ids) }
    }
    private func markOther(_ q: AgentQuestion) {
        let text = other[q.id] ?? ""
        if q.multi {
            let ids: [String] = { switch drafts[q.id] { case .multi(let v), .multiWithOther(let v, _): v; default: [] } }()
            drafts[q.id] = .multiWithOther(ids, text)
        } else { drafts[q.id] = .other(text) }
    }
    private func advance() {
        guard let q = current else { return }
        if !last { if done(q) { index += 1 }; return }
        guard allDone else { return }
        var values: [String: Any] = [:]
        for q in questions { values[q.id] = (drafts[q.id] ?? .skipped).payload }
        model.answer(interaction, ["answers": values, "method": "click"])
    }
    private func dismiss() { model.answer(interaction, ["answers": [String: Any](), "dismissed": true]) }
}

/// Full-width option: label and description, a check box when several may be chosen,
/// soft fill when selected, number key on the right.
struct QuestionOptionRow: View {
    let label: String
    let detail: String?
    let key: Int?
    let multi: Bool
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if multi { QuestionCheck(on: selected) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.system(size: 13.5)).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                    if let detail { Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 8)
                if selected && !multi { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.agentAccent) }
                if let key { QuestionKeyCap(key: key) }
            }.padding(.horizontal, 8).padding(.vertical, 6).frame(minHeight: 34)
                .background(selected && !multi ? Color.primary.opacity(0.05) : hovering ? Color.primary.opacity(0.03) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).onHover { hovering = $0 }.accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct QuestionCheck: View {
    let on: Bool
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3.5).strokeBorder(Color.primary.opacity(on ? 0 : 0.25), lineWidth: 1.2).frame(width: 14, height: 14)
            if on { RoundedRectangle(cornerRadius: 3.5).fill(Color.agentAccent).frame(width: 14, height: 14); Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.white) }
        }.frame(width: 22, height: 22)
    }
}

/// 22 pt key hint: a digit for options, or Esc / ↩ on buttons.
struct QuestionKeyCap: View {
    var key: Int? = nil
    var text: String? = nil
    var inverted = false
    var body: some View {
        Text(text ?? key.map(String.init) ?? "").font(.system(size: text == nil ? 12.5 : 10.5, weight: .regular)).monospacedDigit().lineLimit(1).fixedSize()
            .foregroundStyle(inverted ? Color.white.opacity(0.85) : Color.secondary)
            .padding(.horizontal, text == nil ? 0 : 5).frame(minWidth: text == nil ? 22 : 18, minHeight: text == nil ? 22 : 16)
            .background(inverted ? Color.white.opacity(0.18) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5))
    }
}

/// Window-level number, Enter and Esc keys for the question card, active only while the
/// free-text field is not focused, so typing in the composer is never captured.
private struct QuestionKeys: NSViewRepresentable {
    let enabled: Bool
    let count: Int
    let onNumber: (Int) -> Void
    let onEnter: () -> Void
    let onEscape: () -> Void
    final class Coordinator { var monitor: Any?; var handler: ((NSEvent) -> Bool)? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view] event in
            guard let view, view.window != nil, event.window === view.window, context.coordinator.handler?(event) == true else { return event }
            return nil
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        let enabled = enabled, count = count, onNumber = onNumber, onEnter = onEnter, onEscape = onEscape
        context.coordinator.handler = { [weak view] event in
            guard enabled, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
            // Keys typed into any text view (the composer, a search field) stay there.
            if view?.window?.firstResponder is NSTextView { return false }
            if event.keyCode == 53 { onEscape(); return true }
            if event.keyCode == 36 || event.keyCode == 76 { onEnter(); return true }
            if let digit = Int(event.charactersIgnoringModifiers ?? ""), digit >= 1, digit <= min(9, count) { onNumber(digit - 1); return true }
            return false
        }
    }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) } }
}

/// A compact record of answers the user gave to an Agent's question.
struct QuestionAnswerCard: View {
    let answers: [(question: String, answer: String)]
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.bubble").font(.system(size: 12)).foregroundStyle(Color.agentAccent)
                    Text(answers.count == 1 ? "回答了 Agent 的问题" : "回答了 Agent 的 \(answers.count) 个问题").font(.system(size: 12, weight: .medium))
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(expanded ? 90 : 0))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            ForEach(Array(answers.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 3) {
                    if expanded { Text(row.question).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    Text(row.answer).font(DS.Font.reading).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: 560, alignment: .leading)
            .background(DS.userBubble, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Hairline divider that resizes the inspector without taking the reading column below its minimum.
struct InspectorResizeHandle: View {
    static let minimum: CGFloat = 280
    @Binding var width: CGFloat
    let maximum: CGFloat
    @State private var start: CGFloat?
    var body: some View {
        Color.clear.frame(width: 1)
            .overlay { Color.clear.frame(width: 9).contentShape(Rectangle()).onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in let origin = start ?? min(width, maximum); start = origin; width = min(760, maximum, max(Self.minimum, origin - value.translation.width)) }
                    .onEnded { _ in start = nil }) }
    }
}

/// Display names and glyphs for fenced-code languages.
enum CodeLanguage {
    private static let names = ["js": "JavaScript", "javascript": "JavaScript", "ts": "TypeScript", "typescript": "TypeScript", "tsx": "TSX", "jsx": "JSX", "py": "Python", "python": "Python", "swift": "Swift", "go": "Go", "rs": "Rust", "rust": "Rust", "sh": "Shell", "bash": "Bash", "zsh": "Zsh", "shell": "Shell", "console": "Shell", "json": "JSON", "yaml": "YAML", "yml": "YAML", "toml": "TOML", "md": "Markdown", "markdown": "Markdown", "html": "HTML", "css": "CSS", "sql": "SQL", "diff": "Diff", "patch": "Diff", "java": "Java", "kotlin": "Kotlin", "c": "C", "cpp": "C++", "rb": "Ruby", "ruby": "Ruby", "php": "PHP", "xml": "XML", "dockerfile": "Dockerfile", "nginx": "Nginx", "text": "Text", "txt": "Text", "log": "Log"]
    static func title(_ language: String) -> String { language.isEmpty ? "代码" : names[language] ?? language.uppercased() }
    static func symbol(_ language: String) -> String {
        switch language {
        case "sh", "bash", "zsh", "shell", "console": return "terminal"
        case "json", "yaml", "yml", "toml", "xml", "nginx", "dockerfile": return "doc.text"
        case "diff", "patch": return "plusminus"
        case "md", "markdown", "text", "txt", "log": return "text.alignleft"
        default: return "chevron.left.forwardslash.chevron.right"
        }
    }
    static func tint(_ language: String) -> Color {
        switch language {
        case "json", "yaml", "yml", "toml": return Color(red: 0.89, green: 0.26, blue: 0.27)
        case "sh", "bash", "zsh", "shell", "console": return DS.textMuted
        default: return Color.agentAccent
        }
    }
}
