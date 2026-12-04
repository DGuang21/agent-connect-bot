import SwiftUI

/// Right-hand inspector for the selected conversation: changes, terminal,
/// artifacts and dispatch, replacing separate popovers in the title bar.
struct ConversationInspector: View {
    enum Tab: String, CaseIterable, Identifiable { case changes, terminal, artifacts, dispatch; var id: Self { self } }
    @Environment(AppModel.self) var model
    @Environment(ConversationState.self) private var chat
    let selected: AgentConversation
    @Binding var tab: Tab
    var leadingInset: CGFloat = 12
    let close: () -> Void
    private var local: Bool { model.devices.first(where: { $0.id == selected.deviceId })?.remoteId == "localhost" && selected.cwd.hasPrefix("/") }
    var tabs: [Tab] { Tab.allCases.filter { $0 != .terminal || local } }
    private func badge(_ tab: Tab) -> Int {
        switch tab {
        case .changes: chat.changedFileCount
        case .artifacts: model.artifactReferences.count
        case .dispatch: model.dispatchTasks.filter { $0.source == selected.id }.count
        case .terminal: model.shells.conversation(selected.id)?.running == true ? 1 : 0
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DS.Space.s) {
                InspectorTabs(tabs: tabs, selection: $tab, title: { ["changes": "改动", "terminal": "终端", "artifacts": "工件", "dispatch": "调度"][$0.rawValue]! },
                              symbol: { ["changes": "plusminus.circle", "terminal": "apple.terminal", "artifacts": "doc.richtext", "dispatch": "point.3.connected.trianglepath.dotted"][$0.rawValue]! },
                              badge: { $0 == .terminal ? 0 : badge($0) }, live: { $0 == .terminal && badge($0) > 0 })
                Spacer(minLength: 0)
                HeaderIconButton(symbol: "xmark", title: "关闭检查器 ⌥⌘I", action: close).fixedSize()
                    .keyboardShortcut("i", modifiers: [.command, .option])
            }.padding(.leading, leadingInset).padding(.trailing, 8).frame(height: DS.headerHeight - Floating.inset * 2 + 8).windowDragArea()
            Group {
                switch tab {
                case .changes: ChangesPanel()
                case .terminal: ConversationShellView(store: model.shells, key: selected.id, cwd: selected.cwd, title: selected.project)
                case .artifacts: artifacts
                case .dispatch: DispatchTasksView(source: selected.id, embedded: true)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .floatingPanel()
        .onChange(of: tabs) { _, value in if !value.contains(tab) { tab = .changes } }
    }
    private var artifacts: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ArtifactHistoryRows()
                if !model.artifactReferences.isEmpty {
                    Divider()
                    Text("文件").font(.headline)
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(model.artifactReferences) { ArtifactCard(reference: $0, wide: true) }
                    }
                }
            }.padding(DS.Space.m).frame(maxWidth: .infinity, alignment: .leading)
        }.historyNavigation(parent: selected.id)
    }
}

