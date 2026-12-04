import SwiftUI

/// Continue a conversation with another Agent, or ask one on the side. Every entry point
/// (composer chip, list menu, selection capsule) opens the same sheet.
struct HandoffRequest: Identifiable {
    enum Purpose { case main, side }
    let id = UUID()
    let purpose: Purpose
    let conversation: AgentConversation
    var target: RemoteDevice? = nil
    var excerpt: String? = nil
}

struct HandoffPreview: Equatable { let turns: Int; let summary: Int; let full: Int }

extension AppModel {
    /// Where an Agent runs, without repeating the Agent: 本机, or the host's name.
    func placeName(_ deviceID: String) -> String {
        guard let device = devices.first(where: { $0.id == deviceID }) else { return "未知设备" }
        return device.remoteId == "localhost" ? "本机" : device.name.replacingOccurrences(of: ".local", with: "")
    }
    /// Other ready Agents that can open a conversation in a project, local ones first.
    func handoffTargets(excluding deviceID: String) -> [RemoteDevice] {
        devices.filter { $0.admitted && $0.online && $0.id != deviceID && $0.provider != "assistant" }
            .sorted { ($0.remoteId == "localhost" ? 0 : 1, agentName($0.provider), $0.name) < ($1.remoteId == "localhost" ? 0 : 1, agentName($1.provider), $1.name) }
    }
    func handoffBlocked(_ conversation: AgentConversation) -> String? {
        if conversation.provider == "assistant" { return "AI 直连对话暂不支持更换 Agent" }
        if conversation.isRunning { return "回复结束后才能更换 Agent" }
        if conversation.needsAttention { return "先处理待确认事项再更换 Agent" }
        return nil
    }
    func beginHandoff(_ purpose: HandoffRequest.Purpose, _ conversation: AgentConversation, excerpt: String? = nil) {
        pendingHandoff = HandoffRequest(purpose: purpose, conversation: conversation, excerpt: excerpt)
    }
    func handoffPreview(_ conversation: AgentConversation) async throws -> HandoffPreview {
        let value = try await host.call("handoffPreview", ["key": conversation.id]) as? [String: Any] ?? [:]
        return HandoffPreview(turns: value["turns"] as? Int ?? 0, summary: value["summary"] as? Int ?? 0, full: value["full"] as? Int ?? 0)
    }
    /// Throws so the sheet can keep itself open and show what went wrong.
    func handoff(_ request: HandoffRequest, to target: RemoteDevice, mode: String, note: String) async throws {
        switch request.purpose {
        case .main:
            handoffBusy = true; defer { handoffBusy = false }
            let result = try await host.call("handoff", ["key": request.conversation.id, "deviceId": target.id, "mode": mode, "text": note]) as? [String: Any]
            if let key = result?["key"] as? String { scope = "all"; search = ""; select(key) }
        case .side:
            let parent = request.conversation.id
            if selectedID != parent { select(parent) }
            closeSideChat()
            let thread = SideThread(key: nil)
            thread.target = target.id; thread.mode = mode
            if let old = sideThreads[parent] { thread.draft = old.draft; thread.excerpts = old.excerpts }
            sideThreads[parent] = thread
            sideSessions.removeValue(forKey: parent)
            UserDefaults.standard.set(sideSessions, forKey: "chat.sideSessions")
            openSideChat(request.excerpt)
            if !note.isEmpty, let conversation = conversations.first(where: { $0.id == parent }) { thread.draft = note; sendSide(conversation, thread: thread) }
        }
    }
}

