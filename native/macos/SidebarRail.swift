import SwiftUI

// A fixed navigation rail leaves the two resizable panes to conversations and
// content. Every control shares one square so brand marks and symbols align.
struct SidebarRail: View {
    @EnvironmentObject var model: AppModel
    /// Inside the navigation column the shared title row (traffic lights, new conversation) sits above the rail.
    var embedded = false
    private func selected(_ scope: String) -> Bool { !model.showingStatistics && !model.showingNewConversation && model.scope == scope }
    var body: some View {
        VStack(spacing: 0) {
            if !embedded {
                Color.clear.frame(height: DS.headerHeight).windowDragArea()
                Rectangle().fill(DS.hairline).frame(height: 0.5)
                SidebarRailButton(title: "新建对话 ⌘N", symbol: "square.and.pencil", selected: model.showingNewConversation, action: model.newConversation)
                    .padding(.top, 10).padding(.bottom, 10)
            }
            ScrollView {
                VStack(spacing: 4) {
                    if !embedded { SidebarSearchButton(compact: true) }
                    SidebarRailButton(title: "全部对话 · \(model.conversations.count) · ⌘1", symbol: "bubble.left.and.bubble.right", selected: selected("all")) { model.browse("all") }
                    SidebarRailButton(title: "进行中 · ⌘2", symbol: "waveform", selected: selected("running"), badge: model.conversations.contains(where: \.isRunning) ? Color.agentAccent : nil) { model.browse("running") }
                    RailGap()
                    ForEach(model.brandIDs, id: \.self) { provider in
                        SidebarRailButton(title: model.agentName(provider), provider: provider, selected: selected("provider:" + provider)) { model.browse("provider:" + provider) }
                    }
                    if !model.deviceGroups.isEmpty {
                        RailGap()
                        Menu {
                            ForEach([true, false], id: \.self) { local in
                                Section(local ? "本机" : "远程设备") {
                                    ForEach(model.deviceGroups.filter { $0.local == local }) { group in
                                        MenuCheck(group.name + (group.online ? " · 在线" : " · 离线"), on: model.scope == "host:" + group.id) { model.browse("host:" + group.id) }
                                    }
                                }
                            }
                            Divider()
                            Button("管理设备…") { model.settingsTab = "devices"; model.connectionsPresented = true }
                        } label: {
                            RailGlyph(symbol: "desktopcomputer", selected: model.scope?.hasPrefix("host:") == true && !model.showingStatistics,
                                      badge: model.onlineDevices.isEmpty ? Color.secondary.opacity(0.6) : Color.green)
                        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                            .help("选择设备 · \(model.onlineDevices.count) 个 Agent 在线").accessibilityLabel("选择设备")
                    }
                }.frame(width: DS.Rail.width).padding(.bottom, 12)
            }.scrollIndicators(.hidden)
            VStack(spacing: 4) {
                SidebarQuotaView(compact: true)
                SidebarRailButton(title: "统计", symbol: "chart.xyaxis.line", selected: model.showingStatistics) { model.artifact = nil; model.showingStatistics = true }
                SidebarRailButton(title: "本机终端 ⌃`", symbol: "terminal", selected: model.showingTerminal) { model.showingTerminal = true }
                RailGap()
                SidebarRailButton(title: "展开完整侧栏 ⌥⌘S", symbol: "sidebar.left") { model.setDualColumnMode(false) }
                SidebarRailButton(title: "设置 ⌘,", symbol: "gearshape") { model.connectionsPresented = true }
            }.frame(width: DS.Rail.width).padding(.bottom, 14)
        }.frame(maxWidth: .infinity).padding(.top, embedded ? 10 : 0).background { if !embedded { Color.workspaceSidebar } }
    }
}

/// Rail and conversation list as one surface, laid out like Kimi Code's sidebar:
/// a 48 pt title row for the traffic lights and the collapse button, hairlines
/// that continue the chat header's, labelled 新建对话 / 搜索 rows, then the list.
struct NavigationColumn: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                HeaderIconButton(symbol: "sidebar.left", title: "收起对话列表 ⌘\\") { model.compactConversationList = true }
            }.padding(.leading, DS.trafficLightInset).padding(.trailing, 10).frame(height: DS.headerHeight).windowDragArea()
            Rectangle().fill(DS.hairline).frame(height: 0.5)
            HStack(alignment: .top, spacing: 0) {
                SidebarRail(embedded: true).frame(width: DS.Rail.width)
                Rectangle().fill(DS.hairline).frame(width: 0.5)
                VStack(alignment: .leading, spacing: 0) {
                    VStack(spacing: 2) {
                        SidebarActionRow(symbol: "plus.bubble", title: "新建对话", shortcut: "⌘N", selected: model.showingNewConversation, action: model.newConversation)
                        SidebarSearchButton()
                    }.padding(.horizontal, 8).padding(.top, 10)
                    HStack(spacing: 4) {
                        ConversationScopeMenu()
                        Text(model.filtered.count.formatted()).font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.primary.opacity(0.3)).help("已加载对话")
                        Spacer(minLength: 4)
                        ConversationLayoutMenu()
                    }.padding(.leading, 18).padding(.trailing, 10).padding(.top, 14).padding(.bottom, 2)
                    ConversationList(embedded: true)
                }
            }
        }.background(Color.workspaceSidebar)
    }
}

/// Kimi Code's labelled sidebar action: icon, title, faint shortcut on the right.
struct SidebarActionRow: View {
    let symbol: String
    let title: String
    var shortcut = ""
    var selected = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14)).frame(width: 18)
                Text(title).font(.system(size: 13.5))
                Spacer(minLength: 0)
                if !shortcut.isEmpty { Text(shortcut).font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.3)) }
            }.foregroundStyle(Color.primary.opacity(0.85)).padding(.horizontal, 10).frame(height: 34).contentShape(Rectangle())
        }.buttonStyle(QuietButtonStyle(selected: selected)).help(title + (shortcut.isEmpty ? "" : " " + shortcut)).accessibilityLabel(title)
    }
}

private struct RailGap: View { var body: some View { Color.clear.frame(height: 10) } }

/// The visual part of a rail control, shared by buttons and menus.
struct RailGlyph: View {
    var symbol = "cpu"
    var provider: String?
    var selected = false
    var badge: Color?
    var body: some View {
        Group {
            if let provider { AgentMark(provider: provider, size: DS.Rail.mark) }
            else { Image(systemName: symbol).font(.system(size: DS.Rail.symbol, weight: .medium)).symbolRenderingMode(.monochrome).frame(width: DS.Rail.mark, height: DS.Rail.mark) }
        }
        .foregroundStyle(selected ? Color.agentAccent : Color.primary.opacity(0.62))
        .frame(width: DS.Rail.button, height: DS.Rail.button)
        .background(selected ? DS.rowSelection : .clear, in: RoundedRectangle(cornerRadius: 9))
        .overlay(alignment: .topTrailing) { if let badge { Circle().fill(badge).frame(width: 6, height: 6).overlay(Circle().stroke(Color.workspaceSidebar, lineWidth: 1.5)).offset(x: -5, y: 5) } }
        .contentShape(RoundedRectangle(cornerRadius: 9))
    }
}

private struct SidebarRailButton: View {
    let title: String
    var symbol = "cpu"
    var provider: String?
    var selected = false
    var badge: Color?
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            RailGlyph(symbol: symbol, provider: provider, selected: selected, badge: badge)
                .background(!selected && hovering ? DS.rowHover : .clear, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).onHover { hovering = $0 }.help(title).accessibilityLabel(title)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
