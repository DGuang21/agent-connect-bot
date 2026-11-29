import SwiftUI

struct OverdriveReactor: View {
    let summary: TokenSummary
    let online: Int
    let pulse: Bool
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 800
            ZStack {
                Color(red: 0.025, green: 0.045, blue: 0.060)
                RadialGradient(colors: [CombatColor.cyan.opacity(0.075), .clear], center: .center, startRadius: 15, endRadius: 290)
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animated || reduceMotion || phase != .active)) { timeline in
                    ReactorOrbit(time: animated && !reduceMotion ? timeline.date.timeIntervalSinceReferenceDate : 0, pulse: pulse)
                }.accessibilityHidden(true)
                VStack(spacing: 0) {
                    HStack {
                        HStack(spacing: 6) { Circle().frame(width: 5, height: 5); Text("TOKEN REACTOR / 01").tracking(2) }
                        Spacer(); Text("\(online) AGENTS LINKED").tracking(1)
                    }.font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(CombatColor.acid)
                    Spacer(minLength: 22)
                    Text("累计已记录").font(.system(size: 11, weight: .medium)).tracking(6).foregroundStyle(CombatColor.ink.opacity(0.55))
                    Text(TokenFormat.compact(summary.total))
                        .font(.system(size: compact ? 88 : 112, weight: .black, design: .rounded)).italic().tracking(-5)
                        .foregroundStyle(CombatColor.ink).shadow(color: CombatColor.cyan.opacity(pulse ? 0.65 : 0.25), radius: pulse ? 28 : 18)
                        .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.5)
                    Text(Int(summary.total).formatted() + " TOKENS").font(.system(size: 12, weight: .bold, design: .monospaced)).tracking(2).foregroundStyle(CombatColor.acid).contentTransition(.numericText())
                    Spacer(minLength: 26)
                    HStack(alignment: .bottom) {
                        reading("INPUT", TokenFormat.compact(summary.input), "输入总量", CombatColor.cyan, .leading)
                        Spacer()
                        VStack(spacing: 5) {
                            Text(summary.input > 0 ? String(format: "%.1f%%", summary.cached / summary.input * 100) : "—").font(.system(size: 24, weight: .bold, design: .monospaced)).foregroundStyle(CombatColor.acid)
                            Text("CACHE REUSE").font(.system(size: 8, weight: .medium, design: .monospaced)).tracking(2).foregroundStyle(CombatColor.ink.opacity(0.4))
                        }
                        Spacer()
                        reading("OUTPUT", TokenFormat.compact(summary.output), "生成总量", CombatColor.orange, .trailing)
                    }
                }.padding(compact ? 22 : 26)
            }.clipShape(CombatFrame(cut: 22)).overlay(CombatFrame(cut: 22).stroke(CombatColor.cyan.opacity(0.22)))
        }.frame(height: 358)
    }
    private func reading(_ title: String, _ value: String, _ note: String, _ color: Color, _ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 5) {
            Text(title).font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(3).foregroundStyle(color)
            Text(value).font(.system(size: 25, weight: .bold, design: .monospaced)).foregroundStyle(CombatColor.ink)
            Text(note).font(.system(size: 9)).foregroundStyle(CombatColor.ink.opacity(0.4))
        }.frame(width: 130, alignment: alignment == .leading ? .leading : .trailing)
    }
}

