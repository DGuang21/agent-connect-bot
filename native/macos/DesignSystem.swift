import SwiftUI
import AppKit

/// Shared spacing, radius, type and surface tokens for the desktop UI.
enum DS {
    enum Space { static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24 }
    enum Radius { static let s: CGFloat = 6, m: CGFloat = 10, l: CGFloat = 14 }
    enum Font {
        static let caption = SwiftUI.Font.system(size: 11)
        static let captionStrong = SwiftUI.Font.system(size: 11, weight: .medium)
        static let body = SwiftUI.Font.system(size: 13)
        static let title = SwiftUI.Font.system(size: 14, weight: .semibold)
        static let mono = SwiftUI.Font.system(size: 11.5, design: .monospaced)
        static let reading = SwiftUI.Font.system(size: 14)
    }
    /// One size for every navigation control so brand marks and SF Symbols share a grid.
    /// Brand marks are trimmed to their visible pixels, so `mark` is their real
    /// optical size; symbols use medium weight so line icons carry similar weight.
    enum Rail { static let width: CGFloat = 56, button: CGFloat = 36, symbol: CGFloat = 16, mark: CGFloat = 18 }
    /// Height shared by every column header so titles and dividers line up across panes.
    static let headerHeight: CGFloat = 48
    /// Traffic lights sit centred in the header: first button at 18 pt, 20 pt apart.
    static let trafficLightLeading: CGFloat = 18
    static let trafficLightSpacing: CGFloat = 20
    /// Leading inset for headers that sit under the traffic-light buttons (last button ends at 72 pt).
    static let trafficLightInset: CGFloat = 86
    static let readingWidth: CGFloat = 760
    /// Opaque panel surfaces (popovers and inspectors must not show content through).
    static let panel = Color.adaptive(0xFFFFFF, 0x1C1C1E)
    static let panelHeader = Color.adaptive(0xFFFFFF, 0x1C1C1E)
    /// Hairlines and fills use the text colour at low opacity, so they read the same on every surface.
    static let hairline = Color.primary.opacity(0.08)
    static let strongLine = Color.primary.opacity(0.13)
    static let selection = Color.agentAccent.opacity(0.12)
    static let rowSelection = Color.primary.opacity(0.06)
    static let rowHover = Color.primary.opacity(0.035)
    static let userBubble = Color.adaptive(0xF5F5F5, 0x262626)
    static let codeSurface = Color.adaptive(0xFFFFFF, 0x18181A)
    static let codeHeader = Color.adaptive(0xFAFAFA, 0x1F1F21)
    static let inlineCode = Color.primary.opacity(0.05)
    static let composer = Color.adaptive(0xFFFFFF, 0x1F1F21)
    static let textMuted = Color.primary.opacity(0.6)
    static let textFaint = Color.primary.opacity(0.45)
}

/// Segmented tab bar used by the conversation inspector.
struct InspectorTabs<Tab: Hashable & Identifiable>: View {
    let tabs: [Tab]
    @Binding var selection: Tab
    let title: (Tab) -> String
    let symbol: (Tab) -> String
    let badge: (Tab) -> Int
    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs) { tab in
                Button { selection = tab } label: {
                    HStack(spacing: 5) {
                        Text(title(tab)).font(.system(size: 12, weight: selection == tab ? .semibold : .regular))
                        if badge(tab) > 0 { Text("\(badge(tab))").font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(selection == tab ? Color.agentAccent : Color.secondary).padding(.horizontal, 5).frame(minWidth: 16, minHeight: 15).background(selection == tab ? Color.agentAccent.opacity(0.12) : Color.primary.opacity(0.07), in: Capsule()) }
                    }
                    .foregroundStyle(selection == tab ? Color.primary : .secondary)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(selection == tab ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(title(tab)).accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
    }
}

/// 28pt square title-bar control with hover feedback; one size across every header.
struct HeaderIconButton: View {
    let symbol: String
    let title: String
    var tint: Color = .secondary
    var selected = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(selected ? Color.agentAccent : tint).frame(width: 28, height: 28)
        }.buttonStyle(QuietButtonStyle(selected: selected)).help(title).accessibilityLabel(title)
    }
}

/// Kimi Code's live marker at the end of a running turn: the Agent mark and 工作中…
/// with a slow shimmer on the text (static when Reduce Motion is on).
struct ThinkingIndicator: View {
    let provider: String
    @State private var lit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing: 10) {
            AgentMark(provider: provider, size: 20)
            Text("工作中…").font(.system(size: 13)).foregroundStyle(DS.textMuted).opacity(lit ? 1 : 0.55)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.9), value: lit)
        }
        .task {
            guard !reduceMotion else { lit = true; return }
            while !Task.isCancelled { lit.toggle(); try? await Task.sleep(for: .seconds(1.2)) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(agentDisplayName(provider)) 正在处理")
    }
}

