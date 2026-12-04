import SwiftUI
import AppKit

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
            }.padding(.leading, DS.trafficLightInset - (Color.liquidGlass ? 8 : 0)).padding(.trailing, 10).frame(height: DS.headerHeight - (Color.liquidGlass ? 16 : 0)).windowDragArea()
            if !Color.liquidGlass { Rectangle().fill(DS.hairline).frame(height: 0.5) }
            // The list scrolls under both floating bars, so their glass has content to refract.
            ConversationList(embedded: true, topInset: 80, bottomInset: 64).frame(maxHeight: .infinity)
                .overlay(alignment: .top) {
                    VStack(spacing: 8) {
                        HStack(spacing: 6) {
                            SidebarSearchButton()
                            Button(action: model.newConversation) { Image(systemName: "square.and.pencil").font(.system(size: 13, weight: .medium)).foregroundStyle(model.showingNewConversation ? Color.agentAccent : DS.textMuted).frame(width: 34, height: 34).contentShape(Circle()) }
                                .buttonStyle(CapsuleHoverStyle()).glassCapsule().help("新建对话 ⌘N").accessibilityLabel("新建对话")
                        }
                        HStack(spacing: 4) {
                            ConversationScopeTitle()
                            Text(model.filtered.count.formatted()).font(.system(size: 11)).monospacedDigit().foregroundStyle(DS.textFaint)
                            Spacer(minLength: 4)
                            ConversationLayoutMenu()
                        }.padding(.leading, 6).padding(.trailing, -2)
                    }.padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 14)
                        // Like Telegram's header: search and scope sit on the canvas and rows fade out
                        // beneath them; the glass tab bar at the bottom is where the list shows through.
                        .background {
                            Rectangle().fill(.ultraThinMaterial)
                                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.75), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                                .allowsHitTesting(false)
                        }
                }
                .overlay(alignment: .bottom) {
                    HStack(spacing: 2) {
                        Button { model.artifact = nil; model.showingStatistics = true } label: { SidebarUtilityLabel(title: "用量", symbol: "chart.xyaxis.line") }
                            .buttonStyle(CapsuleHoverStyle()).background(model.showingStatistics ? Color.agentAccent.opacity(0.12) : .clear, in: Capsule()).help("查看 Token 用量")
                        SidebarQuotaView(inFooter: true)
                        Button { model.connectionsPresented = true } label: { SidebarUtilityLabel(title: "设置", symbol: "gearshape") }
                            .buttonStyle(CapsuleHoverStyle()).help("设置 ⌘,")
                    }.padding(4).glassCapsule().padding(.horizontal, 12).padding(.bottom, 12)
                }
        }.liquidSidebar()
    }
}

/// The colour behind every pane: the chat's canvas, so every gap between floating panels is the
/// same white as the chat and no grey shows through the split view.
struct WindowBackdrop: View {
    var body: some View { Color.workspaceCanvas.ignoresSafeArea().allowsHitTesting(false) }
}

/// Floating-panel geometry shared by the glass sidebar, the side chat and the inspector, so every
/// raised surface has the same corner, inset and edge.
enum Floating {
    static let radius: CGFloat = 18
    static let inset: CGFloat = 8
    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
}

extension View {
    /// A raised panel inside the canvas: solid surface, rounded, hairline edge and a soft shadow.
    func floatingPanel(_ fill: Color = DS.panel) -> some View {
        // A close, soft shadow that stays inside the inset, so the pane never clips it into a line.
        self.background(fill.opacity(Color.liquidGlass ? 0.86 : 1), in: Floating.shape)
            .background(.ultraThinMaterial, in: Floating.shape).clipShape(Floating.shape)
            .shadow(color: .black.opacity(0.06), radius: 4, y: 1)
            .padding(Floating.inset)
    }
    /// Glass capsule for floating controls (selection bar, header pills), Liquid Glass on macOS 26.
    @ViewBuilder func glassCapsule() -> some View {
        if #available(macOS 26, *) {
            self.glassEffect(.regular.interactive(), in: Capsule())
                .shadow(color: .black.opacity(0.05), radius: 10, y: 4)
        }
        else { self.background(.regularMaterial, in: Capsule()).overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)).shadow(color: .black.opacity(0.12), radius: 8, y: 3) }
    }
    /// On macOS 26 and later the column is a floating panel of clear Liquid Glass over the same
    /// canvas as the chat: no tint of its own, only the glass rim and a soft lift. Regular glass
    /// over a white canvas read as a grey slab. Earlier systems keep the solid sidebar.
    @ViewBuilder func liquidSidebar() -> some View {
        if #available(macOS 26, *) {
            // No drop shadow: the column's pane clips it at its right edge, which drew a hard seam
            // beside the chat. The glass itself separates the column from the canvas.
            // Liquid Glass draws its own soft edge shadow; the trailing margin is wide enough for it
            // to fade out inside this pane, so the pane edge never cuts it into a seam.
            self.glassEffect(.regular.tint(Color.white.opacity(0.18)), in: Floating.shape)
                .padding(.leading, Floating.inset).padding(.vertical, Floating.inset).padding(.trailing, 16)
                // The margin around the glass is the chat's own white, so the gap beside the column
                // is space, not a grey seam (the split view and window behind it are grey).
                .background(Color.workspaceCanvas.ignoresSafeArea())
        } else {
            self.background(Color.workspaceSidebar)
        }
    }
}

struct SidebarUtilityLabel: View {
    let title: String, symbol: String
    var body: some View {
        Label(title, systemImage: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 34).contentShape(Capsule())
    }
}

/// Type-erased button style, for picking a style by context.
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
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
