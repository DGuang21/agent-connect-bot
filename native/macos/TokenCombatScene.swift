import SwiftUI

enum CombatColor {
    static let acid = Color.adaptive(0xEB4530, 0xD4FA32)
    static let cyan = Color.adaptive(0x6B52DB, 0x43D4E8)
    static let orange = Color.adaptive(0x058C7A, 0xFF603D)
    static let ink = Color.adaptive(0x2B2640, 0xEAF8FC)
}
struct CombatFrame: Shape {
    var cut: CGFloat = 14
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX + cut, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - cut)); p.addLine(to: CGPoint(x: r.maxX - cut, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.minY + cut)); p.closeSubpath()
        }
    }
}
struct TokenCombatScene: View {
    let summary: TokenSummary
    let online: Int
    let pulse: Bool
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var applicationActive = NSApp.isActive
    var body: some View {
        Group {
            if colorScheme == .dark { OverdriveReactor(summary: summary, online: online, pulse: pulse, animated: animated && applicationActive) }
            else { lightScene }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in applicationActive = true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in applicationActive = false }
    }
    private var lightScene: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width > 850
            ZStack(alignment: .leading) {
                LinearGradient(colors: [Color(red: 1, green: 0.95, blue: 0.89), Color(red: 0.95, green: 0.91, blue: 1), Color(red: 0.87, green: 0.96, blue: 0.95)], startPoint: .topLeading, endPoint: .bottomTrailing)
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animated || !applicationActive || reduceMotion || scenePhase != .active)) { timeline in
                    EnergyOrbit(time: animated && !reduceMotion ? timeline.date.timeIntervalSinceReferenceDate : 0, summary: summary, pulse: pulse)
                }.frame(width: wide ? 340 : 255).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, wide ? 26 : 4).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 7) {
                        Circle().fill(CombatColor.acid).frame(width: 6, height: 6)
                        Text("TOKEN / ENERGY METER").tracking(2)
                        Spacer()
                        Text("\(online) CONNECTED").tracking(1).padding(.horizontal, 10).padding(.vertical, 6).background(.white.opacity(0.65), in: Capsule())
                    }.font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(CombatColor.ink.opacity(0.65))
                    Spacer(minLength: 14)
                    Text("每一次思考，都有迹可循。").font(.system(size: 13, weight: .medium)).foregroundStyle(CombatColor.ink.opacity(0.65))
                    Text(TokenFormat.compact(summary.total)).font(.system(size: wide ? 88 : 66, weight: .black, design: .rounded)).tracking(-4).foregroundStyle(CombatColor.ink).contentTransition(.numericText()).padding(.top, 4)
                    HStack(spacing: 8) {
                        Text(Int(summary.total).formatted()).font(.system(size: 11, weight: .medium, design: .monospaced)).contentTransition(.numericText())
                        Text("TOKENS").font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(2)
                    }.foregroundStyle(CombatColor.ink.opacity(0.55)).padding(.top, 3)
                    Spacer(minLength: 20)
                    HStack(spacing: 18) {
                        reading("累计会话", "\(summary.sessions.count)")
                        Rectangle().fill(CombatColor.ink.opacity(0.1)).frame(width: 1, height: 23)
                        reading("缓存复用", summary.input > 0 ? String(format: "%.1f%%", summary.cached / summary.input * 100) : "—")
                        Spacer()
                    }
                }.padding(28)
                VStack(spacing: 4) {
                    Image(systemName: "sparkle").font(.system(size: 23, weight: .light)).foregroundStyle(CombatColor.cyan)
                    Text("消耗构成").font(.system(size: 9, weight: .medium)).foregroundStyle(CombatColor.ink.opacity(0.6))
                }.frame(width: wide ? 340 : 255).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, wide ? 26 : 4).allowsHitTesting(false)
            }.clipShape(RoundedRectangle(cornerRadius: 22)).overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.9)))
        }.frame(height: 292)
        .accessibilityElement(children: .contain)
    }
    private func reading(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(value).font(.system(size: 19, weight: .semibold, design: .rounded))
            Text(title).font(.system(size: 10)).foregroundStyle(CombatColor.ink.opacity(0.55))
        }.foregroundStyle(CombatColor.ink)
    }
}
private struct EnergyOrbit: View {
    let time: Double
    let summary: TokenSummary
    let pulse: Bool
    var body: some View {
        Canvas { ctx, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2), radius = min(size.width * 0.32, 106)
            let phase = time.truncatingRemainder(dividingBy: 90) / 90 * .pi * 2
            let colors = [CombatColor.cyan, CombatColor.acid, CombatColor.orange, Color(red: 0.84, green: 0.70, blue: 0.45)]
            let values = [summary.cached, max(0, summary.input - summary.cached), summary.output, max(0, summary.total - summary.input - summary.output)]
            var position = -Double.pi / 2
            for i in 0..<4 where values[i] > 0 {
                let angle = values[i] / max(1, summary.total) * .pi * 2
                if angle > 0.008 {
                    var arc = Path(); arc.addArc(center: center, radius: radius, startAngle: .radians(position + 0.004), endAngle: .radians(position + angle - 0.004), clockwise: false)
                    var shadow = ctx; shadow.addFilter(.shadow(color: colors[i].opacity(0.18), radius: 9, x: 0, y: 9))
                    shadow.stroke(arc, with: .linearGradient(Gradient(colors: [colors[i].opacity(0.55), colors[i]]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)), style: StrokeStyle(lineWidth: pulse ? 33 : 28, lineCap: .butt))
                }
                position += angle
            }
            if summary.total == 0 { ctx.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)), with: .color(CombatColor.cyan.opacity(0.1)), lineWidth: 28) }
            for i in 0..<60 {
                let angle = Double(i) / 60 * .pi * 2, r = radius + 25, length = i % 5 == 0 ? 6.0 : 2.0
                var tick = Path(); tick.move(to: CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)); tick.addLine(to: CGPoint(x: center.x + cos(angle) * (r + length), y: center.y + sin(angle) * (r + length)))
                ctx.stroke(tick, with: .color(CombatColor.ink.opacity(i % 5 == 0 ? 0.3 : 0.13)), lineWidth: 1)
            }
            for i in 0..<3 {
                let angle = phase + Double(i) * 2.1, r = radius - 28
                var arc = Path(); arc.addArc(center: center, radius: r, startAngle: .radians(angle), endAngle: .radians(angle + 0.85), clockwise: false)
                ctx.stroke(arc, with: .color(colors[i].opacity(0.25)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                ctx.fill(Path(ellipseIn: CGRect(x: center.x + cos(angle) * r - 3, y: center.y + sin(angle) * r - 3, width: 6, height: 6)), with: .color(colors[i]))
            }
            for i in 0..<5 {
                let angle = phase * 0.7 + Double(i) * 1.26, r = radius + 45
                let point = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
                var cross = Path(); cross.move(to: CGPoint(x: point.x - 3, y: point.y)); cross.addLine(to: CGPoint(x: point.x + 3, y: point.y)); cross.move(to: CGPoint(x: point.x, y: point.y - 3)); cross.addLine(to: CGPoint(x: point.x, y: point.y + 3))
                ctx.stroke(cross, with: .color(colors[i % 4].opacity(0.45)), lineWidth: 1)
            }
        }
    }
}
struct TokenMagazine: View {
    let total: Double
    let pulse: Bool
    let play: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        VStack(spacing: 0) {
            if colorScheme == .dark { darkMagazine } else { lightMagazine }
            HStack(spacing: 10) {
                Image(systemName: "scope").font(.system(size: 19)).foregroundStyle(CombatColor.acid)
                VStack(alignment: .leading, spacing: 3) {
                    Text("别光数子弹，来打个痛快。").font(.system(size: 12, weight: .medium))
                    Text("移动靶 · 按住连射 · 连击挑战").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: play) {
                    HStack(spacing: 8) { Text("进入靶场"); Image(systemName: "arrow.up.right") }
                        .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 17).padding(.vertical, 10)
                        .foregroundStyle(colorScheme == .dark ? Color.black : .white).background(CombatColor.acid, in: Capsule())
                }.buttonStyle(.plain).accessibilityLabel("进入 Token 靶场")
            }.padding(.horizontal, 20).padding(.vertical, 16)
        }.background(Color.adaptive(0xFFFFFF, 0x10161E), in: RoundedRectangle(cornerRadius: 15))
    }
    private var darkMagazine: some View {
        VStack(spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("AMMO EXPENDED").font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(2).foregroundStyle(CombatColor.acid)
                Spacer()
                Text(Int(total / 1_000_000).formatted()).font(.system(size: 24, weight: .black, design: .rounded)).italic().foregroundStyle(CombatColor.ink)
                Text("匣  /  " + TokenFormat.compact(total.truncatingRemainder(dividingBy: 1_000_000)) + " TOKENS").font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(CombatColor.ink.opacity(0.5))
            }
            HStack(spacing: 4) { ForEach(0..<40) { i in
                let lit = Double(i) < total.truncatingRemainder(dividingBy: 1_000_000) / 25_000
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 2).fill(lit ? CombatColor.acid : Color.white.opacity(0.06)).frame(height: 22)
                    Rectangle().fill(lit ? CombatColor.acid.opacity(0.45) : Color.white.opacity(0.025)).frame(height: 4)
                }.rotationEffect(.degrees(9)).shadow(color: lit ? CombatColor.acid.opacity(pulse ? 0.4 : 0.1) : .clear, radius: pulse ? 7 : 2)
            } }.accessibilityLabel("消耗弹匣，每格两万五千 Token，每匣一百万 Token")
            HStack { Text("每发 25K · 每匣 1M"); Spacer(); Text("40 发 / 匣") }.font(.system(size: 8, weight: .medium, design: .monospaced)).foregroundStyle(CombatColor.ink.opacity(0.4))
        }.padding(22).background(Color(red: 0.045, green: 0.06, blue: 0.075), in: CombatFrame(cut: 16)).overlay(CombatFrame(cut: 16).stroke(CombatColor.acid.opacity(0.12)))
    }
    private var lightMagazine: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("ENERGY SPENT").font(.system(size: 8, weight: .bold, design: .monospaced)).tracking(1).foregroundStyle(CombatColor.acid)
                Text("\(Int(total / 1_000_000).formatted()) 匣").font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(CombatColor.ink)
            }.frame(width: 115, alignment: .leading)
            HStack(spacing: 3) { ForEach(0..<40) { i in
                let lit = Double(i) < total.truncatingRemainder(dividingBy: 1_000_000) / 25_000
                CombatFrame(cut: 2).fill(lit ? CombatColor.acid.opacity(0.55 + Double(i) / 100) : CombatColor.cyan.opacity(0.07)).frame(height: 21).rotationEffect(.degrees(10)).shadow(color: lit && pulse ? CombatColor.acid.opacity(0.4) : .clear, radius: 5)
            } }.accessibilityLabel("消耗弹匣，每格两万五千 Token，每匣一百万 Token")
            VStack(alignment: .trailing, spacing: 3) {
                Text(TokenFormat.compact(total.truncatingRemainder(dividingBy: 1_000_000))).font(.system(size: 12, weight: .medium, design: .monospaced))
                Text("每匣 1M · 40 发").font(.system(size: 8)).foregroundStyle(CombatColor.ink.opacity(0.5))
            }.frame(width: 105, alignment: .trailing)
        }.padding(.horizontal, 20).padding(.vertical, 13).background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
    }
}
