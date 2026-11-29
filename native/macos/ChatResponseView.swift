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
        VStack(alignment: .leading, spacing: 14) {
            if hasReply || running {
                HStack(spacing: 7) {
                    AgentMark(provider: provider, size: 20)
                    Text(agentDisplayName(provider)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    if running { Circle().fill(Color.agentAccent).frame(width: 4, height: 4); Text("处理中").font(.system(size: 10)).foregroundStyle(.tertiary) }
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
    private var title: String {
        guard running, let last = items.last else { return "执行过程" }
        return last.browserCompletion != nil ? "浏览操作完成" : last.activityTitle
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.16)) { expanded.toggle() } } label: {
                HStack(spacing: 7) {
                    if running { ProgressView().controlSize(.mini).frame(width: 14) }
                    else { Image(systemName: "line.3.horizontal").font(.system(size: 11)).frame(width: 14) }
                    Text(title).lineLimit(1).truncationMode(.tail)
                    Text("· \(items.count)").monospacedDigit().foregroundStyle(.tertiary)
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(expanded ? 90 : 0))
                    Spacer(minLength: 0)
                }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 5).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(expanded ? "收起执行过程" : "展开执行过程").help("查看工具调用与阶段记录")
            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    if items.count > visibleCount { Button("显示前面的 \(items.count - visibleCount) 项") { visibleCount += 40 }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Color.agentAccent) }
                    ForEach(items.suffix(visibleCount)) { item in
                        MessageView(item: item, provider: provider, showHeader: false, compact: true).equatable().chatHighlight(revealID == item.id).id(item.id)
                    }
                }.padding(.leading, 15).padding(.top, 9).padding(.bottom, 5)
                    .overlay(alignment: .leading) { Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1).padding(.leading, 5).padding(.top, 8) }
            }
        }.onAppear(perform: reveal).onChange(of: revealID) { _, _ in reveal() }
    }
    private func reveal() { if let revealID, items.contains(where: { $0.id == revealID }) { visibleCount = items.count; expanded = true } }
}

@MainActor func agentDisplayName(_ provider: String) -> String {
    ["assistant": "Agent Connect", "codex": "Codex", "kimi": "Kimi", "claude": "Claude", "hermes": "Hermes", "deepseek": "DeepSeek", "openclaw": "OpenClaw"][AppModel.brand(provider)] ?? "Agent"
}

extension ChatMessage {
    var activityTitle: String {
        switch type {
        case "reasoning": return "思考过程"
        case "file_change": return "修改文件"
        case "plan": return "执行计划"
        case "subagent": return "协作 Agent"
        default:
            if let data = input.data(using: .utf8), let arguments = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let title = arguments["title"] as? String, !title.isEmpty { return title }
            return ["js": "操作应用", "exec": "执行操作", "exec_command": "运行命令", "wait": "等待任务完成" ][name] ?? name
        }
    }
    var activityIcon: String {
        switch type {
        case "reasoning": return "sparkle"
        case "file_change": return "doc.badge.gearshape"
        case "plan": return "list.bullet.clipboard"
        case "subagent": return "person.2"
        default: return "terminal"
        }
    }
    var activitySummary: String {
        if let data = input.data(using: .utf8), let arguments = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["command", "cmd", "path", "file_path", "pattern", "description"] { if let value = arguments[key] as? String { return String(value.split(separator: "\n").first?.prefix(120) ?? "") } }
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
