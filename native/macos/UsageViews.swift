import SwiftUI
import AppKit

struct QuotaWindow: Decodable, Identifiable { let id: String; let label: String; let remainingPercent: Double; let resetsAt: String? }
struct QuotaBalance: Decodable { let label: String; let amount: String; let currency: String?; let unit: String?
    var display: String { [currency, amount, unit].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") }
}
struct DeviceQuota: Decodable, Identifiable {
    let id: String; let provider: String; let deviceName: String; let status: String; let windows: [QuotaWindow]; let balances: [QuotaBalance]; let source: String; let note: String?; let plan: String?; let updatedAt: String?; let error: String?
    let accountName: String?
    let deviceIds: [String]?
    let stale: Bool?
    var title: String { accountName ?? deviceName }
    func subtitle(_ providerName: String) -> String {
        let count = deviceIds?.count ?? 0
        let sources = count > 1 ? (provider == "qoder-web" ? "\(count) 个环境" : "\(count) 台设备") : nil
        return [providerName, plan, sources].compactMap { $0 }.joined(separator: " · ")
    }
    func offline(_ devices: [RemoteDevice]) -> Bool {
        if provider == "qoder-web" { return false }
        let ids = deviceIds ?? [id]
        return !devices.contains { $0.online && ids.contains($0.id) }
    }
    var lowest: QuotaWindow? { windows.min { $0.remainingPercent < $1.remainingPercent } }
    var summary: String { lowest.map { "剩余 \(Int($0.remainingPercent.rounded()))%" } ?? balances.first?.display ?? (status == "loading" ? "获取中…" : status == "error" ? "暂不可用" : "未提供") }
}
struct ContextUsage: Decodable, Equatable { let used: Double; let total: Double; let estimated: Bool?
    var fraction: Double { min(1, max(0, used / max(1, total))) }
    var percent: String { "\(Int((used / max(1, total) * 100).rounded()))%" }
}
struct UsageRing: View {
    let fraction: Double?
    var size: CGFloat = 24
    var color: Color = .agentAccent
    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 3)
            if let fraction { Circle().trim(from: 0, to: min(1, max(0, fraction))).stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90)) }
            else { Text("—").font(.system(size: size * 0.4)).foregroundStyle(.tertiary) }
        }.frame(width: size, height: size)
    }
}
/// Kimi Code's context ring beside the model picker: 16 pt, 2.5 pt stroke, the share of the
/// window in use. While the Agent works the arc turns (Core Animation, no SwiftUI redraws);
/// the percentage lives in the tooltip and popover, not beside the ring.
struct ContextIndicator: View {
    let usage: ContextUsage?
    var working = false
    @State private var details = false
    @State private var hovering = false
    var body: some View {
        Button { details.toggle() } label: {
            SpinningRing(size: 16, lineWidth: 2.5, fraction: usage?.fraction ?? 0, spinning: false, color: NSColor((usage?.fraction ?? 0) > 0.85 ? Color.orange : Color.agentAccent))
                .frame(width: 16, height: 16).padding(5)
                .background(details ? Color.agentAccent.opacity(0.12) : hovering ? Color.primary.opacity(0.06) : .clear, in: Circle())
                .contentShape(Circle())
        }.buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityLabel("上下文占用 " + (usage?.percent ?? "未知"))
            .help(usage.map { "上下文 \(Int($0.used).formatted()) / \(Int($0.total).formatted()) tokens（\($0.percent)）" } ?? "上下文占用尚未返回")
            .popover(isPresented: $details, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("对话上下文").font(.headline)
                    if let usage {
                        Text("\(Int(usage.used).formatted()) / \(Int(usage.total).formatted()) tokens").monospacedDigit()
                        Text(usage.estimated == true ? "按最近一次模型调用的输入与输出估算。" : "由当前 Agent 返回，随对话更新。").foregroundStyle(.secondary)
                    } else { Text("当前 Agent 尚未返回上下文窗口数据。收到用量后会自动显示。").foregroundStyle(.secondary) }
                    Text("上下文占用与账号剩余额度分别计算。").font(.caption).foregroundStyle(.tertiary)
                }.font(.callout).padding(18).frame(width: 300, alignment: .leading)
            }
    }
}
struct SidebarQuotaView: View {
    @Environment(AppModel.self) var model
    var compact = false
    var inFooter = false
    @State private var expanded = false
    var body: some View {
        Button { expanded.toggle(); if expanded { model.refreshQuotas() } } label: {
            if inFooter { SidebarUtilityLabel(title: "额度", symbol: "gauge.with.dots.needle.33percent") }
            else if compact { RailGlyph(symbol: "gauge.with.dots.needle.33percent", selected: expanded) } else {
                HStack(spacing: 8) {
                    Image(systemName: "gauge.with.dots.needle.33percent").font(.system(size: 13))
                    Text("额度").font(.system(size: 12, weight: .medium))
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .medium)).foregroundStyle(.tertiary)
                }.foregroundStyle(.secondary).padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
            }
        }.buttonStyle(inFooter ? AnyButtonStyle(CapsuleHoverStyle()) : AnyButtonStyle(QuietButtonStyle(bare: compact))).accessibilityLabel("额度").help("查看账号额度")
            .popover(isPresented: $expanded, arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "gauge.with.dots.needle.67percent").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 24, height: 24).background(Color.orange.gradient, in: RoundedRectangle(cornerRadius: 7))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("账号额度").font(.system(size: 13, weight: .semibold))
                            Text(model.loadingQuotas ? "正在读取…" : "\(model.quotas.filter { $0.accountName != nil }.count) 个已识别账号").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        HeaderIconButton(symbol: "arrow.clockwise", title: "刷新额度") { model.refreshQuotas() }.disabled(model.loadingQuotas)
                    }.padding(.horizontal, 14).padding(.vertical, 12)
                    Rectangle().fill(DS.hairline).frame(height: 1)
                    if let error = model.quotaError { Label(error, systemImage: "exclamationmark.triangle").font(.system(size: 11.5)).foregroundStyle(.orange).padding(.horizontal, 14).padding(.top, 10) }
                    ScrollView {
                        VStack(spacing: 6) {
                            if model.quotas.isEmpty {
                                VStack(spacing: 8) {
                                    if model.loadingQuotas { ProgressView().controlSize(.small) } else { Image(systemName: "gauge.with.dots.needle.0percent").font(.system(size: 20)).foregroundStyle(.tertiary) }
                                    Text(model.loadingQuotas ? "正在读取账号额度…" : "接入设备后显示额度").font(.system(size: 12)).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity).padding(.vertical, 26)
                            }
                            QuotaAccountList(rows: model.quotas) { row in QuotaPopoverRow(row: row) }
                        }.padding(10)
                    }.frame(maxHeight: 360)
                    Rectangle().fill(DS.hairline).frame(height: 1)
                    Button { expanded = false; model.settingsTab = "quota"; model.connectionsPresented = true } label: {
                        HStack { Text("额度详情与重置时间"); Spacer(); Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)) }
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 38).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.frame(width: 312).background(DS.panel)
                }
    }
}
struct QuotaSettingsView: View {
    @Environment(AppModel.self) var model
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    Text("每个账号显示一份额度，取最近可用的数据。").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    Button { model.refreshQuotas() } label: { Label("刷新", systemImage: "arrow.clockwise") }.controlSize(.small).disabled(model.loadingQuotas)
                }
                if model.loadingQuotas { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在读取账号额度…").foregroundStyle(.secondary) } }
                if let error = model.quotaError { Text(error).font(.caption).foregroundStyle(.orange) }
                if model.quotas.isEmpty && !model.loadingQuotas { ContentUnavailableView("还没有额度信息", systemImage: "chart.pie", description: Text("接入 Codex、Kimi、Qoder 在线或本机 DSH 后可查看。")) }
                QuotaAccountList(rows: model.quotas) { row in
                    VStack(alignment: .leading, spacing: 15) {
                        HStack(spacing: 10) {
                            AgentMark(provider: row.provider, size: 30)
                            VStack(alignment: .leading, spacing: 3) { Text(row.title).font(.headline); Text(row.subtitle(model.agentName(row.provider))).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            if row.status == "loading" { ProgressView().controlSize(.small) }
                            else if row.offline(model.devices) || row.stale == true { Text(row.updatedAt == nil ? "未更新" : "上次数据").font(.caption).foregroundStyle(.secondary) }
                        }
                        ForEach(row.windows) { window in
                            VStack(spacing: 7) {
                                HStack { Text(window.label).font(.callout); Spacer(); Text("剩余 \(Int(window.remainingPercent.rounded()))%").font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(window.remainingPercent < 15 ? Color.orange : Color.primary) }
                                MeterBar(value: window.remainingPercent / 100, tint: window.remainingPercent < 15 ? .orange : .agentAccent)
                                if let reset = window.resetsAt.flatMap(Self.date) { HStack { Spacer(); Text("重置于 " + ChatFormatting.stamp(reset)).font(.caption).foregroundStyle(.secondary) } }
                            }
                        }
                        ForEach(Array(row.balances.enumerated()), id: \.offset) { _, balance in HStack { Text(balance.label).font(.callout); Spacer(); Text(balance.display).font(.title3.weight(.semibold)).monospacedDigit() } }
                        if let error = row.error { Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange); if row.updatedAt != nil { Text("以上为上次成功获取的数据。").font(.caption).foregroundStyle(.secondary) } }
                        if let note = row.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                        if row.windows.isEmpty && row.balances.isEmpty && row.note == nil && row.error == nil { Text("当前连接没有返回账号额度。").font(.caption).foregroundStyle(.secondary) }
                        HStack { Text(row.source); Spacer(); if let date = row.updatedAt.flatMap(Self.date) { Text(Self.updated(date)) } }.font(.system(size: 10)).foregroundStyle(.tertiary)
                    }.settingsCard()
                }
                Text("打开此页时读取，可手动刷新；后台不轮询额度。未提供数据不代表额度为零。").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 24).padding(.vertical, 18)
        }.task { model.refreshQuotas() }
    }
    /// "刚刚更新", "5 分钟前更新", otherwise the stamp: "14:20 更新" / "11月30日 14:20 更新".
    static func updated(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "刚刚更新" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前更新" }
        return ChatFormatting.stamp(date, now: now) + " 更新"
    }
    static func date(_ text: String) -> Date? { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.date(from: text) ?? ISO8601DateFormatter().date(from: text) }
}

