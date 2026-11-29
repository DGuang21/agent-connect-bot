import SwiftUI

private struct ReactorBounds: PreferenceKey {
    static var defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

private enum Arsenal {
    static let ink = Color.adaptive(0xF7F5F2, 0x060A0F)
    static let text = CombatColor.ink
    static let panel = Color.adaptive(0xFFFFFF, 0x10161E)
    static let mint = CombatColor.acid
    static let gold = CombatColor.orange
    static let blue = CombatColor.cyan
    static let muted = Color.adaptive(0x7A7387, 0x85929D)
    static let palette: [Color] = [mint, blue, gold, Color(red: 0.77, green: 0.62, blue: 1), .pink, .cyan]
}
struct SidebarStatisticsButton: View {
    @EnvironmentObject var model: AppModel
    let store: TokenStatistics
    var body: some View {
        Button { model.artifact = nil; model.showingStatistics = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "chart.xyaxis.line").font(.system(size: 13))
                Text("统计").font(.system(size: 12, weight: .medium)); Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .medium)).foregroundStyle(.tertiary)
            }.foregroundStyle(model.showingStatistics ? Color.agentAccent : Color.secondary).padding(.horizontal, 10).frame(height: 34)
        }.buttonStyle(QuietButtonStyle(selected: model.showingStatistics)).accessibilityLabel("统计 · Token 弹药库").help("查看渠道、Agent 和模型的 Token 消耗")
    }
}