/// Small capsule next to a title: 运行中, 正在重连, 连接中断…
struct StatusPill: View {
    let text: String
    var color: Color = .secondary
    var spinning = false
    var body: some View {
        HStack(spacing: 4) {
            if spinning { ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 9, height: 9) }
            else { Circle().fill(color).frame(width: 5, height: 5) }
            Text(text).font(.system(size: 10.5, weight: .medium)).fixedSize()
        }.foregroundStyle(color).padding(.horizontal, 7).frame(height: 18).background(color.opacity(0.11), in: Capsule())
    }
}

extension View {
    /// Empty space in a column header moves the window, like a title bar.
    @ViewBuilder func windowDragArea() -> some View {
        if #available(macOS 15.0, *) { background { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()).allowsWindowActivationEvents(true) } }
        else { self }
    }
}

/// Kimi Code's spinning ring: an accent arc over a faint track, turning continuously.
/// The rotation is a Core Animation layer animation, so it is composited by the
/// window server and never asks SwiftUI to redraw (a SwiftUI-driven spinner per row
/// kept the whole window re-laying out every frame). `fraction` draws a determinate
/// arc (context usage); nil draws the indeterminate quarter arc.
struct SpinningRing: NSViewRepresentable {
    var size: CGFloat = 12
    var lineWidth: CGFloat = 1.6
    var fraction: Double? = nil
    var spinning = true
    var color: NSColor = NSColor(Color.agentAccent)
    var period: CFTimeInterval = 1.2
    func makeNSView(context: Context) -> RingView { RingView() }
    func updateNSView(_ view: RingView, context: Context) {
        view.configure(size: size, lineWidth: lineWidth, fraction: fraction, spinning: spinning, color: color, period: period)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RingView, context: Context) -> CGSize? { CGSize(width: size, height: size) }

    final class RingView: NSView {
        private let track = CAShapeLayer(), arc = CAShapeLayer()
        private var color: NSColor = .controlAccentColor
        private var spinning = false, period: CFTimeInterval = 1.2
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(track); layer?.addSublayer(arc)
            for shape in [track, arc] { shape.fillColor = nil; shape.lineCap = .round }
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
        override var isFlipped: Bool { true }
        func configure(size: CGFloat, lineWidth: CGFloat, fraction: Double?, spinning: Bool, color: NSColor, period: CFTimeInterval) {
            self.color = color; self.period = period
            let rect = CGRect(x: 0, y: 0, width: size, height: size), inset = lineWidth / 2
            let path = CGPath(ellipseIn: rect.insetBy(dx: inset, dy: inset), transform: nil)
            for shape in [track, arc] { shape.frame = rect; shape.path = path; shape.lineWidth = lineWidth }
            // The path starts at 3 o'clock; turn it so a determinate arc grows from 12 o'clock.
            arc.setAffineTransform(CGAffineTransform(rotationAngle: -.pi / 2))
            CATransaction.begin(); CATransaction.setDisableActions(fraction == nil)
            arc.strokeStart = 0; arc.strokeEnd = fraction.map { CGFloat(min(1, max(0.02, $0))) } ?? 0.28
            CATransaction.commit()
            applyColors()
            let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let shouldSpin = spinning && !reduce
            if shouldSpin != self.spinning || (shouldSpin && arc.animation(forKey: "spin") == nil) {
                self.spinning = shouldSpin
                if shouldSpin {
                    let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                    spin.fromValue = -Double.pi / 2; spin.toValue = 1.5 * Double.pi
                    spin.duration = period; spin.repeatCount = .infinity; spin.isRemovedOnCompletion = false
                    arc.add(spin, forKey: "spin")
                } else { arc.removeAnimation(forKey: "spin") }
            }
        }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyColors() }
        /// The window drops layer animations when a view leaves it; restart on return.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil, spinning, arc.animation(forKey: "spin") == nil { spinning = false; configure(size: bounds.width > 0 ? bounds.width : 12, lineWidth: arc.lineWidth, fraction: arc.strokeEnd == 0.28 ? nil : Double(arc.strokeEnd), spinning: true, color: color, period: period) }
        }
        private func applyColors() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                track.strokeColor = NSColor.labelColor.withAlphaComponent(0.13).cgColor
                arc.strokeColor = color.cgColor
            }
        }
    }
}