extension AppModel {
    var childHistoryItems: [ChatMessage] {
        var keys = Set<String>()
        var items = messages.filter { $0.isChildAgent && keys.insert($0.historyKey).inserted }
        for source in childHistoryFiles.values.sorted(by: { $0.key < $1.key }) where keys.insert(source.key).inserted {
            items.append(ChatMessage(["type": "subagent", "item_id": source.key, "name": source.name, "agent_description": source.detail], turn: source.session))
        }
        return items
    }
    func refreshChildHistoryFiles(_ key: String) async {
        guard selectedID == key, let provider = selected?.provider, ["qoder", "qoder-web"].contains(provider),
              let parent = try? await host.call("qoderHistoryParent", ["key": key]) as? String else { return }
        let files = await Task.detached(priority: .utility) { QoderSessions.childFiles(parent) }.value
        guard selectedID == key, !Task.isCancelled else { return }
        childHistoryFiles = Dictionary(files.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

private struct OpenHistoryKey: EnvironmentKey { static let defaultValue: (String) -> Void = { _ in } }
private extension EnvironmentValues {
    var openHistory: (String) -> Void {
        get { self[OpenHistoryKey.self] }
        set { self[OpenHistoryKey.self] = newValue }
    }
}

extension View {
    func historyNavigation(parent: String, leading: CGFloat = 12) -> some View {
        modifier(HistoryNavigation(parent: parent, leading: leading))
    }
}

private struct HistoryNavigation: ViewModifier {
    @Environment(AppModel.self) private var model
    let parent: String
    let leading: CGFloat
    @State private var childKey: String?
    func body(content: Content) -> some View {
        ZStack {
            content.opacity(childKey == nil ? 1 : 0).accessibilityHidden(childKey != nil).allowsHitTesting(childKey == nil)
            if let key = childKey {
                ChildHistoryDetail(key: key, parent: parent, leading: leading) { childKey = nil }
                    .id(key)
            }
        }.environment(\.openHistory, { childKey = $0 })
        .onChange(of: parent) { _, _ in childKey = nil }
    }
}

extension ChatMessage {
    var childType: String { name.isEmpty || name == "子 Agent" || name == "Agent" ? "子 Agent" : "子 Agent · " + name }
    /// Hosts that send the task as JSON (`{"description", "prompt", "model"}`) carry the title in it.
    private var childArguments: [String: Any] { (input.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:] }
    var childDescription: String { agentDescription.isEmpty ? (childArguments["description"] as? String ?? "") : agentDescription }
    /// The task the main Agent gave, as text.
    var childPrompt: String { childArguments["prompt"] as? String ?? (childArguments.isEmpty ? input : "") }
    var childModel: String { childArguments["model"] as? String ?? "" }
    var childTitle: String { childDescription.isEmpty ? childType : childDescription }
    var childDetail: String { childDescription.isEmpty ? activitySummary : childType }
    var childStatus: String {
        switch agentStatus {
        case "running": "运行中"
        case "completed", "ended": "已完成"
        case "inactive": "已结束"
        case "failed", "error": "失败"
        case "stopped", "cancelled": "已停止"
        default: ""
        }
    }
}

/// A sub-agent in the transcript: one line like a tool step, opening the sub-agent panel.
struct SubagentRecord: View {
    @Environment(AppModel.self) private var model
    let item: ChatMessage
    @State private var hovering = false
    var body: some View {
        Button { model.openChild(item.historyKey) } label: {
            HStack(spacing: 8) {
                Image(systemName: "person.2").font(.system(size: 12)).foregroundStyle(DS.textFaint).frame(width: 18)
                Text(item.childLine).foregroundStyle(DS.textMuted).lineLimit(1).truncationMode(.tail)
                SubagentStatus(item: item)
                Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(DS.textFaint)
                Spacer(minLength: 0)
            }.font(.system(size: 13)).padding(.vertical, 3).contentShape(Rectangle())
                .opacity(hovering ? 1 : 0.92)
        }.buttonStyle(.plain).onHover { hovering = $0 }.help("在右侧查看子 Agent 的进度")
            .accessibilityIdentifier("history-child-row")
    }
}

/// 运行中 with a spinner, otherwise the final state in quiet text.
struct SubagentStatus: View {
    let item: ChatMessage
    var body: some View {
        if item.running || item.agentStatus == "running" {
            HStack(spacing: 4) { RunningRing(size: 10); Text("运行中") }.font(.system(size: 12)).foregroundStyle(Color.agentAccent).fixedSize()
        } else if !item.childStatus.isEmpty {
            Text(item.childStatus).font(.system(size: 12)).foregroundStyle(["失败", "已停止"].contains(item.childStatus) ? Color.orange : DS.textFaint).fixedSize()
        }
    }
}

extension AppModel {
    /// Opens a sub-agent beside the conversation; the side chat gives way, the transcript stays.
    func openChild(_ key: String) { if sideParent != nil { closeSideChat() }; childPanel = key }
}

/// The sub-agent panel on the right: who it is and how it is doing, a one-line summary,
/// then its steps and result. Refreshes while the sub-agent runs.
struct SubagentPane: View {
    @Environment(AppModel.self) private var model
    let key: String
    let parent: String
    var body: some View {
        let item = model.childHistoryItems.first { $0.historyKey == key }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "person.2.fill").font(.system(size: 12)).foregroundStyle(Color.agentAccent)
                    .frame(width: 26, height: 26).background(Color.agentAccent.opacity(0.1), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(item?.childTitle ?? "子 Agent").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(item.map { $0.childModel.isEmpty ? $0.childType : $0.childModel } ?? "子 Agent").font(.system(size: 11.5)).foregroundStyle(DS.textFaint).lineLimit(1)
                        if let item { SubagentStatus(item: item) }
                    }
                }
                Spacer(minLength: 4)
                HeaderIconButton(symbol: "xmark", title: "关闭子 Agent") { model.childPanel = nil }
            }.padding(.leading, 14).padding(.trailing, 10).frame(height: 56)
            if let item, case let summary = item.childSummary, !summary.isEmpty {
                Text(summary).font(.system(size: 12.5)).foregroundStyle(DS.textMuted).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .leading)
            }
            ChildHistoryDetail(key: key, parent: parent, leading: 12, embedded: true) { model.childPanel = nil }
        }.floatingPanel()
    }
}

