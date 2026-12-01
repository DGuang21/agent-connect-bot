import SwiftUI

/// Placeholder transcript shown while a conversation's first page loads.
struct ChatSkeleton: View {
    @State private var sweep = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        content
        .overlay {
            GeometryReader { proxy in
                LinearGradient(colors: [.clear, Color.primary.opacity(0.06), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: proxy.size.width * 0.45)
                    .offset(x: sweep ? proxy.size.width : -proxy.size.width * 0.45)
            }.mask { content }.allowsHitTesting(false)
        }
        .onAppear { guard !reduceMotion else { return }; withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { sweep = true } }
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
