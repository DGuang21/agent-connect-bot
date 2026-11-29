import SwiftUI
import AppKit

extension ChatMessage {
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
    var windowControls = false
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
                HStack(spacing: 10) {
                    if !windowControls { QuietIconButton(symbol: "sidebar.left", title: model.compactConversationList ? "显示对话列表 ⌘\\" : "收起对话列表 ⌘\\") { model.compactConversationList.toggle() } }
                    AgentMark(provider: selected.provider, size: 24)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(selected.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).help(selected.title)
                        HStack(spacing: 5) {
                            Circle().fill(model.connection == "已连接" ? Color.green.opacity(0.7) : Color.orange).frame(width: 4, height: 4)
                            Text(model.connection.isEmpty ? "正在连接" : model.connection).fixedSize()
                            Text("·")
                            Text(model.deviceName(selected.deviceId) + (selected.project.isEmpty ? "" : " / " + selected.project)).lineLimit(1).truncationMode(.middle)
                        }.font(.system(size: 11)).foregroundStyle(Color.secondary.opacity(0.85))
                    }
                    Spacer(minLength: 8)
                    if let issue = model.readSyncIssues[selected.id] {
                        Button { model.retryReadSync(selected) } label: { Image(systemName: "icloud.slash").font(.system(size: 12)).foregroundStyle(.orange) }.buttonStyle(QuietButtonStyle()).help("已读状态尚未同步，点击重试。\n" + issue).accessibilityLabel("同步已读状态")
                    }
                    if model.connection != "已连接" {
                        Button { model.action("select", ["key": selected.id, "force": true]) } label: { Image(systemName: "arrow.clockwise").font(.system(size: 12)) }.buttonStyle(QuietButtonStyle()).help("重新连接当前对话").accessibilityLabel("重新连接当前对话")
                    } else {
                        Button { model.action("retryDevice", ["id": selected.deviceId]); if model.readSyncIssues[selected.id] != nil { model.retryReadSync(selected) } } label: { Image(systemName: "arrow.clockwise").font(.system(size: 12)) }.buttonStyle(QuietButtonStyle()).help("刷新会话状态").accessibilityLabel("刷新会话状态")
                    }
                    // One toggle opens the inspector (改动 / 终端 / 工件 / 调度) beside the chat.
                    let pending = model.chat.changedFileCount
                    Button { withAnimation(.easeOut(duration: 0.18)) { inspectorOpen.toggle() } } label: {
                        HStack(spacing: 5) { Image(systemName: "sidebar.right"); if pending > 0 && !inspectorOpen { Text("\(pending)").monospacedDigit() } }.font(.system(size: 11)).padding(.horizontal, 8).frame(height: 28)
                    }.buttonStyle(QuietButtonStyle(selected: inspectorOpen)).help("改动、终端、工件与调度 ⌥⌘I").accessibilityLabel(inspectorOpen ? "关闭检查器" : "打开检查器").keyboardShortcut("i", modifiers: [.command, .option])
                    Button { showHistory.toggle() } label: { Label("查找", systemImage: "magnifyingglass").font(.system(size: 11)).padding(.horizontal, 8).frame(height: 28) }.buttonStyle(QuietButtonStyle()).help("搜索与定位消息 ⇧⌘F").keyboardShortcut("f", modifiers: [.command, .shift]).popover(isPresented: $showHistory, arrowEdge: .trailing) {
                        ChatHistoryView(messages: model.messages) { id in showHistory = false; followsBottom = false; jumpID = id }.environmentObject(model).environmentObject(model.chat)
                    }
                }.padding(.leading, windowControls ? 94 : 18).padding(.trailing, 18).frame(height: 56)
                Divider().opacity(0.45)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 26) {
                            if model.hasMoreHistory { HStack { Spacer(); Button(model.olderBusy ? "正在加载…" : "查看更早的消息") { followsBottom = false; model.older() }.buttonStyle(.borderless).disabled(model.olderBusy); Spacer() } }
                            if model.messages.isEmpty {
                                if model.connection == "正在连接" || model.connection == "正在重连" { ChatSkeleton() } else {
                                VStack(spacing: 12) {
                                    Text(model.connection == "已连接" ? (model.capabilities.note == nil ? "开始这个对话" : "已连接到原会话") : "正在同步消息").font(.headline)
                                    Text(model.connection == "已连接" ? model.capabilities.note ?? "任务会在 \(model.deviceName(selected.deviceId)) 上执行。" : model.connection).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                                }.frame(maxWidth: .infinity).padding(.vertical, 70)
                                }
                            }
                            ForEach(model.chatBlocks) { block in
                                Group {
                                    if block.isUser, let item = block.items.first {
                                        MessageView(item: item, provider: selected.provider).equatable().id(item.id)
                                            .chatHighlight(highlightedID == item.id)
                                    } else {
                                        AgentResponseView(block: block, provider: selected.provider, running: model.running && block.id == model.chatBlocks.last?.id, revealID: highlightedID)
                                    }
                                }.id("block/" + block.id)
                            }
                            TaskProgressView().environmentObject(model).environmentObject(model.chat)
                            DispatchInlineSummary(source: selected.id)
                            ForEach(model.interactions) { interaction in InteractionView(interaction: interaction).environmentObject(model) }
                            if model.running && (model.chatBlocks.last?.isUser ?? true) { HStack(spacing: 8) { ProgressView().controlSize(.mini); Text("\(model.agentName(selected.provider)) 正在处理").font(.caption).foregroundStyle(.secondary) } }
                            Color.clear.frame(height: 1).id("bottom")
                        }.padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 28).frame(maxWidth: 808).frame(maxWidth: .infinity)
                            .background(ChatScrollSensor { atBottom in if followsBottom != atBottom { followsBottom = atBottom } })
                    }
                    .scrollIndicators(.hidden)
                    // New content grows from the bottom natively; explicit follow is coalesced below.
                    .defaultScrollAnchor(.bottom)
                    .overlay(alignment: .bottomTrailing) { if !followsBottom && !model.messages.isEmpty { Button { followsBottom = true; withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) } } label: { Image(systemName: "arrow.down").font(.system(size: 13, weight: .semibold)).padding(11).background(.regularMaterial, in: Circle()).shadow(color: .black.opacity(0.08), radius: 5, y: 2) }.buttonStyle(.plain).help("回到最新消息").padding(20) } }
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
        } else if item.type == "user_message" {
            VStack(alignment: .trailing, spacing: 0) {
                HStack(alignment: .top) {
                    Spacer(minLength: 38)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(item.text).textSelection(.enabled).font(.system(size: 14)).lineSpacing(5).lineLimit(!expanded && item.text.count > 700 ? 7 : nil).fixedSize(horizontal: false, vertical: true)
                        if item.text.count > 700 { Button(expanded ? "收起提问" : "展开完整提问") { expanded.toggle() }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.agentAccent) }
                        ForEach(Array(item.attachmentNames.enumerated()), id: \.offset) { _, name in Label(name, systemImage: "paperclip").font(.caption).foregroundStyle(.secondary).padding(7).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6)) }
                    }.padding(.horizontal, 15).padding(.vertical, 11).background(Color.adaptive(0xEFEEEB, 0x292C33), in: RoundedRectangle(cornerRadius: 15))
                        .frame(maxWidth: 600, alignment: .trailing)
                }
            }.overlay(alignment: .bottomTrailing) { messageActions(user: true).offset(y: 25) }.padding(.bottom, 10).onHover { hovering = $0 }.contextMenu { Button("复制提问") { copy() }; Button("再次编辑") { model.reuseMessage(item.text) }; Button("引用到输入框") { model.reuseMessage(item.text, quote: true) } }
        } else if item.type == "assistant_message" {
            VStack(alignment: .leading, spacing: compact ? 6 : 12) {
                if showHeader { HStack(spacing: 8) { AgentMark(provider: provider, size: 23); Text(agentDisplayName(provider)).font(.system(size: 12, weight: .semibold)) } }
                MarkdownContent(text: item.text, fileCards: item.artifacts)
                ForEach(item.artifacts) { reference in ArtifactCard(reference: reference) }
                if !item.text.isEmpty && !compact { messageActions(user: false).padding(.top, -4) }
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
        HStack(spacing: 4) {
            actionButton(copied ? "checkmark" : "doc.on.doc", copied ? "已复制" : "复制", action: copy)
            actionButton("quote.bubble", "引用到输入框") { model.reuseMessage(item.text, quote: true) }
            if user { actionButton("square.and.pencil", "再次编辑") { model.reuseMessage(item.text) } }
        }.foregroundStyle(.secondary).opacity(hovering || copied ? 1 : 0).accessibilityHidden(false)
    }
    private func actionButton(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 11)).frame(width: 25, height: 22).contentShape(Rectangle()) }.buttonStyle(QuietButtonStyle()).help(title).accessibilityLabel(title)
    }


}
struct MarkdownContent: View {
    @EnvironmentObject var model: AppModel
    let text: String
    var fileCards: [ArtifactReference] = []
    var body: some View {
        let parts = ChatMarkdownBlock.parse(text)
        VStack(alignment: .leading, spacing: 12) {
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
    var body: some View {
        let split = part.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let language = String(split.first ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        let code = split.count > 1 ? String(split[1]).trimmingCharacters(in: .newlines) : part
        let lines = code.filter { $0 == "\n" }.count + 1
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: 10))
                Text(language.isEmpty ? "代码" : language).font(.system(size: 10, weight: .medium, design: .monospaced))
                if !complete { Text("正在生成").foregroundStyle(.tertiary) }
                Spacer()
                Button { wrap.toggle() } label: { Image(systemName: "text.word.spacing") }.help(wrap ? "取消自动换行" : "自动换行").accessibilityLabel("代码自动换行")
                if complete { Button { model.previewCode(code, language: language) } label: { Label("预览", systemImage: "arrow.up.right.square") } }
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string); copied = true } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }.help("复制代码").accessibilityLabel("复制代码")
            }.font(.system(size: 10)).foregroundStyle(.secondary).buttonStyle(.plain).padding(.horizontal, 13).frame(height: 34).background(Color.primary.opacity(0.025))
            Divider().opacity(0.35)
            ChatCodeView(text: String(code.prefix(100000)), language: language, wrap: wrap).frame(height: min(expanded ? 520 : 248, max(50, CGFloat(lines) * 20 + 24)))
            if lines > 11 {
                Divider().opacity(0.35)
                HStack { Text("\(lines) 行").foregroundStyle(.tertiary); Spacer(); Button(expanded ? "收起" : "展开代码") { expanded.toggle() }.foregroundStyle(Color.agentAccent) }.font(.system(size: 10)).buttonStyle(.plain).padding(.horizontal, 13).frame(height: 29)
            }
        }.background(Color.adaptive(0xF6F5F2, 0x202329), in: RoundedRectangle(cornerRadius: 10)).clipShape(RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.075)))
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
        VStack(alignment: .leading, spacing: 14) {
            Label(interaction.kind == "approval" ? "需要你的确认" : "Agent 有几个问题", systemImage: "hand.raised").font(.headline).foregroundStyle(.orange)
            if interaction.kind == "approval" {
                if let tool = interaction.request["tool_name"] as? String, !tool.isEmpty { Text(tool).font(DS.Font.captionStrong).foregroundStyle(.secondary) }
                Text(interaction.request["action"] as? String ?? "是否允许这次操作？").textSelection(.enabled)
                ApprovalPreview(value: interaction.request["tool_input_display"])
                HStack { Button("拒绝") { model.answer(interaction, ["decision": "rejected"]) }.keyboardShortcut(.cancelAction); Button("允许这一次") { model.answer(interaction, ["decision": "approved"]) }.buttonStyle(.borderedProminent) }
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
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(Color.orange.opacity(0.06), in: RoundedRectangle(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.2)) }
    }
}
