import SwiftUI
import AppKit

// Follow user scrolling, not a lazy row's lifetime. A lazy bottom marker can
// repeatedly appear/disappear during layout and create a SwiftUI update loop.
struct ChatScrollSensor: NSViewRepresentable {
    var onScroll: (Bool) -> Void
    final class Sensor: NSView {
        var changed: (Bool) -> Void = { _ in }
        private weak var observed: NSScrollView?
        private var tokens: [NSObjectProtocol] = []
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); scheduleAttach() }
        override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); scheduleAttach() }
        private func scheduleAttach() { DispatchQueue.main.async { [weak self] in self?.attach() } }
        private func attach() {
            let scroll = enclosingScrollView
            guard scroll !== observed else { return }
            tokens.forEach(NotificationCenter.default.removeObserver); tokens.removeAll(); observed = scroll
            guard let scroll else { return }
            for name in [NSScrollView.didLiveScrollNotification, NSScrollView.didEndLiveScrollNotification] {
                tokens.append(NotificationCenter.default.addObserver(forName: name, object: scroll, queue: .main) { [weak self, weak scroll] _ in
                    guard let self, let scroll, let document = scroll.documentView else { return }
                    let visible = scroll.documentVisibleRect
                    let remaining = document.isFlipped ? document.bounds.maxY - visible.maxY : visible.minY - document.bounds.minY
                    self.changed(remaining < 100)
                })
            }
        }
        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }
    func makeNSView(context: Context) -> Sensor { let view = Sensor(); view.changed = onScroll; return view }
    func updateNSView(_ view: Sensor, context: Context) { view.changed = onScroll }
}

extension View {
    /// Opens a transcript at its newest message without pinning later layout to the bottom.
    @ViewBuilder func initialBottomAnchor() -> some View {
        if #available(macOS 15.0, *) { defaultScrollAnchor(.bottom, for: .initialOffset) } else { self }
    }
}
