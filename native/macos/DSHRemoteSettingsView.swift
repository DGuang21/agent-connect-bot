import SwiftUI

struct DSHRemoteSettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var address = ""
    @State private var name = "DSH"
    @State private var editing = false
    @State private var busy = false
    @State private var notice: String?
    private var configured: Bool { model.dshRemote["configured"] as? Bool == true }
    private var device: RemoteDevice? { model.devices.first { $0.provider == "deepseek" && $0.online } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                AgentMark(provider: "deepseek", size: 38)
                VStack(alignment: .leading, spacing: 4) {
                    Text("DeepSeek Harness").font(.headline)
                    Text(device != nil ? "已连接 · \(device!.name)" : configured ? "服务未打开" : "连接已运行的 DSH").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if configured { Button("修改连接") { editing.toggle() }.controlSize(.small) }
            }
            Text("使用 DSH Web 的登录链接接入。服务打开时显示会话，关闭后自动移出在线列表。").font(.callout).foregroundStyle(.secondary)
            if !configured || editing {
                TextField("设备名称", text: $name).textFieldStyle(.roundedBorder)
                SecureField("DSH Web 登录链接（包含 token）", text: $address).textFieldStyle(.roundedBorder).accessibilityLabel("DSH 远程连接地址")
                HStack { Button("连接 DSH") { save() }.buttonStyle(.borderedProminent).disabled(busy || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty); Text("地址安全保存在 macOS 钥匙串").font(.caption).foregroundStyle(.tertiary) }
            } else if let origin = model.dshRemote["origin"] as? String {
                HStack { Text(origin).font(.caption).foregroundStyle(.secondary); Spacer(); Button("断开连接") { save(disconnect: true) }.font(.caption).disabled(busy) }
            }
            if let device { DeviceDescriptionEditor(device: device) }
            if let notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
        }.padding(18).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08)))
            .onAppear { name = model.dshRemote["name"] as? String ?? "DSH" }
    }
    private func save(disconnect: Bool = false) {
        busy = true; notice = nil
        Task {
            defer { busy = false }
            do {
                _ = try await model.host.call("dshRemoteSave", ["url": disconnect ? "" : address, "name": name])
                address = ""; editing = false
                notice = disconnect ? nil : device == nil ? "连接已保存，等待 DSH 服务打开。" : "连接成功"
            } catch { notice = error.localizedDescription }
        }
    }
}
