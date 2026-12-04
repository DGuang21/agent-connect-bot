import SwiftUI

/// One Agent turn laid out like Kimi Code: replies and tool activity in the order
/// they happened, then the files the turn changed and a quiet action row.
struct AgentResponseView: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.provider == rhs.provider && lhs.running == rhs.running && lhs.revealID == rhs.revealID &&
        lhs.turnTime == rhs.turnTime && lhs.turnDiff == rhs.turnDiff && lhs.block.items == rhs.block.items
    }
    @State private var hovering = false
    let block: ChatBlock
    let provider: String
    let running: Bool
    let revealID: String?
    /// Unified diff the host reported for this turn (Codex), if any.
    var turnDiff: String? = nil
    var openChanges: () -> Void = {}
    /// When the turn ended: the host's turn time, else the last item's end.
    var turnTime: TurnTime? = nil
    /// Files this turn changed: the host's turn diff when present, else the edit tools' own diffs.
    private var changedFiles: [DiffFile] {
        if let turnDiff, !turnDiff.isEmpty { return DiffFile.parse(turnDiff) }
        var order: [String] = [], map: [String: DiffFile] = [:]
        for file in block.items.flatMap(\.fileDiffs) {
            if var existing = map[file.path] { existing.additions += file.additions; existing.deletions += file.deletions; map[file.path] = existing }
            else { order.append(file.path); map[file.path] = file }
        }
        return order.compactMap { map[$0] }
    }
    private var finishedAt: Date? { turnTime?.ended ?? block.items.compactMap { $0.endedAt ?? $0.startedAt }.max() }
    private var replyText: String {
        block.answer.map(\.text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")
    }
    var body: some View {
        let segments = block.segments.filter { $0.isActivity || $0.items.contains { !$0.isBlankReply } }
        let lastID = segments.last?.id
        VStack(alignment: .leading, spacing: 12) {
            ForEach(segments) { segment in
                if segment.isActivity {
                    ActivityRun(items: segment.items, provider: provider, running: running && segment.id == lastID, revealID: revealID)
                } else {
                    // A reply that was only an Agent Connect block or whitespace has nothing to show
                    // and must not leave an empty gap in the transcript.
                    ForEach(segment.items.filter { !$0.isBlankReply }) { item in
                        MessageView(item: item, provider: provider, showHeader: false).equatable()
                            .chatHighlight(revealID == item.id).id(item.id)
                    }
                }
            }
            if !running, case let files = changedFiles, !files.isEmpty { TurnChangesCard(files: files, open: openChanges).padding(.top, 2) }
            if !running, case let text = replyText, !text.isEmpty { TurnFooter(text: text, finished: finishedAt, hovering: hovering).padding(.top, -4) }
        }.frame(maxWidth: .infinity, alignment: .leading).onHover { hovering = $0 }
    }
}

/// Copy, side question and quote for a finished turn, under its last reply. Hidden until the
/// turn is hovered or focused, so a finished transcript reads as text only.
private struct TurnFooter: View {
    @Environment(AppModel.self) var model
    let text: String
    var finished: Date? = nil
    let hovering: Bool
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @FocusState private var focusedButton: String?
    @State private var copied = false
    var body: some View {
        HStack(spacing: 0) {
            Group {
                button(copied ? "checkmark" : "doc.on.doc", copied ? "已复制" : "复制回复") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); copied = true }
                button("bubble.left.and.text.bubble.right", "在侧边追问这条回复") { model.openSideChat(text) }
                button("quote.bubble", "引用到输入框") { model.reuseMessage(text, quote: true) }
            }
            if let finished { Text(ChatFormatting.stamp(finished)).font(.system(size: 12)).monospacedDigit().foregroundStyle(DS.textFaint).padding(.leading, 6).help(finished.formatted(date: .complete, time: .standard)) }
        }.padding(.leading, -5).opacity(visible ? 1 : 0).animation(.easeOut(duration: 0.12), value: visible)
            .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(1.5)); copied = false } }
    }
    private var visible: Bool { hovering || focusedButton != nil || copied || voiceOver }
    private func button(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(DS.textMuted).frame(width: 26, height: 24).contentShape(Rectangle()) }
            .buttonStyle(QuietButtonStyle()).focused($focusedButton, equals: symbol).help(title).accessibilityLabel(title)
    }
}