/// Every sub-agent of the conversation, from the 子 Agent pill above the composer.
struct SubagentList: View {
    @Environment(AppModel.self) private var model
    let dismiss: () -> Void
    var body: some View {
        let children = model.childHistoryItems
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("子 Agent").font(.system(size: 13, weight: .semibold))
                Text("\(children.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(DS.textFaint)
                Spacer()
            }.padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(children, id: \.historyKey) { item in
                        Button { dismiss(); model.openChild(item.historyKey) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(item.childTitle).font(.system(size: 13, weight: .medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                    SubagentStatus(item: item)
                                }
                                if !item.childSummary.isEmpty { Text(item.childSummary).font(.system(size: 12)).foregroundStyle(DS.textFaint).lineLimit(2) }
                            }.padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(QuietButtonStyle())
                    }
                }.padding(.horizontal, 4).padding(.bottom, 6)
            }.frame(maxHeight: 360)
        }.frame(width: 340)
    }
}

extension ChatMessage {
    /// 子 Agent · description, or the type alone when the host gave no description.
    var childLine: String { childDescription.isEmpty ? childType : "子 Agent · " + childDescription }
    /// The sub-agent's result without the host's bookkeeping header (Kimi prefixes
    /// `agent_id:`, `actual_subagent_type:`, `status:`, `stop_reason:` lines and a `[summary]` tag).
    var childResult: String {
        var lines = output.components(separatedBy: "\n")
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty || first.range(of: "^\\s*([a-z_]+:\\s*\\S.*|\\[[a-z_ ]+\\])\\s*$", options: .regularExpression) != nil { lines.removeFirst() }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// One line on what the sub-agent is doing or produced: its latest step, else its result.
    var childSummary: String {
        let source = output.isEmpty ? (agentSteps.last.map { $0.text.isEmpty ? $0.title : $0.text } ?? agentActivity) : childResult
        // Skip host bookkeeping lines such as "agent_id: agent-39".
        let line = source.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && $0.range(of: "^[a-z_]+:\\s*\\S+$", options: .regularExpression) == nil }
        return String(line?.trimmingCharacters(in: CharacterSet(charactersIn: "#*- ")).prefix(160) ?? "")
    }
}

private struct HistoryRow: View {
    let title: String, detail: String, symbol: String
    var status = ""
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(Color.agentAccent).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.medium)).lineLimit(1)
                    if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 3)
                if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }.padding(.horizontal, 8).padding(.vertical, 5).frame(minHeight: 38).contentShape(Rectangle())
        }.buttonStyle(QuietButtonStyle()).accessibilityLabel(title + (detail.isEmpty ? "" : "，" + detail))
    }
}

