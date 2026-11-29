import SwiftUI

struct DispatchTaskRecord: Decodable, Identifiable {
    let id: String; let source: String; let deviceId: String; let deviceName: String; let provider: String
    let cwd: String; let prompt: String; let reason: String; let status: String
    let createdAt: Double; let updatedAt: Double
    let taskId: String?; let error: String?; let summary: String?
    var label: String { ["submitting": "正在下发", "accepted": "已接收", "running": "执行中", "needs_attention": "等待处理", "completed": "已完成", "failed": "失败", "stopped": "已停止", "unknown": "待确认"][status] ?? status }
    var active: Bool { ["submitting", "accepted", "running"].contains(status) }
    var attention: Bool { ["needs_attention", "failed", "unknown"].contains(status) }
    var color: Color { ["failed", "needs_attention", "unknown"].contains(status) ? .orange : status == "completed" ? .green : .agentAccent }
}

struct DispatchTasksButton: View {
    @EnvironmentObject var model: AppModel
    let source: String
    @State private var presented = false
    private var count: Int { model.dispatchTasks.filter { $0.source == source }.count }
    var body: some View {
        Button { presented = true } label: { HStack(spacing: 5) { Image(systemName: "point.3.connected.trianglepath.dotted"); Text("调度"); if count > 0 { Text("\(count)").monospacedDigit() } }.font(.system(size: 11)).padding(.horizontal, 8).frame(height: 28) }.buttonStyle(QuietButtonStyle()).help("本次对话的设备与 Agent 调度记录").accessibilityLabel("对话调度记录").sheet(isPresented: $presented) { DispatchTasksView(source: source) }
    }
}

