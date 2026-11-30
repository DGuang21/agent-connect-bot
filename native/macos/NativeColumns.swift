import AppKit
import SwiftUI

struct NativePane {
    let id: String
    let minimum: CGFloat
    let ideal: CGFloat
    var maximum: CGFloat = .greatestFiniteMagnitude
    let content: AnyView
    let contentKey: String
    init(_ id: String, minimum: CGFloat, ideal: CGFloat, maximum: CGFloat = .greatestFiniteMagnitude, contentKey: String = "", content: AnyView) {
        self.id = id; self.minimum = minimum; self.ideal = ideal; self.maximum = maximum; self.content = content; self.contentKey = contentKey
    }
}

// Own the pane hosting views so titlebar space is reserved only by the sidebar,
// not added again to every SwiftUI HSplitView column. One controller serves
// every layout, so switching layouts never flashes an empty window.
struct NativeColumns: NSViewControllerRepresentable {
    let layout: String
    let panes: [NativePane]
    final class Controller: NSSplitViewController {
        var layoutID = ""
        var paneIDs: [String] = []
        var hosts: [NSHostingView<AnyView>] = []
        var contentKeys: [String] = []
        /// Hosting views survive layout changes, keyed by pane id, so opening or
        /// closing a preview swaps columns without rebuilding (and blanking) the
        /// chat, list and sidebar that stay on screen.
        private var retained: [String: (host: NSHostingView<AnyView>, item: NSSplitViewItem)] = [:]
        override func loadView() {
            super.loadView()
            splitView.isVertical = true
            splitView.dividerStyle = .thin
            splitView.wantsLayer = true
            splitView.layer?.backgroundColor = NSColor(Color.workspaceCanvas).cgColor
        }
        private var appearanceName: NSAppearance.Name?
        override func viewDidLayout() {
            super.viewDidLayout()
            // Re-resolve the dynamic canvas colour only when the appearance changes.
            let name = splitView.effectiveAppearance.name
            guard name != appearanceName else { return }
            appearanceName = name
            splitView.effectiveAppearance.performAsCurrentDrawingAppearance { splitView.layer?.backgroundColor = NSColor(Color.workspaceCanvas).cgColor }
        }
        func update(layout: String, panes: [NativePane]) {
            _ = view
            if paneIDs != panes.map(\.id) || layoutID != layout {
                let width = max(splitView.bounds.width, 1280), height = max(splitView.bounds.height, 650)
                var items: [NSSplitViewItem] = [], nextHosts: [NSHostingView<AnyView>] = []
                for (index, pane) in panes.enumerated() {
                    let entry: (host: NSHostingView<AnyView>, item: NSSplitViewItem)
                    if let kept = retained[pane.id] {
                        kept.host.rootView = AnyView(pane.content.tint(.agentAccent)); entry = kept
                    } else {
                        let host = NSHostingView(rootView: AnyView(pane.content.tint(.agentAccent)))
                        host.safeAreaRegions = []
                        host.sizingOptions = []
                        host.setFrameSize(NSSize(width: pane.ideal, height: height))
                        let child = NSViewController(); child.view = host
                        entry = (host, NSSplitViewItem(viewController: child)); retained[pane.id] = entry
                    }
                    entry.item.minimumThickness = pane.minimum
                    entry.item.maximumThickness = pane.maximum < .greatestFiniteMagnitude ? pane.maximum : NSSplitViewItem.unspecifiedDimension
                    entry.item.canCollapse = false
                    entry.item.holdingPriority = NSLayoutConstraint.Priority(index == panes.count - 1 ? 200 : 260)
                    entry.item.preferredThicknessFraction = index < panes.count - 1 ? pane.ideal / width : NSSplitViewItem.unspecifiedDimension
                    items.append(entry.item); nextHosts.append(entry.host)
                }
                // Swap the items in one pass; panes that stay keep their view and state.
                for item in splitViewItems where !items.contains(where: { $0 === item }) { removeSplitViewItem(item) }
                for (index, item) in items.enumerated() {
                    if let current = splitViewItems.firstIndex(where: { $0 === item }) {
                        if current != index { removeSplitViewItem(item); insertSplitViewItem(item, at: min(index, splitViewItems.count)) }
                    } else { insertSplitViewItem(item, at: min(index, splitViewItems.count)) }
                }
                // Navigation panes stay alive while a preview or statistics covers them, so
                // returning shows them immediately; heavier content panes are released.
                let live = Set(panes.map(\.id)).union(["sidebar", "list", "navigation", "chat"]); retained = retained.filter { live.contains($0.key) }
                hosts = nextHosts; paneIDs = panes.map(\.id); contentKeys = panes.map(\.contentKey); layoutID = layout
                splitView.autosaveName = "AgentConnect.Columns." + layout
            } else {
                // Each root already observes its model. Replacing all roots on
                // every streamed token invalidates unrelated lists and panels.
                for (index, pane) in panes.enumerated() where contentKeys[index] != pane.contentKey {
                    hosts[index].rootView = AnyView(pane.content.tint(.agentAccent)); contentKeys[index] = pane.contentKey
                }
            }
        }
    }
    func makeNSViewController(context: Context) -> Controller { let controller = Controller(); controller.update(layout: layout, panes: panes); return controller }
    func updateNSViewController(_ controller: Controller, context: Context) { controller.update(layout: layout, panes: panes) }
}
