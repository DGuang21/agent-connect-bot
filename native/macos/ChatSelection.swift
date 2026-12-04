import SwiftUI
import AppKit

/// Text selected in the transcript, offered as a floating 引用 / 复制 capsule and a
/// 引用所选内容 context-menu item. SwiftUI's selectable `Text` exposes no selection API;
/// on macOS it is backed by `AppKitTextInteractionView`, which becomes first responder
/// and reports its selection through `accessibilitySelectedText()`. Code blocks use a
/// read-only `NSTextView`.
@MainActor @Observable final class TranscriptSelection {
    /// Measured size of the bar; it depends on which buttons the conversation offers.
    @ObservationIgnored var capsuleSize = CGSize(width: 300, height: 36)
    /// Where the capsule sits, in the transcript's top-left coordinates; nil while hidden.
    private(set) var capsule: CGRect?
    private(set) var hasText = false
    @ObservationIgnored private(set) var text = ""
    @ObservationIgnored var onSide: (String) -> Void = { _ in }
    @ObservationIgnored var activity: (Bool) -> Void = { _ in }
    @ObservationIgnored var onQuote: (String) -> Void = { _ in }

    func update(_ value: String?) {
        text = value ?? ""
        if hasText != !text.isEmpty { hasText = !text.isEmpty; activity(hasText) }
    }
    func show(at point: CGPoint, in size: CGSize, selection: CGRect? = nil) {
        let w = capsuleSize.width, h = capsuleSize.height
        let anchor = selection.map { $0.midX } ?? point.x
        let x = min(max(12, anchor - w / 2), max(12, size.width - w - 12))
        let above = (selection?.minY ?? point.y) - h - 6
        let below = (selection?.maxY ?? point.y) + 8
        let y = above >= 6 ? above : min(below, max(6, size.height - h - 6))
        let frame = CGRect(x: x, y: y, width: w, height: h)
        if capsule != frame { capsule = frame }
    }
    func hide() { if capsule != nil { capsule = nil } }
    func reset() { hide(); update(nil) }
    func quote() { guard !text.isEmpty else { return }; onQuote(text); reset() }
    func side() { guard !text.isEmpty else { return }; onSide(text); reset() }
    /// Hands the selection to the ask-another-Agent sheet.
    @ObservationIgnored var onAsk: (String) -> Void = { _ in }
    func ask() { guard !text.isEmpty else { return }; onAsk(text); reset() }
    func copy() { guard !text.isEmpty else { return }; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); reset() }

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
    func transcriptSelection(conversation: String, activity: @escaping (Bool) -> Void) -> some View {
        modifier(TranscriptSelectionModifier(conversation: conversation, activity: activity))
    }
}

private struct TranscriptSelectionModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    let conversation: String
    let activity: (Bool) -> Void
    @State private var store = TranscriptSelection()
    func body(content: Content) -> some View {
        content
            .environment(\.transcriptSelection, store)
            .background(TranscriptSelectionMonitor(store: store))
            .overlay(alignment: .topLeading) { TranscriptSelectionCapsule(store: store) }
            .onChange(of: conversation, initial: true) { _, key in
                store.reset()
                store.activity = activity
                store.onQuote = { if model.selectedID == key { model.addExcerpt($0) } }
                store.onSide = { if model.selectedID == key { model.openSideChat($0) } }
                store.onAsk = { text in
                    guard model.selectedID == key, let conversation = model.selected else { return }
                    model.beginHandoff(.side, conversation, excerpt: text)
                }
            }
            .onDisappear { store.reset() }
    }
}

/// The selection bar above the selected text: a glass capsule sized to its buttons, each an
/// icon with a short label. It springs in from the selection and fades out.
private struct TranscriptSelectionCapsule: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var store: TranscriptSelection
    var body: some View {
        ZStack(alignment: .topLeading) {
            if let frame = store.capsule {
                // Kimi Code's selection menu: a raised white surface with the menu shadow, text buttons.
                HStack(spacing: 0) {
                    button("引用", symbol: "text.quote", help: "引用到输入框", action: store.quote)
                    button("追问", symbol: "bubble.left.and.text.bubble.right", help: "在侧边追问所选文字", action: store.side)
                    if model.selected.map({ $0.provider != "assistant" }) == true {
                        button("问其他 Agent", symbol: "arrow.triangle.branch", help: "把所选文字交给另一个 Agent", action: store.ask)
                    }
                    Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 0.5, height: 14).padding(.horizontal, 2)
                    button(nil, symbol: "doc.on.doc", help: "复制所选内容", action: store.copy)
                }
                .padding(3).fixedSize()
                .background(DS.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.04), radius: 9, y: 6).shadow(color: .black.opacity(0.06), radius: 4.5, y: 3).shadow(color: .black.opacity(0.05), radius: 0.5, y: 1)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { store.capsuleSize = $0 }
                .offset(x: frame.minX, y: frame.minY)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92, anchor: .bottom)).combined(with: .offset(y: 4)))
            }
        }.animation(reduceMotion ? nil : .spring(duration: 0.22, bounce: 0.25), value: store.capsule)
    }
    private func button(_ title: String?, symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11.5)).foregroundStyle(DS.textMuted)
                if let title { Text(title).font(.system(size: 12.5)) }
            }.foregroundStyle(Color.primary.opacity(0.88)).padding(.horizontal, title == nil ? 8 : 9).frame(height: 26).contentShape(Rectangle())
        }.buttonStyle(QuietButtonStyle()).help(help).accessibilityLabel(help)
    }
}

