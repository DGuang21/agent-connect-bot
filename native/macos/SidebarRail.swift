import SwiftUI

// A fixed navigation rail leaves the two resizable panes to conversations and
// content. Buttons keep full VoiceOver labels and hover help without text rows.
struct SidebarRail: View {
    @EnvironmentObject var model: AppModel
    private func selected(_ scope: String) -> Bool { !model.showingStatistics && !model.showingNewConversation && model.scope == scope }
    var body: some View {
        VStack(spacing: 0) {
            SidebarRailButton(title: "新建对话 ⌘N", symbol: "square.and.pencil", selected: model.showingNewConversation, action: model.newConversation)
                .padding(.top, 42).padding(.bottom, 12)
            ScrollView {
                VStack(spacing: 5) {
                    SidebarSearchButton(compact: true)
                    SidebarRailButton(title: "全部对话 · \(model.conversations.count) · ⌘1", symbol: "bubble.left.and.bubble.right", selected: selected("all")) { model.browse("all") }
                    SidebarRailButton(title: "进行中 · ⌘2", symbol: "waveform", selected: selected("running")) { model.browse("running") }
                    Divider().padding(.horizontal, 12).padding(.vertical, 9)
                    ForEach(model.brandIDs, id: \.self) { provider in
                        SidebarRailButton(title: model.agentName(provider), provider: provider, selected: selected("provider:" + provider)) { model.browse("provider:" + provider) }
                    }
                    if !model.deviceGroups.isEmpty {
                        Divider().padding(.horizontal, 12).padding(.vertical, 9)
                        Menu {
                            ForEach([true, false], id: \.self) { local in
                                Section(local ? "本机" : "远程设备") {
                                    ForEach(model.deviceGroups.filter { $0.local == local }) { group in
                                        Button { model.browse("host:" + group.id) } label: {
                                            Label(group.name + (group.online ? " · 在线" : " · 离线"), systemImage: model.scope == "host:" + group.id ? "checkmark" : local ? "laptopcomputer" : "desktopcomputer")
                                        }
                                    }
                                }
                            }
                            Divider()
                            Button("管理设备…") { model.settingsTab = "devices"; model.connectionsPresented = true }
                        } label: {
                            Image(systemName: "desktopcomputer").font(.system(size: 16)).frame(width: 40, height: 38)
                                .foregroundStyle(model.scope?.hasPrefix("host:") == true && !model.showingStatistics ? Color.agentAccent : .secondary)
                                .overlay(alignment: .topTrailing) { Circle().fill(model.onlineDevices.isEmpty ? Color.secondary : .green).frame(width: 5, height: 5).padding(6) }
                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .help("选择设备 · \(model.onlineDevices.count) 个 Agent 在线").accessibilityLabel("选择设备")
                    }
                }.frame(width: 48).padding(.bottom, 12)
            }.scrollIndicators(.hidden)
            VStack(spacing: 5) {
                Divider().padding(.horizontal, 12).padding(.bottom, 6)
                SidebarQuotaView(compact: true)
                SidebarRailButton(title: "统计", symbol: "chart.xyaxis.line", selected: model.showingStatistics) { model.artifact = nil; model.showingStatistics = true }
                SidebarRailButton(title: "本机终端 ⌃`", symbol: "terminal", selected: model.showingTerminal) { model.showingTerminal = true }
                SidebarRailButton(title: "展开完整侧栏 ⌥⌘S", symbol: "sidebar.left") { model.setDualColumnMode(false) }
                SidebarRailButton(title: "设置 ⌘,", symbol: "gearshape") { model.connectionsPresented = true }
            }.frame(width: 48).padding(.bottom, 12)
        }.frame(maxWidth: .infinity).background(Color.workspaceSidebar.gradient)
    }
}

private struct SidebarRailButton: View {
    let title: String
    var symbol = "cpu"
    var provider: String?
    var selected = false
    var badge: Color?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Group {
                if let provider { AgentMark(provider: provider, size: 21) }
                else { Image(systemName: symbol).font(.system(size: 16, weight: selected ? .semibold : .regular)) }
            }.foregroundStyle(selected ? Color.agentAccent : .secondary).frame(width: 40, height: 38)
                .overlay(alignment: .topTrailing) { if let badge { Circle().fill(badge).frame(width: 5, height: 5).padding(5) } }
        }.buttonStyle(QuietButtonStyle(selected: selected)).help(title).accessibilityLabel(title)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
