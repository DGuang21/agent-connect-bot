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
// not added again to every SwiftUI HSplitView column.
struct NativeColumns: NSViewControllerRepresentable {
    let layout: String
    let panes: [NativePane]
    final class Controller: NSSplitViewController {
        var layoutID = ""
        var paneIDs: [String] = []
        var hosts: [NSHostingView<AnyView>] = []
        var contentKeys: [String] = []
        override func loadView() {
            super.loadView()
            splitView.isVertical = true
            splitView.dividerStyle = .thin
        }
        func update(layout: String, panes: [NativePane]) {
            _ = view
            if paneIDs != panes.map(\.id) || layoutID != layout {
                for item in splitViewItems { removeSplitViewItem(item) }
                hosts.removeAll(); paneIDs = panes.map(\.id); contentKeys = panes.map(\.contentKey); layoutID = layout
                splitView.autosaveName = "AgentConnect.Columns." + layout
                let width = max(splitView.bounds.width, 1280)
                for (index, pane) in panes.enumerated() {
                    let host = NSHostingView(rootView: AnyView(pane.content.tint(.agentAccent)))
                    host.safeAreaRegions = []
                    host.sizingOptions = []
                    host.setFrameSize(NSSize(width: pane.ideal, height: max(splitView.bounds.height, 650)))
                    let child = NSViewController(); child.view = host
                    let item = NSSplitViewItem(viewController: child)
                    item.minimumThickness = pane.minimum
                    if pane.maximum < .greatestFiniteMagnitude { item.maximumThickness = pane.maximum }
                    item.canCollapse = false
                    item.holdingPriority = NSLayoutConstraint.Priority(index == panes.count - 1 ? 200 : 260)
                    if index < panes.count - 1 { item.preferredThicknessFraction = pane.ideal / width }
                    hosts.append(host); addSplitViewItem(item)
                }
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