/// Hover and press fill for buttons inside a capsule.
struct CapsuleHoverStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { HoverFill(configuration: configuration) }
    private struct HoverFill: View {
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label.background(Color.primary.opacity(configuration.isPressed ? 0.12 : hovering ? 0.07 : 0), in: Capsule()).onHover { hovering = $0 }
        }
    }
}

/// 引用所选内容, shown in a message's context menu while the transcript has a selection.
struct TranscriptSelectionMenuItem: View {
    @Environment(\.transcriptSelection) private var store
    var body: some View { if let store { Item(store: store) } }
    private struct Item: View {
        @Environment(AppModel.self) private var model
        var store: TranscriptSelection
        var body: some View {
            if store.hasText {
                Button("引用所选内容") { store.quote() }; Button("在侧边追问所选内容") { store.side() }
                if model.selected.map({ $0.provider != "assistant" }) == true { Button("问其他 Agent…") { store.ask() } }
            }
        }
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
        /// The transcript changed width (a side panel or the inspector opened or closed) and its text
        /// reflowed: move the bar to where the selection is now, or hide it if the selection is gone.
        private var reflow: DispatchWorkItem?
        override func setFrameSize(_ newSize: NSSize) {
            let changed = newSize != frame.size
            super.setFrameSize(newSize)
            // Width changes arrive frame by frame while a panel slides; wait until they stop.
            guard changed, store?.capsule != nil || reflow != nil else { return }
            store?.hide(); reflow?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.reflow = nil
                guard let store = self.store, store.hasText, let window = self.window,
                      let rect = self.selectionRect(in: window) else { return }
                store.show(at: CGPoint(x: rect.midX, y: rect.minY), in: self.bounds.size, selection: rect)
            }
            reflow = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
        /// The selection's frame in this view, when the window's first responder has one inside it.
        private func selectionRect(in window: NSWindow) -> CGRect? {
            guard let view = window.firstResponder as? NSView else { return nil }
            let range = view.accessibilitySelectedTextRange()
            guard range.location != NSNotFound, range.length > 0 else { return nil }
            let screen = view.accessibilityFrame(for: range)
            guard !screen.isEmpty, !screen.isInfinite else { return nil }
            let rect = convert(window.convertFromScreen(screen), from: nil).intersection(bounds)
            return rect.isNull || rect.isEmpty ? nil : rect
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .scrollWheel, .keyDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) }
                return event
            }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

        private func reveal(_ store: TranscriptSelection, in window: NSWindow, at point: CGPoint) {
            store.show(at: point, in: bounds.size, selection: selectionRect(in: window))
        }
        private func handle(_ event: NSEvent) {
            guard let store, let window, event.window === window else { return }
            let point = convert(event.locationInWindow, from: nil)
            let onCapsule = store.capsule?.contains(point) == true
            switch event.type {
            case .leftMouseDown:
                downPoint = event.locationInWindow
                if !onCapsule { store.reset() }
            case .leftMouseDragged:
                if let downPoint, bounds.contains(convert(downPoint, from: nil)) { store.activity(true) }
            case .leftMouseUp:
                guard !onCapsule else { downPoint = nil; return }
                let points = [event.locationInWindow] + (downPoint.map { [$0] } ?? [])
                downPoint = nil
                // Read after the text view has handled the mouse-up (word and line clicks finish then).
                DispatchQueue.main.async { [weak self] in
                    guard let self, let store = self.store, let window = self.window else { return }
                    let text = TranscriptSelection.selectedText(in: window, within: self.convert(self.bounds, to: nil), at: points)
                    store.update(text)
                    store.activity(text != nil)
                    if text != nil, self.bounds.contains(point) { self.reveal(store, in: window, at: point) } else { store.hide() }
                }
            case .rightMouseDown:
                // Selected text shows AppKit's own text menu, so the capsule offers 引用 beside it.
                let text = TranscriptSelection.selectedText(in: window, within: convert(bounds, to: nil), at: [event.locationInWindow])
                store.update(text)
                if text != nil, bounds.contains(point) { reveal(store, in: window, at: point) } else { store.hide() }
            case .scrollWheel:
                if bounds.contains(point) { store.reset() }
            case .keyDown:
                if event.modifierFlags.contains(.shift) || (event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "a") {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, let window = self.window, let view = window.firstResponder as? NSView,
                              let store = self.store else { return }
                        let rect = self.convert(self.bounds, to: nil)
                        let frame = view.convert(view.visibleRect, to: nil).intersection(rect)
                        guard !frame.isEmpty, !frame.isNull else { return }
                        let anchor = CGPoint(x: frame.midX, y: frame.midY)
                        if let value = TranscriptSelection.selectedText(in: window, within: rect, at: [anchor]) {
                            store.update(value); self.reveal(store, in: window, at: self.convert(anchor, from: nil))
                        } else { store.reset() }
                    }
                } else if !(event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "c") { store.reset() }
            default: break
            }
        }
    }
}
