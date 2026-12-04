import SwiftUI

struct ChatExcerpt: Identifiable, Equatable {
    let id = UUID()
    let text: String

    static func prompt(_ draft: String, excerpts: [Self]) -> String {
        (excerpts.map { excerpt in
            excerpt.text.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
        } + [draft.trimmingCharacters(in: .whitespacesAndNewlines)]).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

/// Leading Markdown block quotes are the wire format used by every Agent.
struct QuotedPrompt {
    let original: String
    let question: String
    init?(_ text: String) {
        guard text.hasPrefix("> ") else { return nil }
        let lines = text.components(separatedBy: "\n")
        var index = 0, quoted = [String]()
        while index < lines.count {
            if lines[index].hasPrefix("> ") {
                quoted.append(String(lines[index].dropFirst(2))); index += 1
            } else if lines[index].isEmpty, index + 1 < lines.count, lines[index + 1].hasPrefix("> ") {
                quoted.append(""); index += 1
            } else { break }
        }
        original = quoted.joined(separator: "\n")
        if index < lines.count, lines[index].isEmpty { index += 1 }
        question = lines.dropFirst(index).joined(separator: "\n")
    }
}

struct PromptText: View {
    let text: String
    var folded = false
    var body: some View {
        if let parts = QuotedPrompt(text) {
            VStack(alignment: .leading, spacing: 8) {
                Text(InlineMarkdownCache.render(parts.original, markdown: false))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(folded ? 3 : nil).textSelection(.enabled)
                    .padding(.leading, 10).overlay(alignment: .leading) { Capsule().fill(Color.agentAccent.opacity(0.55)).frame(width: 3) }
                if !parts.question.isEmpty { prose(parts.question).lineLimit(folded ? 4 : nil) }
            }
        } else { prose(text).lineLimit(folded ? 7 : nil) }
    }
    private func prose(_ value: String) -> some View {
        Text(InlineMarkdownCache.render(value, markdown: false)).textSelection(.enabled).font(DS.Font.reading)
            .lineSpacing(DS.Reading.lineSpacing - 1.5).tracking(DS.Reading.tracking).foregroundStyle(Color.primary.opacity(0.9))
    }
}

struct SideMessage: Identifiable, Equatable {
    let id: String
    let role: String
    let text: String
}

@MainActor @Observable final class SideThread {
    var key: String?
    var draft = ""
    var excerpts = [ChatExcerpt]()
    var rows = [SideMessage]()
    var running = false
    var pending = false
    var sending = false
    var status = ""
    var error = ""
    var agentError = ""
    var focus = 0
    var attempt: (prompt: String, id: String)?
    /// Another Agent's device for this side chat; nil uses the main conversation's Agent.
    var target: String?
    var mode = "summary"
    init(key: String?) { self.key = key }
}

extension AppModel {
    var currentExcerpts: [ChatExcerpt] { selectedID.flatMap { excerptsByConversation[$0] } ?? [] }
    func addExcerpt(_ text: String) {
        guard let id = selectedID, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if !currentExcerpts.contains(where: { $0.text == text }) { excerptsByConversation[id, default: []].append(ChatExcerpt(text: text)) }
        composerFocusToken += 1
    }
    func removeExcerpts(_ excerpts: [ChatExcerpt], from key: String) {
        guard !excerpts.isEmpty else { return }
        excerptsByConversation[key]?.removeAll { excerpts.contains($0) }
        if excerptsByConversation[key]?.isEmpty == true { excerptsByConversation.removeValue(forKey: key) }
    }
    func openSideChat(_ excerpt: String? = nil) {
        guard let parent = selectedID else { return }
        let thread = sideThreads[parent] ?? SideThread(key: sideSessions[parent])
        if let excerpt, !excerpt.isEmpty, !thread.excerpts.contains(where: { $0.text == excerpt }) {
            thread.excerpts.append(ChatExcerpt(text: excerpt))
        }
        sideThreads[parent] = thread
        let opening = sideParent != parent
        childPanel = nil
        sideParent = parent
        thread.focus += 1
        if opening { syncSideWatch() }
    }
    func closeSideChat() {
        guard sideParent != nil else { return }
        sideParent = nil
        syncSideWatch()
    }
    private func syncSideWatch() {
        Task {
            let thread = sideParent.flatMap { sideThreads[$0] }
            let key = thread?.key ?? ""
            do { _ = try await host.call("watchSide", ["key": key.hasPrefix("assistant:") ? "" : key]) }
            catch {
                if let thread, thread.key == key {
                    thread.error = error.localizedDescription; thread.pending = false; thread.running = false
                }
            }
        }
    }
    func receiveSide(_ event: [String: Any]) {
        guard let parent = sideParent, let thread = sideThreads[parent], let key = event["key"] as? String, key == thread.key else { return }
        let rows = (event["rows"] as? [[String: String]] ?? []).compactMap { row -> SideMessage? in
            guard let id = row["id"], let role = row["role"], let text = row["text"] else { return nil }
            return SideMessage(id: id, role: role, text: text)
        }
        if rows != thread.rows { thread.rows = rows }
        thread.running = event["running"] as? Bool ?? false
        thread.pending = event["pending"] as? Bool ?? false
        thread.status = event["status"] as? String ?? ""
        thread.agentError = event["error"] as? String ?? ""
    }
    private func bindSide(_ key: String, parent: String, thread: SideThread) {
        thread.key = key
        sideSessions[parent] = key
        UserDefaults.standard.set(sideSessions, forKey: "chat.sideSessions")
        if sideParent == parent { syncSideWatch() }
    }
    func startFreshSide(_ parent: String, thread: SideThread) {
        guard !thread.sending, !thread.running else { return }
        let fresh = SideThread(key: nil)
        fresh.draft = thread.draft; fresh.excerpts = thread.excerpts; fresh.target = thread.target; fresh.mode = thread.mode
        sideThreads[parent] = fresh
        sideSessions.removeValue(forKey: parent)
        UserDefaults.standard.set(sideSessions, forKey: "chat.sideSessions")
        syncSideWatch()
    }
    func sendSide(_ parent: AgentConversation, thread: SideThread) {
        let draft = thread.draft, excerpts = thread.excerpts
        guard !thread.sending, !thread.running, !thread.pending, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let prompt = ChatExcerpt.prompt(draft, excerpts: excerpts)
        let messageID = thread.attempt.flatMap { $0.prompt == prompt ? $0.id : nil } ?? UUID().uuidString
        thread.attempt = (prompt, messageID)
        thread.sending = true; thread.error = ""
        let modelID = composer.model.isEmpty ? conversationModel : composer.model
        Task {
            defer { thread.sending = false }
            do {
                if let original = directAI.chat(parent.id) {
                    if thread.key == nil { bindSide(try directAI.create(profileID: original.profileID, project: original.project, deviceID: original.projectDeviceID), parent: parent.id, thread: thread) }
                    guard let key = thread.key, let chat = directAI.chat(key), !directAI.running.contains(key),
                          directAI.profiles.contains(where: { $0.id == chat.profileID }) else { throw appError("侧边对话或模型当前不可用。") }
                    directAI.send(prompt, to: key)
                    guard directAI.running.contains(key) else { throw appError(directAI.chat(key)?.error ?? "侧边消息未能发送。") }
                } else {
                    if thread.key == nil {
                        var request: [String: Any] = ["parent": parent.id, "model": modelID]
                        if let target = thread.target { request["deviceId"] = target; request["mode"] = thread.mode }
                        let result = try await host.call("createSide", request) as? [String: Any]
                        guard let key = result?["id"] as? String else { throw appError("设备未返回侧边对话 ID。") }
                        bindSide(key, parent: parent.id, thread: thread)
                    }
                    guard let key = thread.key else { return }
                    let result = try await host.call("send", ["key": key, "text": prompt, "messageId": messageID]) as? [String: Any]
                    if let promoted = result?["key"] as? String, promoted != key { bindSide(promoted, parent: parent.id, thread: thread) }
                }
                if thread.draft == draft { thread.draft = "" }
                thread.excerpts.removeAll { excerpts.contains($0) }
                thread.attempt = nil
            } catch { thread.error = error.localizedDescription }
        }
    }
}

struct ExcerptTray: View {
    let excerpts: [ChatExcerpt]
    let remove: (ChatExcerpt) -> Void
    @State private var expanded: UUID?
    var body: some View {
        if !excerpts.isEmpty {
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(excerpts) { item in
                        HStack(alignment: .top, spacing: 8) {
                            RoundedRectangle(cornerRadius: 2).fill(Color.agentAccent.opacity(0.7)).frame(width: 3)
                            Button {
                                expanded = expanded == item.id ? nil : item.id
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Label("引用原文", systemImage: "text.quote").font(.caption.weight(.medium)).foregroundStyle(Color.agentAccent)
                                    Text(item.text).font(.callout).foregroundStyle(.secondary).lineLimit(expanded == item.id ? nil : 2)
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(expanded == item.id ? "收起引用" : "展开引用")
                            Button { remove(item) } label: { Image(systemName: "xmark").font(.caption).frame(width: 22, height: 22) }
                                .buttonStyle(QuietButtonStyle()).accessibilityLabel("移除引用")
                        }.padding(8).background(Color.agentAccent.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }.frame(maxHeight: expanded == nil ? 100 : 170).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SideChatPane: View {
    @Environment(AppModel.self) private var model
    let parent: AgentConversation
    @Bindable var thread: SideThread
    @FocusState private var focused: Bool
    @State private var follows = true
    private var direct: DirectAIChat? { thread.key.flatMap { model.directAI.chat($0) } }
    private var busy: Bool { thread.sending || thread.running || (thread.key.map { model.directAI.running.contains($0) } ?? false) }
    private var sideProvider: String { thread.target.flatMap { id in model.devices.first { $0.id == id }?.provider } ?? model.conversations.first { $0.id == thread.key }?.provider ?? parent.provider }
    private var sideDevice: String { thread.target ?? model.conversations.first { $0.id == thread.key }?.deviceId ?? parent.deviceId }
    private var rows: [SideMessage] { direct?.items.filter { ["user", "assistant"].contains($0.role) && !$0.text.isEmpty }.map { SideMessage(id: $0.id, role: $0.role, text: $0.text) } ?? thread.rows }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                AgentMark(provider: sideProvider, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text("侧边聊天").font(DS.Font.title)
                    Text(model.agentName(sideProvider) + " · " + model.placeName(sideDevice)).font(.system(size: 11)).foregroundStyle(DS.textFaint).lineLimit(1)
                }
                Spacer()
                if let key = thread.key, model.conversations.contains(where: { $0.id == key }) {
                    HeaderIconButton(symbol: "arrow.up.right.square", title: "打开完整侧边对话") { model.select(key) }
                }
                HeaderIconButton(symbol: "xmark", title: "关闭侧边聊天") { model.closeSideChat() }
            }.padding(.leading, 16).padding(.trailing, 10).frame(height: 52)
            let items = rows
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if items.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(sideProvider == parent.provider ? "单独追问，不打扰主对话" : "问问 \(model.agentName(sideProvider))").font(.system(size: 15, weight: .semibold))
                                Text(sideProvider == parent.provider ? "这里的问答不会写进主对话，回答可以引用回去。" : "第一条消息会带上主对话的\(thread.mode == "full" ? "完整记录" : "摘要")。主对话保持原样，回答可以引用回去。").font(.system(size: 12.5)).foregroundStyle(DS.textMuted).fixedSize(horizontal: false, vertical: true)
                            }.padding(.top, 8)
                        }
                        ForEach(items) { row in
                            if row.role == "user" {
                                HStack { Spacer(minLength: 36); PromptText(text: row.text).padding(.horizontal, 12).padding(.vertical, 9).background(DS.userBubble, in: RoundedRectangle(cornerRadius: 16, style: .continuous)) }
                            } else {
                                VStack(alignment: .leading, spacing: 8) {
                                    MarkdownContent(text: row.text)
                                    Button { model.addExcerpt(row.text); model.closeSideChat() } label: { Label("引用到主对话", systemImage: "text.quote").font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).frame(height: 26) }
                                        .buttonStyle(CapsuleHoverStyle()).foregroundStyle(DS.textMuted).background(Color.primary.opacity(0.04), in: Capsule())
                                }
                            }
                        }
                        if busy { HStack { ProgressView().controlSize(.mini); Text(thread.sending ? "正在发送…" : "正在回复…").font(.caption).foregroundStyle(.secondary) } }
                        if thread.pending, let key = thread.key { Button("打开侧边对话处理待确认事项") { model.select(key) } }
                        if let error = direct?.error ?? [thread.error, thread.agentError].first(where: { !$0.isEmpty }) {
                            Text(error).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                            if thread.key != nil && !busy {
                                Button("新开侧边对话") { model.startFreshSide(parent.id, thread: thread) }.font(.callout)
                            }
                        }
                        Color.clear.frame(height: 1).id("side-bottom")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                        .background(ChatScrollSensor { follows = $0 })
                }.initialBottomAnchor().onChange(of: items.last) { _, _ in if follows { proxy.scrollTo("side-bottom", anchor: .bottom) } }
            }
            VStack(spacing: 8) {
                ExcerptTray(excerpts: thread.excerpts) { item in thread.excerpts.removeAll { $0.id == item.id } }
                TextField("在侧边追问…", text: $thread.draft, axis: .vertical).textFieldStyle(.plain).lineLimit(2...6).focused($focused)
                    .accessibilityLabel("侧边聊天输入框")
                HStack {
                    Text("⌘↩ 发送").font(.system(size: 11)).foregroundStyle(DS.textFaint)
                    Spacer()
                    Button { follows = true; model.sendSide(parent, thread: thread) } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                        .buttonStyle(.plain).foregroundStyle(Color.agentAccent).disabled(busy || thread.pending || thread.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(focused ? KeyboardShortcut(.return, modifiers: .command) : nil).accessibilityLabel("发送侧边消息")
                }
            }.padding(12).background(DS.composer, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(focused ? Color.agentAccent.opacity(0.35) : DS.strongLine, lineWidth: focused ? 1 : 0.5))
                .shadow(color: .black.opacity(0.05), radius: 6, y: 2).padding(10)
        }.floatingPanel()
            .onAppear { focused = true }.onChange(of: thread.focus) { _, _ in focused = true }
    }
}

struct MainExcerptTray: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ExcerptTray(excerpts: model.currentExcerpts) { item in
            if let key = model.selectedID { model.removeExcerpts([item], from: key) }
        }
    }
}

struct SideChatButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HeaderIconButton(symbol: "bubble.left.and.text.bubble.right", title: "打开侧边聊天") { model.openSideChat() }
    }
}
