import SwiftUI

struct ConversationMCPView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var servers: [[String: Any]] = []
    @State private var loading = true
    @State private var supported = false
    @State private var dispatch = false
    @State private var error: String?
    private var canDispatch: Bool { model.selected.flatMap { model.deviceFeatures[$0.deviceId]?.dispatch } == true }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack { Label("MCP 工具", systemImage: "puzzlepiece.extension").font(.system(size: 19, weight: .semibold)); Spacer(); QuietIconButton(symbol: "xmark", title: "关闭") { dismiss() } }
            if loading { HStack { ProgressView().controlSize(.small); Text("正在读取 Agent 工具…").foregroundStyle(.secondary) }.padding(.vertical, 12) }
            else if let error { Text(error).font(.callout).foregroundStyle(.orange) }
            else if supported {
                if servers.isEmpty { Text("当前 Agent 没有返回已配置的 MCP。").font(.callout).foregroundStyle(.secondary) }
                ScrollView { VStack(spacing: 8) { ForEach(Array(servers.enumerated()), id: \.offset) { _, server in
                    HStack(spacing: 12) { Image(systemName: "puzzlepiece.extension").foregroundStyle(Color.agentAccent); VStack(alignment: .leading, spacing: 4) { Text(server["name"] as? String ?? "MCP").font(.system(size: 12, weight: .medium)); Text(server["status"] as? String ?? "已配置").font(.caption).foregroundStyle(.secondary) }; Spacer(); if let count = server["tools"] as? Int, count > 0 { Text("\(count) 个工具").font(.caption).foregroundStyle(.secondary) } }.padding(12).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
                } } }.frame(maxHeight: 220)
            } else { Text("这台 Agent 的连接暂未提供 MCP 列表或动态安装接口。请在该设备的原客户端管理扩展，已配置的工具仍由 Agent 使用。").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            Divider()
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 24)).foregroundStyle(Color.agentAccent)
                VStack(alignment: .leading, spacing: 7) { Text("Agent Connect 调度").font(.system(size: 13, weight: .semibold)); Text("让主 Agent 查看设备与项目，并将任务交给其他设备上的 Agent。").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if dispatch { Label("已接入此对话", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green) }
                    else if canDispatch { Button("新建带调度 MCP 的对话") { dismiss(); model.newConversation(); model.newDispatch = true }.buttonStyle(.borderedProminent).controlSize(.small) }
                    else { Text("选择支持 MCP 的本机 Agent，或用 AI 直连作为调度入口。").font(.caption).foregroundStyle(.secondary) }
                }
            }
        }.padding(24).frame(width: 460).task {
            guard let key = model.selectedID else { loading = false; return }
            do { let result = try await model.host.call("mcpStatus", ["key": key]) as? [String: Any] ?? [:]; servers = result["servers"] as? [[String: Any]] ?? []; supported = result["supported"] as? Bool ?? false; dispatch = result["dispatch"] as? Bool ?? false }
            catch { self.error = error.localizedDescription }
            loading = false
        }
    }
}
