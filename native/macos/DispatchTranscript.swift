import SwiftUI

/// Agent Connect's own traffic in a transcript. Agents ask through fenced blocks and the client
/// answers with results; neither is the person's message, so they render as quiet records.
extension DispatchRequestView {
    var symbol: String {
        switch action {
        case "list_devices": "desktopcomputer"
        case "list_projects": "folder"
        case "list_conversations": "text.magnifyingglass"
        case "read_conversation": "text.bubble"
        default: "paperplane"
        }
    }
}

/// The requests an Agent wrote at the end of a reply, in place of the raw JSON block:
/// one quiet line like a tool summary ("请求 Agent Connect · 查看项目 ›"), opening into the list.
struct DispatchRequestsRow: View {
    let requests: [DispatchRequestView]
    @State private var expanded = false
    @State private var hovering = false
    private var summary: String {
        let titles = requests.map(\.title).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return "请求 Agent Connect · " + titles.prefix(3).joined(separator: "、") + (requests.count > 1 ? " · \(requests.count) 项" : "")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { withAnimation(.easeOut(duration: 0.14)) { expanded.toggle() } } label: {
                HStack(spacing: 6) {
                    Text(summary).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).rotationEffect(.degrees(expanded ? 90 : 0))
                    Spacer(minLength: 0)
                }.font(.system(size: 13)).foregroundStyle(hovering ? Color.primary.opacity(0.8) : DS.textMuted).padding(.vertical, 3).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovering = $0 }.accessibilityLabel((expanded ? "收起" : "展开") + "调度请求")
            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(requests.enumerated()), id: \.offset) { _, request in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: request.symbol).font(.system(size: 11)).foregroundStyle(DS.textFaint).frame(width: 14)
                            Text(request.title).font(.system(size: 12.5)).foregroundStyle(Color.primary.opacity(0.8)).fixedSize()
                            if !request.detail.isEmpty { Text(request.detail).font(.system(size: 12)).foregroundStyle(DS.textFaint).lineLimit(1).truncationMode(.tail) }
                        }
                    }
                }.padding(.leading, 2).padding(.vertical, 4).transition(.opacity)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The results Agent Connect returned to the Agent, as one line in the activity timeline.
struct DispatchResultRow: View {
    let result: DispatchResultView
    @State private var expanded = false
    @State private var hovering = false
    private var summary: String {
        if result.count == 0 { return "Agent Connect 已回复" }
        return result.failed == 0 ? "Agent Connect 返回了 \(result.count) 项结果" : "Agent Connect 返回了 \(result.count) 项结果，\(result.failed) 项未完成"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { withAnimation(.easeOut(duration: 0.14)) { expanded.toggle() } } label: {
                HStack(spacing: 6) {
                    Text(summary).lineLimit(1).foregroundStyle(result.failed == 0 ? (hovering ? Color.primary.opacity(0.8) : DS.textMuted) : Color.orange)
                    if !result.notes.isEmpty { Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(DS.textFaint).rotationEffect(.degrees(expanded ? 90 : 0)) }
                    Spacer(minLength: 0)
                }.font(.system(size: 13)).padding(.vertical, 3).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovering = $0 }.disabled(result.notes.isEmpty)
            if expanded {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(result.notes.enumerated()), id: \.offset) { _, note in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: note.ok ? "checkmark" : "xmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(note.ok ? DiffColors.added : Color.orange).frame(width: 12)
                            Text(DispatchActions.title(note.action)).font(.system(size: 12.5)).foregroundStyle(Color.primary.opacity(0.8))
                            if !note.error.isEmpty { Text(note.error).font(.system(size: 12)).foregroundStyle(DS.textFaint).lineLimit(2) }
                        }
                    }
                }.padding(.leading, 2).padding(.vertical, 4).transition(.opacity)
            }
        }
    }
}

enum DispatchActions {
    static func title(_ action: String) -> String {
        ["list_devices": "查看设备", "list_projects": "查看项目", "list_conversations": "查找对话", "read_conversation": "读取对话", "create_task": "派出任务"][action] ?? action
    }
}

/// Opens a conversation that continues another one: where it came from and how much was brought along.
struct HandoffBanner: View {
    let brief: HandoffBrief
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.swap").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.agentAccent)
                .frame(width: 30, height: 30).background(Color.agentAccent.opacity(0.1), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("接手自 \(brief.agent)").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.primary.opacity(0.85))
                Text("「\(brief.title)」· 带上了\(brief.full ? "完整对话" : "摘要")").font(.system(size: 12)).foregroundStyle(DS.textFaint).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color.agentAccent.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.agentAccent.opacity(0.14), lineWidth: 0.5))
    }
}

/// Confirmation for a task an Agent wants to hand to another Agent: who runs it, where, and what.
struct DispatchTaskCard: View {
    @Environment(AppModel.self) private var model
    let interaction: AgentInteraction
    private var task: [String: Any] { interaction.request["dispatch_task"] as? [String: Any] ?? [:] }
    private var deviceID: String { task["device_id"] as? String ?? "" }
    private var device: RemoteDevice? { model.devices.first { $0.id == deviceID } }
    private var provider: String { device?.provider ?? task["provider"] as? String ?? "" }
    private var deviceName: String { device != nil ? model.placeName(deviceID) : (task["device_name"] as? String ?? "未知设备").replacingOccurrences(of: ".local", with: "") }
    private var cwd: String { task["cwd"] as? String ?? "" }
    private var prompt: String { task["prompt"] as? String ?? "" }
    private var reason: String { interaction.request["action"] as? String ?? "" }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "paperplane").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.agentAccent)
                Text("派出任务").font(.system(size: 14, weight: .semibold))
                Text("需要你确认").font(.system(size: 11.5)).foregroundStyle(DS.textFaint)
                Spacer(minLength: 0)
            }
            HStack(spacing: 12) {
                AgentMark(provider: provider, size: 32)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(provider.isEmpty ? "Agent" : model.agentName(provider)).font(.system(size: 13.5, weight: .medium))
                        Text(deviceName).font(.system(size: 12.5)).foregroundStyle(DS.textMuted)
                        if let device, !device.online { ToneBadge(text: "离线", tone: .warn) }
                    }
                    if !cwd.isEmpty {
                        Label { Text(cwd).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.head) } icon: { Image(systemName: "folder").font(.system(size: 10.5)) }
                            .foregroundStyle(DS.textFaint).help(cwd)
                    }
                }
                Spacer(minLength: 0)
            }.padding(12).background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text("任务内容").font(.system(size: 11.5, weight: .medium)).foregroundStyle(DS.textFaint)
                ScrollView { Text(prompt).font(.system(size: 13.5)).lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 160).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 10).overlay(alignment: .leading) { Capsule().fill(Color.agentAccent.opacity(0.5)).frame(width: 3) }
            }
            if !reason.isEmpty {
                Label { Text(reason).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "lightbulb").font(.system(size: 11)) }
                    .font(.system(size: 12.5)).foregroundStyle(DS.textMuted)
            }
            HStack(spacing: 8) {
                Text("派出后会在那台设备上新建一段对话执行，结果自动带回这里。").font(.system(size: 11.5)).foregroundStyle(DS.textFaint).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button { model.answer(interaction, ["decision": "rejected"]) } label: { HStack(spacing: 6) { Text("不派"); QuestionKeyCap(text: "Esc") } }.keyboardShortcut(.cancelAction)
                Button("派出任务") { model.answer(interaction, ["decision": "approved"]) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(device.map { !$0.online } ?? false)
            }.controlSize(.regular)
        }.padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.composer, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.07), radius: 10, y: 5)
    }
}
