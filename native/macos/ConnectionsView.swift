import SwiftUI
import AppKit

struct DevicesSettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var pairingCode = ""
    @State private var pairingDeviceID: String?
    @State private var logoutProvider: String?
    @State private var kimiGuide = false
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 16) {
                    RelaySettingsView()
                    ForEach(["codex", "kimi"], id: \.self) { provider in accountCard(provider) }
                    DSHRemoteSettingsView()
                    VStack(alignment: .leading, spacing: 14) {
                        Text("本机 Agent").font(.title3.weight(.semibold))
                        Text("复用各 Agent 在本机的登录和配置。接入后可查看会话，并在指定项目里运行任务。").font(.callout).foregroundStyle(.secondary)
                        ForEach(model.localAgents) { agent in LocalAgentRow(agent: agent).environmentObject(model) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if let notice = model.accountNotice { Label(notice, systemImage: "checkmark.circle.fill").foregroundStyle(Color.agentAccent).font(.callout).frame(maxWidth: .infinity, alignment: .leading) }
                    if let error = model.error { Text(error).foregroundStyle(.red).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                }.padding(24)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .confirmationDialog("断开这个 Agent 的账号？", isPresented: Binding(get: { logoutProvider != nil }, set: { if !$0 { logoutProvider = nil } })) { Button("断开连接", role: .destructive) { if let p = logoutProvider { model.accountAction("logout", provider: p) }; logoutProvider = nil } } message: { Text("会移除此客户端的登录状态。桌面 Agent 和原有对话不受影响。") }
    }
    private func accountCard(_ provider: String) -> some View {
        let account = model.accounts.first { $0.id == provider }, devices = model.devices.filter { $0.provider == provider }, busy = model.accountBusy == provider
        let connected = account?.connected == true, codex = provider == "codex", verified = !codex || account?.authorized == true
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                AgentMark(provider: provider, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.agentName(provider)).font(.headline)
                    Text(accountSummary(provider, connected: connected, verified: verified, devices: devices)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if connected { accountMenu(provider, verified: verified, busy: busy) }
            }
            if !connected {
                Text(codex ? "登录 ChatGPT 账号后验证本客户端，再用配对码逐台接入 Codex 主机。" : "授权 Kimi 账号后，运行 Kimi Remote 的设备会自动出现。").font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if codex {
                        Button("使用本机 Codex 账号") { model.accountAction("desktopLogin", provider: provider) }.buttonStyle(.borderedProminent)
                        Button("登录其他账号") { model.accountAction("login", provider: provider) }.buttonStyle(.bordered)
                    } else {
                        Button("连接 Kimi") { model.accountAction("login", provider: provider) }.buttonStyle(.borderedProminent)
                    }
                }.disabled(busy)
            } else {
                if codex && !verified {
                    Text("先验证本客户端身份，之后才能用各主机的配对码接入。").font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    if codex {
                        if verified {
                            Button { pairingDeviceID = "manual"; pairingCode = ""; model.error = nil } label: { Label("添加 Codex 主机", systemImage: "plus") }.buttonStyle(.borderedProminent)
                        } else {
                            Button("验证本客户端") { model.accountAction("verify", provider: provider) }.buttonStyle(.borderedProminent)
                            Button { } label: { Label("添加 Codex 主机", systemImage: "plus") }.buttonStyle(.bordered).disabled(true).help("先验证本客户端")
                        }
                        Button { model.refresh() } label: { Label("刷新主机", systemImage: "arrow.clockwise") }.buttonStyle(.bordered)
                    } else {
                        Button { kimiGuide.toggle() } label: { Label("添加设备", systemImage: "plus") }.buttonStyle(.borderedProminent)
                        Button { model.refresh() } label: { Label("刷新设备", systemImage: "arrow.clockwise") }.buttonStyle(.bordered)
                    }
                }.disabled(busy)
                if !codex && kimiGuide { kimiAddGuide(busy: busy) }
                if codex && pairingDeviceID == "manual" { pairingForm(device: nil, busy: busy) }
                if !devices.isEmpty {
                    Text(codex ? "账号内的主机 · \(devices.count)" : "设备 · \(devices.count)").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.top, 2)
                    VStack(spacing: 0) {
                        ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
                            if index > 0 { Divider() }
                            deviceRow(device, provider: provider, verified: verified, busy: busy)
                        }
                    }.padding(.horizontal, 12).background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 10))
                } else if verified {
                    Text(codex ? "账号下还没有发现主机。可直接用目标主机生成的配对码添加。" : "还没有发现设备。在目标设备的 Kimi Code 中用同一账号登录并保持 Kimi Remote 运行，然后刷新。").font(.callout).foregroundStyle(.secondary)
                }
            }
            if let login = model.loginPrompt, login.provider == provider {
                VStack(alignment: .leading, spacing: 12) {
                    Text("在官方页面输入验证码").font(.callout)
                    HStack { Text(login.code).font(.system(size: 23, weight: .semibold, design: .monospaced)).textSelection(.enabled); Spacer(); Button("复制") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(login.code, forType: .string) } }
                    HStack { Button("打开授权页面") { if let url = URL(string: login.url) { NSWorkspace.shared.open(url) } }.buttonStyle(.borderedProminent); Button("取消") { model.action("cancelLogin"); model.loginPrompt = nil; model.accountBusy = nil } }
                    Text("完成授权后会自动同步，无需重新打开窗口。").font(.caption).foregroundStyle(.secondary)
                }.padding(14).background(Color.agentAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            } else if busy {
                Button("取消") { model.action("cancelLogin"); model.accountBusy = nil }.font(.caption)
            }
            if let error = account?.error { Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
        }.padding(18).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08)) }
    }
    private func accountSummary(_ provider: String, connected: Bool, verified: Bool, devices: [RemoteDevice]) -> String {
        guard connected else { return provider == "codex" ? "未登录" : "未连接" }
        if provider == "codex" { return verified ? "已登录 · 已配对 \(devices.filter(\.admitted).count) / 发现 \(devices.count) 台主机" : "已登录 · 本客户端待验证" }
        return "已连接 · \(devices.filter(\.online).count) / \(devices.count) 台设备在线"
    }
    private func accountMenu(_ provider: String, verified: Bool, busy: Bool) -> some View {
        Menu {
            if provider == "codex" {
                Button(verified ? "重新验证本客户端" : "验证本客户端") { model.accountAction("verify", provider: provider) }
                Button("使用本机 Codex 账号") { model.accountAction("desktopLogin", provider: provider) }
                Button("登录其他账号") { model.accountAction("login", provider: provider) }
            } else {
                Button("重新授权 / 切换账号") { model.accountAction("login", provider: provider) }
            }
            Divider()
            Button("断开账号", role: .destructive) { logoutProvider = provider }
        } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(busy).help("账号操作")
    }
    private func kimiAddGuide(busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("添加 Kimi 设备").font(.callout.weight(.medium))
            Label("在目标设备上安装 Kimi Code，并用同一个 Kimi 账号登录。", systemImage: "1.circle")
            Label("在该设备上开启并保持 Kimi Remote 运行。", systemImage: "2.circle")
            Label("回到这里点「刷新设备」，设备会自动出现。", systemImage: "3.circle")
            HStack(spacing: 8) {
                Button("刷新设备") { model.refresh() }.buttonStyle(.borderedProminent)
                Button("改用其他账号") { model.accountAction("login", provider: "kimi") }
                Button("收起") { kimiGuide = false }
            }.disabled(busy).padding(.top, 2)
        }.font(.caption).foregroundStyle(.secondary).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.agentAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
    private func deviceRow(_ device: RemoteDevice, provider: String, verified: Bool, busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: device.admitted ? "desktopcomputer" : "lock.desktopcomputer").foregroundStyle(.secondary).frame(width: 18)
                VStack(alignment: .leading, spacing: 3) {
                    Text(device.name).font(.callout)
                    HStack(spacing: 5) {
                        Circle().fill(device.online ? Color.green.opacity(0.75) : Color.secondary.opacity(0.35)).frame(width: 6, height: 6)
                        Text("\(device.accessLabel) · \(device.online ? "在线" : "离线")")
                    }.font(.caption).foregroundStyle(.secondary)
                    if let error = device.error { Text(error).font(.caption).foregroundStyle(.orange).lineLimit(2) }
                }
                Spacer()
                if device.loading { ProgressView().controlSize(.mini) }
                else if !device.admitted && provider == "codex" {
                    if device.access == "unknown" { Button("核验") { model.refresh() }.controlSize(.small) }
                    Button("配对接入") { pairingDeviceID = device.id; pairingCode = ""; model.error = nil }.controlSize(.small).buttonStyle(.borderedProminent).disabled(busy || !verified).help(verified ? "输入这台主机生成的配对码" : "先验证本客户端")
                } else if device.error != nil { Button("重试连接") { model.action("retryDevice", ["id": device.id]) }.controlSize(.small) }
            }
            if device.admitted { DeviceDescriptionEditor(device: device).environmentObject(model) }
            if pairingDeviceID == device.id { pairingForm(device: device, busy: busy) }
        }.padding(.vertical, 10)
    }
    private func pairingForm(device: RemoteDevice?, busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("接入 \(device?.name ?? "另一台 Codex 主机")").font(.callout.weight(.medium))
            Text("在这台目标 Mac 的 Codex 设置 → 连接 → 控制这台 Mac 中生成配对码。每台主机使用自己的码。").font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField("8 位配对码或配对链接", text: $pairingCode).textFieldStyle(.roundedBorder).accessibilityLabel("Codex 配对码")
                Button("确认配对") { Task { if await model.pairDevice(device?.id, code: pairingCode) { pairingCode = ""; pairingDeviceID = nil } } }.buttonStyle(.borderedProminent).disabled(pairingCode.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                Button("取消") { pairingDeviceID = nil; pairingCode = "" }.disabled(busy)
            }
        }.padding(12).background(Color.agentAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
    private func futureAgent(_ name: String, _ icon: String) -> some View {
        HStack(spacing: 9) { Image(systemName: icon).foregroundStyle(.secondary); VStack(alignment: .leading, spacing: 3) { Text(name).font(.callout.weight(.medium)); Text("后续接入").font(.caption).foregroundStyle(.tertiary) }; Spacer() }.padding(15).frame(maxWidth: .infinity).background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
    }
}
