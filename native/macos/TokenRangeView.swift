import SwiftUI
import SpriteKit
import AppKit

final class TokenRangeSession: ObservableObject {
    let tokens: Double
    var round: TokenRangeRound
    @Published var display: TokenRangeRound
    @Published var best = UserDefaults.standard.integer(forKey: "statistics.range.highScore")
    let scene = TokenRangeScene(size: CGSize(width: 860, height: 330))
    init(tokens: Double) {
        self.tokens = tokens
        let initial = TokenRangeRound(tokens: tokens); round = initial; display = initial
        scene.session = self
    }
    func start() { round = TokenRangeRound(tokens: tokens); round.start(); scene.resetRound(); publish() }
    func pause() { round.pause(); scene.releaseTrigger(); publish() }
    func resume() { round.resume(); scene.resetClock(); publish() }
    func publish() {
        if round.phase == .finished, round.score > best { best = round.score; UserDefaults.standard.set(best, forKey: "statistics.range.highScore") }
        display = round
    }
}

struct TokenRangeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("statistics.range.sound") private var sound = false
    @StateObject private var game: TokenRangeSession
    init(tokens: Double) { _game = StateObject(wrappedValue: TokenRangeSession(tokens: tokens)) }
    private var ink: Color { CombatColor.ink }
    private var state: TokenRangeRound { game.display }
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("TOKEN RANGE").font(.system(size: 23, weight: .black, design: .rounded)).italic().tracking(-0.5)
                    Text("把思考的弹药，打个痛快。").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { sound.toggle() } label: { Image(systemName: sound ? "speaker.wave.2.fill" : "speaker.slash").frame(width: 30, height: 30) }.buttonStyle(.plain).help(sound ? "关闭音效" : "开启音效").accessibilityLabel(sound ? "关闭靶场音效" : "开启靶场音效")
                Label(game.best.formatted(), systemImage: "trophy").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(CombatColor.orange).help("最高分")
                Button { game.pause(); dismiss() } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 30, height: 30).background(ink.opacity(0.06), in: Circle()) }.buttonStyle(.plain).accessibilityLabel("关闭靶场")
            }.padding(.horizontal, 26).padding(.vertical, 20)
            HStack(spacing: 24) {
                stat("得分", state.score.formatted(), accent: CombatColor.acid)
                stat("命中率", "\(state.accuracy)%")
                stat("连击", "\(state.combo)" + (state.combo >= 6 ? " / ×\(min(5, 1 + (state.combo - 1) / 5))" : ""))
                Spacer()
                Text(String(format: "%02d", Int(ceil(state.time)))).font(.system(size: 32, weight: .bold, design: .monospaced)).foregroundStyle(state.time <= 10 ? CombatColor.acid : ink)
                Text("SEC").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
                if state.phase == .playing || state.phase == .paused {
                    Button(state.phase == .paused ? "继续" : "暂停") { if state.phase == .paused { game.resume() } else { game.pause() } }.buttonStyle(.bordered).controlSize(.small)
                }
            }.padding(.horizontal, 26).padding(.bottom, 17)
            ZStack {
                TokenRangeSurface(game: game, dark: colorScheme == .dark, reduceMotion: reduceMotion)
                    .accessibilityLabel("打靶区：移动鼠标瞄准，按住连射；左右方向键切换靶子，空格开火，R 换弹")
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 6) { Circle().fill(CombatColor.acid).frame(width: 5, height: 5); Text("LIVE FIRE / 01").tracking(2) }
                            .font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(ink.opacity(0.45)).padding(19).allowsHitTesting(false)
                    }
                if state.phase != .playing { overlay }
            }.frame(height: 370).clipShape(RoundedRectangle(cornerRadius: 18)).overlay(RoundedRectangle(cornerRadius: 18).stroke(ink.opacity(0.08))).padding(.horizontal, 20)
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(state.reload > 0 ? "换弹中…" : "\(state.clip)").font(.system(size: 23, weight: .bold, design: .monospaced)).foregroundStyle(CombatColor.acid)
                        Text("/ 40").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        Text(state.practice ? "练习弹" : "弹匣").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 3) { ForEach(0..<40) { i in Capsule().fill(i < state.clip ? CombatColor.acid : ink.opacity(0.09)).frame(width: 5, height: i % 5 == 0 ? 15 : 11) } }.accessibilityHidden(true)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    Text("备弹 " + state.reserve.formatted()).font(.system(size: 11, weight: .medium, design: .monospaced))
                    Text(state.practice ? "先用 40 发练习一下" : "1 发 = 25K Token").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Button { game.round.reloadMagazine(); game.publish() } label: { Label("换弹", systemImage: "arrow.clockwise") }.buttonStyle(.bordered).disabled(state.phase != .playing || state.reserve == 0 || state.clip == 40 || state.reload > 0)
            }.padding(.horizontal, 27).padding(.top, 19)
            HStack(spacing: 6) {
                Text("移动瞄准 · 按住连射 · 空格开火 · R 换弹")
                Spacer()
                Text("打靶不改变真实用量")
            }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 27).padding(.top, 17).padding(.bottom, 22)
        }.frame(width: 900).foregroundStyle(ink).background(Color.adaptive(0xFAF7F1, 0x0A1017))
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in game.pause() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in game.pause() }
            .onAppear { game.scene.soundEnabled = sound }
            .onChange(of: sound) { _, value in game.scene.soundEnabled = value }
            .onDisappear { game.pause(); game.scene.audio.stop(); game.scene.removeAllActions() }
            .onExitCommand { if state.phase == .playing { game.pause() } else { dismiss() } }
    }
    private func stat(_ label: String, _ value: String, accent: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 23, weight: .bold, design: .rounded)).foregroundStyle(accent ?? ink).monospacedDigit()
        }.frame(minWidth: 85, alignment: .leading).accessibilityElement(children: .combine)
    }
    private var overlay: some View {
        ZStack {
            Color.adaptive(0xF5F1EC, 0x080D13).opacity(0.78)
            VStack(spacing: 13) {
                Image(systemName: state.phase == .finished ? "trophy.fill" : "scope").font(.system(size: 31, weight: .light)).foregroundStyle(CombatColor.acid)
                Text(state.phase == .ready ? "把压力留在靶心。" : state.phase == .paused ? "歇一会，靶子等你。" : "\(state.score.formatted()) 分").font(.system(size: 30, weight: .bold, design: .rounded))
                Text(state.phase == .finished ? "命中 \(state.hits)/\(state.shots) · 最高连击 \(state.bestCombo) · \(state.accuracy)% 命中率" : "45 秒移动靶 · 五次命中击碎靶盘 · 连击最高 5 倍").font(.system(size: 12)).foregroundStyle(.secondary)
                Button { if state.phase == .paused { game.resume() } else { game.start() } } label: {
                    Label(state.phase == .ready ? "装填，开打" : state.phase == .paused ? "继续开火" : "再来一局", systemImage: "play.fill")
                        .font(.system(size: 13, weight: .bold)).padding(.horizontal, 25).padding(.vertical, 12).foregroundStyle(colorScheme == .dark ? .black : .white).background(CombatColor.acid, in: Capsule())
                }.buttonStyle(.plain).padding(.top, 4)
            }
        }
    }
}