struct TokenDashboard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var store: TokenStatistics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var period: TokenPeriod = .all
    @State private var summary = TokenSummary()
    @State private var dimension = "模型"
    @State private var coverage = false
    @State private var aliasesSheet = false
    @State private var rangePresented = false
    @State private var selectedBar: Int?
    @State private var pulse = false
    @State private var reactorVisible = false
    // Opening this page is an explicit request, including accessibility / a
    // second visible window. Do its initial load even before app activation.
    @State private var applicationActive = true
    @State private var viewportHeight: CGFloat = 900
    @AppStorage("statistics.motion") private var motion = true
    private var selectionKey: String { applicationActive ? "\(store.revision)-\(period.rawValue)" : "paused" }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                header
                if store.remoteRunning || (store.scanning && store.lastScan == nil) {
                    HStack(spacing: 10) { ProgressView().controlSize(.small); Text("正在更新用量…").font(.system(size: 12)); Spacer() }.foregroundStyle(Arsenal.muted).padding(14).background(Arsenal.panel, in: RoundedRectangle(cornerRadius: 10))
                }
                TokenCombatScene(summary: summary, online: model.onlineDevices.count, pulse: pulse, animated: motion && reactorVisible && !rangePresented)
                    .background(GeometryReader { geometry in Color.clear.preference(key: ReactorBounds.self, value: geometry.frame(in: .named("statisticsScroll"))) })
                TokenMagazine(total: summary.total, pulse: pulse) { rangePresented = true }
                costCard
                metrics
                fleet
                HStack(alignment: .top, spacing: 18) {
                    activity.frame(maxWidth: .infinity)
                    channels.frame(width: 236)
                }
                rankings
            }.padding(26).frame(maxWidth: 1440).frame(maxWidth: .infinity)
        }
        .coordinateSpace(name: "statisticsScroll")
        .background(GeometryReader { geometry in Color.clear.onAppear { viewportHeight = geometry.size.height }.onChange(of: geometry.size.height) { _, height in viewportHeight = height } })
        .onPreferenceChange(ReactorBounds.self) { rect in reactorVisible = rect.maxY > 0 && rect.minY < viewportHeight && rect.height > 0 }
        .background(Arsenal.ink).foregroundStyle(Arsenal.text)
        .sheet(isPresented: $aliasesSheet) { TokenModelMapping(store: store) }
        .sheet(isPresented: $rangePresented) { TokenRangeView(tokens: summary.total) }
        .task(id: selectionKey) {
            guard applicationActive else { return }
            // Coalesce a batch of protocol counters before deriving every chart.
            // Hidden dashboards keep collecting records without recomputing UI.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let records = store.visibleRecords, selected = period, aliases = store.aliases
            let next = await Task.detached(priority: .userInitiated) { TokenSummary.make(records, period: selected, aliases: aliases) }.value
            guard !Task.isCancelled else { return }
            let changed = next.total > summary.total && summary.total > 0
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.55)) { summary = next }
            if changed && !reduceMotion { pulse = true; try? await Task.sleep(for: .milliseconds(650)); pulse = false }
        }
        .task {
            applicationActive = true
            store.setActive(true)
            await store.waitUntilLoaded()
            while store.scanning && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(40)) }
            guard !Task.isCancelled else { return }
            store.remoteRunning = true; model.action("usageSummary", store.usageRequest)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in applicationActive = true; store.setActive(true) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in applicationActive = false; store.setActive(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in applicationActive = false; store.setActive(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didUnhideNotification)) { _ in applicationActive = true; store.setActive(true) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in applicationActive = false; store.setActive(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didDeminiaturizeNotification)) { _ in applicationActive = NSApp.isActive; store.setActive(NSApp.isActive) }
        .onDisappear { store.setActive(false) }
    }
    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(colorScheme == .dark ? "OVERDRIVE" : "PULSE / 用量").font(.system(size: 29, weight: .black, design: .rounded)).italic().tracking(-0.8).foregroundStyle(Arsenal.mint)
                    Text(colorScheme == .dark ? "算力消耗指挥台  /  TOKEN COMMAND" : "YOUR AGENTS, IN MOTION").font(.system(size: 10, weight: .medium, design: .monospaced)).tracking(2).foregroundStyle(Arsenal.text.opacity(0.5))
                }
                Spacer(minLength: 8)
                HStack(spacing: 2) { ForEach(TokenPeriod.allCases) { item in
                    Button { period = item } label: { Text(item.rawValue).font(.system(size: 10, weight: .semibold)).padding(.horizontal, 10).frame(height: 29).foregroundStyle(period == item ? (colorScheme == .dark ? Color.black : Color.white) : Arsenal.muted).background(period == item ? Arsenal.mint : .clear, in: CombatFrame(cut: 5)) }.buttonStyle(.plain)
                } }.padding(4).background(Arsenal.text.opacity(0.035), in: CombatFrame(cut: 8))
                Button { motion.toggle() } label: { Image(systemName: motion ? "waveform.path" : "pause.fill").font(.system(size: 12)).foregroundStyle(motion ? Arsenal.mint : Arsenal.muted).frame(width: 24, height: 28) }.buttonStyle(.plain).help(motion ? "暂停动态效果" : "开启动态效果").accessibilityLabel(motion ? "暂停动态效果" : "开启动态效果")
                Button { aliasesSheet = true } label: { Image(systemName: "arrow.triangle.branch").foregroundStyle(Arsenal.blue) }.buttonStyle(.plain).help("模型别名与官方价格").accessibilityLabel("模型别名与官方价格")
                Button { coverage.toggle() } label: { Image(systemName: "info.circle").foregroundStyle(Arsenal.muted) }.buttonStyle(.plain).help("统计范围与数据源").accessibilityLabel("统计范围与口径").popover(isPresented: $coverage) { coverageView }
            }
            HStack(spacing: 7) {
                Circle().fill(Arsenal.mint).frame(width: 4, height: 4)
                Text("\(store.sources.filter { !$0.remote }.count) 个本机运行中"); Text("/").foregroundStyle(Arsenal.text.opacity(0.15)); Text("\(summary.agents.count) 个已有用量"); Text("/").foregroundStyle(Arsenal.text.opacity(0.15)); Text("\(summary.models.filter { !$0.id.hasSuffix("|unknown") }.count) 个已识别模型")
                Spacer()
            }.font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(Arsenal.muted)
            Rectangle().fill(LinearGradient(colors: [Arsenal.mint.opacity(0.7), Arsenal.mint.opacity(0.03)], startPoint: .leading, endPoint: .trailing)).frame(height: 1)
        }
    }
    private var metrics: some View {
        HStack(spacing: 14) {
            metric("INPUT / 输入", summary.input, "arrow.down.left", Arsenal.blue, note: "已知输入 · 含缓存")
            metric("OUTPUT / 输出", summary.output, "arrow.up.right", Arsenal.gold, note: "已知生成 Token")
            metric("CACHE / 缓存", summary.cached, "arrow.triangle.2.circlepath", Arsenal.mint, note: "已包含在输入内")
            if summary.total > summary.input + summary.output { metric("UNSPLIT / 待拆分", summary.total - summary.input - summary.output, "ellipsis", Arsenal.text.opacity(0.7), note: "来源只提供了总数") }
        }
    }
    private func metric(_ title: String, _ value: Double, _ symbol: String, _ color: Color, note: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text(title).font(.system(size: 11)); Spacer(); Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(color) }.foregroundStyle(Arsenal.muted)
            Text(TokenFormat.compact(value)).font(.system(size: 25, weight: .bold, design: .monospaced)).foregroundStyle(color).contentTransition(.numericText())
            Text(note).font(.system(size: 10)).foregroundStyle(Arsenal.muted)
        }.padding(15).frame(maxWidth: .infinity, alignment: .leading).background(Arsenal.panel, in: CombatFrame(cut: 10)).overlay(CombatFrame(cut: 10).stroke(Arsenal.text.opacity(0.055)))
    }
    private var activity: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack { panelTitle("消耗轨迹", "ACTIVITY"); Spacer(); if let selectedBar, summary.days.indices.contains(selectedBar) { Text(TokenFormat.compact(summary.days[selectedBar].total)).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(Arsenal.mint) } else { Text(period == .all ? "最近 30 天" : period.rawValue).font(.system(size: 10)).foregroundStyle(Arsenal.muted) } }
            GeometryReader { geometry in
                let peak = max(1, summary.days.map(\.total).max() ?? 1)
                ZStack(alignment: .bottom) {
                    VStack { ForEach(0..<4) { _ in Rectangle().fill(Arsenal.text.opacity(0.05)).frame(height: 1); Spacer(minLength: 0) } }
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(Array(summary.days.enumerated()), id: \.offset) { index, day in
                            RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [Arsenal.mint.opacity(selectedBar == index ? 1 : 0.8), Arsenal.mint.opacity(0.18)], startPoint: .top, endPoint: .bottom)).frame(maxWidth: .infinity).frame(height: max(3, CGFloat(day.total / peak) * (geometry.size.height - 5))).opacity(day.total == 0 ? 0.15 : 1)
                                .onHover { selectedBar = $0 ? index : nil }.help(day.date.formatted(date: .abbreviated, time: .omitted) + " · " + Int(day.total).formatted() + " tokens")
                                .accessibilityLabel(day.date.formatted(date: .abbreviated, time: .omitted) + "，\(Int(day.total)) tokens")
                        }
                    }
                }
            }.frame(height: 118)
            HStack { Text(summary.days.first?.date.formatted(.dateTime.month().day()) ?? ""); Spacer(); Text(selectedBar.flatMap { summary.days.indices.contains($0) ? summary.days[$0].date.formatted(.dateTime.month().day()) : nil } ?? "按本机时区"); Spacer(); Text("今天") }.font(.system(size: 10, design: .monospaced)).foregroundStyle(Arsenal.muted)
        }.padding(20).background(Arsenal.panel, in: RoundedRectangle(cornerRadius: 15))
    }
    private var channels: some View {
        VStack(alignment: .leading, spacing: 18) {
            panelTitle("渠道分布", "CHANNELS")
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Arsenal.text.opacity(0.055), lineWidth: 10)
                    ForEach(Array(summary.channels.enumerated()), id: \.element.id) { index, row in
                        let start = summary.channels.prefix(index).reduce(0) { $0 + $1.total } / max(1, summary.total)
                        Circle().trim(from: start + 0.006, to: max(start + 0.006, start + row.total / max(1, summary.total) - 0.006)).stroke(Arsenal.palette[index % Arsenal.palette.count], style: StrokeStyle(lineWidth: 10, lineCap: .butt)).rotationEffect(.degrees(-90))
                    }
                    VStack(spacing: 2) { Text("\(summary.channels.count)").font(.system(size: 25, weight: .medium, design: .monospaced)); Text("CHANNELS").font(.system(size: 6, design: .monospaced)).foregroundStyle(Arsenal.muted) }
                }.frame(width: 76, height: 76)
                VStack(alignment: .leading, spacing: 12) { ForEach(Array(summary.channels.enumerated()), id: \.element.id) { index, row in HStack(spacing: 6) { Circle().fill(Arsenal.palette[index % Arsenal.palette.count]).frame(width: 5, height: 5); VStack(alignment: .leading, spacing: 3) { Text(row.name).font(.system(size: 10)); Text(TokenFormat.compact(row.total)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Arsenal.muted) } } } }
            }.frame(maxWidth: .infinity, minHeight: 123, alignment: .leading)
            Text("本机 / 远程 / 独立 AI").font(.system(size: 10)).foregroundStyle(Arsenal.muted)
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(Arsenal.panel, in: RoundedRectangle(cornerRadius: 15))
    }
    private var rankings: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack { panelTitle("消耗排行", "LEADERBOARD"); Spacer(); HStack(spacing: 3) { ForEach(["模型", "Agent", "渠道"], id: \.self) { item in Button { dimension = item } label: { Text(item).font(.system(size: 11)).padding(.horizontal, 11).padding(.vertical, 6).foregroundStyle(dimension == item ? Arsenal.text : Arsenal.muted).background(dimension == item ? Arsenal.text.opacity(0.1) : .clear, in: Capsule()) }.buttonStyle(.plain) } } }
            let rows = dimension == "模型" ? summary.models : dimension == "Agent" ? summary.agents : summary.channels
            if rows.isEmpty { Text(store.scanning ? "正在装填真实用量…" : "这个时间范围还没有可归属的用量。").font(.system(size: 12)).foregroundStyle(Arsenal.muted).frame(maxWidth: .infinity).padding(.vertical, 25) }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                HStack(spacing: 13) {
                    Text(String(format: "%02d", index + 1)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Arsenal.muted).frame(width: 20)
                    if dimension == "Agent" { AgentMark(provider: row.provider, size: 21).padding(5).background(Arsenal.text.opacity(0.06), in: RoundedRectangle(cornerRadius: 8)) }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { Text(row.name).font(.system(size: 12, weight: .medium)).lineLimit(1).help("原始名称：" + row.aliases.sorted().joined(separator: "、")); if dimension == "模型" && row.sessionModelTokens > 0 { Text("会话模型").font(.system(size: 8)).foregroundStyle(Arsenal.muted).padding(.horizontal, 5).padding(.vertical, 2).background(Arsenal.ink, in: Capsule()).help(TokenFormat.compact(row.sessionModelTokens) + " Token 按当前会话模型归类，并按匹配模型的官方价格估算") }; Spacer(); Text(TokenFormat.compact(row.total)).font(.system(size: 12, weight: .medium, design: .monospaced)) }
                        GeometryReader { proxy in RoundedRectangle(cornerRadius: 2).fill(Arsenal.palette[index % Arsenal.palette.count].opacity(0.75)).frame(width: max(2, proxy.size.width * row.total / max(1, rows.first?.total ?? 1))).shadow(color: Arsenal.palette[index % Arsenal.palette.count].opacity(0.15), radius: 4) }.frame(height: 3).background(Arsenal.text.opacity(0.035), in: Capsule())
                    }
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(row.pricedTokens > 0 ? row.pricing.amount : dimension != "模型" ? "缺少计价信息" : TokenPricing.byModel[row.name] == nil ? "缺少官方价格" : "用量拆分异常").font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(row.pricedTokens > 0 ? Arsenal.blue : Arsenal.muted).lineLimit(1).minimumScaleFactor(0.75)
                        if row.pricedTokens > 0 {
                            Text(row.pricing.basis).font(.system(size: 8)).foregroundStyle(Arsenal.muted)
                            Text((row.pricing.unsplitTokens > 0 ? "含中点估算 · " : "") + String(format: "%.0f%% 已估算", row.pricedTokens / max(1, row.total) * 100)).font(.system(size: 8)).foregroundStyle(Arsenal.muted)
                        }
                    }.frame(width: 190, alignment: .trailing).help(row.pricing.detail)
                    Text(String(format: "%.1f%%", row.total / max(1, summary.total) * 100)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Arsenal.muted).frame(width: 50, alignment: .trailing)
                }.padding(.vertical, 3).help("输入 \(Int(row.input).formatted()) · 输出 \(Int(row.output).formatted()) · 缓存 \(Int(row.cached).formatted())")
            }
            if dimension == "模型", summary.unattributed > 0 {
                Divider().opacity(0.4)
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "tray").foregroundStyle(Arsenal.muted)
                    VStack(alignment: .leading, spacing: 5) { Text("历史用量待归属").font(.system(size: 11, weight: .medium)); Text("已计入总量。正在通过会话元数据自动补全 Kimi 模型；离线、已删除或元数据缺失的会话暂保留于此。").font(.system(size: 10)).foregroundStyle(Arsenal.muted) }
                    Spacer(); Text(TokenFormat.compact(summary.unattributed)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Arsenal.muted)
                }
            }
        }.padding(22).background(Arsenal.panel, in: RoundedRectangle(cornerRadius: 15))
    }
    private var fleet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                panelTitle("客户端与设备", "SOURCE INVENTORY")
                Spacer()
                if store.scanning || store.remoteRunning { ProgressView().controlSize(.mini) }
                Button("刷新") { store.refresh(); model.action("usageSummary", store.usageRequest) }.buttonStyle(.borderless).font(.system(size: 11)).tint(Arsenal.mint).disabled(store.scanning || store.remoteRunning)
            }
            Text("打开此页时探测远程设备；本机仅统计正在运行的客户端。退出后从此页和合计移除，再打开可恢复累计用量。").font(.system(size: 10)).foregroundStyle(Arsenal.muted)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 10)], spacing: 10) {
                ForEach(inventory) { source in
                    let total = summary.sourceTotals[source.id] ?? 0
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 8) {
                            AgentMark(provider: source.provider, size: 20).frame(width: 22, height: 22)
                            Text(source.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 2)
                            Text(source.remote ? "远程" : "本机").font(.system(size: 8)).foregroundStyle(Arsenal.muted).padding(.horizontal, 6).padding(.vertical, 3).background(Arsenal.ink, in: Capsule())
                        }
                        HStack(alignment: .firstTextBaseline) {
                            Text(total > 0 ? TokenFormat.compact(total) : source.state == "ready" && period == .all ? "0" : "—").font(.system(size: 24, weight: .semibold, design: .rounded))
                            Text(total > 0 && source.state != "ready" ? "已记录" : "TOKENS").font(.system(size: 8, design: .monospaced)).foregroundStyle(Arsenal.muted)
                        }
                        HStack(alignment: .top, spacing: 5) {
                            Circle().fill(source.state == "ready" ? Arsenal.gold : Arsenal.muted.opacity(0.5)).frame(width: 5, height: 5).padding(.top, 3)
                            Text(source.detail).font(.system(size: 10)).foregroundStyle(Arsenal.muted).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).help(source.detail)
                        }.frame(minHeight: 25, alignment: .top)
                        if source.provider == "claude", let date = store.visibleRecords.filter({ $0.source == "summary:claude-cache" }).compactMap(\.timestamp).max() {
                            Text("缓存截至 " + Date(timeIntervalSince1970: date).formatted(date: .abbreviated, time: .omitted)).font(.system(size: 8)).foregroundStyle(Arsenal.mint)
                        }
                    }.padding(14).frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading).background(Arsenal.panel, in: RoundedRectangle(cornerRadius: 13)).overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Arsenal.text.opacity(0.045)))
                }
            }
            if let notice = store.notice { Text(notice).font(.system(size: 10)).foregroundStyle(Arsenal.mint) }
        }
    }
    private var inventory: [TokenSourceState] {
        store.sources.sorted { a, b in a.remote != b.remote ? !a.remote : a.name.localizedStandardCompare(b.name) == .orderedAscending }
    }
    private var costCard: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 5) {
                Text("API 等价费用估算").font(.system(size: 11, weight: .medium)).foregroundStyle(Arsenal.muted)
                Text(summary.pricedTokens > 0 ? summary.pricing.amount : "等待可估算用量").font(.system(size: 28, weight: .semibold, design: .rounded)).foregroundStyle(Arsenal.blue).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.65)
                if summary.pricedTokens > 0 {
                    Text(summary.pricing.basis).font(.system(size: 10, weight: .medium)).foregroundStyle(Arsenal.blue.opacity(0.8))
                    if summary.pricing.unsplitTokens > 0 { Text(TokenFormat.compact(summary.pricing.unsplitTokens) + " Token 暂无拆分，按单价中点估算").font(.system(size: 10)).foregroundStyle(Arsenal.muted) }
                }
            }
            Spacer(minLength: 5)
            VStack(alignment: .trailing, spacing: 7) {
                Text(String(format: "%.1f%% 用量已估算", summary.pricedTokens / max(1, summary.total) * 100)).font(.system(size: 11, weight: .medium)).foregroundStyle(Arsenal.text)
                GeometryReader { proxy in Capsule().fill(Arsenal.blue.gradient).frame(width: max(0, proxy.size.width * min(1, summary.pricedTokens / max(1, summary.total)))) }.frame(width: 190, height: 4).background(Arsenal.blue.opacity(0.09), in: Capsule())
                Text(TokenFormat.compact(max(0, summary.total - summary.pricedTokens)) + " tokens 待模型 / 官方价格").font(.system(size: 10)).foregroundStyle(Arsenal.muted)
            }
            Button { aliasesSheet = true } label: { Image(systemName: "arrow.up.right").font(.system(size: 15)).frame(width: 32, height: 32).background(Arsenal.blue.opacity(0.08), in: Circle()) }.buttonStyle(.plain).foregroundStyle(Arsenal.blue).help("查看模型映射与价格口径").accessibilityLabel("查看模型映射与价格口径")
        }.padding(20).background(Arsenal.panel, in: RoundedRectangle(cornerRadius: 16))
        .help(summary.pricing.detail + "。按核验日官方价格折算；会话模型估算部分 " + TokenPricing.amount(summary.pricing.sessionLower, summary.pricing.sessionUpper) + "。不代表订阅或渠道实际账单。")
    }
    private var coverageView: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("统计范围与价格口径").font(.headline)
            Text("本机按正在运行的桌面应用 / CLI 进程筛选，自行启动的 ACP 辅助进程不算客户端已打开。只对运行中的客户端读取用量摘要。远程 Codex 通过已配对协议发起只读摘要查询。不遍历本机日志或远程对话历史。已保存计数保留；本机客户端关闭时不展示、不计入当前汇总。")
            Text("客户端卡片显示各自已记录用量；总计对同一 Codex 会话的本机、远程记录去重。缓存更新滞后或远程不可用时，会明确展示状态。")
            Text("模型按配置映射、提供商前缀、名称变体和已核验别名匹配。用量记录自带模型优先；Codex 索引和 Kimi 元数据补全的模型也纳入费用，明确标注“按当前会话模型估算”。没有模型的历史用量单独汇总为待归属。")
            Text("费用为 USD API 等价估算，采用 " + TokenPricing.verified + " 核验的官方短上下文、最短缓存 TTL 标价；明确带 Fast / Highspeed 的模型采用对应档位，DeepSeek 用峰时价格。未提供缓存写入拆分时按普通输入。不还原历史调价，不含税费和工具费用。")
            Text("优先获取协议和摘要中的输入、输出、缓存用量，按各自单价计算。获取不到拆分的剩余 Token，取所选档位最低与最高单价的中点估算，统一显示单个金额；补齐拆分后自动更新。只有模型、官方价格缺失或用量异常时才排除。")
            Text("缺少日期的快照仅进入“全部”，跨日累计值不绘入每日曲线。弹匣为消耗视觉单位，每匣 1M Token。")
        }.font(.system(size: 12)).foregroundStyle(.secondary).padding(22).frame(width: 390)
    }
    private func panelTitle(_ title: String, _ subtitle: String) -> some View { VStack(alignment: .leading, spacing: 5) { Text(title).font(.system(size: 13, weight: .semibold)); Text(subtitle).font(.system(size: 8, weight: .medium, design: .monospaced)).tracking(1.5).foregroundStyle(Arsenal.muted) } }
}
