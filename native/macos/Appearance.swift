import SwiftUI
import AppKit

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { switch self { case .system: "跟随系统"; case .light: "浅色"; case .dark: "暗夜" } }
    var symbol: String { switch self { case .system: "circle.lefthalf.filled"; case .light: "sun.max"; case .dark: "moon.stars" } }
    var scheme: ColorScheme? { self == .system ? nil : self == .dark ? .dark : .light }
    @MainActor func apply() { NSApp.appearance = self == .system ? nil : NSAppearance(named: self == .dark ? .darkAqua : .aqua) }
}

extension Color {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        func color(_ hex: UInt32) -> NSColor { NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
        let day = color(light), night = color(dark)
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day })
    }
}

struct AppearanceSettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("appearance.mode") private var mode = AppAppearance.system.rawValue
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("让工作台适应你的节奏").font(.title2.weight(.semibold))
            Text("侧栏、对话、设置和工件面板一起切换，选择会自动保存。").font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                ForEach(AppAppearance.allCases) { item in
                    Button { mode = item.rawValue } label: {
                        VStack(spacing: 14) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10).fill(item == .dark ? Color(red: 0.05, green: 0.07, blue: 0.10) : item == .light ? Color(red: 0.97, green: 0.95, blue: 0.92) : Color(nsColor: .windowBackgroundColor))
                                Image(systemName: item.symbol).font(.system(size: 30, weight: .light)).foregroundStyle(item == .dark ? Color(red: 0.82, green: 0.96, blue: 0.18) : Color.agentAccent)
                            }.frame(height: 96)
                            HStack { Text(item.title); Spacer(); Image(systemName: mode == item.rawValue ? "checkmark.circle.fill" : "circle").foregroundStyle(mode == item.rawValue ? Color.agentAccent : .secondary) }.font(.system(size: 12, weight: .medium))
                        }.padding(12).background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 13)).overlay(RoundedRectangle(cornerRadius: 13).stroke(mode == item.rawValue ? Color.agentAccent : Color.primary.opacity(0.08), lineWidth: mode == item.rawValue ? 2 : 1))
                    }.buttonStyle(.plain).accessibilityLabel("外观：" + item.title)
                }
            }
            Divider()
            Toggle(isOn: Binding(get: { model.dualColumnMode }, set: { model.setDualColumnMode($0) })) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("双栏模式").font(.headline)
                    Text("图标导航 · 左侧对话列表 · 右侧内容。快捷键 ⌥⌘S").font(.callout).foregroundStyle(.secondary)
                }
            }.toggleStyle(.switch)
            Label("浅色 · PULSE", systemImage: "sun.max").font(.headline)
            Text("柔和彩色的能量仪表与消耗轨迹。").font(.callout).foregroundStyle(.secondary)
            Label("暗夜 · OVERDRIVE", systemImage: "moon.stars").font(.headline)
            Text("荧光绿弹匣、青色轨道和 Token 反应堆。数据与统计口径保持一致。").font(.callout).foregroundStyle(.secondary)
            Spacer()
        }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
    }
}
