import SwiftUI
import CoreImage.CIFilterBuiltins
import AppKit

struct RelayPhone: Codable, Identifiable { let id: String; let name: String; let createdAt: String; let online: Bool }
struct RelayState: Codable {
    var server = ""; var enabled = false; var connected = false; var status = "未启用"
    var qr = ""; var expiresAt: Double = 0; var devices: [RelayPhone] = []
}

struct RelaySettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var server = ""
    @State private var registrationKey = ""
    @State private var allowLocal = false
    @State private var busy = false
    @State private var error = ""
    @State private var removing: RelayPhone?
    private func perform(_ method: String, _ params: [String: Any] = [:]) {
        busy = true; error = ""
        Task { do { _ = try await model.host.call(method, params); if method == "relayConfigure" { registrationKey = "" } } catch { self.error = error.localizedDescription }; busy = false }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right").font(.system(size: 17)).foregroundStyle(Color.agentAccent)
                    .frame(width: 38, height: 38).background(Color.agentAccent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) { Text("手机访问").font(.headline); Text(model.relay.status).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                ToneBadge(text: model.relay.connected ? "已连接" : model.relay.enabled ? "连接中" : "未启用", tone: model.relay.connected ? .ok : model.relay.enabled ? .warn : .idle)
                if model.relay.enabled { Button("关闭中转") { perform("relayDisable") }.disabled(busy) }
            }
            Text("手机 App 扫码后，可查看已接入设备与完整对话、发送消息、新建对话和处理审批。此 Mac 需要保持运行并联网。").font(.callout).foregroundStyle(.secondary)
            TextField("中转服务器，例如 https://relay.example.com", text: $server).textFieldStyle(.roundedBorder)
            SecureField(model.relay.server.isEmpty ? "服务器接入密钥" : "已有身份可留空；填写新密钥会重新注册", text: $registrationKey).textFieldStyle(.roundedBorder)
            Toggle("允许本机或局域网 HTTP 联调", isOn: $allowLocal).font(.caption)
            HStack {
                Button(model.relay.enabled ? "更新连接" : "启用中转") { perform("relayConfigure", ["server": server.trimmingCharacters(in: .whitespacesAndNewlines), "registrationKey": registrationKey, "allowLocal": allowLocal]) }.buttonStyle(.borderedProminent).disabled(busy || server.isEmpty)
                Button("生成配对二维码") { perform("relayPair") }.disabled(busy || !model.relay.connected)
            }
            if !model.relay.qr.isEmpty {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let remaining = max(0, Int(model.relay.expiresAt / 1000 - context.date.timeIntervalSince1970))
                    if remaining > 0, let image = qrImage(model.relay.qr) {
                        HStack(alignment: .center, spacing: 18) {
                            Image(nsImage: image).interpolation(.none).resizable().frame(width: 184, height: 184).padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 10) {
                                Text("在手机 App 中扫码").font(.headline)
                                Text("二维码仅限一次配对\n\(remaining / 60) 分 \(remaining % 60) 秒后失效").font(.caption).foregroundStyle(.secondary)
                                Button("复制配对链接") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(model.relay.qr, forType: .string) }
                                Text("配对成功即允许这台手机操作你的会话，请勿分享二维码。").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } else { Text("二维码已过期，请重新生成。").foregroundStyle(.secondary).font(.callout) }
                }
            }
            if !model.relay.devices.isEmpty { Divider(); Text("已配对手机").font(.subheadline.weight(.semibold)) }
            ForEach(model.relay.devices) { phone in
                HStack { Image(systemName: "iphone"); VStack(alignment: .leading) { Text(phone.name); Text(phone.online && model.relay.connected ? "在线" : "离线").font(.caption).foregroundStyle(.secondary) }; Spacer(); Button("移除") { removing = phone }.disabled(!model.relay.connected || busy) }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red).font(.callout).textSelection(.enabled) }
        }.settingsCard()
            .onAppear { server = model.relay.server; allowLocal = server.hasPrefix("http://") }
            .onChange(of: model.relay.server) { _, value in if server.isEmpty { server = value; allowLocal = value.hasPrefix("http://") } }
            .confirmationDialog("移除此手机的访问权限？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) { Button("移除手机", role: .destructive) { if let phone = removing { perform("relayRevoke", ["deviceId": phone.id]) }; removing = nil } } message: { Text("会立即断开连接，之后需要重新扫码配对。") }
    }
    private func qrImage(_ value: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator(); filter.message = Data(value.utf8); filter.correctionLevel = "M"
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}