/// Beside the composer: the Agent this conversation runs on. Clicking it opens the switch sheet.
struct ComposerAgentButton: View {
    @Environment(AppModel.self) private var model
    let conversation: AgentConversation
    /// Mark only, for a narrow composer.
    var compact = false
    @State private var hovering = false
    var body: some View {
        let blocked = model.handoffBlocked(conversation)
        Button { model.beginHandoff(.main, conversation) } label: {
            HStack(spacing: 6) {
                if model.handoffBusy { ProgressView().controlSize(.mini).frame(width: 15, height: 15) }
                else { AgentMark(provider: conversation.provider, size: 15) }
                if !compact { Text(model.agentName(conversation.provider)).font(.system(size: 12.5, weight: .medium)).lineLimit(1).fixedSize() }
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.textFaint)
                    .opacity(hovering && blocked == nil ? 1 : 0.0).frame(width: hovering && blocked == nil ? nil : 0)
            }.foregroundStyle(Color.primary.opacity(blocked == nil ? 0.82 : 0.45)).padding(.horizontal, 9).frame(height: 28)
                .background(Color.primary.opacity(hovering && blocked == nil ? 0.07 : 0.045), in: Capsule()).contentShape(Capsule())
                .animation(.easeOut(duration: 0.12), value: hovering)
        }.buttonStyle(.plain).onHover { hovering = $0 }
            .disabled(blocked != nil || model.handoffBusy)
            .help(blocked ?? "\(model.agentName(conversation.provider)) · \(model.placeName(conversation.deviceId))\n点击换一个 Agent 继续")
            .accessibilityLabel("当前 Agent \(model.agentName(conversation.provider))，点击更换")
    }
}

