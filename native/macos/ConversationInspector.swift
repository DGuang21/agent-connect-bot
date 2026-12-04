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
                HeaderIconButton(symbol: "sidebar.trailing", title: "关闭检查器", action: close).fixedSize()
                    .keyboardShortcut("i", modifiers: [.command, .option])
            }.padding(.leading, leadingInset).padding(.trailing, 12).frame(height: DS.headerHeight).windowDragArea()
            Divider().opacity(0.6)
            Group {
                switch tab {
                case .changes: ChangesPanel()
                case .terminal: ConversationShellView(store: model.shells, key: selected.id, cwd: selected.cwd, title: selected.project)
                case .artifacts: artifacts
                case .dispatch: DispatchTasksView(source: selected.id, embedded: true)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(DS.panel)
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

private extension ChatMessage {
    var childType: String { name.isEmpty || name == "子 Agent" || name == "Agent" ? "子 Agent" : "子 Agent · " + name }
    var childTitle: String { agentDescription.isEmpty ? childType : agentDescription }
    var childDetail: String { agentDescription.isEmpty ? activitySummary : childType }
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

struct SubagentRecord: View {
    @Environment(\.openHistory) private var open
    let item: ChatMessage
    var body: some View {
        HistoryRow(title: item.childTitle, detail: item.childDetail, symbol: "person.2", status: item.childStatus) { open(item.historyKey) }
            .accessibilityIdentifier("history-child-row")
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
            HStack(spacing: 8) {
                HeaderIconButton(symbol: "chevron.left", title: "返回聊天记录", action: back)
                    .accessibilityIdentifier("history-back")
                Text(item?.childTitle ?? "子 Agent").font(.headline).lineLimit(1)
                Spacer(minLength: 4)
            }.padding(.leading, leading).padding(.trailing, 12).frame(height: DS.headerHeight)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if !fileLines.isEmpty {
                        ForEach(fileLines) { HistoryLineView(line: $0) }
                    } else if let item {
                        if !item.input.isEmpty { HistoryLineView(line: .init(id: "prompt", role: "user", title: "主 Agent", text: item.input)) }
                        ForEach(item.agentSteps) { HistoryLineView(line: $0) }
                        if !item.output.isEmpty { HistoryLineView(line: .init(id: "result", role: "result", title: "调用结果", text: item.output)) }
                        if !reading && item.agentSteps.isEmpty && item.output.isEmpty { Text("当前会话尚未收到子 Agent 的消息").font(.callout).foregroundStyle(.secondary) }
                    } else if !reading { Text("没有找到这条子对话的记录").foregroundStyle(.secondary) }
                    if reading { ProgressView().controlSize(.small) }
                    if let failure { Text(failure).font(.caption).foregroundStyle(.secondary) }
                }.padding(16).frame(maxWidth: DS.readingWidth, alignment: .leading).frame(maxWidth: .infinity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DS.panel).accessibilityIdentifier("history-child-detail")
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
    var body: some View {
        if line.role == "tool" {
            DisclosureGroup(line.title) {
                VStack(alignment: .leading, spacing: 6) {
                    if !line.input.isEmpty { Text(line.input).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                    if !line.text.isEmpty { Text(line.text).textSelection(.enabled) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.font(.callout).accessibilityIdentifier("history-tool")
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text(line.role == "user" ? (line.title == "主 Agent" ? "主 Agent" : "提问") : line.role == "result" ? "调用结果" : "子 Agent")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if line.role == "user" { Text(InlineMarkdownCache.render(line.text, markdown: false)).textSelection(.enabled) }
                else { MarkdownContent(text: line.text) }
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(line.role == "user" ? DS.userBubble : .clear, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityIdentifier("history-message")
        }
    }
}