private struct ReactorOrbit: View {
    let time: Double
    let pulse: Bool
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2 + 8)
            let radius = min(155.0, size.width * 0.25)
            let phase = time.truncatingRemainder(dividingBy: 120) / 120 * .pi * 2
            // Perspective floor, deliberately quiet behind the live counters.
            for i in -12...12 {
                var line = Path(); line.move(to: CGPoint(x: center.x + Double(i) * 12, y: size.height * 0.63)); line.addLine(to: CGPoint(x: center.x + Double(i) * 95, y: size.height))
                context.stroke(line, with: .color(CombatColor.cyan.opacity(0.065)), lineWidth: 0.7)
            }
            for i in 0..<9 {
                let y = size.height * 0.63 + pow(Double(i) / 8, 2) * size.height * 0.37
                var line = Path(); line.move(to: CGPoint(x: 0, y: y)); line.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(line, with: .color(CombatColor.cyan.opacity(0.06)), lineWidth: 0.7)
            }
            for i in 0..<46 {
                let x = Double((i * 127 + 31) % 997) / 997 * size.width, y = Double((i * 67 + 19) % 373) / 373 * size.height
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)), with: .color(CombatColor.cyan.opacity(0.13 + sin(phase + Double(i)) * 0.08)))
            }
            // Latitude and longitude ellipses form a wireframe sphere.
            let globe = radius * 0.73
            for i in -4...4 {
                let latitude = Double(i) / 5, width = sqrt(1 - latitude * latitude) * globe
                let rect = CGRect(x: center.x - width, y: center.y + latitude * globe - 9, width: width * 2, height: 18)
                context.stroke(Path(ellipseIn: rect), with: .color(CombatColor.cyan.opacity(0.07)), lineWidth: 0.7)
            }
            for i in 1...5 {
                let width = globe * Double(i) / 5
                context.stroke(Path(ellipseIn: CGRect(x: center.x - width, y: center.y - globe, width: width * 2, height: globe * 2)), with: .color(CombatColor.cyan.opacity(0.06)), lineWidth: 0.8)
            }
            for i in 0..<72 {
                let angle = Double(i) / 72 * .pi * 2, length = i % 6 == 0 ? 8.0 : 3.0
                var tick = Path(); tick.move(to: point(center, radius + 6, angle)); tick.addLine(to: point(center, radius + 6 + length, angle))
                context.stroke(tick, with: .color((i % 6 == 0 ? CombatColor.acid : CombatColor.cyan).opacity(i % 6 == 0 ? 0.3 : 0.12)), lineWidth: 1)
            }
            context.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)), with: .color(CombatColor.cyan.opacity(0.13)), lineWidth: 1)
            for (start, length, color) in [(3.6, 1.1, CombatColor.cyan), (4.45, 0.65, CombatColor.acid), (1.8, 1.0, CombatColor.cyan)] {
                var arc = Path(); arc.addArc(center: center, radius: radius - 4, startAngle: .radians(start), endAngle: .radians(start + length), clockwise: false)
                context.stroke(arc, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: color == CombatColor.acid ? 3 : 1.5, lineCap: .round))
            }
            var orbitContext = context
            orbitContext.translateBy(x: center.x, y: center.y); orbitContext.rotate(by: .degrees(-23))
            let orbitRadius = radius * 1.55
            orbitContext.stroke(Path(ellipseIn: CGRect(x: -orbitRadius, y: -radius * 0.37, width: orbitRadius * 2, height: radius * 0.74)), with: .color(CombatColor.cyan.opacity(0.3)), lineWidth: 1)
            for i in 0..<8 {
                let angle = phase + Double(i) * .pi / 4, p = CGPoint(x: cos(angle) * orbitRadius, y: sin(angle) * radius * 0.37)
                let color = i % 3 == 0 ? CombatColor.acid : CombatColor.cyan
                var glow = orbitContext; glow.addFilter(.shadow(color: color.opacity(0.5), radius: pulse ? 7 : 4))
                glow.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)), with: .color(color.opacity(0.8)))
            }
            for side in [-1.0, 1.0] {
                var connector = Path(); connector.move(to: CGPoint(x: center.x + side * (radius + 45), y: center.y - 45)); connector.addLine(to: CGPoint(x: center.x + side * (radius + 73), y: center.y - 73)); connector.addLine(to: CGPoint(x: center.x + side * (radius + 130), y: center.y - 73))
                context.stroke(connector, with: .color(CombatColor.cyan.opacity(0.22)), lineWidth: 1)
            }
        }
    }
    private func point(_ center: CGPoint, _ radius: Double, _ angle: Double) -> CGPoint { CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius) }
}