/// One sheet for both purposes: who takes over, how much of the conversation travels, and
/// an optional first instruction. Errors stay in the sheet so nothing is lost.
struct HandoffSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: HandoffRequest
    @State private var target: RemoteDevice?
    @State private var mode = "summary"
    @State private var note = ""
    @State private var preview: HandoffPreview?
    @State private var previewError: String?
    @State private var working = false
    @State private var failure: String?
    private var main: Bool { request.purpose == .main }
    private var source: AgentConversation { request.conversation }
    private var targets: [RemoteDevice] { model.handoffTargets(excluding: source.deviceId) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 18)
            Rectangle().fill(DS.hairline).frame(height: 0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    section("交给谁") { targetList }
                    section("带上多少内容") { modes }
                    section(main ? "接下来让它做什么" : "想问什么") { noteField }
                    if let excerpt = request.excerpt, !excerpt.isEmpty { quoted(excerpt) }
                }.padding(.horizontal, 24).padding(.vertical, 20)
            }.frame(maxHeight: 460)
            Rectangle().fill(DS.hairline).frame(height: 0.5)
            footer.padding(.horizontal, 24).padding(.vertical, 14)
        }.frame(width: 520).background(DS.panel)
            .task { target = targets.first; await loadPreview() }
    }
    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                AgentMark(provider: source.provider, size: 34).offset(x: -11)
                Group { if let target { AgentMark(provider: target.provider, size: 34) } else { Circle().fill(Color.primary.opacity(0.06)).frame(width: 34, height: 34) } }
                    .overlay(Circle().strokeBorder(DS.panel, lineWidth: 2.5).frame(width: 38, height: 38)).offset(x: 13, y: 6)
            }.frame(width: 60, height: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(main ? "换一个 Agent 继续" : "问问另一个 Agent").font(.system(size: 17, weight: .semibold))
                HStack(spacing: 5) {
                    Text(model.agentName(source.provider))
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold))
                    Text(target.map { model.agentName($0.provider) } ?? "选择 Agent").foregroundStyle(target == nil ? DS.textFaint : Color.agentAccent)
                    if !source.project.isEmpty { Text("·").foregroundStyle(DS.textFaint); Label(source.project, systemImage: "folder").labelStyle(.titleAndIcon) }
                }.font(.system(size: 12)).foregroundStyle(DS.textMuted).lineLimit(1)
            }
            Spacer(minLength: 0)
            QuietIconButton(symbol: "xmark", title: "关闭") { dismiss() }
        }
    }
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(DS.textMuted)
            content()
        }
    }
    @ViewBuilder private var targetList: some View {
        if targets.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "bolt.horizontal.circle").font(.system(size: 18)).foregroundStyle(DS.textFaint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("没有其他已连接的 Agent").font(.system(size: 13, weight: .medium))
                    Text("在 设置 → 设备 启用本机 Agent 或接入远程设备后再试。").font(.system(size: 12)).foregroundStyle(DS.textFaint)
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            VStack(spacing: 0) {
                ForEach(Array(targets.enumerated()), id: \.element.id) { index, device in
                    if index > 0 { Rectangle().fill(DS.hairline).frame(height: 0.5).padding(.leading, 52) }
                    Button { target = device } label: {
                        HStack(spacing: 12) {
                            AgentMark(provider: device.provider, size: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.agentName(device.provider)).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.primary.opacity(0.88))
                                Text(model.placeName(device.id)).font(.system(size: 11.5)).foregroundStyle(DS.textFaint)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: target?.id == device.id ? "checkmark.circle.fill" : "circle").font(.system(size: 16))
                                .foregroundStyle(target?.id == device.id ? Color.agentAccent : Color.primary.opacity(0.18))
                        }.padding(.horizontal, 12).frame(height: 50).contentShape(Rectangle())
                            .background(target?.id == device.id ? Color.agentAccent.opacity(0.06) : .clear)
                    }.buttonStyle(.plain).accessibilityAddTraits(target?.id == device.id ? .isSelected : [])
                }
            }.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.strongLine, lineWidth: 0.5))
        }
    }
    private var modes: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                modeCard("summary", "摘要", "每轮提问、最终回复和改动的文件", size: preview?.summary)
                modeCard("full", "完整对话", "全部消息和工具调用，工具输出截短", size: preview?.full)
            }
            if let previewError { Label(previewError, systemImage: "exclamationmark.triangle").font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            else if let preview { Text("原对话共 \(preview.turns) 轮。新 Agent 看不到原对话，只能看到这里带过去的内容；项目文件以磁盘上的为准。").font(.system(size: 11.5)).foregroundStyle(DS.textFaint).fixedSize(horizontal: false, vertical: true) }
        }
    }
    private func modeCard(_ id: String, _ title: String, _ detail: String, size: Int?) -> some View {
        let selected = mode == id
        return Button { mode = id } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: id == "summary" ? "text.alignleft" : "text.justify.leading").font(.system(size: 12, weight: .medium))
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 14)).foregroundStyle(selected ? Color.agentAccent : Color.primary.opacity(0.18))
                }.foregroundStyle(selected ? Color.agentAccent : Color.primary.opacity(0.85))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(DS.textMuted).fixedSize(horizontal: false, vertical: true)
                Group {
                    if let size { Text("约 " + Self.characters(size)) } else if previewError == nil { Text("正在估算…") } else { Text(" ") }
                }.font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(DS.textFaint)
            }.padding(12).frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading).contentShape(Rectangle())
                .background(selected ? Color.agentAccent.opacity(0.06) : Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Color.agentAccent.opacity(0.45) : DS.strongLine, lineWidth: selected ? 1 : 0.5))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var noteField: some View {
        TextField(main ? "可选。例如：接着把登录页的测试补完" : "例如：这段实现有什么隐患？", text: $note, axis: .vertical)
            .textFieldStyle(.plain).font(.system(size: 13.5)).lineLimit(2...5)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.hairline, lineWidth: 0.5))
    }
    private func quoted(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("引用").font(.system(size: 12, weight: .semibold)).foregroundStyle(DS.textMuted)
            Text(text).font(.system(size: 13)).foregroundStyle(DS.textMuted).lineLimit(4)
                .padding(.leading, 10).overlay(alignment: .leading) { Capsule().fill(Color.agentAccent.opacity(0.5)).frame(width: 3) }
        }
    }
    private var footer: some View {
        HStack(spacing: 10) {
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(main ? "会在同一项目里新开一段对话，原对话保留，可以随时切回。" : "侧边对话用同一项目目录，回答可以引用回主对话。").font(.system(size: 11.5)).foregroundStyle(DS.textFaint)
            }
            Spacer(minLength: 8)
            Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(action: confirm) {
                HStack(spacing: 6) {
                    if working { ProgressView().controlSize(.small) }
                    Text(working ? "正在交接…" : main ? "开始交接" : "在侧边打开")
                }.frame(minWidth: 84)
            }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(target == nil || working)
        }.controlSize(.large)
    }
    private func loadPreview() async {
        do { preview = try await model.handoffPreview(source) }
        catch { previewError = error.localizedDescription }
    }
    private func confirm() {
        guard let target else { return }
        working = true; failure = nil
        Task {
            do { try await model.handoff(request, to: target, mode: mode, note: note.trimmingCharacters(in: .whitespacesAndNewlines)); dismiss() }
            catch { failure = error.localizedDescription }
            working = false
        }
    }
    static func characters(_ count: Int) -> String {
        count >= 10_000 ? String(format: "%.1f 万字", Double(count) / 10_000) : "\(count) 字"
    }
}
