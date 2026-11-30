import SwiftUI

struct AgentResponseView: View {
    let block: ChatBlock
    let provider: String
    let running: Bool
    let revealID: String?
    var body: some View {
        let segments = block.segments
        let hasReply = segments.contains { !$0.isActivity }
        let lastID = segments.last?.id
        VStack(alignment: .leading, spacing: 12) {
            if hasReply || running {
                HStack(spacing: 8) {
                    AgentMark(provider: provider, size: 20)
                    Text(agentDisplayName(provider)).font(.system(size: 13, weight: .semibold))
                    if running { ProgressView().controlSize(.mini).scaleEffect(0.8) }
                    Spacer()
                }
            }
            ForEach(segments) { segment in
                if segment.isActivity {
                    ChatExecutionGroup(items: segment.items, provider: provider, running: running && segment.id == lastID, revealID: revealID)
                } else {
                    ForEach(segment.items) { item in
                        MessageView(item: item, provider: provider, showHeader: false, compact: item.phase == "commentary").equatable()
                            .chatHighlight(revealID == item.id).id(item.id)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ChatExecutionGroup: View {
    let items: [ChatMessage]
    let provider: String
    let running: Bool
    let revealID: String?
    @State private var expanded = false
    @State private var visibleCount = 16
    @State private var hovering = false
    private var title: String {
        guard running, let last = items.last else { return summary }
        return last.browserCompletion != nil ? "浏览操作完成" : last.activityTitle + (last.activitySummary.isEmpty ? "" : " · " + last.activitySummary)
    }
    /// "思考 · 运行 3 条命令 · 修改 2 个文件" instead of an opaque step count.
    private var summary: String {
        var counts: [ActivityKind: Int] = [:]
        for item in items { counts[item.activityKind, default: 0] += item.activityKind == .edit ? max(1, item.fileDiffs.count) : 1 }
        let parts = ActivityKind.allCases.compactMap { kind -> String? in
            guard let count = counts[kind], count > 0 else { return nil }
            return kind.summary(count)
        }
        return parts.isEmpty ? "执行过程" : parts.prefix(4).joined(separator: " · ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.16)) { expanded.toggle() } } label: {
                HStack(spacing: 8) {
                    Group {
                        if running { ProgressView().controlSize(.mini).scaleEffect(0.8) }
                        else { Image(systemName: "checklist").font(.system(size: 11)) }
                    }.frame(width: 14, height: 14)
                    Text(title).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(expanded ? 90 : 0)).opacity(hovering || expanded ? 1 : 0.6)
                    Spacer(minLength: 0)
                }.font(.system(size: 12)).foregroundStyle(hovering ? Color.primary : Color.secondary).padding(.vertical, 6).padding(.horizontal, 8)
                    .background(hovering ? DS.rowHover : .clear, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovering = $0 }.padding(.leading, -8)
                .accessibilityLabel(expanded ? "收起执行过程" : "展开执行过程").help("\(items.count) 个步骤 · 查看工具调用与阶段记录")
            if expanded {
                VStack(alignment: .leading, spacing: 2) {
                    if items.count > visibleCount { Button("显示前面的 \(items.count - visibleCount) 项") { visibleCount += 40 }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Color.agentAccent).padding(.vertical, 4) }
                    ForEach(visibleItems) { item in
                        MessageView(item: item, provider: provider, showHeader: false, compact: true).equatable().chatHighlight(revealID == item.id).id(item.id)
                    }
                }.padding(.leading, 14).padding(.top, 4).padding(.bottom, 4)
                    .overlay(alignment: .leading) { Rectangle().fill(DS.hairline).frame(width: 1).padding(.leading, 6).padding(.vertical, 6) }
                    .transition(.opacity)
            }
        }.onAppear(perform: reveal).onChange(of: revealID) { _, _ in reveal() }
    }
    private func reveal() { if let revealID, items.contains(where: { $0.id == revealID }) { visibleCount = items.count; expanded = true } }
    /// Empty reasoning markers are hidden unless they are the item being revealed or still running.
    private var visibleItems: [ChatMessage] {
        Array(items.suffix(visibleCount)).filter { !$0.isEmptyReasoning || $0.id == revealID || $0.running }
    }
}

@MainActor func agentDisplayName(_ provider: String) -> String {
    ["assistant": "Agent Connect", "codex": "Codex", "kimi": "Kimi", "claude": "Claude", "hermes": "Hermes", "deepseek": "DeepSeek", "openclaw": "OpenClaw"][AppModel.brand(provider)] ?? "Agent"
}

enum ActivityKind: Int, CaseIterable {
    case thinking, read, search, command, edit, app, web, agent, note, other
    func summary(_ count: Int) -> String {
        switch self {
        case .thinking: "思考"
        case .read: "查看 \(count) 个文件"
        case .search: "搜索 \(count) 次"
        case .command: "运行 \(count) 条命令"
        case .edit: "修改 \(count) 个文件"
        case .app: "操作应用 \(count) 次"
        case .web: "浏览 \(count) 个网页"
        case .agent: "协作 Agent \(count) 次"
        case .note: "记录进度"
        case .other: "\(count) 个工具"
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
        case "reasoning": return "思考"
        case "file_change": return "修改文件"
        case "plan": return "执行计划"
        case "subagent": return "协作 Agent"
        default:
            if let data = input.data(using: .utf8), let arguments = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let title = arguments["title"] as? String, !title.isEmpty { return title }
            switch activityKind {
            case .command: return "运行命令"
            case .read: return "查看"
            case .search: return "搜索"
            case .edit: return "编辑文件"
            case .app: return "操作应用"
            case .web: return name == "webSearch" || name.lowercased().contains("search") ? "网页搜索" : "打开网页"
            case .agent: return "协作 Agent"
            case .note: return ["NotifyUser": "汇报进度", "TodoList": "更新待办", "TodoWrite": "更新待办", "contextCompaction": "压缩上下文", "sleep": "等待", "WaitFor": "等待任务"][name] ?? name
            default: return name.split(separator: "__").last.map(String.init) ?? name
            }
        }
    }
    var activityIcon: String {
        switch activityKind {
        case .thinking: return "brain"
        case .read: return "doc.text"
        case .search: return "magnifyingglass"
        case .command: return "terminal"
        case .edit: return "pencil.line"
        case .app: return "cursorarrow.rays"
        case .web: return "globe"
        case .agent: return "person.2"
        case .note: return type == "plan" ? "list.bullet.clipboard" : "text.badge.checkmark"
        case .other: return "wrench.and.screwdriver"
        }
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
