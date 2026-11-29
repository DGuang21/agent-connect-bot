import SwiftUI

/// Placeholder transcript shown while a conversation's first page loads.
struct ChatSkeleton: View {
    @State private var phase = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack { Spacer(minLength: 120); bar(width: 260, height: 38) }
            VStack(alignment: .leading, spacing: 10) { bar(width: 90, height: 12); bar(width: nil, height: 12); bar(width: nil, height: 12); bar(width: 320, height: 12) }
            HStack { Spacer(minLength: 160); bar(width: 200, height: 38) }
            VStack(alignment: .leading, spacing: 10) { bar(width: 90, height: 12); bar(width: nil, height: 12); bar(width: 240, height: 12) }
        }
        .opacity(phase ? 0.55 : 1)
        .onAppear { guard !reduceMotion else { return }; withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { phase = true } }
        .accessibilityElement(children: .ignore).accessibilityLabel("正在加载对话")
        .padding(.vertical, 12)
    }
    private func bar(width: CGFloat?, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: height > 20 ? DS.Radius.l : 4).fill(Color.primary.opacity(0.07)).frame(width: width, height: height).frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}
