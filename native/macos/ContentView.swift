import SwiftUI

extension Color {
    static let agentAccent = Color(red: 0.39, green: 0.36, blue: 0.74)
    static let workspaceCanvas = Color.adaptive(0xFCFBF9, 0x191B20)
    static let workspaceSidebar = Color.adaptive(0xF3F2F5, 0x202228)
    static func agent(_ id: String) -> Color { AppModel.brand(id) == "kimi" ? Color(red: 0.16, green: 0.43, blue: 0.89) : Color.agentAccent }
}
@MainActor enum BrandIcons {
    static let images: [String: NSImage] = {
        let assets = ["codex": "codex.png", "kimi": "kimi.icns", "claude": "claude.ico", "hermes": "hermes.png", "openclaw": "openclaw.png", "deepseek": "deepseek.ico"]
        return assets.compactMapValues { name in Bundle.main.path(forResource: name, ofType: nil).flatMap { NSImage(contentsOfFile: $0) } }
    }()
    static func menuImage(_ provider: String, size: CGFloat = 16) -> NSImage? {
        guard let source = images[AppModel.brand(provider)] else { return nil }
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in source.draw(in: rect); return true }
    }
}
struct AgentMark: View {
    let provider: String
    var size: CGFloat = 26
    var body: some View {
        let brand = AppModel.brand(provider)
        Group {
            if let image = BrandIcons.images[brand] { Image(nsImage: image).resizable().interpolation(.high).scaledToFit() }
            else { Image(systemName: brand == "assistant" ? "sparkles" : "cpu").resizable().scaledToFit().padding(4).foregroundStyle(Color.agentAccent) }
        }.frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.23)).accessibilityLabel(brand)

    }
}
struct CountBadge: View {
    let count: Int
    var body: some View { if count > 0 { Text(count.formatted()).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Color.secondary.opacity(0.8)) } }
}
struct QuietButtonStyle: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        QuietButtonBody(content: configuration.label, selected: selected, pressed: configuration.isPressed)
    }
    private struct QuietButtonBody<Content: View>: View {
        let content: Content
        let selected: Bool
        let pressed: Bool
        @State private var hovering = false
        var body: some View {
            content.background(selected ? Color.agentAccent.opacity(0.10) : Color.primary.opacity(pressed ? 0.08 : hovering ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(RoundedRectangle(cornerRadius: 8)).onHover { hovering = $0 }
        }
    }
}
struct QuietIconButton: View {
    let symbol: String
    let title: String
    var action: () -> Void
    var body: some View { Button(action: action) { Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).frame(width: 28, height: 28) }.buttonStyle(QuietButtonStyle()).help(title).accessibilityLabel(title) }
}
struct ContentView: View {
    @EnvironmentObject var model: AppModel
    private var layoutPrefix: String { model.dualColumnMode ? "rail-" : "" }
    private var sidebar: NativePane {
        model.dualColumnMode
            ? NativePane("sidebar", minimum: 52, ideal: 52, maximum: 52, content: AnyView(SidebarRail().environmentObject(model)))
            : NativePane("sidebar", minimum: 176, ideal: 192, maximum: 240, content: AnyView(SidebarView().environmentObject(model)))
    }
    private var conversationList: NativePane {
        NativePane("list", minimum: 252, ideal: model.dualColumnMode ? 310 : 290, maximum: 420, content: AnyView(ConversationList().environmentObject(model)))
    }
    var body: some View {
        Group {
            if model.showingStatistics {
                NativeColumns(layout: layoutPrefix + "statistics", panes: [sidebar, NativePane("statistics", minimum: 700, ideal: 1068, content: AnyView(TokenDashboard(store: model.statistics).environmentObject(model)))])
            } else if let artifact = model.artifact {
                NativeColumns(layout: model.artifactExpanded ? "artifact-focus" : "artifact", panes:
                    (model.artifactExpanded ? [] : [NativePane("chat", minimum: 380, ideal: 520, content: AnyView(ChatDetail(windowControls: true).environmentObject(model).environmentObject(model.chat)))]) +
                    [NativePane("artifact", minimum: 420, ideal: 650, contentKey: artifact.id.uuidString + "/\(artifact.data?.count ?? -1)/" + (artifact.error ?? "") + artifact.mime, content: AnyView(ArtifactPreviewView(artifact: artifact).id(artifact.id).environmentObject(model)))])
            } else {
                NativeColumns(layout: layoutPrefix + (model.showingNewConversation ? "compose" : model.compactConversationList ? "focused-chat" : "conversations"), panes:
                    [sidebar] +
                    (model.showingNewConversation
                        ? (model.dualColumnMode ? [conversationList] : []) + [NativePane("compose", minimum: model.dualColumnMode ? 540 : 640, ideal: 1068, content: AnyView(NewConversationView().environmentObject(model)))]
                        : (model.compactConversationList ? [] : [conversationList]) + [NativePane("chat", minimum: 380, ideal: 778, content: AnyView(ChatDetail().environmentObject(model).environmentObject(model.chat)))]))
            }
        }
        .frame(minWidth: 960, minHeight: 650)
        .tint(.agentAccent)
        .ignoresSafeArea(.container, edges: .top)
        .background(WindowChrome())
        .sheet(isPresented: $model.connectionsPresented) { ConnectionsView().environmentObject(model) }
        .sheet(isPresented: $model.showingTerminal) {
            VStack(spacing: 0) {
                HStack { Label("本机终端", systemImage: "terminal").font(.headline); Spacer(); Button("完成") { model.showingTerminal = false }.keyboardShortcut(.cancelAction) }.padding(.horizontal, 16).frame(height: 44)
                Divider()
                LocalShellPanel(store: model.shells)
            }.frame(minWidth: 760, idealWidth: 900, minHeight: 460, idealHeight: 560)
        }
        .onChange(of: model.artifact?.id) { _, new in if new == nil { model.artifactExpanded = false } }
        // Informational notices fade on their own; errors stay until dismissed.
        .task(id: model.managementNotice) { guard let notice = model.managementNotice else { return }; try? await Task.sleep(for: .seconds(6)); if model.managementNotice == notice { withAnimation(.easeOut(duration: 0.2)) { model.managementNotice = nil } } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let error = model.error ?? model.managementNotice {
                HStack(spacing: 10) { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange); Text(error).font(.callout).lineLimit(3); Spacer(); Button("关闭", systemImage: "xmark") { model.error = nil; model.managementNotice = nil }.labelStyle(.iconOnly).buttonStyle(.plain) }
                    .padding(12).background(.regularMaterial).overlay(alignment: .top) { Divider() }
            }
        }
        .alert(model.pendingConversationAction?.action == "rename" ? "重命名对话" : "删除这个对话？", isPresented: Binding(get: { model.pendingConversationAction != nil }, set: { if !$0 { model.pendingConversationAction = nil } })) {
            if model.pendingConversationAction?.action == "rename" {
                TextField("对话名称", text: $model.renameValue)
                Button("保存") { if let action = model.pendingConversationAction { model.performConversationAction(action.item, "rename", value: model.renameValue) }; model.pendingConversationAction = nil }
            } else {
                Button("删除", role: .destructive) { if let action = model.pendingConversationAction { model.performConversationAction(action.item, "delete") }; model.pendingConversationAction = nil }
            }
            Button("取消", role: .cancel) { model.pendingConversationAction = nil }
        } message: { Text(model.pendingConversationAction?.action == "delete" ? (model.pendingConversationAction?.item.provider == "claude" ? "会话记录和附属数据将一起移到 macOS 废纸篓。项目文件不会被删除。" : "这会调用对应 Agent 的删除接口，可能无法恢复。项目文件不会被删除。") : "名称将同步到对应 Agent。") }
        .task { await model.start() }
    }
}
struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("sidebar.agentsExpanded") private var agentsExpanded = true
    @AppStorage("sidebar.devicesExpanded") private var devicesExpanded = true
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 15)).foregroundStyle(Color.agentAccent)
                    .frame(width: 28, height: 28).background(Color.agentAccent.opacity(0.085), in: RoundedRectangle(cornerRadius: 8))
                Text("Agent Connect").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(action: model.newConversation) { Image(systemName: "square.and.pencil").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.agentAccent).frame(width: 29, height: 29).background(Color.agentAccent.opacity(0.085), in: RoundedRectangle(cornerRadius: 9)) }.buttonStyle(.plain).help("新建对话 ⌘N").accessibilityLabel("新建对话 ⌘N")
            }.padding(.horizontal, 12).padding(.top, 36).padding(.bottom, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    SidebarSearchButton()
                    nav("全部对话", "bubble.left.and.bubble.right", "all", model.conversations.count)
                    nav("进行中", "waveform", "running", model.conversations.filter(\.isRunning).count)
                    sectionHeader("Agent", count: model.brandIDs.count, expanded: $agentsExpanded)
                    if agentsExpanded {
                        ForEach(model.brandIDs, id: \.self) { provider in
                            Button { model.browse("provider:" + provider) } label: {
                                HStack(spacing: 10) {
                                    AgentMark(provider: provider, size: 20)
                                    Text(provider == "deepseek" ? "DeepSeek" : model.agentName(provider)).lineLimit(1)
                                    Spacer(minLength: 4)
                                    CountBadge(count: model.conversations.filter { AppModel.brand($0.provider) == provider }.count)
                                }.font(.system(size: 12)).padding(.horizontal, 10).frame(height: 34)
                            }.buttonStyle(QuietButtonStyle(selected: !model.showingStatistics && model.scope == "provider:" + provider))
                        }
                    }
                    if !model.connectedDevices.isEmpty {
                        sectionHeader("设备", count: model.deviceGroups.count, expanded: $devicesExpanded)
                        if devicesExpanded {
                            SidebarDeviceGroups()
                        }
                    }
                }.padding(.horizontal, 10).padding(.bottom, 16)
            }.scrollIndicators(.hidden)
            VStack(spacing: 7) {
                Divider().opacity(0.55).padding(.bottom, 4)
                SidebarQuotaView().environmentObject(model)
                SidebarStatisticsButton(store: model.statistics).environmentObject(model)
                Button { model.showingTerminal = true } label: {
                    HStack(spacing: 8) { Image(systemName: "terminal").font(.system(size: 13)); Text("本机终端").font(.system(size: 12, weight: .medium)); Spacer(minLength: 4); Text("⌃`").font(.system(size: 10)).foregroundStyle(.tertiary) }
                        .foregroundStyle(.secondary).padding(.horizontal, 10).frame(height: 34)
                }.buttonStyle(QuietButtonStyle()).help("打开本机终端 ⌃`").accessibilityLabel("本机终端")
                HStack(spacing: 6) {
                    Circle().fill(model.onlineDevices.isEmpty ? Color.secondary : Color.green.opacity(0.7)).frame(width: 5, height: 5)
                    Text("\(model.onlineDevices.count) 个 Agent 在线").font(.system(size: 10)).foregroundStyle(Color.secondary.opacity(0.8))
                    if model.refreshing { ProgressView().controlSize(.mini) }
                    Spacer()
                    QuietIconButton(symbol: "rectangle.lefthalf.inset.filled", title: "切换双栏模式 ⌥⌘S") { model.setDualColumnMode(true) }
                    QuietIconButton(symbol: "gearshape", title: "设置") { model.connectionsPresented = true }
                }.padding(.leading, 10)
            }.padding(.horizontal, 12).padding(.bottom, 10)
        }.background(model.showingStatistics ? Color.adaptive(0xF6F2EE, 0x0C1016).gradient : Color.workspaceSidebar.gradient)
    }
    private func nav(_ title: String, _ symbol: String, _ key: String, _ count: Int) -> some View {
        Button { model.browse(key) } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14)).frame(width: 20).foregroundStyle(model.scope == key ? Color.agentAccent : Color.secondary)
                Text(title).font(.system(size: 12, weight: !model.showingStatistics && model.scope == key ? .semibold : .regular))
                Spacer(); CountBadge(count: count)
            }.padding(.horizontal, 10).frame(height: 34)
        }.buttonStyle(QuietButtonStyle(selected: !model.showingStatistics && model.scope == key))
    }
    private func sectionHeader(_ title: String, count: Int, expanded: Binding<Bool>) -> some View {
        Button { withAnimation(.easeOut(duration: 0.16)) { expanded.wrappedValue.toggle() } } label: {
            HStack { Text(title); Spacer(); Text("\(count)").monospacedDigit(); Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(expanded.wrappedValue ? 90 : 0)) }
                .font(.system(size: 10, weight: .medium)).foregroundStyle(Color.secondary.opacity(0.85)).padding(.horizontal, 10).padding(.top, 21).padding(.bottom, 6).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel((expanded.wrappedValue ? "收起" : "展开") + title)
    }
    private func deviceSubtitle(_ device: RemoteDevice) -> String {
        let description = model.descriptionFor(device.id)
        return description.isEmpty ? model.agentName(device.provider) + (device.remoteId == "localhost" ? " · 本机" : " · 远程") : description
    }
}
struct WindowChrome: NSViewRepresentable {
    final class ChromeView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configure()
        }
        func configure() {
            guard let window else { return }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = true
        }
    }
    func makeNSView(context: Context) -> ChromeView { ChromeView() }
    func updateNSView(_ view: ChromeView, context: Context) {
        DispatchQueue.main.async { [weak view] in view?.configure() }
    }
}
struct ConversationList: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var listFocused: Bool
    private var groups: [ConversationListGroup] { model.listGroups }
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 7) {
                    ConversationScopeMenu()
                    Text(model.filtered.count.formatted()).font(.system(size: 10, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 3).background(.primary.opacity(0.045), in: Capsule()).help("已加载对话")
                    Spacer(minLength: 0)
                    ConversationLayoutMenu()
                }
            }.padding(.horizontal, 17).padding(.top, model.dualColumnMode ? 37 : 17).padding(.bottom, 8)
            if model.filtered.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: model.search.isEmpty ? "bubble.left.and.text.bubble.right" : "magnifyingglass").font(.system(size: 32, weight: .light)).foregroundStyle(.tertiary)
                    Text(model.search.isEmpty ? model.refreshing ? "正在汇集你的对话" : "这里还没有对话" : "没有匹配的对话").font(.headline)
                    Text(model.search.isEmpty ? "连接 Agent 后，各设备的对话会出现在这里。" : "试试项目名、设备名或其他关键词。").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if model.connectedAccounts == 0 { Button("连接 Agent") { model.connectionsPresented = true }.buttonStyle(.borderedProminent) }
                }.padding(26).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(groups) { group in
                                Text(group.title).help(group.detail).font(.system(size: 10, weight: .medium)).foregroundStyle(Color.secondary.opacity(0.85)).padding(.horizontal, 10).padding(.top, 13).padding(.bottom, 5)
                                ForEach(group.items) { item in
                                    Button { model.select(item.id); listFocused = true } label: {
                                        ConversationRow(item: item, device: model.devices.first(where: { $0.id == item.deviceId }).map { model.groupName($0) } ?? model.deviceName(item.deviceId), selected: model.selectedID == item.id, unread: model.unreadIDs.contains(item.id), pinned: model.pinnedIDs.contains(item.id))
                                    }.buttonStyle(QuietButtonStyle(selected: model.selectedID == item.id)).id(item.id)
                                        .contextMenu { ConversationMenu(item: item).environmentObject(model) }
                                        .disabled(model.conversationActions.contains(item.id))
                                        .accessibilityLabel(item.title + "，" + model.deviceName(item.deviceId))
                                        .accessibilityValue(model.agentName(item.provider) + (item.project.isEmpty ? "" : " · " + item.project) + (item.isRunning ? " · 进行中" : ""))
                                        .accessibilityAddTraits(model.selectedID == item.id ? .isSelected : [])
                                        .help(item.title + "\n" + model.deviceName(item.deviceId) + (item.cwd.isEmpty ? "" : " · " + item.cwd))
                                }
                            }
                            if model.hasMore { Button(action: model.more) { Text("加载更多对话").font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(14) }.buttonStyle(QuietButtonStyle()) }
                        }.padding(.horizontal, 8).padding(.bottom, 16)
                    }.scrollIndicators(.hidden).focusable().focused($listFocused).focusEffectDisabled()
                        .onMoveCommand { direction in
                            let items = groups.flatMap(\.items)
                            guard !items.isEmpty, direction == .up || direction == .down else { return }
                            let current = items.firstIndex { $0.id == model.selectedID } ?? (direction == .down ? -1 : items.count)
                            let index = min(items.count - 1, max(0, current + (direction == .down ? 1 : -1)))
                            model.select(items[index].id); proxy.scrollTo(items[index].id)
                        }
                        .onAppear { if let id = model.selectedID { proxy.scrollTo(id, anchor: .center) } }
                }
            }
            if let scope = model.scope, scope.hasPrefix("device:"), let device = model.devices.first(where: { $0.id == String(scope.dropFirst(7)) }), let error = device.error {
                VStack(alignment: .leading, spacing: 8) { Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.secondary); Button("重试连接") { model.action("retryDevice", ["id": device.id]) } }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Color.orange.opacity(0.06))
            }
        }.navigationTitle("").background(Color.adaptive(0xF8F8FA, 0x1D1F24))
            .onExitCommand { model.search = "" }
            .sheet(isPresented: $model.groupManagerPresented) { ConversationGroupManager(conversation: model.groupConversationID) }
    }
}
struct ConversationRow: View {
    @EnvironmentObject var model: AppModel
    let item: AgentConversation
    let device: String
    var selected = false
    var unread = false
    var pinned = false
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AgentMark(provider: item.provider, size: 20)
                .frame(width: 24, height: 28).help(model.agentName(item.provider))
            VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Text(item.title.isEmpty ? "新对话" : item.title).font(.system(size: 12, weight: selected || unread ? .semibold : .regular)).foregroundStyle(.primary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if pinned { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(Color.agentAccent.opacity(0.8)).help("已置顶") }
                if item.needsAttention { Image(systemName: "hand.raised.fill").foregroundStyle(.orange).font(.system(size: 10)).help("需要处理") }
                else if unread { Circle().fill(Color.blue).frame(width: 5, height: 5).help("未读回复") }
                else if item.isRunning { Image(systemName: "waveform").font(.system(size: 10)).foregroundStyle(Color.agentAccent).help("进行中") }
            }
            HStack(spacing: 4) {
                Image(systemName: "folder").font(.system(size: 10))
                Text(item.project.isEmpty ? "未指定工作区" : item.project).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                Text("·").foregroundStyle(.tertiary)
                Text(device.replacingOccurrences(of: ".local", with: "").replacingOccurrences(of: "本机 · ", with: "")).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }.font(.system(size: 10)).foregroundStyle(Color.secondary.opacity(0.8))
            }
        }.padding(.vertical, 11).padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Color.agentAccent.opacity(0.12) : .clear, lineWidth: 1))
            .overlay(alignment: .leading) { if selected { Capsule().fill(Color.agentAccent).frame(width: 3, height: 22).padding(.leading, 1) } }
    }
}
