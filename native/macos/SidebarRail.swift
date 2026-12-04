import SwiftUI

// A fixed navigation rail leaves the two resizable panes to conversations and
// content. Every control shares one square so brand marks and symbols align.
struct SidebarRail: View {
    @Environment(AppModel.self) var model
    private func selected(_ scope: String) -> Bool { !model.showingStatistics && !model.showingNewConversation && model.scope == scope }
    var body: some View {
        VStack(spacing: 0) {
            Group {
                Color.clear.frame(height: DS.headerHeight).windowDragArea()
                Rectangle().fill(DS.hairline).frame(height: 0.5)
                SidebarRailButton(title: "新建对话 ⌘N", symbol: "square.and.pencil", selected: model.showingNewConversation, action: model.newConversation)
                    .padding(.top, 10).padding(.bottom, 10)
            }
            ScrollView {
                VStack(spacing: 4) {
                    SidebarSearchButton(compact: true)
                    SidebarRailButton(title: "全部对话 · \(model.conversations.count) · ⌘1", symbol: "bubble.left.and.bubble.right", selected: selected("all")) { model.browse("all") }
                    SidebarRailButton(title: "进行中 · ⌘2", symbol: "waveform", selected: selected("running"), badge: model.conversations.contains(where: \.isRunning) ? Color.agentAccent : nil) { model.browse("running") }
                    RailGap()
                    ConversationLayoutMenu()
                }.frame(width: DS.Rail.width).padding(.bottom, 12)
            }.scrollIndicators(.hidden)
            VStack(spacing: 4) {
                SidebarQuotaView(compact: true)
                SidebarRailButton(title: "用量", symbol: "chart.xyaxis.line", selected: model.showingStatistics) { model.artifact = nil; model.showingStatistics = true }
                SidebarRailButton(title: "本机终端 ⌃`", symbol: "terminal", selected: model.showingTerminal) { model.showingTerminal = true }
                RailGap()
                SidebarRailButton(title: "展开完整侧栏 ⌥⌘S", symbol: "sidebar.left") { model.setDualColumnMode(false) }
                SidebarRailButton(title: "设置 ⌘,", symbol: "gearshape") { model.connectionsPresented = true }
            }.frame(width: DS.Rail.width).padding(.bottom, 14)
        }.frame(maxWidth: .infinity).background(Color.workspaceSidebar)
    }
}

/// The conversation list scrolls independently of its scope controls and utility footer.
struct NavigationColumn: View {
    @Environment(AppModel.self) var model
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                Menu {
                    Button("本机终端", systemImage: "terminal") { model.showingTerminal = true }
                    Button("管理设备", systemImage: "desktopcomputer") { model.settingsTab = "devices"; model.connectionsPresented = true }
                    Button("展开完整侧栏", systemImage: "sidebar.left") { model.setDualColumnMode(false) }
                } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("侧栏操作")
                HeaderIconButton(symbol: "sidebar.left", title: "收起对话列表 ⌘\\") { model.compactConversationList = true }
            }.padding(.leading, DS.trafficLightInset).padding(.trailing, 10).frame(height: DS.headerHeight).windowDragArea()
            Rectangle().fill(DS.hairline).frame(height: 0.5)
            VStack(spacing: 2) {
                SidebarActionRow(symbol: "plus.bubble", title: "新建对话", shortcut: "⌘N", selected: model.showingNewConversation, action: model.newConversation)
                SidebarSearchButton()
            }.padding(.horizontal, 8).padding(.top, 8)
            HStack(spacing: 4) {
                ConversationScopeTitle()
                Text(model.filtered.count.formatted()).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Spacer(minLength: 4)
                ConversationLayoutMenu()
            }.padding(.leading, 17).padding(.trailing, 10).padding(.top, 8)
            ConversationList(embedded: true).frame(maxHeight: .infinity)
            Divider()
            HStack(spacing: 2) {
                Button { model.artifact = nil; model.showingStatistics = true } label: { SidebarUtilityLabel(title: "用量", symbol: "chart.xyaxis.line") }
                    .buttonStyle(QuietButtonStyle(selected: model.showingStatistics)).help("查看 Token 用量")
                SidebarQuotaView(inFooter: true)
                Button { model.connectionsPresented = true } label: { SidebarUtilityLabel(title: "设置", symbol: "gearshape") }
                    .buttonStyle(QuietButtonStyle()).help("设置 ⌘,")
            }.padding(.horizontal, 8).padding(.vertical, 7)
        }.background(Color.workspaceSidebar)
    }
}

struct SidebarUtilityLabel: View {
    let title: String, symbol: String
    var body: some View {
        Label(title, systemImage: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 32).contentShape(Rectangle())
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
