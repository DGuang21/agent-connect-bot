import SwiftUI
import AppKit

/// Placeholder transcript shown while a conversation's first page loads.
struct ChatSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        content
            .overlay { if !reduceMotion { ShimmerSweep().mask { content }.allowsHitTesting(false) } }
            .accessibilityElement(children: .ignore).accessibilityLabel("正在加载对话")
            .padding(.vertical, 12)
    }
    /// The same shapes, used as the mask for the moving highlight.
    private var content: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack { Spacer(minLength: 160); bubble(width: 280, height: 40) }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) { bar(width: 14, height: 14, radius: 4); bar(width: 120, height: 10) }
                bar(width: nil, height: 11); bar(width: nil, height: 11); bar(width: 360, height: 11)
                bar(width: nil, height: 72, radius: 12).padding(.top, 4)
            }
            HStack { Spacer(minLength: 220); bubble(width: 190, height: 40) }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) { bar(width: 14, height: 14, radius: 4); bar(width: 90, height: 10) }
                bar(width: nil, height: 11); bar(width: 260, height: 11)
            }
        }
    }
    private func bubble(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(DS.userBubble).frame(width: width, height: height)
    }
    private func bar(width: CGFloat?, height: CGFloat, radius: CGFloat = 4) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.primary.opacity(0.07)).frame(width: width, height: height).frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

/// Moving highlight drawn by Core Animation: the window server runs the sweep,
/// so the skeleton does not re-evaluate SwiftUI on every frame.
private struct ShimmerSweep: NSViewRepresentable {
    func makeNSView(context: Context) -> SweepView { SweepView() }
    func updateNSView(_ view: SweepView, context: Context) {}
    final class SweepView: NSView {
        private let band = CAGradientLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            band.startPoint = CGPoint(x: 0, y: 0.5); band.endPoint = CGPoint(x: 1, y: 0.5)
            layer?.addSublayer(band)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            band.frame = CGRect(x: 0, y: 0, width: max(1, bounds.width * 0.45), height: bounds.height)
            CATransaction.commit()
            restart()
        }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); colors() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); colors(); restart() }
        private func colors() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let tint = NSColor.labelColor.withAlphaComponent(0.06).cgColor, clear = NSColor.labelColor.withAlphaComponent(0).cgColor
                band.colors = [clear, tint, clear]
            }
        }
        private func restart() {
            guard window != nil, bounds.width > 0 else { band.removeAllAnimations(); return }
            let sweep = CABasicAnimation(keyPath: "position.x")
            sweep.fromValue = -band.bounds.width / 2; sweep.toValue = bounds.width + band.bounds.width / 2
            sweep.duration = 1.4; sweep.repeatCount = .infinity; sweep.isRemovedOnCompletion = false
            band.add(sweep, forKey: "sweep")
        }
    }
}

