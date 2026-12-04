import SwiftUI

extension Color {
    static let agentAccent = Color(red: 0.39, green: 0.36, blue: 0.74)
    // Neutral surfaces in the spirit of Kimi Code's desktop tokens: a white
    // canvas, one solid sidebar tone for rail and list, no tinted vibrancy.
    static let workspaceCanvas = Color.adaptive(0xFFFFFF, 0x141415)
    static let workspaceSidebar = Color.adaptive(0xF8F9FA, 0x0E0E0F)
    static let workspaceList = workspaceSidebar
    /// The conversation column floats as a Liquid Glass panel on macOS 26 and later.
    static var liquidGlass: Bool { if #available(macOS 26, *) { true } else { false } }
    /// The window backdrop the glass panels sit on: a quiet wash of the accent violet at the top
    /// left into a cool blue at the bottom right. Light enough that text never sits on it directly.
    static let backdropTop = Color.adaptive(0xF4F3F9, 0x151419)
    static let backdropMiddle = Color.adaptive(0xF6F6F9, 0x131316)
    static let backdropBottom = Color.adaptive(0xF2F4F8, 0x121418)
    static func agent(_ id: String) -> Color { AppModel.brand(id) == "kimi" ? Color(red: 0.16, green: 0.43, blue: 0.89) : Color.agentAccent }
}
@MainActor enum BrandIcons {
    private static let assets = ["codex": "codex.png", "kimi": "kimi.icns", "claude": "claude.ico", "hermes": "hermes.png", "openclaw": "openclaw.png", "deepseek": "deepseek.ico", "qoder": "qoder.png", "qoder-web": "qoder.png"]
    private static func load(_ name: String) -> NSImage? { Bundle.main.path(forResource: name, ofType: nil).flatMap { NSImage(contentsOfFile: $0) } }
    static let images: [String: NSImage] = assets.compactMapValues { name in load(name).map { trimmed($0) ?? $0 } }
    /// Dark-appearance variants of the marks that ship on a white app-icon plate
    /// (Kimi, Codex): the plate is cut away so the mark does not sit on a dark
    /// sidebar like a bright sticker, and `AgentMark` draws it on a faint tile.
    /// Built once, on first dark use. Marks without a plate are absent and reuse
    /// their light image.
    static let darkImages: [String: NSImage] = assets.compactMapValues { name in load(name).flatMap { trimmed($0, removingPlate: true) } }
    /// Brand files ship with very different padding: Kimi's and Codex's marks sit
    /// on a white app-icon plate, Claude's star fills the canvas. Crop to the
    /// coloured artwork (ignoring transparent and near-white plate pixels) so one
    /// point size reads as one optical size. Marks whose artwork itself is mostly
    /// white or black line art (Hermes) keep their full square; for those, and
    /// whenever cropping fails, the result is nil.
    ///
    /// With `removingPlate`, the white plate itself is made transparent first;
    /// marks that have no opaque white plate return nil.
    private static func trimmed(_ image: NSImage, removingPlate: Bool = false) -> NSImage? {
        let side = 256
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.bitmapData else { return nil }
        // First pass: is this a coloured mark, or monochrome line art (Hermes)?
        var coloured = 0, visible = 0
        func pixel(_ x: Int, _ y: Int) -> (alpha: Double, spread: Double, low: Double) {
            let offset = y * rep.bytesPerRow + x * 4, alpha = Double(data[offset + 3]) / 255
            guard alpha > 0 else { return (0, 0, 1) }
            let r = Double(data[offset]) / 255 / alpha, g = Double(data[offset + 1]) / 255 / alpha, b = Double(data[offset + 2]) / 255 / alpha
            return (alpha, max(r, g, b) - min(r, g, b), min(r, g, b))
        }
        for y in 0..<side { for x in 0..<side { let p = pixel(x, y); if p.alpha > 0.35 { visible += 1; if p.spread > 0.15 { coloured += 1 } } } }
        // Monochrome illustrations use white as artwork, not padding.
        guard visible > 0, Double(coloured) / Double(visible) > 0.08 else { return nil }
        if removingPlate {
            // Flood from the canvas edge through transparent and near-white pixels: that is the
            // plate and its margin. White strokes enclosed by the artwork (eyes, prompts) stay.
            func plate(_ p: (alpha: Double, spread: Double, low: Double)) -> Bool { p.alpha < 0.35 || (p.low > 0.72 && p.spread < 0.2) }
            var cleared = [Bool](repeating: false, count: side * side), stack: [Int] = [], plateArea = 0
            for i in 0..<side { stack += [i, (side - 1) * side + i, i * side, i * side + side - 1] }
            while let index = stack.popLast() {
                guard !cleared[index] else { continue }
                let x = index % side, y = index / side, p = pixel(x, y)
                guard plate(p) else { continue }
                cleared[index] = true
                if p.alpha >= 0.35 { plateArea += 1 }
                if x > 0 { stack.append(index - 1) }
                if x < side - 1 { stack.append(index + 1) }
                if y > 0 { stack.append(index - side) }
                if y < side - 1 { stack.append(index + side) }
            }
            guard plateArea > side * side / 10 else { return nil }
            // The artwork's rim is anti-aliased against the white plate: within two pixels of it,
            // light pixels have their white unmixed (colour to alpha) so no pale fringe remains.
            var near = cleared
            for _ in 0..<2 {
                let previous = near
                for y in 1..<(side - 1) { for x in 1..<(side - 1) where !previous[y * side + x] {
                    let index = y * side + x
                    if previous[index - 1] || previous[index + 1] || previous[index - side] || previous[index + side] { near[index] = true }
                } }
            }
            for y in 0..<side { for x in 0..<side {
                let index = y * side + x, offset = y * rep.bytesPerRow + x * 4
                if cleared[index] { for k in 0..<4 { data[offset + k] = 0 }; continue }
                let p = pixel(x, y)
                guard near[index], p.alpha > 0, p.low > 0.4 else { continue }
                let keep = max(1 - p.low, 0.01)
                for k in 0..<3 {
                    let colour = Double(data[offset + k]) / 255 / p.alpha
                    data[offset + k] = UInt8(max(0, min(1, (colour - (1 - keep)) / keep)) * keep * p.alpha * 255)
                }
                data[offset + 3] = UInt8(keep * p.alpha * 255)
            } }
        }
        // Second pass: bound the saturated artwork only, so white plates and their grey shadows fall away.
        var minX = side, minY = side, maxX = -1, maxY = -1
        for y in 0..<side { for x in 0..<side { let p = pixel(x, y); if p.alpha > 0.35 && p.spread > 0.15 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } } }
        guard maxX >= minX, maxY >= minY else { return nil }
        let width = maxX - minX + 1, height = maxY - minY + 1, edge = max(width, height) + 4
        guard edge < side - 8 else { return nil }
        let cx = minX + width / 2, cy = minY + height / 2
        let crop = NSRect(x: cx - edge / 2, y: cy - edge / 2, width: edge, height: edge)
        let output = NSImage(size: NSSize(width: edge, height: edge))
        output.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        rep.draw(in: NSRect(x: 0, y: 0, width: edge, height: edge), from: crop, operation: .copy, fraction: 1, respectFlipped: false, hints: nil)
        output.unlockFocus()
        return output
    }
    /// Menus draw in their own appearance, so the variant is chosen at draw time.
    static func menuImage(_ provider: String, size: CGFloat = 16) -> NSImage? {
        let brand = AppModel.brand(provider)
        guard let light = images[brand] else { return nil }
        let dark = darkImages[brand] ?? light
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            (NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light).draw(in: rect); return true
        }
    }
}
struct AgentMark: View {
    let provider: String
    var size: CGFloat = 26
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let brand = AppModel.brand(provider), tile = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        Group {
            if colorScheme == .dark, let image = BrandIcons.darkImages[brand] {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(size * 0.08)
                    .background(Color.white.opacity(0.08), in: tile).overlay(tile.strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5))
            } else if let image = BrandIcons.images[brand] { Image(nsImage: image).resizable().interpolation(.high).scaledToFit() }
            else { Image(systemName: brand == "assistant" ? "sparkles" : "cpu").resizable().scaledToFit().padding(size * 0.16).foregroundStyle(Color.agentAccent) }
        }.frame(width: size, height: size).clipShape(tile).accessibilityLabel(provider == "qoder-web" ? "Qoder 在线" : provider == "qoder" ? "Qoder 本机" : brand)
    }
}
struct CountBadge: View {
    let count: Int
    var body: some View { if count > 0 { Text(count.formatted()).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Color.secondary.opacity(0.8)) } }
}
struct QuietButtonStyle: ButtonStyle {
    var selected = false
    /// Rail glyphs draw their own selection; only hover/press feedback is added.
    var bare = false
    func makeBody(configuration: Configuration) -> some View {
        QuietButtonBody(content: configuration.label, selected: selected, bare: bare, pressed: configuration.isPressed)
    }
    private struct QuietButtonBody<Content: View>: View {
        let content: Content
        let selected: Bool
        let bare: Bool
        let pressed: Bool
        @State private var hovering = false
        var body: some View {
            content.background(selected && !bare ? DS.rowSelection : Color.primary.opacity(pressed ? 0.07 : hovering ? 0.035 : 0), in: RoundedRectangle(cornerRadius: bare ? 9 : 11, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: bare ? 9 : 11, style: .continuous)).onHover { hovering = $0 }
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
    @Environment(AppModel.self) var model
    @State private var automaticallyCollapsed = false
    private var layoutPrefix: String { model.dualColumnMode ? "unified-" : "" }
    private var sidebar: NativePane {
        model.dualColumnMode
            ? NativePane("sidebar", minimum: DS.Rail.width, ideal: DS.Rail.width, maximum: DS.Rail.width, content: AnyView(SidebarRail().environment(model)))
            : NativePane("sidebar", minimum: 176, ideal: 192, maximum: 240, content: AnyView(SidebarView().environment(model)))
    }
    private var conversationList: NativePane {
        NativePane("list", minimum: 252, ideal: model.dualColumnMode ? 310 : 290, maximum: 420, content: AnyView(ConversationList().environment(model)))
    }
    /// The unified sidebar can still be resized or collapsed to the utility rail.
    private var navigation: NativePane {
        NativePane("navigation", minimum: 235, ideal: 260, maximum: 360, content: AnyView(NavigationColumn().environment(model)))
    }
    private var leading: [NativePane] {
        if model.dualColumnMode && !model.compactConversationList { return [navigation] }
        return [sidebar] + (model.compactConversationList ? [] : [conversationList])
    }
    private var chatPane: NativePane { NativePane("chat", minimum: 380, ideal: 778, content: AnyView(ChatDetail().environment(model).environment(model.chat))) }
    /// One `NativeColumns` for every screen: only the pane list changes, so panes
    /// that stay visible keep their views and nothing is torn down to a blank window.
    private var layout: (id: String, panes: [NativePane]) {
        if model.showingStatistics {
            return (layoutPrefix + "statistics", [model.dualColumnMode && !model.compactConversationList ? navigation : sidebar, NativePane("statistics", minimum: 700, ideal: 1068, content: AnyView(TokenDashboard(store: model.statistics).environment(model)))])
        }
        if let artifact = model.artifact {
            let preview = NativePane("artifact", minimum: 420, ideal: 650, contentKey: artifact.id.uuidString + "/\(artifact.data?.count ?? -1)/" + (artifact.error ?? "") + artifact.mime, content: AnyView(ArtifactPreviewView(artifact: artifact).id(artifact.id).environment(model)))
            return (model.artifactExpanded ? "artifact-focus" : "artifact", (model.artifactExpanded ? [] : [chatPane]) + [preview])
        }
        if model.showingNewConversation {
            return (layoutPrefix + "compose", (model.dualColumnMode ? leading : [sidebar]) + [NativePane("compose", minimum: model.dualColumnMode ? 540 : 640, ideal: 1068, content: AnyView(NewConversationView().environment(model)))])
        }
        return (layoutPrefix + (model.compactConversationList ? "focused-chat" : "conversations"), leading + [chatPane])
    }
    var body: some View {
        @Bindable var model = model
        let layout = layout
        GeometryReader { window in
            let narrow = model.dualColumnMode && model.inspectorOpen && model.selected != nil && !model.showingStatistics && !model.showingNewConversation && model.artifact == nil && window.size.width < 1150
            NativeColumns(layout: layout.id, panes: layout.panes)
                .background(WindowBackdrop())
                .onChange(of: narrow, initial: true) { _, narrow in
                    if narrow && !model.compactConversationList {
                        automaticallyCollapsed = true
                        model.compactConversationList = true
                    } else if !narrow && automaticallyCollapsed {
                        automaticallyCollapsed = false
                        model.compactConversationList = false
                    }
                }
                .onChange(of: model.compactConversationList) { _, compact in
                    if !compact { automaticallyCollapsed = false }
                }
        }
        .frame(minWidth: 960, minHeight: 650)
        .tint(.agentAccent)
        .ignoresSafeArea(.container, edges: .top)
        .background(WindowChrome())
        .sheet(item: $model.groupEditor) { group in ConversationGroupEditor(group: group).environment(model) }
        .sheet(item: $model.pendingHandoff) { request in HandoffSheet(request: request).environment(model) }
        .sheet(isPresented: $model.connectionsPresented) { ConnectionsView().environment(model) }
        .sheet(isPresented: $model.showingTerminal) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "apple.terminal").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                        .frame(width: 28, height: 28).background(Color.primary.opacity(0.82).gradient, in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("本机终端").font(.system(size: 14, weight: .semibold))
                        Text("在这台 Mac 上运行命令 · ⌘T 新建标签").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    HeaderIconButton(symbol: "xmark", title: "关闭终端") { model.showingTerminal = false }.keyboardShortcut(.cancelAction)
                }.padding(.horizontal, 16).frame(height: 54)
                Rectangle().fill(DS.hairline).frame(height: 1)
                LocalShellPanel(store: model.shells)
            }.frame(minWidth: 760, idealWidth: 900, minHeight: 460, idealHeight: 560)
        }
        .onChange(of: model.artifact?.id) { _, new in if new == nil { model.artifactExpanded = false } }
        // Informational notices fade on their own; errors stay until dismissed.
        .task(id: model.managementNotice) { guard let notice = model.managementNotice else { return }; try? await Task.sleep(for: .seconds(6)); if model.managementNotice == notice { model.managementNotice = nil } }
        // Errors and notices float as a toast under the headers instead of a full-width bar.
        // The fade is scoped to the toast: animating the model change itself would run every
        // view observing the model, including the conversation list, through the animation.
        .overlay(alignment: .top) {
            let message = model.error ?? model.managementNotice
            ZStack { if let message {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: model.error != nil ? "exclamationmark.circle.fill" : "checkmark.circle.fill").foregroundStyle(model.error != nil ? Color.orange : Color.green)
                    Text(message).font(.system(size: 12)).lineLimit(3).textSelection(.enabled)
                    Button { model.error = nil; model.managementNotice = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).frame(width: 18, height: 18) }
                        .buttonStyle(.plain).accessibilityLabel("关闭提示")
                }.padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 9).frame(maxWidth: 520, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DS.hairline))
                    .shadow(color: .black.opacity(0.12), radius: 14, y: 4)
                    .padding(.top, DS.headerHeight + 10)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            } }.animation(.easeOut(duration: 0.16), value: message)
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
    @Environment(AppModel.self) var model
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
                    if model.compactConversationList {
                        HStack { ConversationScopeTitle(); Spacer(); ConversationLayoutMenu() }.padding(.horizontal, 10)
                    }
                }.padding(.horizontal, 10).padding(.bottom, 16)
            }.scrollIndicators(.hidden)
            VStack(spacing: 7) {
                Divider().opacity(0.55).padding(.bottom, 4)
                SidebarQuotaView().environment(model)
                SidebarStatisticsButton(store: model.statistics).environment(model)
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
        }.background(Color.workspaceSidebar)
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

}
struct WindowChrome: NSViewRepresentable {
    final class ChromeView: NSView {
        private weak var configured: NSWindow?
        private var observers: [NSObjectProtocol] = []
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configure()
            placeTrafficLights()
        }
        override func layout() { super.layout(); placeTrafficLights() }
        /// Centre the traffic lights in the 48 pt column header, as Kimi Code does. AppKit lays the
        /// buttons out inside a 28 pt title-bar container, so the container is made header-tall
        /// first (the approach Electron uses for `trafficLightPosition`) and the buttons centred in it.
        func placeTrafficLights() {
            guard let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton), let titlebar = close.superview, let container = titlebar.superview else { return }
            var frame = container.frame
            if abs(frame.height - DS.headerHeight) > 0.5 || abs(frame.maxY - window.frame.height) > 0.5 {
                frame.size.height = DS.headerHeight
                frame.origin.y = window.frame.height - DS.headerHeight
                container.frame = frame
            }
            let size = close.frame.size, y = (titlebar.frame.height - size.height) / 2
            for (index, type) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let button = window.standardWindowButton(type) else { continue }
                let origin = NSPoint(x: DS.trafficLightLeading + CGFloat(index) * DS.trafficLightSpacing, y: y)
                if abs(button.frame.origin.x - origin.x) > 0.5 || abs(button.frame.origin.y - origin.y) > 0.5 { button.setFrameOrigin(origin) }
            }
        }
        /// Applied once per window. The window is not movable by its background:
        /// that makes AppKit recompute drag regions for the whole SwiftUI tree on
        /// every content change, which pegs the CPU while a reply streams. Column
        /// headers opt in to dragging with `windowDragArea()` instead.
        func configure() {
            guard let window, window !== configured else { return }
            configured = window
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = false
            // AppKit puts the buttons back on resize and on leaving full screen.
            for name in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.placeTrafficLights(); self?.scheduleTrafficLights() } })
            }
            // The title bar lays its buttons out again on its own passes (title updates, key changes,
            // hover). Each reset moves a button, so watching the buttons' and container's frames puts
            // them back in the same pass, before anything is drawn.
            let close = window.standardWindowButton(.closeButton)
            let watched = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) } + [close?.superview?.superview].compactMap { $0 }
            for view in watched {
                view.postsFrameChangedNotifications = true
                observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: nil) { [weak self] _ in MainActor.assumeIsolated { self?.placeTrafficLights(); self?.scheduleTrafficLights() } })
            }
            scheduleTrafficLights()
        }
        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
        /// A button's frame cannot be changed from inside its own frame-change notification
        /// (AppKit finishes its layout pass afterwards), so the last button AppKit moves is
        /// corrected on the next run-loop turn, once per pass.
        private var trafficLightsPending = false
        func scheduleTrafficLights() {
            guard !trafficLightsPending else { return }
            trafficLightsPending = true
            DispatchQueue.main.async { [weak self] in self?.trafficLightsPending = false; self?.placeTrafficLights() }
        }
    }
    func makeNSView(context: Context) -> ChromeView { ChromeView() }
    func updateNSView(_ view: ChromeView, context: Context) {}
}
private enum ConversationListEntry: Identifiable {
    case header(id: String, title: String, detail: String, first: Bool)
    case row(AgentConversation)
    var id: String { switch self { case let .header(id, _, _, _): "header:" + id; case let .row(item): item.id } }
}
struct ConversationList: View {
    @Environment(AppModel.self) var model
    /// Inside `NavigationColumn` the title row and background belong to the column.
    var embedded = false
    /// Room above the first and under the last row for controls floating over the list.
    var topInset: CGFloat = 0
    var bottomInset: CGFloat = 0
    @FocusState private var listFocused: Bool
    private var groups: [ConversationListGroup] { model.listGroups }
    private var entries: [ConversationListEntry] {
        groups.enumerated().flatMap { index, group in [ConversationListEntry.header(id: group.id, title: group.title, detail: group.detail, first: index == 0)] + group.items.map(ConversationListEntry.row) }
    }
    private func row(_ item: AgentConversation) -> some View {
        let selected = model.selectedID == item.id
        return Button { model.select(item.id); listFocused = true } label: {
            ConversationRow(item: item, device: model.devices.first(where: { $0.id == item.deviceId }).map { model.groupName($0) } ?? model.deviceName(item.deviceId), selected: selected, unread: model.unreadIDs.contains(item.id), pinned: model.pinnedIDs.contains(item.id))
        }.buttonStyle(QuietButtonStyle(bare: selected)).id(item.id)
            .contextMenu { ConversationMenu(item: item).environment(model) }
            .disabled(model.conversationActions.contains(item.id))
            .accessibilityLabel(item.title + "，" + model.deviceName(item.deviceId))
            .accessibilityValue(model.agentName(item.provider) + (item.project.isEmpty ? "" : " · " + item.project) + (item.isRunning ? " · 进行中" : ""))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(item.title + "\n" + model.agentName(item.provider) + " · " + model.deviceName(item.deviceId) + (item.cwd.isEmpty ? "" : "\n" + item.cwd))
    }
    var body: some View {
        VStack(spacing: 0) {
            if !embedded {
                HStack(spacing: 6) {
                    ConversationScopeTitle()
                    Text(model.filtered.count.formatted()).font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary).help("已加载对话")
                    Spacer(minLength: 0)
                    ConversationLayoutMenu()
                }.padding(.leading, 16).padding(.trailing, 10).frame(height: DS.headerHeight).windowDragArea()
            }
            if model.filtered.isEmpty {
                VStack(spacing: 12) {
                    if let group = model.currentCustomGroup, model.search.isEmpty {
                        Image(systemName: "folder").font(.system(size: 32, weight: .light)).foregroundStyle(.tertiary)
                        Text(group.conversations.isEmpty ? "分组里还没有对话" : "组内对话尚未加载").font(.headline)
                        Button("选择对话") { model.groupEditor = group }
                        if !group.conversations.isEmpty && model.hasMore { Button("加载更多对话", action: model.more) }
                    } else {
                        Image(systemName: model.search.isEmpty ? "bubble.left.and.text.bubble.right" : "magnifyingglass").font(.system(size: 32, weight: .light)).foregroundStyle(.tertiary)
                        Text(model.search.isEmpty ? model.refreshing ? "正在汇集你的对话" : "这里还没有对话" : "没有匹配的对话").font(.headline)
                        Text(model.search.isEmpty ? "连接 Agent 后，各设备的对话会出现在这里。" : "试试项目名、设备名或其他关键词。").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        if model.connectedAccounts == 0 { Button("连接 Agent") { model.connectionsPresented = true }.buttonStyle(.borderedProminent) }
                    }
                }.padding(26).padding(.top, topInset).padding(.bottom, bottomInset).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            // One flat sequence with unique ids: rows that move between groups
                            // (pin, unpin, date change) are re-rendered instead of reusing stale state.
                            ForEach(entries) { entry in
                                switch entry {
                                case let .header(_, title, detail, first):
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(title).font(.system(size: 11, weight: .medium))
                                        if !detail.isEmpty { Text(detail).font(.caption2).lineLimit(1).truncationMode(.middle).help(detail) }
                                    }.foregroundStyle(DS.textFaint).padding(.horizontal, 11).padding(.top, first ? 6 : 18).padding(.bottom, 4)
                                case let .row(item):
                                    row(item)
                                }
                            }
                            if model.hasMore { Button(action: model.more) { Text("加载更多对话").font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(14) }.buttonStyle(QuietButtonStyle()) }
                        }.padding(.horizontal, 8).padding(.top, topInset).padding(.bottom, 16 + bottomInset)
                            // Refreshes, pins and status changes land without animation: an animated
                            // transaction arriving from elsewhere would otherwise animate the layout
                            // of every loaded row. Row-level `.animation(_:value:)` still applies.
                            .transaction { $0.animation = nil }
                    }.scrollIndicators(.automatic).focusable().focused($listFocused).focusEffectDisabled()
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
        }.navigationTitle("").background { if !embedded { Color.workspaceSidebar } }
            .onExitCommand { model.search = "" }
    }
}
/// A two-line row with room to breathe: the title and time, then the Agent mark and project
/// with the status (running, needs you, unread) on the right. About 50 pt tall.
/// The host lives in the tooltip, not the row.
struct ConversationRow: View {
    @Environment(AppModel.self) var model
    let item: AgentConversation
    let device: String
    var selected = false
    var unread = false
    var pinned = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(item.title.isEmpty ? "新对话" : item.title).font(.system(size: 13.5, weight: unread ? .semibold : .medium))
                    .foregroundStyle(Color.primary.opacity(unread || selected ? 0.92 : 0.82)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(ChatFormatting.relativeTime(item.date)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(DS.textFaint).fixedSize()
            }
            HStack(spacing: 5) {
                AgentMark(provider: item.provider, size: 13).opacity(0.9)
                Text(item.project.isEmpty ? "未指定工作区" : item.project).font(.system(size: 12)).foregroundStyle(DS.textFaint).lineLimit(1).truncationMode(.middle)
                if pinned { Image(systemName: "pin.fill").font(.system(size: 8)).foregroundStyle(DS.textFaint).help("已置顶") }
                Spacer(minLength: 4)
                status
            }
        }.padding(.vertical, 9).padding(.horizontal, 11).frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.agentAccent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
    /// Fixed 12 pt box: a spinner, a dot or nothing never changes the row height.
    private var status: some View { statusMark.frame(width: 12, height: 12) }
    @ViewBuilder private var statusMark: some View {
        if item.needsAttention { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).font(.system(size: 11.5)).help("需要处理") }
        // Spins on the window server (Core Animation), so many running rows cost no SwiftUI redraws.
        else if item.isRunning { RunningRing(size: 11).help("进行中") }
        else if unread { Circle().fill(Color.agentAccent).frame(width: 7, height: 7).help("未读回复") }
    }
}

/// Kimi Code's list marker for a running conversation: a spinning accent arc.
struct RunningRing: View {
    var size: CGFloat = 12
    var body: some View { SpinningRing(size: size, lineWidth: 1.6).frame(width: size, height: size).accessibilityLabel("进行中") }
}

