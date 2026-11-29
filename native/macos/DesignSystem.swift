import SwiftUI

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
    }
    /// Opaque panel surfaces (popovers and inspectors must not show content through).
    static let panel = Color.adaptive(0xFFFFFF, 0x1F2127)
    static let panelHeader = Color.adaptive(0xF7F6F9, 0x24262D)
    static let hairline = Color.primary.opacity(0.08)
    static let selection = Color.agentAccent.opacity(0.12)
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
                        Image(systemName: symbol(tab)).font(.system(size: 11))
                        Text(title(tab)).font(DS.Font.captionStrong)
                        if badge(tab) > 0 { Text("\(badge(tab))").font(.system(size: 10, weight: .semibold)).monospacedDigit().padding(.horizontal, 5).padding(.vertical, 1).background(Color.primary.opacity(0.08), in: Capsule()) }
                    }
                    .foregroundStyle(selection == tab ? Color.agentAccent : .secondary)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(selection == tab ? DS.selection : .clear, in: RoundedRectangle(cornerRadius: DS.Radius.s))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(title(tab)).accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
    }
}