/// Consecutive tool steps. One step is one line; several fold into a summary line
/// ("运行了 2 条命令 · 查看了 1 个文件 ›") that opens into the steps. The run that is
/// still executing stays open so its progress is visible.
private struct ActivityRun: View {
    let items: [ChatMessage]
    let provider: String
    let running: Bool
    let revealID: String?
    @State private var choice: Bool?
    @State private var visibleCount = 12
    @State private var hovering = false
    private var expanded: Bool { choice ?? running }
    /// Reasoning markers without text add nothing unless they are live or being revealed.
    private var steps: [ChatMessage] { items.filter { !$0.isEmptyReasoning || $0.running || $0.id == revealID } }
    var body: some View {
        let steps = steps
        VStack(alignment: .leading, spacing: 2) {
            if steps.count == 1, let item = steps.first {
                step(item)
            } else if steps.count > 1 {
                Button { withAnimation(.easeOut(duration: 0.16)) { choice = !expanded } } label: {
                    HStack(spacing: 6) {
                        Text(title(steps)).lineLimit(1).truncationMode(.tail)
                        Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).rotationEffect(.degrees(expanded ? 90 : 0))
                        Spacer(minLength: 0)
                    }.font(.system(size: 13)).foregroundStyle(hovering ? Color.primary.opacity(0.8) : DS.textMuted).padding(.vertical, 3).contentShape(Rectangle())
                }.buttonStyle(.plain).onHover { hovering = $0 }
                    .accessibilityLabel((expanded ? "收起" : "展开") + "执行过程").help("\(steps.count) 个步骤")
                if expanded {
                    VStack(alignment: .leading, spacing: 2) {
                        if steps.count > visibleCount {
                            Button("显示前面的 \(steps.count - visibleCount) 步") { visibleCount += 40 }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.agentAccent).padding(.vertical, 3)
                        }
                        ForEach(steps.suffix(visibleCount)) { step($0) }
                    }.transition(.opacity)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .onAppear(perform: reveal).onChange(of: revealID) { _, _ in reveal() }
    }
    @ViewBuilder private func step(_ item: ChatMessage) -> some View {
        if item.type == "assistant_message" || item.type == "dispatch_result" { MessageView(item: item, provider: provider, showHeader: false).equatable().chatHighlight(revealID == item.id).id(item.id) }
        else { ChatToolRecord(item: item, reveal: revealID == item.id).chatHighlight(revealID == item.id).id(item.id) }
    }
    /// "运行了 2 条命令 · 查看了 1 个文件 · 23s"; while running, "正在运行命令 · 已运行了 1 条命令".
    private func title(_ steps: [ChatMessage]) -> String {
        let done = Self.summary(steps.filter { !$0.running })
        guard running else { return done + (Self.span(steps).map { " · " + $0 } ?? "") }
        let now = steps.last(where: \.running)?.activityKind.progressive ?? "正在思考"
        return done == ActivityKind.thinking.summary(1) ? now : now + " · 已" + done
    }
    /// Wall time from the first step's start to the last step's end, as the host reported them.
    static func span(_ steps: [ChatMessage]) -> String? {
        let starts = steps.compactMap(\.startedAt)
        let ends = steps.compactMap { step -> Date? in
            if let end = step.endedAt { return end }
            guard let start = step.startedAt, let ms = step.durationMs else { return nil }
            return start.addingTimeInterval(ms / 1000)
        }
        guard let first = starts.min(), let last = ends.max(), last > first else { return nil }
        return ChatFormatting.duration(last.timeIntervalSince(first))
    }
    static func summary(_ steps: [ChatMessage]) -> String {
        var counts: [ActivityKind: Int] = [:]
        for item in steps { counts[item.activityKind, default: 0] += item.activityKind == .edit ? max(1, item.fileDiffs.count) : 1 }
        let parts = ActivityKind.allCases.filter { $0 != .thinking }.compactMap { kind in counts[kind].map { kind.summary($0) } }
        return parts.isEmpty ? ActivityKind.thinking.summary(1) : parts.prefix(3).joined(separator: " · ")
    }
    private func reveal() { if let revealID, items.contains(where: { $0.id == revealID }) { visibleCount = items.count; choice = true } }
}

/// "N 个文件已修改 +a −d" card under a reply, like Kimi Code: three files, then an expander.
struct TurnChangesCard: View {
    let files: [DiffFile]
    let open: () -> Void
    @State private var expanded = false
    var body: some View {
        let added = files.reduce(0) { $0 + $1.additions }, removed = files.reduce(0) { $0 + $1.deletions }
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                HStack(spacing: 8) {
                    Image(systemName: "pencil.line").font(.system(size: 12)).foregroundStyle(DS.textMuted)
                    Text("\(files.count) 个文件已修改").font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.85))
                    Spacer(minLength: 8)
                    DiffStat(added: added, removed: removed)
                    DiffBar(added: added, removed: removed)
                }.padding(.horizontal, 14).frame(height: 40).contentShape(Rectangle())
            }.buttonStyle(.plain).help("在检查器中查看改动")
            Rectangle().fill(DS.hairline).frame(height: 0.5)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(expanded ? files : Array(files.prefix(3))) { file in
                    Button(action: open) {
                        HStack(spacing: 10) {
                            Text((file.path as NSString).lastPathComponent).font(.system(size: 12.5)).foregroundStyle(Color.primary.opacity(0.85)).lineLimit(1)
                            Text((file.path as NSString).deletingLastPathComponent).font(.system(size: 12)).foregroundStyle(DS.textFaint).lineLimit(1).truncationMode(.head)
                            Spacer(minLength: 8)
                            DiffStat(added: file.additions, removed: file.deletions)
                        }.padding(.horizontal, 14).frame(height: 30).contentShape(Rectangle())
                    }.buttonStyle(QuietButtonStyle())
                }
            }.padding(.vertical, 4)
            if files.count > 3 {
                Rectangle().fill(DS.hairline).frame(height: 0.5)
                Button { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } } label: {
                    HStack(spacing: 5) { Text(expanded ? "收起" : "还有 \(files.count - 3) 个文件"); Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(expanded ? 180 : 0)) }
                        .font(.system(size: 12.5)).foregroundStyle(DS.textMuted).padding(.horizontal, 14).frame(height: 34).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.strongLine, lineWidth: 0.5))
    }
}
struct DiffStat: View {
    let added: Int
    let removed: Int
    var body: some View {
        HStack(spacing: 4) {
            if added > 0 { Text("+\(added)").foregroundStyle(DiffColors.added) }
            if removed > 0 { Text("−\(removed)").foregroundStyle(DiffColors.removed) }
        }.font(.system(size: 11.5, weight: .medium, design: .monospaced))
    }
}
/// Five-segment proportion bar of additions to deletions.
struct DiffBar: View {
    let added: Int
    let removed: Int
    var body: some View {
        let total = max(1, added + removed), green = Int((Double(added) / Double(total) * 5).rounded())
        HStack(spacing: 1.5) { ForEach(0..<5, id: \.self) { index in RoundedRectangle(cornerRadius: 1).fill(index < green ? DiffColors.added : added + removed == 0 ? Color.primary.opacity(0.12) : DiffColors.removed).frame(width: 6, height: 6) } }
    }
}