struct DispatchTasksView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let source: String
    /// Inside the conversation inspector: no close button, fills the pane.
    var embedded = false
    @State private var busy: Set<String> = []
    @State private var error: String?
    @State private var filter = "all"
    @State private var expanded: Set<String> = []
    private var records: [DispatchTaskRecord] { model.dispatchTasks.filter { $0.source == source }.sorted { $0.createdAt > $1.createdAt } }
    private var filtered: [DispatchTaskRecord] { records.filter { filter == "all" || (filter == "active" && $0.active) || (filter == "attention" && $0.attention) || (filter == "done" && $0.status == "completed") } }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack { VStack(alignment: .leading, spacing: 5) { Text("这次对话的调度").font(.system(size: 21, weight: .semibold)); Text("\(Set(records.map(\.deviceName)).count) 台设备 · \(records.count) 项任务").font(.system(size: 12)).foregroundStyle(.secondary) }; Spacer(); if !embedded { QuietIconButton(symbol: "xmark", title: "关闭") { dismiss() } } }
            if records.isEmpty {
                VStack(spacing: 14) { Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 38)).foregroundStyle(Color.agentAccent.opacity(0.7)); Text("把任务交给合适的设备").font(.headline); Text("让 AI 直连或接入调度 MCP 的主 Agent 分配任务。这里会记录执行设备、Agent、任务内容与结果。").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 370); Text("在设备描述中填写机器用途、可用环境和擅长任务，可帮助 Agent 选择执行目标。").font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center).frame(maxWidth: 390) }.frame(maxWidth: .infinity).padding(.vertical, 65)
            } else {
                HStack(spacing: 6) {
                    filterButton("全部", "all", records.count)
                    filterButton("执行中", "active", records.filter(\.active).count)
                    filterButton("需处理", "attention", records.filter(\.attention).count)
                    filterButton("已完成", "done", records.filter { $0.status == "completed" }.count)
                    Spacer()
                }
                ScrollView { LazyVStack(alignment: .leading, spacing: 12) {
                    if filtered.isEmpty { Text("这里暂时没有任务").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 60) }
                    ForEach(filtered) { record in task(record) }
                } }.frame(minHeight: 240, maxHeight: 470)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.orange) }
            HStack { Text("任务记录随本客户端的调度自动保存").font(.system(size: 10)).foregroundStyle(.tertiary); Spacer() }
        }.padding(embedded ? 16 : 24).frame(width: embedded ? nil : 620).frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil, alignment: .topLeading)
    }
    private func task(_ record: DispatchTaskRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AgentMark(provider: record.provider, size: 24)
                VStack(alignment: .leading, spacing: 4) { Text(record.deviceName).font(.system(size: 12, weight: .semibold)); Text(model.agentName(record.provider) + " · " + URL(fileURLWithPath: record.cwd).lastPathComponent).font(.system(size: 11)).foregroundStyle(.secondary) }
                Spacer()
                Label(record.label, systemImage: record.status == "completed" ? "checkmark.circle.fill" : record.status == "running" ? "waveform" : "circle.fill").font(.system(size: 10, weight: .medium)).foregroundStyle(record.color).padding(.horizontal, 8).padding(.vertical, 5).background(record.color.opacity(0.08), in: Capsule())
            }
            Text(record.prompt).font(.system(size: 13, weight: .medium)).lineSpacing(5).lineLimit(expanded.contains(record.id) ? nil : 3).textSelection(.enabled)
            if record.prompt.count > 140 { Button(expanded.contains(record.id) ? "收起任务内容" : "展开完整任务") { if expanded.contains(record.id) { expanded.remove(record.id) } else { expanded.insert(record.id) } }.buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(Color.agentAccent) }
            if !record.reason.isEmpty { Label(record.reason, systemImage: "arrow.triangle.branch").font(.system(size: 11)).foregroundStyle(.secondary) }
            if let summary = record.summary, !summary.isEmpty { DisclosureGroup("执行结果") { MarkdownContent(text: summary).padding(.top, 8) }.font(.system(size: 11)) }
            if let error = record.error, !error.isEmpty { Text(error).font(.caption).foregroundStyle(.orange).lineLimit(3) }
            HStack { Text(Date(timeIntervalSince1970: record.createdAt / 1000), format: .dateTime.month().day().hour().minute()).font(.system(size: 10)).foregroundStyle(.tertiary); Spacer(); if let taskID = record.taskId {
                Button(busy.contains(record.id) ? "查询中…" : "查看进度") { refresh(record) }.disabled(busy.contains(record.id))
                Button("打开执行对话 ↗") { dismiss(); model.select(taskID) }
            } }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Color.agentAccent)
        }.padding(16).background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 13)).overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.065)))
    }
    private func filterButton(_ title: String, _ id: String, _ count: Int) -> some View {
        Button { filter = id } label: { HStack(spacing: 5) { Text(title); Text("\(count)").monospacedDigit().opacity(0.65) }.font(.system(size: 11, weight: .medium)).padding(.horizontal, 11).padding(.vertical, 8).background(filter == id ? Color.agentAccent.opacity(0.10) : .clear, in: Capsule()).foregroundStyle(filter == id ? Color.agentAccent : .secondary) }.buttonStyle(.plain)
    }
    private func refresh(_ record: DispatchTaskRecord) {
        guard let taskID = record.taskId else { return }; busy.insert(record.id)
        Task { defer { busy.remove(record.id) }; do { _ = try await model.host.call("dispatchTool", ["name": "get_task", "arguments": ["taskId": taskID], "source": source]) } catch { self.error = error.localizedDescription } }
    }
}

struct DispatchInlineSummary: View {
    @EnvironmentObject var model: AppModel
    let source: String
    @State private var presented = false
    private var records: [DispatchTaskRecord] { model.dispatchTasks.filter { $0.source == source } }
    var body: some View {
        if !records.isEmpty {
            Button { presented = true } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(Color.agentAccent)
                        Text("协作任务").font(.system(size: 11, weight: .semibold))
                        Text("\(records.count) 项").font(.system(size: 10)).foregroundStyle(.secondary)
                        Spacer()
                        if records.contains(where: \.active) { Text("\(records.filter(\.active).count) 项执行中").font(.system(size: 10)).foregroundStyle(Color.agentAccent) }
                        Image(systemName: "arrow.up.right").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    ForEach(records.sorted { $0.updatedAt > $1.updatedAt }.prefix(3)) { record in
                        HStack(spacing: 8) {
                            AgentMark(provider: record.provider, size: 16)
                            Text(record.deviceName).font(.system(size: 10, weight: .medium)).lineLimit(1).frame(width: 110, alignment: .leading)
                            Text(record.prompt).font(.system(size: 11)).lineLimit(1).foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            Text(record.label).font(.system(size: 10)).foregroundStyle(record.color)
                        }
                    }
                }.padding(13).background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.06)))
            }.buttonStyle(.plain).accessibilityLabel("查看协作任务与执行设备").sheet(isPresented: $presented) { DispatchTasksView(source: source) }
        }
    }
}
