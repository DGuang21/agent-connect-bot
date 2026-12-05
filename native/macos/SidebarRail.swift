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
                SidebarRailButton(title: "显示对话列表 ⌘\\", symbol: "sidebar.left") { model.compactConversationList = false }
                SidebarRailButton(title: "设置 ⌘,", symbol: "gearshape") { model.connectionsPresented = true }
            }.frame(width: DS.Rail.width).padding(.bottom, 14)
        }.frame(maxWidth: .infinity).background(Color.workspaceSidebar)
    }
}

/// The conversation list scrolls independently of its scope controls and utility footer.
struct NavigationColumn: View {
    @Environment(AppModel.self) var model
    /// Title row (traffic lights) + gap + search + gap + scope row + gap: where the first row starts.
    private var listTop: CGFloat { Floating.gap + Floating.control + Floating.gap + 24 + Floating.gap / 2 }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                Menu {
                    Button("本机终端", systemImage: "terminal") { model.showingTerminal = true }
                    Button("管理设备", systemImage: "desktopcomputer") { model.settingsTab = "devices"; model.connectionsPresented = true }
                } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("侧栏操作")
                HeaderIconButton(symbol: "sidebar.left", title: "收起对话列表 ⌘\\") { model.compactConversationList = true }
            }.padding(.leading, DS.trafficLightInset - (Color.liquidGlass ? Floating.inset : 0)).padding(.trailing, Floating.content - 6)
                .frame(height: DS.headerHeight - (Color.liquidGlass ? Floating.inset : 0)).windowDragArea()
            if !Color.liquidGlass { Rectangle().fill(DS.hairline).frame(height: 0.5) }
            // The list scrolls under both bars, so their glass has content to refract.
            ConversationList(embedded: true, topInset: listTop + Floating.gap, bottomInset: Floating.control + 8 + Floating.content).frame(maxHeight: .infinity)
                // Rows fade out as they pass under search and the scope line, with no tinted band.
                .mask {
                    VStack(spacing: 0) {
                        // Nothing shows behind search and the scope line; scrolled rows fade in over the
                        // 12 pt below it, so the first visible row never touches the scope line.
                        Color.clear.frame(height: listTop + 4)
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 16)
                        Color.black
                        // Rows fade out under the footer bar instead of peeking out beneath it.
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
                        Color.clear.frame(height: Floating.control + 8 + Floating.content - 8)
                    }
                }
                .overlay(alignment: .top) {
                    VStack(spacing: Floating.gap) {
                        HStack(spacing: Floating.gap) {
                            SidebarSearchButton()
                            Button(action: model.newConversation) { Image(systemName: "square.and.pencil").font(.system(size: 13, weight: .medium)).foregroundStyle(model.showingNewConversation ? Color.agentAccent : DS.textMuted).frame(width: Floating.control, height: Floating.control).contentShape(Circle()) }
                                .buttonStyle(CapsuleHoverStyle()).glassCapsule().help("新建对话 ⌘N").accessibilityLabel("新建对话")
                        }
                        HStack(spacing: 4) {
                            ConversationScopeTitle()
                            Text(model.filtered.count.formatted()).font(.system(size: 11)).monospacedDigit().foregroundStyle(DS.textFaint)
                            Spacer(minLength: 4)
                            ConversationLayoutMenu()
                        }.frame(height: 24).padding(.leading, 4)
                    }.padding(.horizontal, Floating.content).padding(.top, Floating.gap).padding(.bottom, Floating.gap)
                }
                .overlay(alignment: .bottom) {
                    HStack(spacing: 2) {
                        Button { model.artifact = nil; model.showingStatistics = true } label: { SidebarUtilityLabel(title: "用量", symbol: "chart.xyaxis.line") }
                            .buttonStyle(CapsuleHoverStyle()).background(model.showingStatistics ? Color.agentAccent.opacity(0.12) : .clear, in: Capsule()).help("查看 Token 用量")
                        SidebarQuotaView(inFooter: true)
                        Button { model.connectionsPresented = true } label: { SidebarUtilityLabel(title: "设置", symbol: "gearshape") }
                            .buttonStyle(CapsuleHoverStyle()).help("设置 ⌘,")
                    }.padding(4).glassCapsule().padding(.horizontal, Floating.content).padding(.bottom, Floating.content)
                }
        }.liquidSidebar()
    }
}

