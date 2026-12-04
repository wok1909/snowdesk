import SpriteKit

/// 작은 제설기. 오른쪽을 보고 그려지며, 원점은 바닥 중앙이다.
/// 왼쪽으로 갈 때는 xScale을 뒤집는다.
///
/// SKShapeNode는 매 프레임 외곽선을 다시 계산해서 비싸기 때문에,
/// 차체는 미리 비트맵으로 그려 두고 바퀴와 경광등만 별도 스프라이트로 움직인다.
final class PlowNode: SKNode {
    static let scale: CGFloat = 1.25
    /// 원점에서 삽날 앞면까지의 거리 (scale 적용 후)
    static let frontOffset: CGFloat = 27 * scale
    static let rearOffset: CGFloat = 28 * scale

    private var wheels: [SKNode] = []

    override init() {
        super.init()
        build()
        setScale(Self.scale)
    }

    required init?(coder: NSCoder) { fatalError() }

    var facing: CGFloat = 1 {
        didSet { xScale = facing * Self.scale }
    }

    func roll(by dx: CGFloat) {
        for wheel in wheels { wheel.zRotation -= dx / 7 * facing }
    }

    /// 차체 비트맵이 덮는 영역 (노드 좌표)
    private static let bodyRect = CGRect(x: -30, y: 0, width: 62, height: 50)

    private static let bodyTexture = Textures.make(bodyRect.size, scale: 2 * scale) { ctx, _ in
        ctx.translateBy(x: -bodyRect.minX, y: -bodyRect.minY)
        let outline = CGColor(gray: 0.12, alpha: 1)
        ctx.setStrokeColor(outline)
        ctx.setLineWidth(1)

        // 삽날을 차체에 연결하는 팔
        ctx.setFillColor(CGColor(gray: 0.45, alpha: 1))
        ctx.fill(CGRect(x: 12, y: 11, width: 9, height: 5))

        // 차체
        let body = CGPath(roundedRect: CGRect(x: -27, y: 8, width: 41, height: 20),
                          cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(CGColor(red: 0.86, green: 0.16, blue: 0.16, alpha: 1))
        ctx.addPath(body)
        ctx.drawPath(using: .fillStroke)

        // 운전석과 창문
        let cab = CGPath(roundedRect: CGRect(x: -24, y: 27, width: 20, height: 17),
                         cornerWidth: 3, cornerHeight: 3, transform: nil)
        ctx.setFillColor(CGColor(red: 0.78, green: 0.12, blue: 0.12, alpha: 1))
        ctx.addPath(cab)
        ctx.drawPath(using: .fillStroke)
        ctx.setFillColor(CGColor(red: 0.7, green: 0.88, blue: 1, alpha: 1))
        ctx.addPath(CGPath(roundedRect: CGRect(x: -15, y: 31, width: 9, height: 9),
                           cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
        ctx.fillPath()

        // 삽날 (살짝 휜 모양)
        let blade = CGMutablePath()
        blade.move(to: CGPoint(x: 19, y: 1))
        blade.addLine(to: CGPoint(x: 27, y: 1))
        blade.addQuadCurve(to: CGPoint(x: 29, y: 31), control: CGPoint(x: 22, y: 14))
        blade.addLine(to: CGPoint(x: 23, y: 30))
        blade.addQuadCurve(to: CGPoint(x: 19, y: 1), control: CGPoint(x: 17, y: 15))
        blade.closeSubpath()
        ctx.setFillColor(CGColor(red: 1, green: 0.78, blue: 0.12, alpha: 1))
        ctx.addPath(blade)
        ctx.drawPath(using: .fillStroke)
    }

    private static let wheelTexture = Textures.make(CGSize(width: 15, height: 15), scale: 2 * scale) { ctx, rect in
        ctx.setFillColor(CGColor(gray: 0.15, alpha: 1))
        ctx.fillEllipse(in: rect)
        ctx.setFillColor(CGColor(gray: 0.7, alpha: 1))
        ctx.fill(CGRect(x: rect.midX - 3, y: rect.midY - 1, width: 6, height: 2))
    }

    private func build() {
        let body = SKSpriteNode(texture: Self.bodyTexture, size: Self.bodyRect.size)
        body.anchorPoint = CGPoint(x: -Self.bodyRect.minX / Self.bodyRect.width,
                                   y: -Self.bodyRect.minY / Self.bodyRect.height)
        addChild(body)

        // 지붕 경광등
        let amber = NSColor(calibratedRed: 1, green: 0.65, blue: 0.1, alpha: 1)
        let beacon = SKSpriteNode(texture: Textures.dot, size: CGSize(width: 6, height: 6))
        beacon.position = CGPoint(x: -14, y: 47)
        beacon.color = amber
        beacon.colorBlendFactor = 1
        let beaconGlow = SKSpriteNode(texture: Textures.glow, size: CGSize(width: 26, height: 26))
        beaconGlow.color = amber
        beaconGlow.colorBlendFactor = 1
        beaconGlow.blendMode = .add
        beacon.addChild(beaconGlow)
        beacon.zPosition = 1
        addChild(beacon)
        beacon.run(.repeatForever(.sequence([
            .fadeAlpha(to: 1, duration: 0.15),
            .wait(forDuration: 0.25),
            .fadeAlpha(to: 0.25, duration: 0.3),
        ])))

        // 바퀴
        for x: CGFloat in [-17, 4] {
            let wheel = SKSpriteNode(texture: Self.wheelTexture, size: CGSize(width: 15, height: 15))
            wheel.position = CGPoint(x: x, y: 7.5)
            wheel.zPosition = 1
            addChild(wheel)
            wheels.append(wheel)
        }
    }
}