private struct TokenRangeSurface: NSViewRepresentable {
    @ObservedObject var game: TokenRangeSession
    let dark: Bool
    let reduceMotion: Bool
    func makeNSView(context: Context) -> RangeInputView {
        let view = RangeInputView()
        view.preferredFramesPerSecond = 60; view.ignoresSiblingOrder = false
        view.presentScene(game.scene); game.scene.scaleMode = .resizeFill
        return view
    }
    func updateNSView(_ view: RangeInputView, context: Context) {
        game.scene.configure(dark: dark, reduceMotion: reduceMotion)
        let paused = game.display.phase != .playing
        if view.isPaused != paused || game.scene.isPaused != paused { game.scene.resetClock(); view.isPaused = paused; game.scene.isPaused = paused; if !paused { view.window?.makeFirstResponder(view) } }
    }
    static func dismantleNSView(_ view: RangeInputView, coordinator: ()) { (view.scene as? TokenRangeScene)?.releaseTrigger(); view.isPaused = true; view.presentScene(nil) }
}
private final class RangeInputView: SKView {
    private var tracking: NSTrackingArea?
    private var game: TokenRangeScene? { scene as? TokenRangeScene }
    override var acceptsFirstResponder: Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }
    private func aim(_ event: NSEvent) { guard let scene else { return }; game?.aim = scene.convertPoint(fromView: convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) { aim(event) }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); aim(event); game?.pressTrigger() }
    override func mouseDragged(with event: NSEvent) { aim(event) }
    override func mouseUp(with event: NSEvent) { game?.releaseTrigger() }
    override func mouseExited(with event: NSEvent) { game?.releaseTrigger() }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49: if !event.isARepeat { game?.pressTrigger() }
        case 15: game?.session?.round.reloadMagazine(); game?.session?.publish()
        case 123: game?.selectTarget(-1)
        case 124: game?.selectTarget(1)
        case 53: game?.session?.pause()
        default: super.keyDown(with: event)
        }
    }
    override func keyUp(with event: NSEvent) { if event.keyCode == 49 { game?.releaseTrigger() } else { super.keyUp(with: event) } }
    override func resignFirstResponder() -> Bool { game?.releaseTrigger(); return super.resignFirstResponder() }
}
