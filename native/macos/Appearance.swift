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
    @Environment(AppModel.self) var model
    @AppStorage("appearance.mode") private var mode = AppAppearance.system.rawValue
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionHeader(title: "主题", detail: "侧栏、对话、设置和工件面板一起切换。")
            HStack(spacing: 14) {
                ForEach(AppAppearance.allCases) { item in
                    Button { mode = item.rawValue } label: {
                        VStack(spacing: 10) {
                            ThemePreview(appearance: item).frame(height: 104)
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(mode == item.rawValue ? Color.agentAccent : Color.primary.opacity(0.1), lineWidth: mode == item.rawValue ? 2 : 0.75))
                            HStack(spacing: 6) {
                                Image(systemName: item.symbol).font(.system(size: 11)).foregroundStyle(.secondary)
                                Text(item.title).font(.system(size: 12.5, weight: mode == item.rawValue ? .semibold : .regular))
                                Spacer()
                                Image(systemName: mode == item.rawValue ? "checkmark.circle.fill" : "circle").foregroundStyle(mode == item.rawValue ? Color.agentAccent : Color.secondary.opacity(0.5))
                            }.padding(.horizontal, 2)
                        }.contentShape(Rectangle())
                    }.buttonStyle(HoverLift()).accessibilityLabel("外观：" + item.title)
                }
            }.settingsCard()
            SettingsSectionHeader(title: "布局")
            SettingsToggleRow(title: "双栏模式", detail: "左侧统一显示对话与常用入口，右侧显示内容。快捷键 ⌥⌘S", isOn: Binding(get: { model.dualColumnMode }, set: { model.setDualColumnMode($0) })).settingsCard()
            SettingsSectionHeader(title: "统计页主题", detail: "统计页有专属配色，跟随上面的主题切换，数据和统计口径不变。")
            HStack(spacing: 12) {
                themeNote("sun.max", "浅色 · PULSE", "柔和彩色的能量仪表与消耗轨迹。", .orange)
                themeNote("moon.stars", "暗夜 · OVERDRIVE", "荧光绿弹匣、青色轨道和 Token 反应堆。", Color(red: 0.55, green: 0.78, blue: 0.1))
            }
            Spacer()
        }.padding(.horizontal, 24).padding(.vertical, 18).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func themeNote(_ symbol: String, _ title: String, _ detail: String, _ tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(tint).frame(width: 28, height: 28).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.system(size: 12.5, weight: .semibold)); Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary) }
        }.settingsCard(padding: 14)
    }
}

/// Miniature window in the given appearance: sidebar rows, a reply, a user bubble and the composer.
struct ThemePreview: View {
    let appearance: AppAppearance
    private func half(_ dark: Bool) -> some View {
        let canvas = dark ? Color(white: 0.09) : Color.white, side = dark ? Color(white: 0.055) : Color(red: 0.973, green: 0.976, blue: 0.98)
        let line = dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10), faint = dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 3) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.8)).frame(width: 4, height: 4) } }.padding(.bottom, 4)
                RoundedRectangle(cornerRadius: 3).fill(faint).frame(height: 9)
                ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 2).fill(line).frame(width: 30, height: 3) }
            }.padding(7).frame(width: 46, alignment: .topLeading).frame(maxHeight: .infinity, alignment: .top).background(side)
            VStack(alignment: .leading, spacing: 5) {
                HStack { Spacer(); RoundedRectangle(cornerRadius: 4).fill(dark ? Color(white: 0.17) : Color(white: 0.95)).frame(width: 34, height: 9) }
                RoundedRectangle(cornerRadius: 2).fill(line).frame(width: 52, height: 3)
                RoundedRectangle(cornerRadius: 2).fill(line).frame(width: 40, height: 3)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 6).fill(dark ? Color(white: 0.13) : .white).frame(height: 16)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(line, lineWidth: 0.6))
                    .overlay(alignment: .trailing) { Circle().fill(Color.agentAccent).frame(width: 8, height: 8).padding(.trailing, 4) }
            }.padding(8).frame(maxWidth: .infinity, maxHeight: .infinity).background(canvas)
        }
    }
    var body: some View {
        Group {
            switch appearance {
            case .light: half(false)
            case .dark: half(true)
            case .system: half(false).overlay { half(true).mask(GeometryReader { proxy in Path { path in path.move(to: CGPoint(x: proxy.size.width * 0.62, y: 0)); path.addLine(to: CGPoint(x: proxy.size.width, y: 0)); path.addLine(to: CGPoint(x: proxy.size.width, y: proxy.size.height)); path.addLine(to: CGPoint(x: proxy.size.width * 0.38, y: proxy.size.height)); path.closeSubpath() } }) }
            }
        }.clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