@MainActor func agentDisplayName(_ provider: String) -> String {
    ["assistant": "Agent Connect", "codex": "Codex", "kimi": "Kimi", "claude": "Claude", "qoder": "Qoder 本机", "qoder-web": "Qoder 在线", "hermes": "Hermes", "deepseek": "DeepSeek", "openclaw": "OpenClaw"][AppModel.brand(provider)] ?? "Agent"
}

enum ActivityKind: Int, CaseIterable {
    case thinking, read, search, command, edit, app, web, agent, dispatch, note, other
    func summary(_ count: Int) -> String {
        switch self {
        case .thinking: "思考过程"
        case .read: "查看了 \(count) 个文件"
        case .search: "搜索了 \(count) 次"
        case .command: "运行了 \(count) 条命令"
        case .edit: "编辑了 \(count) 个文件"
        case .app: "操作了 \(count) 次应用"
        case .web: "浏览了 \(count) 个网页"
        case .agent: "调用了 \(count) 次子 Agent"
        case .dispatch: "Agent Connect 回复了 \(count) 次"
        case .note: "更新了 \(count) 次进度"
        case .other: "执行了 \(count) 次工具调用"
        }
    }
    var progressive: String {
        switch self {
        case .thinking: "正在思考"
        case .read: "正在查看文件"
        case .search: "正在搜索"
        case .command: "正在运行命令"
        case .edit: "正在编辑文件"
        case .app: "正在操作应用"
        case .web: "正在浏览网页"
        case .agent: "正在协作"
        case .dispatch: "正在等待 Agent Connect"
        case .note: "正在更新进度"
        case .other: "正在调用工具"
        }
    }
}

