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

/// A split view whose dividers stay draggable but are not drawn.
final class HairlessSplitView: NSSplitView {
    override var dividerColor: NSColor { .clear }
    override func drawDivider(in rect: NSRect) {}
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
            // With the floating glass sidebar the gap between panes is the separation;
            // the split view keeps its draggable dividers but draws no line.
            if Color.liquidGlass { splitView = HairlessSplitView() }
            super.loadView()
            splitView.isVertical = true
            splitView.dividerStyle = .thin
            splitView.wantsLayer = true
            splitView.layer?.backgroundColor = Color.liquidGlass ? NSColor.clear.cgColor : NSColor(Color.workspaceCanvas).cgColor
        }
        private var appearanceName: NSAppearance.Name?
        override func viewDidLayout() {
            super.viewDidLayout()
            // Re-resolve the dynamic canvas colour only when the appearance changes.
            let name = splitView.effectiveAppearance.name
            guard name != appearanceName else { return }
            appearanceName = name
            splitView.effectiveAppearance.performAsCurrentDrawingAppearance { splitView.layer?.backgroundColor = Color.liquidGlass ? NSColor.clear.cgColor : NSColor(Color.workspaceCanvas).cgColor }
        }
        /// Items sliding shut; they leave the split view when the animation ends.
        private var collapsing: Set<ObjectIdentifier> = []
        /// The one pane added or removed when everything else stays in order.
        private func singleChange(to next: [String]) -> (id: String, inserted: Bool)? {
            guard !paneIDs.isEmpty, abs(next.count - paneIDs.count) == 1 else { return nil }
            let (long, short, inserted) = next.count > paneIDs.count ? (next, paneIDs, true) : (paneIDs, next, false)
            guard let extra = long.first(where: { !short.contains($0) }), long.filter({ $0 != extra }) == short, extra != long.last else { return nil }
            return (extra, inserted)
        }
        /// Dual-column mode hides the list by trading the rail-and-list pane for
        /// the bare rail. Both hosts are retained, so the new layout is drawn in
        /// the same transaction and a crossfade never passes through a blank frame.
        private func swapsNavigation(to next: [String]) -> Bool {
            guard next.count == paneIDs.count else { return false }
            let differing = zip(paneIDs, next).filter { $0 != $1 }
            return differing.count == 1 && Set([differing[0].0, differing[0].1]) == ["navigation", "sidebar"]
        }
        func update(layout: String, panes: [NativePane]) {
            _ = view
            if paneIDs != panes.map(\.id) || layoutID != layout {
                let animated = view.window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                let change = animated ? singleChange(to: panes.map(\.id)) : nil
                if animated && swapsNavigation(to: panes.map(\.id)) {
                    let fade = CATransition(); fade.type = .fade; fade.duration = 0.2; fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    splitView.layer?.add(fade, forKey: "navigation")
                }
                let width = max(splitView.bounds.width, 1280), height = max(splitView.bounds.height, 650)
                var items: [NSSplitViewItem] = [], nextHosts: [NSHostingView<AnyView>] = []
                for (index, pane) in panes.enumerated() {
                    let entry: (host: NSHostingView<AnyView>, item: NSSplitViewItem)
                    if let kept = retained[pane.id] {
                        kept.host.rootView = AnyView(pane.content.tint(.agentAccent)); entry = kept
                    } else {
                        let host = NSHostingView(rootView: AnyView(pane.content.tint(.agentAccent)))
                        host.safeAreaRegions = []
                        // Floating panels cast soft shadows past their pane; clipping cut them into seams.
                        host.clipsToBounds = false
                        host.sizingOptions = []
                        host.setFrameSize(NSSize(width: pane.ideal, height: height))
                        let child = NSViewController(); child.view = host
                        entry = (host, NSSplitViewItem(viewController: child)); retained[pane.id] = entry
                    }
                    entry.item.minimumThickness = pane.minimum
                    entry.item.maximumThickness = pane.maximum < .greatestFiniteMagnitude ? pane.maximum : NSSplitViewItem.unspecifiedDimension
                    entry.item.canCollapse = change?.id == pane.id
                    entry.item.holdingPriority = NSLayoutConstraint.Priority(index == panes.count - 1 ? 200 : 260)
                    entry.item.preferredThicknessFraction = index < panes.count - 1 ? pane.ideal / width : NSSplitViewItem.unspecifiedDimension
                    items.append(entry.item); nextHosts.append(entry.host)
                }
                // A column that only opens or closes slides; everything else swaps
                // in one pass, and panes that stay keep their view and state.
                if let change, !change.inserted, let leaving = retained[change.id]?.item, splitViewItems.contains(where: { $0 === leaving }) {
                    leaving.canCollapse = true; collapsing.insert(ObjectIdentifier(leaving))
                    NSAnimationContext.runAnimationGroup({ context in
                        context.duration = 0.22; context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut); context.allowsImplicitAnimation = true
                        leaving.animator().isCollapsed = true
                    }, completionHandler: { [weak self] in
                        guard let self else { return }
                        self.collapsing.remove(ObjectIdentifier(leaving))
                        if !self.paneIDs.contains(change.id) { self.removeSplitViewItem(leaving); leaving.isCollapsed = false; leaving.canCollapse = false }
                    })
                }
                for item in splitViewItems where !items.contains(where: { $0 === item }) && !collapsing.contains(ObjectIdentifier(item)) { removeSplitViewItem(item) }
                // A column still sliding shut keeps its slot until its animation
                // ends, so target positions count only the panes in `items`.
                func slot(_ index: Int) -> Int {
                    guard index > 0 else { return 0 }
                    let previous = items[index - 1]
                    return (splitViewItems.firstIndex { $0 === previous } ?? splitViewItems.count - 1) + 1
                }
                for (index, item) in items.enumerated() {
                    let placed = splitViewItems.filter { candidate in items.contains { $0 === candidate } }
                    if let current = placed.firstIndex(where: { $0 === item }) {
                        if current != index { removeSplitViewItem(item); insertSplitViewItem(item, at: min(slot(index), splitViewItems.count)) }
                    } else {
                        let opening = change?.inserted == true && change?.id == panes[index].id
                        if opening { item.canCollapse = true; item.isCollapsed = true }
                        insertSplitViewItem(item, at: min(slot(index), splitViewItems.count))
                        if opening {
                            NSAnimationContext.runAnimationGroup({ context in
                                context.duration = 0.22; context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut); context.allowsImplicitAnimation = true
                                item.animator().isCollapsed = false
                            }, completionHandler: { item.canCollapse = false })
                        }
                    }
                    if collapsing.contains(ObjectIdentifier(item)) {
                        // Reopened while still sliding shut: reverse in place.
                        collapsing.remove(ObjectIdentifier(item))
                        NSAnimationContext.runAnimationGroup({ context in context.duration = 0.18; context.allowsImplicitAnimation = true; item.animator().isCollapsed = false }, completionHandler: { item.canCollapse = false })
                    }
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
