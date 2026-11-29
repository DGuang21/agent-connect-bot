import SpriteKit
import AppKit

final class TokenRangeScene: SKScene {
    weak var session: TokenRangeSession?
    let audio = TokenRangeAudio()
    var soundEnabled = false { didSet { if !soundEnabled { audio.stop() } } }
    private let stage = SKNode(), effects = SKNode(), reticle = SKNode()
    private struct Plate { let node: SKNode; let holes: SKNode; let radius: CGFloat; var phase: Double; var hits = 0 }
    private var plates: [Plate] = []
    private var dark = false, configured = false, reduceMotion = false
    private var held = false, clock = 0.0, lastFrame = 0.0, lastHUD = 0.0
    private var aimPoint = CGPoint.zero
    private var recoil: CGFloat = 0
    private let weapon = SKNode(), muzzle = SKNode()
    private var keyboardTarget: Int? = 1
    private var ink: NSColor { color(dark ? 0xDCECF2 : 0x372D4C) }
    private var accent: NSColor { color(dark ? 0xD5FA32 : 0xEC573D) }
    private var secondary: NSColor { color(dark ? 0x42D8EB : 0x7156DF) }
    var aim: CGPoint {
        get { aimPoint }
        set { keyboardTarget = nil; aimPoint = newValue; reticle.position = newValue }
    }
    override init(size: CGSize) { super.init(size: size); scaleMode = .resizeFill }
    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func didMove(to view: SKView) { rebuild() }
    override func didChangeSize(_ oldSize: CGSize) { rebuild() }
    func configure(dark: Bool, reduceMotion: Bool) {
        let changed = !configured || self.dark != dark || self.reduceMotion != reduceMotion
        self.dark = dark; self.reduceMotion = reduceMotion; configured = true
        if changed { rebuild() }
    }
    func resetClock() { lastFrame = 0 }
    func resetRound() {
        held = false; clock = 0; lastHUD = 0; lastFrame = 0; keyboardTarget = 1
        effects.removeAllChildren(); recoil = 0; rebuild()
    }
    func releaseTrigger() { held = false }
    func pressTrigger() {
        guard session?.round.phase == .playing else { return }
        held = true; shoot()
    }
    func selectTarget(_ direction: Int) {
        guard !plates.isEmpty else { return }
        keyboardTarget = ((keyboardTarget ?? 1) + direction + plates.count) % plates.count
        aimPoint = plates[keyboardTarget!].node.position; reticle.position = aimPoint
    }
    override func update(_ currentTime: TimeInterval) {
        guard let session, session.round.phase == .playing else { lastFrame = 0; held = false; return }
        let elapsed = lastFrame == 0 ? 0 : min(0.1, max(0, currentTime - lastFrame))
        lastFrame = currentTime; clock += elapsed
        session.round.advance(elapsed)
        recoil *= 0.72
        weapon.position = CGPoint(x: size.width * 0.5 + (aimPoint.x - size.width * 0.5) * 0.08, y: -10 - recoil)
        weapon.zRotation = -(aimPoint.x - size.width * 0.5) / max(1, size.width) * 0.18
        movePlates()
        if let index = keyboardTarget, plates.indices.contains(index) { aimPoint = plates[index].node.position; reticle.position = aimPoint }
        if held { shoot() }
        if clock - lastHUD >= 0.1 || session.round.phase == .finished { lastHUD = clock; session.publish() }
    }
    private func rebuild() {
        guard size.width > 0, size.height > 0 else { return }
        removeAllChildren(); stage.removeAllChildren(); effects.removeAllChildren(); reticle.removeAllChildren(); weapon.removeAllChildren(); muzzle.removeAllChildren(); plates = []
        backgroundColor = color(dark ? 0x0A1620 : 0xF1ECE5)
        addChild(stage); addChild(weapon); addChild(effects); addChild(reticle); weapon.zPosition = 10; effects.zPosition = 20; reticle.zPosition = 40
        let grid = CGMutablePath()
        for i in 0...16 {
            let x = CGFloat(i) * size.width / 16
            grid.move(to: CGPoint(x: size.width / 2 + (x - size.width / 2) * 0.25, y: size.height * 0.35)); grid.addLine(to: CGPoint(x: x, y: 0))
        }
        for y in stride(from: CGFloat(0), through: size.height * 0.35, by: 24) { grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y)) }
        stage.addChild(line(grid, color: secondary.withAlphaComponent(dark ? 0.13 : 0.10)))
        // Recessed lanes and range lights create depth behind the moving plates.
        for i in 0..<3 {
            let x = size.width * (0.22 + CGFloat(i) * 0.28)
            let lane = SKShapeNode(rectOf: CGSize(width: size.width * 0.24, height: size.height * 0.62), cornerRadius: 10)
            lane.position = CGPoint(x: x, y: size.height * 0.62); lane.fillColor = ink.withAlphaComponent(0.025); lane.strokeColor = secondary.withAlphaComponent(0.12); stage.addChild(lane)
            let light = SKShapeNode(rectOf: CGSize(width: 78, height: 3), cornerRadius: 1.5); light.fillColor = secondary.withAlphaComponent(0.65); light.strokeColor = .clear; light.glowWidth = dark ? 6 : 0; light.position = CGPoint(x: x, y: size.height * 0.88); stage.addChild(light)
        }
        let base = SKShapeNode(rectOf: CGSize(width: 62, height: 110), cornerRadius: 12); base.fillColor = color(dark ? 0x253643 : 0x4C485E); base.strokeColor = ink.withAlphaComponent(0.3); base.position.y = 8; weapon.addChild(base)
        let barrel = SKShapeNode(rectOf: CGSize(width: 25, height: 85), cornerRadius: 4); barrel.fillColor = color(dark ? 0x3A5060 : 0x777080); barrel.strokeColor = secondary.withAlphaComponent(0.4); barrel.position.y = 63; weapon.addChild(barrel)
        let gunSight = SKShapeNode(rectOf: CGSize(width: 8, height: 8), cornerRadius: 2); gunSight.fillColor = accent; gunSight.strokeColor = .clear; gunSight.position.y = 100; weapon.addChild(gunSight)
        muzzle.position.y = 111; weapon.addChild(muzzle)
        weapon.position = CGPoint(x: size.width * 0.5, y: -10)
        for index in 0..<3 {
            let r: CGFloat = index == 1 ? 45 : 37
            let node = SKNode(), holes = SKNode()
            let shadow = SKShapeNode(circleOfRadius: r + 9); shadow.fillColor = ink.withAlphaComponent(0.05); shadow.strokeColor = .clear; shadow.position.y = -7; node.addChild(shadow)
            for ring in stride(from: 5, through: 1, by: -1) {
                let shape = SKShapeNode(circleOfRadius: r * CGFloat(ring) / 5)
                shape.fillColor = ring % 2 == 1 ? color(dark ? 0x152936 : 0xFFFCF5) : (index == 1 ? accent : secondary).withAlphaComponent(dark ? 0.70 : 0.80)
                shape.strokeColor = (index == 1 ? accent : secondary).withAlphaComponent(0.35); shape.lineWidth = 1
                node.addChild(shape)
            }
            let center = SKShapeNode(circleOfRadius: r / 5); center.fillColor = accent; center.strokeColor = .clear; node.addChild(center)
            let cross = CGMutablePath()
            cross.move(to: CGPoint(x: -r, y: 0)); cross.addLine(to: CGPoint(x: r, y: 0)); cross.move(to: CGPoint(x: 0, y: -r)); cross.addLine(to: CGPoint(x: 0, y: r))
            node.addChild(line(cross, color: ink.withAlphaComponent(0.20)))
            let tag = SKLabelNode(fontNamed: "Menlo-Bold"); tag.text = String(format: "%02d", index + 1); tag.fontSize = 9; tag.fontColor = ink.withAlphaComponent(0.35); tag.position.y = -r - 27; node.addChild(tag)
            holes.zPosition = 3; node.addChild(holes); stage.addChild(node)
            plates.append(Plate(node: node, holes: holes, radius: r, phase: Double(index) * 2.1))
        }
        let sight = CGMutablePath()
        for sign: CGFloat in [-1, 1] {
            sight.move(to: CGPoint(x: sign * 7, y: 0)); sight.addLine(to: CGPoint(x: sign * 18, y: 0))
            sight.move(to: CGPoint(x: 0, y: sign * 7)); sight.addLine(to: CGPoint(x: 0, y: sign * 18))
        }
        reticle.addChild(line(sight, color: ink.withAlphaComponent(0.85), width: 1.5))
        let dot = SKShapeNode(circleOfRadius: 2); dot.fillColor = accent; dot.strokeColor = .clear; reticle.addChild(dot)
        movePlates()
        if let index = keyboardTarget, plates.indices.contains(index) { aimPoint = plates[index].node.position }
        reticle.position = aimPoint
    }
    private func movePlates() {
        for (i, plate) in plates.enumerated() {
            let x = size.width * (0.22 + CGFloat(i) * 0.28), t = clock * (0.65 + Double(i) * 0.15) + plate.phase
            plate.node.position = CGPoint(x: x + (reduceMotion ? 0 : sin(t) * 45), y: size.height * (i == 1 ? 0.60 : 0.55) + (reduceMotion ? 0 : cos(t * 1.3) * 28))
        }
    }
    private func shoot() {
        guard let session else { return }
        let nearest = plates.enumerated().map { index, p in (index, hypot(aimPoint.x - p.node.position.x, aimPoint.y - p.node.position.y) / p.radius) }.min { $0.1 < $1.1 }
        guard let shot = session.round.fire(distance: nearest.map { Double($0.1) }) else { return }
        let impact = aimPoint
        if soundEnabled { audio.play(shot.bullseye ? 1 : 0) }
        if !reduceMotion {
            recoil = 9
            muzzle.removeAllChildren()
            let flash = SKShapeNode(path: star(radius: 23, points: 7)); flash.fillColor = accent.withAlphaComponent(0.85); flash.strokeColor = .white; flash.lineWidth = 1; flash.glowWidth = dark ? 7 : 0; muzzle.addChild(flash)
            flash.run(.sequence([.group([.scale(to: 0.2, duration: 0.075), .fadeOut(withDuration: 0.075)]), .removeFromParent()]))
            let shell = SKShapeNode(rectOf: CGSize(width: 7, height: 3), cornerRadius: 1); shell.fillColor = color(0xDBB56C); shell.strokeColor = .clear; shell.position = CGPoint(x: weapon.position.x + 30, y: 50); effects.addChild(shell)
            shell.run(.sequence([.group([.moveBy(x: CGFloat.random(in: 45...90), y: -65, duration: 0.45), .rotate(byAngle: 5, duration: 0.45), .fadeOut(withDuration: 0.5)]), .removeFromParent()]))
        }
        if !reduceMotion {
            let tracer = CGMutablePath(); tracer.move(to: CGPoint(x: weapon.position.x, y: 96)); tracer.addLine(to: impact)
            let beam = line(tracer, color: (shot.hit ? accent : ink).withAlphaComponent(0.55), width: 1.5)
            effects.addChild(beam); beam.run(.sequence([.fadeOut(withDuration: 0.12), .removeFromParent()]))
            reticle.removeAllActions(); reticle.setScale(1.35); reticle.run(.scale(to: 1, duration: 0.10))
        }
        if shot.hit, let nearest {
            var plate = plates[nearest.0]
            let hole = SKShapeNode(circleOfRadius: 2.8); hole.fillColor = ink; hole.strokeColor = color(dark ? 0xEAF5F6 : 0xFFFFFF); hole.lineWidth = 1
            hole.position = CGPoint(x: impact.x - plate.node.position.x, y: impact.y - plate.node.position.y); plate.holes.addChild(hole)
            plate.hits += 1
            if !reduceMotion { plate.node.removeAction(forKey: "impact"); plate.node.run(.sequence([.rotate(toAngle: plate.hits % 2 == 0 ? 0.07 : -0.07, duration: 0.035), .rotate(toAngle: 0, duration: 0.13)]), withKey: "impact") }
            if plate.hits >= 5 {
                plate.hits = 0; plate.holes.removeAllChildren()
                if soundEnabled { audio.play(2) }
                shatter(at: plate.node.position, radius: plate.radius)
                banner(session.round.combo >= 10 ? "\(session.round.combo) HIT COMBO" : "TARGET BREAK", color: accent)

                if !reduceMotion { plate.node.run(.sequence([.scale(to: 0.08, duration: 0.07), .wait(forDuration: 0.1), .scale(to: 1.12, duration: 0.13), .scale(to: 1, duration: 0.1)])) }
            }
            plates[nearest.0] = plate
            hitEffect(at: impact, shot: shot)
        } else {
            let mark = SKShapeNode(circleOfRadius: 3); mark.position = impact; mark.fillColor = ink.withAlphaComponent(0.25); mark.strokeColor = .clear; effects.addChild(mark)
            mark.run(.sequence([.wait(forDuration: 0.35), .fadeOut(withDuration: 0.2), .removeFromParent()]))
        }
        session.publish()
    }
    private func hitEffect(at point: CGPoint, shot: TokenRangeRound.Shot) {
        let hue = shot.bullseye ? accent : secondary
        let ring = SKShapeNode(circleOfRadius: 8); ring.position = point; ring.strokeColor = hue; ring.lineWidth = 2; effects.addChild(ring)
        ring.run(.sequence([.group([.scale(to: reduceMotion ? 1 : 4, duration: 0.3), .fadeOut(withDuration: 0.3)]), .removeFromParent()]))
        effects.childNode(withName: "hit-score")?.removeFromParent()
        let label = SKLabelNode(fontNamed: "Menlo-Bold"); label.name = "hit-score"; label.text = shot.bullseye ? "BULLSEYE +\(shot.points)" : "+\(shot.points)"; label.fontSize = shot.bullseye ? 12 : 11; label.fontColor = hue
        label.position = CGPoint(x: point.x, y: point.y + 24); label.zPosition = 5; effects.addChild(label)
        label.run(.sequence([.group([.moveBy(x: 0, y: reduceMotion ? 0 : 27, duration: 0.55), .sequence([.wait(forDuration: 0.25), .fadeOut(withDuration: 0.3)])]), .removeFromParent()]))
        if !reduceMotion {
            for i in 0..<(shot.bullseye ? 16 : 9) {
                let angle = Double(i) / 9 * .pi * 2 + clock, distance = Double.random(in: 22...55)
                let spark = SKShapeNode(rectOf: CGSize(width: 4, height: 2)); spark.fillColor = hue; spark.strokeColor = .clear; spark.position = point; spark.zRotation = angle; effects.addChild(spark)
                spark.run(.sequence([.group([.moveBy(x: cos(angle) * distance, y: sin(angle) * distance, duration: 0.28), .fadeOut(withDuration: 0.28)]), .removeFromParent()]))
            }
        }
    }
    private func star(radius: CGFloat, points: Int) -> CGPath {
        let path = CGMutablePath()
        for i in 0..<(points * 2) {
            let angle = CGFloat(i) / CGFloat(points * 2) * .pi * 2, r = i % 2 == 0 ? radius : radius * 0.35
            let point = CGPoint(x: cos(angle) * r, y: sin(angle) * r)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath(); return path
    }
    private func shatter(at point: CGPoint, radius: CGFloat) {
        guard !reduceMotion else { return }
        for i in 0..<22 {
            let shard = SKShapeNode(path: star(radius: CGFloat.random(in: 3...10), points: 3)); shard.fillColor = i % 2 == 0 ? accent : secondary; shard.strokeColor = .clear; shard.position = point; effects.addChild(shard)
            let angle = Double(i) / 22 * .pi * 2, distance = Double.random(in: 45...125)
            shard.run(.sequence([.group([.moveBy(x: cos(angle) * distance, y: sin(angle) * distance - 30, duration: 0.55), .rotate(byAngle: 4, duration: 0.55), .fadeOut(withDuration: 0.55)]), .removeFromParent()]))
        }
        stage.removeAction(forKey: "shake")
        stage.run(.sequence([.moveBy(x: 2, y: -2, duration: 0.025), .moveBy(x: -4, y: 2, duration: 0.035), .move(to: .zero, duration: 0.06)]), withKey: "shake")
    }
    private func banner(_ text: String, color: NSColor) {
        effects.childNode(withName: "combo-banner")?.removeFromParent()
        let label = SKLabelNode(fontNamed: "Menlo-Bold"); label.name = "combo-banner"; label.text = text; label.fontSize = 20; label.fontColor = color; label.position = CGPoint(x: size.width / 2, y: size.height - 42); effects.addChild(label)
        label.setScale(reduceMotion ? 1 : 1.25); label.run(.sequence([.scale(to: 1, duration: 0.15), .wait(forDuration: 0.5), .fadeOut(withDuration: 0.25), .removeFromParent()]))
    }
    private func line(_ path: CGPath, color: NSColor, width: CGFloat = 1) -> SKShapeNode {
        let node = SKShapeNode(path: path); node.strokeColor = color; node.lineWidth = width; node.isAntialiased = true; return node
    }
    private func color(_ hex: Int) -> NSColor { NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
}