extension ChatMessage {
    private static let commandTools: Set<String> = ["终端", "Bash", "bash", "Shell", "shell", "exec", "exec_command", "run_shell_command", "execute_bash", "local_shell"]
    private static let readTools: Set<String> = ["Read", "read_file", "ReadFile", "ReadMediaFile", "imageView", "view_image", "read", "list_attachments", "LS", "ls"]
    private static let searchTools: Set<String> = ["Grep", "Glob", "grep_search", "file_search", "Search", "codebase_search", "find"]
    private static let webTools: Set<String> = ["webSearch", "WebSearch", "web_search", "WebFetch", "FetchURL", "fetch", "tavily_search"]
    private static let editTools: Set<String> = ["Write", "Edit", "MultiEdit", "str_replace", "fs_write", "apply_patch", "write_file", "edit_file"]
    private static let noteTools: Set<String> = ["NotifyUser", "TodoList", "TodoWrite", "update_plan", "contextCompaction", "sleep", "WaitFor", "TaskOutput", "TaskStop", "TaskList"]
    var activityKind: ActivityKind {
        switch type {
        case "reasoning": return .thinking
        case "plan": return .note
        case "file_change": return .edit
        case "subagent": return .agent
        case "dispatch_result": return .dispatch
        default:
            let short = name.split(separator: "__").last.map(String.init) ?? name
            if !fileDiffs.isEmpty || Self.editTools.contains(short) { return .edit }
            if Self.commandTools.contains(short) { return .command }
            if Self.readTools.contains(short) { return .read }
            if Self.searchTools.contains(short) { return .search }
            if Self.webTools.contains(short) || short.hasPrefix("tavily") || short.hasPrefix("browser") { return .web }
            if short == "js" || short.hasPrefix("computer") || name.contains("kimi-cu") { return .app }
            if ["Agent", "Task", "spawn_agent"].contains(short) { return .agent }
            if Self.noteTools.contains(short) { return .note }
            return .other
        }
    }
    var activityTitle: String {
        switch type {
        case "dispatch_result": return "Agent Connect 回复"
        case "reasoning": return "思考过程"
        case "file_change": return "编辑"
        case "plan": return "执行计划"
        case "subagent": return "协作 Agent"
        default:
            // A tool's own `title` argument is detail ("截图新版本"); the line leads with what kind of step it is.
            let short = name.split(separator: "__").last.map(String.init) ?? name
            if short == "js" { return "运行脚本" }
            switch activityKind {
            case .command: return "运行"
            case .read: return "查看"
            case .search: return "搜索"
            case .edit: return "编辑"
            case .app: return "操作应用"
            case .web: return name == "webSearch" || name.lowercased().contains("search") ? "网页搜索" : "打开网页"
            case .agent: return "协作 Agent"
            case .dispatch: return "Agent Connect 回复"
            case .note: return ["NotifyUser": "汇报进度", "TodoList": "更新待办", "TodoWrite": "更新待办", "update_plan": "更新计划", "contextCompaction": "压缩上下文", "sleep": "等待", "WaitFor": "等待任务", "TaskOutput": "查看后台任务", "TaskStop": "停止后台任务", "TaskList": "查看后台任务"][short] ?? short
            default: return short
            }
        }
    }
    var activityIcon: String {
        switch activityKind {
        case .thinking: return "lightbulb"
        case .read: return "doc.text"
        case .search: return "magnifyingglass"
        case .command: return "apple.terminal"
        case .edit: return "pencil"
        case .app: return "display"
        case .web: return "globe"
        case .agent: return "person.2"
        case .dispatch: return "point.3.connected.trianglepath.dotted"
        case .note: return type == "plan" ? "list.bullet.clipboard" : "checklist"
        case .other: return "wrench.and.screwdriver"
        }
    }
    /// An Agent reply with no prose, requests or files to render.
    var isBlankReply: Bool {
        type == "assistant_message" && proseWithoutDispatch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && dispatchRequests.isEmpty && artifacts.isEmpty
    }
    /// Reasoning entries without visible text add no information to the timeline.
    var isEmptyReasoning: Bool { type == "reasoning" && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var activitySummary: String {
        if activityKind == .command { return ChatFormatting.displayCommand(rawActivitySummary) }
        return rawActivitySummary
    }
    private var rawActivitySummary: String {
        if type == "reasoning" { return String(text.split(separator: "\n").first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })?.trimmingCharacters(in: CharacterSet(charactersIn: "*# ")).prefix(90) ?? "") }
        if let data = input.data(using: .utf8), let arguments = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["command", "cmd", "query", "path", "file_path", "url", "pattern", "title", "description", "message"] {
                if let value = arguments[key] as? String, !value.isEmpty { return String(value.split(separator: "\n").first?.prefix(120) ?? "") }
            }
            if let commands = arguments["command"] as? [String] { return commands.joined(separator: " ").prefix(120).description }
            return ""
        }
        let source = input.isEmpty ? text : input
        return String(source.split(separator: "\n").first?.prefix(150) ?? "")
    }
}

extension View {
    func chatHighlight(_ active: Bool) -> some View {
        self.background { RoundedRectangle(cornerRadius: 10).fill(active ? Color.agentAccent.opacity(0.06) : .clear).padding(-6) }
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(active ? Color.agentAccent.opacity(0.25) : .clear).padding(-6).allowsHitTesting(false) }
    }
}