/// The colour behind every pane: a diagonal wash with two blurred colour pools. The glass column
/// refracts it, and the chat fades into it at its edges, so the two never meet at a hard boundary.
struct WindowBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        // Dark mode is one flat surface: a tinted wash and colour pools only read as smudges there.
        if scheme == .dark { Color.workspaceCanvas.ignoresSafeArea().allowsHitTesting(false) }
        else {
            ZStack {
                LinearGradient(colors: [.backdropTop, .backdropMiddle, .backdropBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                GeometryReader { area in
                    Circle().fill(Color.agentAccent.opacity(0.07)).frame(width: 520, height: 520).blur(radius: 140).position(x: 140, y: 120)
                    Circle().fill(Color(red: 0.22, green: 0.56, blue: 0.98).opacity(0.05)).frame(width: 620, height: 620).blur(radius: 160)
                        .position(x: area.size.width - 80, y: area.size.height - 60)
                }
            }.ignoresSafeArea().allowsHitTesting(false)
        }
    }
}

/// The chat's paper: white in the reading area, fading into the backdrop over its outer edges,
/// so the glass column beside it sits on one continuous surface instead of against a white slab.
struct ChatPaper: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if scheme == .dark { Color.workspaceCanvas.ignoresSafeArea().allowsHitTesting(false) } else { paper }
    }
    private var paper: some View {
        GeometryReader { area in
            let fade = min(64, area.size.width * 0.08)
            Color.workspaceCanvas
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.black.opacity(0.35), .black], startPoint: .leading, endPoint: .trailing).frame(width: fade)
                        Color.black
                        LinearGradient(colors: [.black, .black.opacity(0.35)], startPoint: .leading, endPoint: .trailing).frame(width: fade)
                    }
                }
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}

/// The light rim laid over Liquid Glass edges, centred on the edge so it covers the glass's own dark
/// outline: near-white at the top, softer toward the bottom.
enum GlassRim {
    /// Glass tint: a whisper of white on the light backdrop, a smoky dark on the dark one, so the
    /// column reads as a layer of the window rather than a grey board in dark mode.
    static let tint = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.08, alpha: 0.55) : NSColor(white: 1, alpha: 0.18) })
    static let gradient = LinearGradient(colors: [Color.adaptive(0xFFFFFF, 0x3A3A44).opacity(0.95), Color.adaptive(0xFFFFFF, 0x2A2A32).opacity(0.7)], startPoint: .top, endPoint: .bottom)
}

/// Floating-panel geometry shared by the glass sidebar, the side chat and the inspector, so every
/// raised surface has the same corner, inset and edge. All values sit on the 4 pt grid of the
/// macOS sidebar: 8 pt from the window and between panels, 12 pt from a panel edge to its content,
/// and inner corners one step smaller than the panel's (16 → 10 → capsule).
enum Floating {
    static let radius: CGFloat = 16
    static let inset: CGFloat = 8
    /// Panel edge to content: search field, scope row, list rows and footer all share this line.
    static let content: CGFloat = 12
    /// Search field, icon buttons and the scope row.
    static let control: CGFloat = 32
    /// Vertical gap between stacked controls.
    static let gap: CGFloat = 8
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
                .overlay(Capsule().stroke(GlassRim.gradient, lineWidth: 1.5).allowsHitTesting(false))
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
            // The same 8 pt margin on every side as the other panels. The pane does not clip, so the
            // glass edge shadow fades over the canvas instead of being cut into a seam.
            // The glass rim reads as a dark line on a light backdrop; a light rim (bright at the top,
            // fading down) sits over it, so the edge is a soft highlight instead of a grey stroke.
            self.glassEffect(.regular.tint(GlassRim.tint), in: Floating.shape)
                .overlay(Floating.shape.stroke(GlassRim.gradient, lineWidth: 2).allowsHitTesting(false))
                .padding(Floating.inset)
        } else {
            self.background(Color.workspaceSidebar)
        }
    }
}

struct SidebarUtilityLabel: View {
    let title: String, symbol: String
    var body: some View {
        Label(title, systemImage: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: Floating.control).contentShape(Capsule())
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
