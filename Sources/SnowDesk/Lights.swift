import AppKit
import SpriteKit

/// 화면 위쪽에 매다는 조명. 다른 창 앞이나 뒤에 둘 수 있도록 눈과 다른 창(화면 위쪽 띠)에 그린다.
final class LightsScene: SKScene {
    var config = SnowConfig() {
        didSet { applyConfig(old: oldValue) }
    }

    private let lights = SKNode()
    /// 이 띠 맨 위에서 메뉴바 아래까지의 높이. 전선은 메뉴바 바로 아래에 건다.
    private let menuBarHeight: CGFloat

    init(size: CGSize, menuBarHeight: CGFloat) {
        self.menuBarHeight = menuBarHeight
        super.init(size: size)
        backgroundColor = .clear
        scaleMode = .fill
        addChild(lights)
        buildLights()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func applyConfig(old: SnowConfig) {
        lights.isHidden = !config.lightsOn
        lights.speed = CGFloat(config.twinkleSpeed)
        if old.bulbSpacing != config.bulbSpacing || old.lightBrightness != config.lightBrightness
            || old.lightTheme != config.lightTheme || old.ornamentScale != config.ornamentScale {
            buildLights()
        }
    }

    // MARK: 조명

    private func buildLights() {
        lights.removeAllChildren()
        let top = size.height - menuBarHeight
        let palette: [NSColor] = [
            NSColor(calibratedRed: 1, green: 0.22, blue: 0.2, alpha: 1),
            NSColor(calibratedRed: 0.25, green: 0.95, blue: 0.35, alpha: 1),
            NSColor(calibratedRed: 1, green: 0.8, blue: 0.2, alpha: 1),
            NSColor(calibratedRed: 0.3, green: 0.6, blue: 1, alpha: 1),
            NSColor(calibratedRed: 1, green: 0.4, blue: 0.85, alpha: 1),
        ]

        // 전선은 span 간격으로 매달린 포물선들
        let segments = max(1, Int((size.width / 240).rounded()))
        let span = size.width / CGFloat(segments)
        let sag: CGFloat = 24
        func curve(_ x: CGFloat) -> (y: CGFloat, angle: CGFloat) {
            let t = (x.truncatingRemainder(dividingBy: span)) / span
            let y = top - 4 * sag * t * (1 - t)
            let slope = -4 * sag * (1 - 2 * t) / span
            return (y, atan(slope))
        }

        // 전선은 한 번만 비트맵으로 그린다 (SKShapeNode는 매 프레임 외곽선을 다시 계산한다)
        let wireSize = CGSize(width: size.width, height: sag + 6)
        let wireTexture = Textures.make(wireSize) { ctx, rect in
            ctx.setStrokeColor(CGColor(red: 0.08, green: 0.22, blue: 0.1, alpha: 1))
            ctx.setLineWidth(2)
            ctx.setLineJoin(.round)
            var x: CGFloat = 0
            ctx.move(to: CGPoint(x: 0, y: rect.height - 3))
            while x <= rect.width {
                ctx.addLine(to: CGPoint(x: x, y: curve(x).y - top + rect.height - 3))
                x += 3
            }
            ctx.strokePath()
        }
        let wireNode = SKSpriteNode(texture: wireTexture, size: wireSize)
        wireNode.anchorPoint = CGPoint(x: 0, y: 1)
        wireNode.position = CGPoint(x: 0, y: top + 3)
        lights.addChild(wireNode)
        var x: CGFloat = 0

        // 크리스마스 테마는 장식과 작은 전구를 번갈아 매단다. 장식 종류는 섞어서 고르게 돌린다.
        let christmas = config.lightTheme == .christmas
        let spacing = CGFloat(config.bulbSpacing) * (christmas ? max(1, CGFloat(config.ornamentScale) * 0.8) : 1)
        var ornaments = Ornament.allCases.shuffled()
        var index = 0
        x = spacing / 2
        while x < size.width {
            let (y, angle) = curve(x)
            let holder = SKNode()
            holder.position = CGPoint(x: x, y: y)
            holder.zRotation = angle
            if christmas && index % 2 == 0 {
                if ornaments.isEmpty { ornaments = Ornament.allCases.shuffled() }
                holder.addChild(makeOrnament(ornaments.removeLast()))
            } else {
                holder.addChild(makeBulb(color: palette[index % palette.count], scale: christmas ? 0.8 : 1))
            }
            lights.addChild(holder)
            x += spacing
            index += 1
        }
    }

    private func makeBulb(color: NSColor, scale: CGFloat) -> SKNode {
        let node = SKNode()
        node.setScale(scale)
        let socket = SKSpriteNode(color: NSColor(calibratedRed: 0.1, green: 0.25, blue: 0.12, alpha: 1),
                                  size: CGSize(width: 6, height: 6))
        socket.position = CGPoint(x: 0, y: -3)
        node.addChild(socket)

        let lamp = SKNode()
        let glowAlpha = CGFloat(config.lightBrightness)
        if glowAlpha > 0 {
            let glow = SKSpriteNode(texture: Textures.glow)
            glow.size = CGSize(width: 48, height: 48)
            glow.position = CGPoint(x: 0, y: -14)
            glow.color = color
            glow.colorBlendFactor = 1
            glow.blendMode = .add
            glow.alpha = glowAlpha
            glow.zPosition = -1
            lamp.addChild(glow)
        }

        let bulb = SKSpriteNode(texture: Textures.bulb)
        bulb.size = CGSize(width: 10, height: 15)
        bulb.position = CGPoint(x: 0, y: -13)
        bulb.color = color
        bulb.colorBlendFactor = 1
        lamp.addChild(bulb)

        let shine = SKSpriteNode(texture: Textures.highlight)
        shine.size = CGSize(width: 4, height: 6)
        shine.position = CGPoint(x: -1.5, y: -11)
        shine.zPosition = 1
        lamp.addChild(shine)

        node.addChild(lamp)
        lamp.run(.repeatForever(.sequence([
            .wait(forDuration: .random(in: 0.4...3)),
            .fadeAlpha(to: .random(in: 0.25...0.5), duration: .random(in: 0.08...0.4)),
            .wait(forDuration: .random(in: 0.1...0.8)),
            .fadeAlpha(to: 1, duration: .random(in: 0.08...0.4)),
        ])))
        return node
    }

    /// 짧은 끈에 매달려 천천히 흔들리는 장식. 뒤에 은은한 빛, 루돌프 코·별은 따로 빛나며 깜빡인다.
    private func makeOrnament(_ kind: Ornament) -> SKNode {
        let scale = CGFloat(config.ornamentScale)
        let swing = SKNode()

        let string = SKSpriteNode(color: NSColor(calibratedRed: 0.08, green: 0.22, blue: 0.1, alpha: 1),
                                  size: CGSize(width: 1, height: 6))
        string.anchorPoint = CGPoint(x: 0.5, y: 1)
        swing.addChild(string)

        let size = CGSize(width: kind.size.width * scale, height: kind.size.height * scale)
        let glowAlpha = CGFloat(config.lightBrightness)
        if glowAlpha > 0 {
            let glow = SKSpriteNode(texture: Textures.glow)
            glow.size = CGSize(width: size.width * 1.9, height: size.width * 1.9)
            glow.position = CGPoint(x: 0, y: -6 - size.height / 2)
            glow.color = NSColor(calibratedRed: 1, green: 0.85, blue: 0.6, alpha: 1)
            glow.colorBlendFactor = 1
            glow.blendMode = .add
            glow.alpha = glowAlpha * 0.35
            glow.zPosition = -1
            swing.addChild(glow)
        }

        let sprite = SKSpriteNode(texture: kind.texture, size: size)
        sprite.anchorPoint = CGPoint(x: 0.5, y: 1)
        sprite.position = CGPoint(x: 0, y: -5)
        swing.addChild(sprite)

        if let spot = kind.glowSpot {
            // 그림 상자 좌표 → 스프라이트 좌표 (위 가운데 기준)
            let p = CGPoint(x: (spot.point.x - kind.size.width / 2) * scale,
                            y: -5 - (kind.size.height - spot.point.y) * scale)
            let shine = SKSpriteNode(texture: Textures.glow)
            shine.size = CGSize(width: 22 * scale, height: 22 * scale)
            shine.position = p
            shine.color = spot.color
            shine.colorBlendFactor = 1
            shine.blendMode = .add
            shine.zPosition = 1
            swing.addChild(shine)
            shine.run(.repeatForever(.sequence([
                .fadeAlpha(to: 1, duration: .random(in: 0.4...0.8)),
                .fadeAlpha(to: 0.25, duration: .random(in: 0.4...0.8)),
            ])))
        }

        // 진자처럼 좌우로 살짝 흔들린다
        let amplitude = CGFloat.random(in: 0.08...0.16)
        let period = Double.random(in: 1.4...2.2)
        swing.zRotation = .random(in: -amplitude...amplitude)
        let toRight = SKAction.rotate(toAngle: amplitude, duration: period / 2)
        let toLeft = SKAction.rotate(toAngle: -amplitude, duration: period / 2)
        toRight.timingMode = .easeInEaseOut
        toLeft.timingMode = .easeInEaseOut
        swing.run(.repeatForever(.sequence([toRight, toLeft])))
        return swing
    }
}
