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
    var isActivity: Bool { !["assistant_message", "user_message"].contains(type) || browserCompletion != nil }
}
typealias ChatBlock = TranscriptBlock<ChatMessage>

struct ChatDetail: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject private var chat: ConversationState
    /// The chat is the leftmost pane while a preview is open, so it sits under the traffic lights.
    var windowControls: Bool { model.artifact != nil && !model.artifactExpanded }
    @State private var followsBottom = true
    @State private var showHistory = false
    @State private var inspectorOpen = UserDefaults.standard.bool(forKey: "chat.inspector")
    @State private var inspectorTab: ConversationInspector.Tab = .changes
    @State private var followPending = false
    @State private var jumpID: String?
    @State private var highlightedID: String?
    var body: some View {
        if let id = model.selectedID, model.directAI.chat(id) != nil {
            DirectAIChatView(store: model.directAI, chatID: id, windowControls: windowControls)
        } else if let selected = model.selected {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    if !windowControls { QuietIconButton(symbol: "sidebar.left", title: model.compactConversationList ? "显示对话列表 ⌘\\" : "收起对话列表 ⌘\\") { model.compactConversationList.toggle() } }
                    AgentMark(provider: selected.provider, size: 22).padding(.leading, windowControls ? 0 : 2).help(model.agentName(selected.provider))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(selected.title.isEmpty ? "新对话" : selected.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).help(selected.title)
                            if model.running { StatusPill(text: "运行中", color: .agentAccent, spinning: true) }
                            else if model.connection != "已连接" { StatusPill(text: model.connection.isEmpty ? "正在连接" : model.connection, color: .orange, spinning: model.connection.contains("连接")) }
                        }
                        Text(model.deviceName(selected.deviceId).replacingOccurrences(of: ".local", with: "") + (selected.project.isEmpty ? "" : "  ·  " + selected.project))
                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }.padding(.leading, 2)
                    Spacer(minLength: 8)
                    if let issue = model.readSyncIssues[selected.id] {
                        HeaderIconButton(symbol: "icloud.slash", title: "已读状态尚未同步，点击重试。\n" + issue, tint: .orange) { model.retryReadSync(selected) }
                    }
                    if model.connection != "已连接" {
                        HeaderIconButton(symbol: "arrow.clockwise", title: "重新连接当前对话") { model.action("select", ["key": selected.id, "force": true]) }
                    } else {
                        HeaderIconButton(symbol: "arrow.clockwise", title: "刷新会话状态") { model.action("retryDevice", ["id": selected.deviceId]); if model.readSyncIssues[selected.id] != nil { model.retryReadSync(selected) } }
                    }
                    HeaderIconButton(symbol: "magnifyingglass", title: "搜索与定位消息 ⇧⌘F") { showHistory.toggle() }
                        .keyboardShortcut("f", modifiers: [.command, .shift])
                        .popover(isPresented: $showHistory, arrowEdge: .bottom) {
                            ChatHistoryView(messages: model.messages) { id in showHistory = false; followsBottom = false; jumpID = id }.environmentObject(model).environmentObject(model.chat)
                        }
                    // One toggle opens the inspector (改动 / 终端 / 工件 / 调度) beside the chat.
                    let pending = model.chat.changedFileCount
                    Button { withAnimation(.easeOut(duration: 0.18)) { inspectorOpen.toggle() } } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sidebar.right").font(.system(size: 13))
                            if pending > 0 { Text("\(pending)").font(.system(size: 11, weight: .medium)).monospacedDigit() }
                        }.foregroundStyle(inspectorOpen ? Color.agentAccent : .secondary).padding(.horizontal, pending > 0 ? 8 : 0).frame(minWidth: 28, minHeight: 28)
                    }.buttonStyle(QuietButtonStyle(selected: inspectorOpen)).help(pending > 0 ? "\(pending) 个文件有改动 · 改动、终端、工件与调度 ⌥⌘I" : "改动、终端、工件与调度 ⌥⌘I")
                        .accessibilityLabel(inspectorOpen ? "关闭检查器" : "打开检查器").keyboardShortcut("i", modifiers: [.command, .option])
                }.padding(.leading, windowControls ? DS.trafficLightInset : 12).padding(.trailing, 12).frame(height: DS.headerHeight)
                Divider().opacity(0.6)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            if model.hasMoreHistory { HStack { Spacer(); Button(model.olderBusy ? "正在加载…" : "查看更早的消息") { followsBottom = false; model.older() }.buttonStyle(.borderless).disabled(model.olderBusy); Spacer() } }
                            if model.messages.isEmpty {
                                if model.connection == "正在连接" || model.connection == "正在重连" { ChatSkeleton() } else {
                                VStack(spacing: 10) {
                                    AgentMark(provider: selected.provider, size: 40).padding(.bottom, 4)
                                    Text(model.connection == "已连接" ? (model.capabilities.note == nil ? "开始和 \(model.agentName(selected.provider)) 对话" : "已连接到原会话") : "正在同步消息").font(.system(size: 17, weight: .semibold))
                                    Text(model.connection == "已连接" ? model.capabilities.note ?? "任务会在 \(model.deviceName(selected.deviceId).replacingOccurrences(of: ".local", with: "")) 上执行。" : model.connection).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                                }.frame(maxWidth: .infinity).padding(.vertical, 90)
                                }
                            }
                            ForEach(model.chatBlocks) { block in
                                Group {
                                    if block.isUser, let item = block.items.first {
                                        MessageView(item: item, provider: selected.provider).equatable().id(item.id)
                                            .chatHighlight(highlightedID == item.id)
                                            .padding(.top, block.id == model.chatBlocks.first?.id ? 0 : 12)
                                    } else {
                                        AgentResponseView(block: block, provider: selected.provider, running: model.running && block.id == model.chatBlocks.last?.id, revealID: highlightedID)
                                    }
                                }.id("block/" + block.id)
                            }
                            TaskProgressView().environmentObject(model).environmentObject(model.chat)
                            DispatchInlineSummary(source: selected.id)
                            ForEach(model.interactions) { interaction in InteractionView(interaction: interaction).environmentObject(model) }
                            if model.running && (model.chatBlocks.last?.isUser ?? true) { ThinkingIndicator(provider: selected.provider) }
                            Color.clear.frame(height: 1).id("bottom")
                        }.padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 24).frame(maxWidth: DS.readingWidth + 64).frame(maxWidth: .infinity)
                            .background(ChatScrollSensor { atBottom in if followsBottom != atBottom { followsBottom = atBottom } })
                    }
                    .scrollIndicators(.hidden)
                    // New content grows from the bottom natively; explicit follow is coalesced below.
                    .defaultScrollAnchor(.bottom)
                    .overlay(alignment: .bottom) { if !followsBottom && !model.messages.isEmpty { Button { followsBottom = true; withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) } } label: { Image(systemName: "arrow.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).frame(width: 30, height: 30).background(DS.panel, in: Circle()).overlay(Circle().strokeBorder(DS.hairline)).shadow(color: .black.opacity(0.10), radius: 6, y: 2) }.buttonStyle(.plain).help("回到最新消息").padding(.bottom, 12).transition(.opacity.combined(with: .scale(scale: 0.9))) } }
                    // Streaming text changes many times per second; follow at most once per frame.
                    .onChange(of: model.messages.last?.text) { _, _ in
                        guard followsBottom, !followPending else { return }
                        followPending = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { followPending = false; if followsBottom { proxy.scrollTo("bottom", anchor: .bottom) } }
                    }
                    .onChange(of: model.messages.count) { old, _ in if followsBottom || old == 0 { proxy.scrollTo("bottom", anchor: .bottom) } }
                    .onChange(of: model.selectedID) { _, _ in followsBottom = true; jumpID = nil; highlightedID = nil; showHistory = false }
                    .onChange(of: jumpID) { _, id in
                        if id == "bottom" { followsBottom = true; highlightedID = nil; proxy.scrollTo("bottom", anchor: .bottom); jumpID = nil; return }
                        guard let id, let block = model.chatBlocks.first(where: { $0.items.contains { $0.id == id } }) else { return }
                        followsBottom = false; highlightedID = id
                        proxy.scrollTo("block/" + block.id, anchor: .top)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { if highlightedID == id { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .top) } } }
                        jumpID = nil
                    }
                    .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                ComposerView(showHistory: { showHistory = true }, previousQuestion: { navigateQuestion(-1) }, nextQuestion: { navigateQuestion(1) }).environmentObject(model).environmentObject(model.chat)
            }.background(Color.workspaceCanvas).navigationTitle("")
            // `.inspector` adds a titlebar safe area to its main content; the header draws its own.
            .ignoresSafeArea(.container, edges: .top)
            .inspector(isPresented: $inspectorOpen) {
                ConversationInspector(selected: selected, tab: $inspectorTab) { inspectorOpen = false }
                    .environmentObject(model).environmentObject(model.chat)
                    .inspectorColumnWidth(min: 340, ideal: 460, max: 760)
            }
            .onChange(of: inspectorOpen) { _, open in UserDefaults.standard.set(open, forKey: "chat.inspector") }
        } else {
            NewConversationView()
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
struct MessageView: View, Equatable {
    @EnvironmentObject var model: AppModel
    let item: ChatMessage
    let provider: String
    var showHeader = true
    var compact = false
    @State private var expanded = false
    @State private var hovering = false
    @State private var copied = false
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.item == rhs.item && lhs.provider == rhs.provider && lhs.showHeader == rhs.showHeader && lhs.compact == rhs.compact }
    var body: some View {
        if let title = item.browserCompletion {
            Label("浏览器操作已完成", systemImage: "checkmark.circle").font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 7).help(title)
        } else if let answers = item.questionAnswers {
            HStack { Spacer(minLength: 80); QuestionAnswerCard(answers: answers) }
        } else if item.type == "user_message" {
            VStack(alignment: .trailing, spacing: 4) {
                HStack(alignment: .top) {
                    Spacer(minLength: 80)
                    VStack(alignment: .leading, spacing: 8) {
                        if !item.attachmentNames.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(Array(item.attachmentNames.enumerated()), id: \.offset) { _, name in
                                    Label(name, systemImage: "paperclip").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 8).padding(.vertical, 4).background(Color.primary.opacity(0.05), in: Capsule())
                                }
                            }
                        }
                        Text(item.text).textSelection(.enabled).font(DS.Font.reading).lineSpacing(4).lineLimit(!expanded && item.text.count > 700 ? 8 : nil).fixedSize(horizontal: false, vertical: true)
                        if item.text.count > 700 { Button(expanded ? "收起" : "展开全部") { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.agentAccent) }
                    }.padding(.horizontal, 14).padding(.vertical, 10).background(DS.userBubble, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .frame(maxWidth: 560, alignment: .trailing)
                }
                messageActions(user: true)
            }.onHover { hovering = $0 }.contextMenu { Button("复制提问") { copy() }; Button("再次编辑") { model.reuseMessage(item.text) }; Button("引用到输入框") { model.reuseMessage(item.text, quote: true) } }
        } else if item.type == "assistant_message" {
            VStack(alignment: .leading, spacing: compact ? 6 : 10) {
                if showHeader { HStack(spacing: 8) { AgentMark(provider: provider, size: 20); Text(agentDisplayName(provider)).font(.system(size: 13, weight: .semibold)) } }
                MarkdownContent(text: item.text, fileCards: item.artifacts)
                    .foregroundStyle(compact ? Color.primary.opacity(0.82) : Color.primary)
                ForEach(item.artifacts) { reference in ArtifactCard(reference: reference) }
                if !item.text.isEmpty && !compact { messageActions(user: false) }
            }.frame(maxWidth: .infinity, alignment: .leading).onHover { hovering = $0 }.contextMenu { Button("复制回复") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.text, forType: .string) } }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ChatToolRecord(item: item)
                ForEach(item.artifacts) { reference in ArtifactCard(reference: reference) }
            }
        }
    }
    private func copy() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.text, forType: .string); copied = true }
    private func messageActions(user: Bool) -> some View {
        HStack(spacing: 2) {
            actionButton(copied ? "checkmark" : "doc.on.doc", copied ? "已复制" : "复制", action: copy)
            actionButton("text.quote", "引用到输入框") { model.reuseMessage(item.text, quote: true) }
            if user { actionButton("pencil", "再次编辑") { model.reuseMessage(item.text) } }
        }.foregroundStyle(.secondary).opacity(hovering || copied ? 1 : 0).animation(.easeOut(duration: 0.12), value: hovering)
            .padding(.leading, user ? 0 : -6).accessibilityHidden(false)
            .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(1.5)); copied = false } }
    }
    private func actionButton(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 11)).frame(width: 26, height: 24).contentShape(Rectangle()) }.buttonStyle(QuietButtonStyle()).help(title).accessibilityLabel(title)
    }


}
struct MarkdownContent: View {
    @EnvironmentObject var model: AppModel
    let text: String
    var fileCards: [ArtifactReference] = []
    var body: some View {
        let parts = ChatMarkdownBlock.parse(text)
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                switch part {
                case let .code(language, text, complete): CodeBlock(part: language + "\n" + text, complete: complete)
                case let .prose(text): if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { MarkdownProse(text: prose(text)).equatable() }
                }
            }
        }.environment(\.openURL, OpenURLAction { url in
            if url.isFileURL || url.scheme == nil || url.scheme == "sandbox" { let path = url.isFileURL ? url.path : url.absoluteString; model.previewFile(.init(path: path, title: URL(fileURLWithPath: path).lastPathComponent)); return .handled }
            return .systemAction
        })
    }
    private func prose(_ part: String) -> String {
        // Standalone file links already have a native card directly below the reply.
        part.components(separatedBy: "\n").filter { line in
            let value = line.trimmingCharacters(in: .whitespaces)
            return !fileCards.contains { value == "[\($0.title)](\($0.path))" || value == "[\($0.title)](<\($0.path)>)" }
        }.joined(separator: "\n")
    }
}
struct CodeBlock: View {
    @EnvironmentObject var model: AppModel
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
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(language.isEmpty ? "code" : language).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                if !complete { ProgressView().controlSize(.mini).scaleEffect(0.7); Text("正在生成").font(.system(size: 11)).foregroundStyle(.tertiary) }
                Spacer()
                Group {
                    codeButton("text.word.spacing", wrap ? "取消自动换行" : "自动换行", active: wrap) { wrap.toggle() }
                    if complete { codeButton("arrow.up.right.square", "在侧栏预览") { model.previewCode(code, language: language) } }
                    Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string); copied = true } label: {
                        HStack(spacing: 4) { Image(systemName: copied ? "checkmark" : "doc.on.doc"); Text(copied ? "已复制" : "复制") }.font(.system(size: 11)).padding(.horizontal, 7).frame(height: 24)
                    }.buttonStyle(QuietButtonStyle()).foregroundStyle(.secondary).help("复制代码").accessibilityLabel("复制代码")
                }.opacity(hovering || copied ? 1 : 0.55)
            }.padding(.leading, 14).padding(.trailing, 6).frame(height: 34)
            Divider().opacity(0.5)
            ChatCodeView(text: String(code.prefix(100000)), language: language, wrap: wrap).frame(height: min(expanded ? 560 : 280, max(44, CGFloat(lines) * 19 + 24)))
            if lines > 13 {
                Divider().opacity(0.5)
                Button { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } } label: {
                    HStack(spacing: 5) { Text(expanded ? "收起" : "展开全部 \(lines) 行"); Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(expanded ? 180 : 0)) }
                        .font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.background(DS.codeSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.hairline)).onHover { hovering = $0 }
            .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(1.5)); copied = false } }
    }
    private func codeButton(_ symbol: String, _ title: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 11)).frame(width: 24, height: 24) }.buttonStyle(QuietButtonStyle(selected: active)).foregroundStyle(active ? Color.agentAccent : .secondary).help(title).accessibilityLabel(title)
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
            if view.string != text && !view.hasMarkedText() { view.string = text; view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0)) }
            view.onSend = onSend; view.onKey = onKey
            if view.focusToken != focusToken { view.focusToken = focusToken; DispatchQueue.main.async { [weak view] in if let view { view.window?.makeFirstResponder(view) } } }
            context.coordinator.measure(view)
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
struct InteractionView: View {
    @EnvironmentObject var model: AppModel
    let interaction: AgentInteraction
    @State private var answers: [String: String] = [:]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: interaction.kind == "approval" ? "hand.raised.fill" : "questionmark.bubble.fill").font(.system(size: 12)).foregroundStyle(.orange)
                Text(interaction.kind == "approval" ? "需要你的确认" : "Agent 有几个问题").font(.system(size: 13, weight: .semibold))
                if interaction.kind == "approval", let tool = interaction.request["tool_name"] as? String, !tool.isEmpty { Text(tool).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 2).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4)) }
                Spacer(minLength: 0)
            }
            if interaction.kind == "approval" {
                Text(interaction.request["action"] as? String ?? "是否允许这次操作？").font(DS.Font.reading).textSelection(.enabled)
                ApprovalPreview(value: interaction.request["tool_input_display"])
                HStack(spacing: 8) {
                    Spacer()
                    Button("拒绝") { model.answer(interaction, ["decision": "rejected"]) }.keyboardShortcut(.cancelAction).controlSize(.large)
                    Button("允许这一次") { model.answer(interaction, ["decision": "approved"]) }.buttonStyle(.borderedProminent).controlSize(.large)
                }
            } else {
                let questions = interaction.request["questions"] as? [[String: Any]] ?? []
                ForEach(Array(questions.enumerated()), id: \.offset) { _, question in
                    let id = question["id"] as? String ?? "", options = question["options"] as? [[String: Any]] ?? []
                    VStack(alignment: .leading, spacing: 8) {
                        Text(question["question"] as? String ?? question["title"] as? String ?? question["header"] as? String ?? "问题").fontWeight(.medium)
                        ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                            let title = option["label"] as? String ?? option["title"] as? String ?? "", value = option["id"] as? String ?? title
                            Button { answers[id] = value } label: { Label(title, systemImage: answers[id] == value ? "largecircle.fill.circle" : "circle") }.buttonStyle(.plain)
                        }
                        TextField("输入回答", text: Binding(get: { answers[id] ?? "" }, set: { answers[id] = $0 })).textFieldStyle(.roundedBorder)
                    }
                }
                Button("提交回答") {
                    var values: [String: Any] = [:]
                    for q in questions { let id = q["id"] as? String ?? "", text = answers[id] ?? ""; let options = q["options"] as? [[String: Any]] ?? []; if options.contains(where: { ($0["id"] as? String ?? $0["label"] as? String) == text }) { values[id] = ["kind": "single", "option_id": text] } else { values[id] = ["kind": "other", "text": text] } }
                    model.answer(interaction, ["answers": values])
                }.buttonStyle(.borderedProminent)
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(DS.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.orange.opacity(0.35)) }
            .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
    }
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
