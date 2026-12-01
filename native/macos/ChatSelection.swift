import SwiftUI
import AppKit

/// Text selected in the transcript, offered as a floating 引用 / 复制 capsule and a
/// 引用所选内容 context-menu item. SwiftUI's selectable `Text` exposes no selection API;
/// on macOS it is backed by `AppKitTextInteractionView`, which becomes first responder
/// and reports its selection through `accessibilitySelectedText()`. Code blocks use a
/// read-only `NSTextView`.
@MainActor final class TranscriptSelection: ObservableObject {
    static let capsuleSize = CGSize(width: 138, height: 30)
    /// Where the capsule sits, in the transcript's top-left coordinates; nil while hidden.
    @Published private(set) var capsule: CGRect?
    @Published private(set) var hasText = false
    private(set) var text = ""
    var onQuote: (String) -> Void = { _ in }

    func update(_ value: String?) {
        text = value ?? ""
        if hasText != !text.isEmpty { hasText = !text.isEmpty }
    }
    func show(at point: CGPoint, in size: CGSize) {
        let w = Self.capsuleSize.width, h = Self.capsuleSize.height
        let x = min(max(8, point.x - w / 2), max(8, size.width - w - 8))
        let y = point.y - h - 12 >= 8 ? point.y - h - 12 : min(point.y + 16, max(8, size.height - h - 8))
        let frame = CGRect(x: x, y: y, width: w, height: h)
        if capsule != frame { capsule = frame }
    }
    func hide() { if capsule != nil { capsule = nil } }
    func quote() { guard !text.isEmpty else { return }; onQuote(text); hide() }
    func copy() { guard !text.isEmpty else { return }; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); hide() }

    /// The current selection when the window's first responder is selectable, read-only text inside `rect`
    /// and under `point` (window coordinates), so a click elsewhere does not resurface an old selection.
    static func selectedText(in window: NSWindow, within rect: CGRect, at points: [CGPoint]) -> String? {
        guard let view = window.firstResponder as? NSView, view.window === window else { return nil }
        let frame = view.convert(view.visibleRect, to: nil)
        guard rect.intersects(frame), points.contains(where: frame.insetBy(dx: -4, dy: -4).contains) else { return nil }
        let value: String
        if let textView = view as? NSTextView {
            guard !textView.isEditable else { return nil }
            let range = textView.selectedRange()
            guard range.length > 0, NSMaxRange(range) <= (textView.string as NSString).length else { return nil }
            value = (textView.string as NSString).substring(with: range)
        } else { value = view.accessibilitySelectedText() ?? "" }
        return value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
    }
}

private struct TranscriptSelectionKey: EnvironmentKey { static let defaultValue: TranscriptSelection? = nil }
extension EnvironmentValues {
    var transcriptSelection: TranscriptSelection? {
        get { self[TranscriptSelectionKey.self] }
        set { self[TranscriptSelectionKey.self] = newValue }
    }
}

extension View {
    /// Apply to the transcript scroll view: watches mouse-ups for a text selection and shows the quote capsule.
    func transcriptSelection(quote: @escaping (String) -> Void) -> some View { modifier(TranscriptSelectionModifier(quote: quote)) }
}

private struct TranscriptSelectionModifier: ViewModifier {
    let quote: (String) -> Void
    @StateObject private var store = TranscriptSelection()
    func body(content: Content) -> some View {
        content
            .environment(\.transcriptSelection, store)
            .background(TranscriptSelectionMonitor(store: store))
            .overlay(alignment: .topLeading) { TranscriptSelectionCapsule(store: store) }
            .onAppear { store.onQuote = quote }
    }
}

/// 引用 · 复制 above the mouse-up point. Observes only the selection store.
private struct TranscriptSelectionCapsule: View {
    @ObservedObject var store: TranscriptSelection
    var body: some View {
        if let frame = store.capsule {
            HStack(spacing: 0) {
                button("引用", symbol: "quote.bubble", action: store.quote)
                Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 0.5, height: 14)
                button("复制", symbol: "doc.on.doc", action: store.copy)
            }
            .frame(width: frame.width, height: frame.height)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
            .offset(x: frame.minX, y: frame.minY)
            .transition(.opacity)
        }
    }
    private func button(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) { Image(systemName: symbol).font(.system(size: 11)); Text(title).font(.system(size: 12, weight: .medium)) }
                .foregroundStyle(Color.primary.opacity(0.85)).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).help(title == "引用" ? "把所选内容作为引用插入输入框" : "复制所选内容").accessibilityLabel(title + "所选内容")
    }
}

/// 引用所选内容, shown in a message's context menu while the transcript has a selection.
struct TranscriptSelectionMenuItem: View {
    @Environment(\.transcriptSelection) private var store
    var body: some View { if let store { Item(store: store) } }
    private struct Item: View {
        @ObservedObject var store: TranscriptSelection
        var body: some View { if store.hasText { Button("引用所选内容") { store.quote() } } }
    }
}

/// A background view the size of the transcript. Its local event monitor only reacts to
/// events in its own window and does no work between events, so an idle chat stays idle.
private struct TranscriptSelectionMonitor: NSViewRepresentable {
    let store: TranscriptSelection
    func makeNSView(context: Context) -> Monitor { let view = Monitor(); view.store = store; return view }
    func updateNSView(_ view: Monitor, context: Context) { view.store = store }
    static func dismantleNSView(_ view: Monitor, coordinator: ()) { view.stop() }

    final class Monitor: NSView {
        weak var store: TranscriptSelection?
        private var monitor: Any?
        private var downPoint: CGPoint?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .scrollWheel, .keyDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) }
                return event
            }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

        private func handle(_ event: NSEvent) {
            guard let store, let window, event.window === window else { return }
            let point = convert(event.locationInWindow, from: nil)
            let onCapsule = store.capsule?.contains(point) == true
            switch event.type {
            case .leftMouseDown:
                downPoint = event.locationInWindow
                if !onCapsule { store.hide() }
            case .leftMouseUp:
                guard !onCapsule else { return }
                let points = [event.locationInWindow] + (downPoint.map { [$0] } ?? [])
                downPoint = nil
                // Read after the text view has handled the mouse-up (word and line clicks finish then).
                DispatchQueue.main.async { [weak self] in
                    guard let self, let store = self.store, let window = self.window else { return }
                    let text = TranscriptSelection.selectedText(in: window, within: self.convert(self.bounds, to: nil), at: points)
                    store.update(text)
                    if text != nil, self.bounds.contains(point) { store.show(at: point, in: self.bounds.size) } else { store.hide() }
                }
            case .rightMouseDown:
                // Selected text shows AppKit's own text menu, so the capsule offers 引用 beside it.
                let text = TranscriptSelection.selectedText(in: window, within: convert(bounds, to: nil), at: [event.locationInWindow])
                store.update(text)
                if text != nil, bounds.contains(point) { store.show(at: point, in: bounds.size) } else { store.hide() }
            case .scrollWheel:
                if bounds.contains(point) { store.hide() }
            case .keyDown:
                if !(event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "c") { store.hide() }
            default: break
            }
        }
    }
}