struct ArtifactHistoryRows: View {
    @Environment(AppModel.self) private var model
    private struct Scan: Equatable { let parent: String?; let canPage: Bool }
    var body: some View {
        let children = model.childHistoryItems
        VStack(alignment: .leading, spacing: 2) {
            Text("子 Agent").font(.headline)
            ForEach(children, id: \.historyKey) { SubagentRecord(item: $0) }
            if model.olderBusy {
                ProgressView().controlSize(.mini).accessibilityLabel("正在读取更早的聊天记录")
            } else if children.isEmpty {
                Text("暂无子 Agent").font(.callout).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .task(id: model.selectedID) {
            if let id = model.selectedID { await model.refreshChildHistoryFiles(id) }
        }
        .task(id: Scan(parent: model.selectedID, canPage: model.hasMoreHistory && !model.messages.isEmpty)) {
            guard let parent = model.selected, parent.provider == "qoder-web" else { return }
            while !Task.isCancelled && model.selectedID == parent.id && model.hasMoreHistory && !model.messages.isEmpty {
                if !(await model.loadOlder(parent.id)) { break }
            }
        }
    }
}

private struct ChildHistoryDetail: View {
    @Environment(AppModel.self) private var model
    let key: String
    let parent: String
    let leading: CGFloat
    /// Inside the sub-agent panel the panel owns the title row.
    var embedded = false
    let back: () -> Void
    @State private var fileLines: [HistoryLine] = []
    @State private var reading = false
    @State private var failure: String?
    private var child: ChatMessage? {
        model.childHistoryItems.first { $0.historyKey == key }
    }
    var body: some View {
        let item = child
        VStack(alignment: .leading, spacing: 0) {
            if !embedded {
                HStack(spacing: 8) {
                    HeaderIconButton(symbol: "chevron.left", title: "返回聊天记录", action: back)
                        .accessibilityIdentifier("history-back")
                    Text(item?.childTitle ?? "子 Agent").font(.headline).lineLimit(1)
                    Spacer(minLength: 4)
                }.padding(.leading, leading).padding(.trailing, 12).frame(height: DS.headerHeight)
                Divider()
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if !fileLines.isEmpty {
                        ForEach(fileLines) { HistoryLineView(line: $0) }
                    } else if let item {
                        if !item.childPrompt.isEmpty { HistoryLineView(line: .init(id: "prompt", role: "user", title: "主 Agent", text: item.childPrompt)) }
                        ForEach(item.agentSteps) { HistoryLineView(line: $0) }
                        if !item.childResult.isEmpty { HistoryLineView(line: .init(id: "result", role: "result", title: "调用结果", text: item.childResult)) }
                        if !reading && item.agentSteps.isEmpty && item.output.isEmpty { Text("当前会话尚未收到子 Agent 的消息").font(.callout).foregroundStyle(.secondary) }
                    } else if !reading { Text("没有找到这条子对话的记录").foregroundStyle(.secondary) }
                    if reading { ProgressView().controlSize(.small) }
                    if let failure { Text(failure).font(.caption).foregroundStyle(.secondary) }
                }.padding(16).frame(maxWidth: DS.readingWidth, alignment: .leading).frame(maxWidth: .infinity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(embedded ? Color.clear : DS.panel).accessibilityIdentifier("history-child-detail")
        .task(id: key) { await readChild() }
    }
    private func readChild() async {
        reading = true
        defer { reading = false }
        if model.childHistoryFiles[key] == nil { await model.refreshChildHistoryFiles(parent) }
        guard let source = model.childHistoryFiles[key] else { return }
        var stamp: Date?
        do {
            repeat {
                try Task.checkCancellation()
                let previous = stamp
                let update = try await Task.detached(priority: .utility) { () throws -> (Date?, [HistoryLine]?) in
                    let date = try source.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                    guard date == nil || previous != date else { return (date, nil) }
                    return (date, try QoderSessions.childMessages(source))
                }.value
                try Task.checkCancellation()
                stamp = update.0
                if let lines = update.1 { fileLines = lines }
                reading = false
                guard child?.running == true else { return }
                try await Task.sleep(for: .seconds(3))
            } while !Task.isCancelled && model.selectedID == parent
        } catch is CancellationError { } catch { failure = "读取本机子对话失败：" + error.localizedDescription }
    }
}

private struct HistoryLineView: View {
    let line: HistoryLine
    @State private var open = false
    var body: some View {
        if line.role == "tool" {
            // A tool step reads like the main transcript: one quiet line that opens into its detail.
            VStack(alignment: .leading, spacing: 4) {
                Button { withAnimation(.easeOut(duration: 0.14)) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text(line.title).lineLimit(1)
                        if !line.input.isEmpty && !open { Text(line.input.split(separator: "\n").first.map(String.init) ?? "").foregroundStyle(DS.textFaint).lineLimit(1).truncationMode(.tail) }
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0))
                        Spacer(minLength: 0)
                    }.font(.system(size: 12.5)).foregroundStyle(DS.textMuted).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if open {
                    VStack(alignment: .leading, spacing: 6) {
                        if !line.input.isEmpty { Text(line.input).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled) }
                        if !line.text.isEmpty { Text(line.text).font(.system(size: 12)).foregroundStyle(DS.textMuted).lineLimit(30).textSelection(.enabled) }
                    }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(DS.codeSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.hairline))
                }
            }.accessibilityIdentifier("history-tool")
        } else if line.role == "user" {
            // The task the main Agent gave: a quoted block, folded to a few lines.
            VStack(alignment: .leading, spacing: 6) {
                Text(line.title == "主 Agent" ? "任务" : "提问").font(.system(size: 11.5, weight: .medium)).foregroundStyle(DS.textFaint)
                Text(InlineMarkdownCache.render(line.text, markdown: false)).font(.system(size: 12.5)).foregroundStyle(Color.primary.opacity(0.78))
                    .lineLimit(open ? nil : 5).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if line.text.count > 280 { Button(open ? "收起" : "展开全部") { withAnimation(.easeOut(duration: 0.14)) { open.toggle() } }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.agentAccent) }
            }.padding(.leading, 10).overlay(alignment: .leading) { Capsule().fill(Color.primary.opacity(0.12)).frame(width: 2.5) }
                .accessibilityIdentifier("history-message")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if line.role == "result" { Text("结果").font(.system(size: 11.5, weight: .medium)).foregroundStyle(DS.textFaint) }
                MarkdownContent(text: line.text)
            }.frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("history-message")
        }
    }
}