private struct QuotaAccountList<Row: View>: View {
    let rows: [DeviceQuota]
    @ViewBuilder let content: (DeviceQuota) -> Row
    var body: some View {
        ForEach(rows.filter { $0.accountName != nil }) { row in
            content(row).accessibilityIdentifier("quota-account")
        }
        let unknown = rows.filter { $0.accountName == nil }
        if !unknown.isEmpty {
            DisclosureGroup("待确认账号的设备（\(unknown.count)）") {
                ForEach(unknown) { row in content(row) }
            }.font(.callout).padding(.vertical, 5)
        }
    }
}

/// One account snapshot with a meter for its tightest window.
private struct QuotaPopoverRow: View {
    @Environment(AppModel.self) var model
    let row: DeviceQuota
    private var tint: Color { (row.lowest?.remainingPercent ?? 100) < 15 ? .orange : .agentAccent }
    private var offline: Bool { row.offline(model.devices) }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                AgentMark(provider: row.provider, size: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    Text(row.subtitle(model.agentName(row.provider)) + (offline ? " · 离线" : "")).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                if row.status == "loading" { ProgressView().controlSize(.mini) }
                else { Text(row.summary).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(row.lowest == nil ? Color.secondary : tint) }
            }
            if let lowest = row.lowest {
                MeterBar(value: lowest.remainingPercent / 100, tint: tint)
                HStack {
                    Text(lowest.label).font(.system(size: 10.5)).foregroundStyle(.tertiary)
                    Spacer()
                    if let reset = lowest.resetsAt.flatMap(QuotaSettingsView.date) { Text("重置 " + ChatFormatting.stamp(reset)).font(.system(size: 10.5)).foregroundStyle(.tertiary) }
                }
            }
            if row.status == "error" || row.stale == true { Label(row.updatedAt == nil ? "暂未获取额度" : "暂未更新 · 显示上次数据", systemImage: "exclamationmark.circle").font(.system(size: 10.5)).foregroundStyle(.orange) }
        }.padding(10).background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.primary.opacity(0.05)))
    }
}

