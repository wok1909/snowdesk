import AppKit
import SpriteKit

/// 마우스로 쓰는 도구
enum SnowTool: Int, CaseIterable {
    /// 커서를 갖다 대면 쌓인 눈이 밀린다 (클릭하지 않음)
    case hand
    /// 눈 위에서 끌면 눈덩이가 굴러가며 커지고, 눈덩이를 들어 다른 눈덩이 위에 놓으면 눈사람이 된다
    case glove
    /// 눈 위를 클릭하면 그 자리 눈으로 눈오리를 만든다
    case duck

    var title: String {
        switch self {
        case .hand: "손 (쌓인 눈 밀기)"
        case .glove: "장갑 (눈덩이·눈사람)"
        case .duck: "눈오리 집게"
        }
    }
}

/// 눈덩이와 눈오리. 바닥·창 윗변·다른 눈덩이 위에 놓이고, 받침이 없으면 떨어진다.
final class SnowObject {
    enum Kind { case ball, duck }

    let kind: Kind
    let node = SKNode()
    /// 굴러갈 때 돌아가는 몸통 (장식은 node에 붙여 돌지 않게 한다)
    let body: SKSpriteNode
    /// 눈사람 얼굴·팔·단추
    let decor = SKNode()
    /// 눈덩이 중심 / 눈오리 바닥 가운데 (장면 좌표)
    var pos: CGPoint
    var vy: CGFloat = 0
    /// 눈 부피 (pt²). 눈덩이 반지름이 여기서 나온다.
    var area: CGFloat
    /// 지금 받치고 있는 면 (눈덩이 위에 있거나 떨어지는 중이면 nil)
    weak var restingSurface: SnowSurface?
    /// 지금 받치고 있는 눈덩이
    weak var restingOn: SnowObject?
    var resting = false
    var carried = false
    var decorKey = -1

    init(kind: Kind, pos: CGPoint, area: CGFloat) {
        self.kind = kind
        self.pos = pos
        self.area = area
        switch kind {
        case .ball:
            body = SKSpriteNode(texture: ToyTextures.ball)
        case .duck:
            body = SKSpriteNode(texture: ToyTextures.duck)
            body.anchorPoint = CGPoint(x: 0.5, y: 0)
            body.size = ToyTextures.duckSize
            if Bool.random() { body.xScale = -1 }
        }
        // 렌더러가 같은 깊이의 형제 순서를 보장하지 않으므로 장식이 몸통 위에 오도록 깊이를 준다
        decor.zPosition = 1
        node.addChild(body)
        node.addChild(decor)
        updateSize()
    }

    var radius: CGFloat { kind == .ball ? sqrt(area / .pi) : ToyTextures.duckSize.width / 2 }
    /// 바닥 y
    var bottom: CGFloat { kind == .ball ? pos.y - radius : pos.y }
    /// 꼭대기 y (위에 다른 것이 놓이는 높이)
    var top: CGFloat { kind == .ball ? pos.y + radius : pos.y + ToyTextures.duckSize.height }

    func updateSize() {
        if kind == .ball {
            let d = radius * 2
            body.size = CGSize(width: d, height: d)
        }
        node.position = pos
    }

    func contains(_ p: CGPoint, margin: CGFloat = 4) -> Bool {
        switch kind {
        case .ball:
            return hypot(p.x - pos.x, p.y - pos.y) < radius + margin
        case .duck:
            let s = ToyTextures.duckSize
            return CGRect(x: pos.x - s.width / 2, y: pos.y, width: s.width, height: s.height)
                .insetBy(dx: -margin, dy: -margin).contains(p)
        }
    }
}

/// 장갑·눈오리 집게로 만드는 눈덩이, 눈사람, 눈오리를 관리한다.
final class SnowToys {
    let root = SKNode()
    private let cursor = SKSpriteNode()
    private(set) var objects: [SnowObject] = []

    var tool: SnowTool = .hand {
        didSet { updateCursorTexture() }
    }

    private let ground: SnowSurface
    var ledges: [SnowSurface] = []
    /// 눈가루를 날리는 함수 (장면의 눈송이 시스템을 빌려 쓴다)
    var spray: (_ mass: CGFloat, _ from: CGPoint, _ dir: CGFloat) -> Void = { _, _, _ in }
    /// 부서진 눈사람·눈오리를 눈으로 되돌리는 함수: (부피 pt², 중심, 반지름)
    var burst: (_ area: CGFloat, _ center: CGPoint, _ radius: CGFloat) -> Void = { _, _, _ in }

    private var held: SnowObject?
    private var grabOffset = CGPoint.zero
    private var pointer: CGPoint?
    private var pressing = false

    private let gravity: CGFloat = 900
    private let maxBallRadius: CGFloat = 90
    private let duckArea: CGFloat = 230

    init(ground: SnowSurface) {
        self.ground = ground
        root.zPosition = 8
        cursor.zPosition = 30
        cursor.isHidden = true
        root.addChild(cursor)
    }

    var isAnimating: Bool {
        held != nil || objects.contains { !$0.resting } || tool != .hand
    }

    func clear() {
        for object in objects { object.node.removeFromParent() }
        objects = []
        held = nil
    }

    // MARK: 받침 찾기

    /// x 위치에서 bottom 높이 근처 아래에 있는 가장 높은 받침
    private func support(for object: SnowObject, at x: CGFloat)
        -> (y: CGFloat, surface: SnowSurface?, ball: SnowObject?) {
        // 이미 눈덩이 위에 놓여 있으면, 가로로 크게 어긋나지 않는 한 계속 그 위에 붙어 있다
        if let below = object.restingOn, objects.contains(where: { $0 === below }), !below.carried,
           abs(x - below.pos.x) < below.radius * 0.75 {
            return (below.top, nil, below)
        }
        let tolerance: CGFloat = 6
        let bottom = object.bottom
        var best: (y: CGFloat, surface: SnowSurface?, ball: SnowObject?) = (ground.height(at: x), ground, nil)
        for ledge in ledges where x >= ledge.originX && x < ledge.originX + ledge.width {
            if let top = ledge.surfaceY(at: x), top <= bottom + tolerance, top > best.y {
                best = (top, ledge, nil)
            }
        }
        for other in objects where other !== object && other.kind == .ball && !other.carried
            && other.pos.y < object.pos.y && abs(x - other.pos.x) < other.radius * 0.75 {
            if other.top <= bottom + tolerance, other.top > best.y {
                best = (other.top, nil, other)
            }
        }
        return best
    }

    /// 눈 표면 근처의 점인지 (도구를 들고 있을 때 클릭을 가로챌지 판단)
    private func surfaceNear(_ p: CGPoint) -> (surface: SnowSurface, top: CGFloat)? {
        var found: (surface: SnowSurface, top: CGFloat)?
        for surface in [ground] + ledges where p.x >= surface.originX && p.x < surface.originX + surface.width {
            guard let top = surface.surfaceY(at: p.x), surface.height(at: p.x) > 1.5,
                  p.y > top - 12, p.y < top + 36 else { continue }
            if found == nil || top > found!.top { found = (surface, top) }
        }
        return found
    }

    // MARK: 마우스

    /// 도구를 들고 있고, 눈이나 눈덩이·눈오리 근처일 때만 클릭을 받는다
    func wantsMouse(at p: CGPoint) -> Bool {
        guard tool != .hand else { return false }
        if held != nil || pressing { return true }
        if objects.contains(where: { $0.contains(p, margin: 6) }) { return true }
        return surfaceNear(p) != nil
    }

    func updatePointer(_ p: CGPoint?) {
        pointer = p
    }

    func pointerDown(at p: CGPoint) {
        guard tool != .hand else { return }
        pressing = true
        switch tool {
        case .glove:
            if let ball = objects.last(where: { $0.kind == .ball && $0.contains(p, margin: 6) }) {
                grab(ball, at: p)
            } else if let (surface, top) = surfaceNear(p) {
                startBall(on: surface, at: CGPoint(x: p.x, y: top))
            }
        case .duck:
            if let (surface, top) = surfaceNear(p) {
                makeDuck(on: surface, at: CGPoint(x: p.x, y: top))
            }
        case .hand:
            break
        }
    }

    func pointerDragged(to p: CGPoint) {
        pointer = p
    }

    func pointerUp() {
        pressing = false
        if let ball = held {
            ball.carried = false
            ball.resting = false
            held = nil
        }
    }

    private func grab(_ ball: SnowObject, at p: CGPoint) {
        held = ball
        grabOffset = CGPoint(x: p.x - ball.pos.x, y: p.y - ball.pos.y)
        // 위에 놓인 것이 있으면 떼어 내 떨어지게 한다
        for other in objects where other.restingOn === ball { other.resting = false; other.restingOn = nil }
    }

    // MARK: 눈 퍼 오기

    /// x 주변 halfWidth 안의 눈을 최대 area(pt²)만큼 고르게 덜어 내고, 실제로 덜어 낸 양을 돌려준다
    private func takeSnow(from surface: SnowSurface, around x: CGFloat, halfWidth: CGFloat,
                          area: CGFloat) -> CGFloat {
        let i0 = max(0, surface.column(x - halfWidth)), i1 = min(surface.count - 1, surface.column(x + halfWidth))
        guard i0 <= i1 else { return 0 }
        var available: CGFloat = 0
        for i in i0...i1 where surface.visible[i] { available += surface.heights[i] }
        available *= SnowSurface.colWidth
        guard available > 0 else { return 0 }
        let fraction = min(1, area / available)
        for i in i0...i1 where surface.visible[i] { surface.heights[i] -= surface.heights[i] * fraction }
        surface.markChanged()
        return available * fraction
    }

    private func startBall(on surface: SnowSurface, at p: CGPoint) {
        let seed: CGFloat = .pi * 6 * 6
        let taken = takeSnow(from: surface, around: p.x, halfWidth: 10, area: seed)
        guard taken > seed * 0.4 else {
            spray(taken, p, 0)
            return
        }
        let ball = SnowObject(kind: .ball, pos: p, area: taken)
        ball.pos.y = surface.surfaceY(at: p.x).map { $0 + ball.radius } ?? p.y + ball.radius
        ball.updateSize()
        add(ball)
        grab(ball, at: CGPoint(x: ball.pos.x, y: ball.pos.y))
        grabOffset = .zero
    }

    private func makeDuck(on surface: SnowSurface, at p: CGPoint) {
        let taken = takeSnow(from: surface, around: p.x, halfWidth: 18, area: duckArea)
        guard taken > duckArea * 0.6 else {
            // 눈이 모자라면 퍼 온 눈을 가루로 날려 보낸다
            spray(taken, p, 0)
            return
        }
        let duck = SnowObject(kind: .duck, pos: CGPoint(x: p.x, y: surface.surfaceY(at: p.x) ?? p.y), area: taken)
        add(duck)
        duck.node.setScale(0.3)
        let pop = SKAction.scale(to: 1.12, duration: 0.12)
        pop.timingMode = .easeOut
        duck.node.run(.sequence([pop, .scale(to: 1, duration: 0.08)]))
        cursor.run(.sequence([.scaleY(to: 0.7, duration: 0.06), .scaleY(to: 1, duration: 0.1)]))
    }

    private func add(_ object: SnowObject) {
        objects.append(object)
        root.addChild(object.node)
    }

    // MARK: 제설기

    /// 제설기 삽날에 닿은 바닥 위의 눈덩이·눈오리를 부순다. 위에 쌓인 것까지 눈사람 전체가 함께 부서진다.
    /// 부서진 눈은 burst로 넘겨 장면이 눈가루와 쌓인 눈으로 되돌린다.
    func crumbleAhead(frontX: CGFloat, plowX: CGFloat, dir: CGFloat) {
        var victims: [SnowObject] = []
        for object in objects where object.restingSurface === ground && object !== held && !object.carried {
            let half = object.kind == .ball ? object.radius : ToyTextures.duckSize.width / 2
            // 제설기 앞쪽에 있고, 삽날 쪽 가장자리가 삽날 선에 닿은 것
            guard dir * (object.pos.x - plowX) > 0, dir * (object.pos.x - dir * half - frontX) < 0 else { continue }
            collectStack(object, into: &victims)
        }
        guard !victims.isEmpty else { return }
        for victim in victims {
            let center = victim.kind == .ball
                ? victim.pos
                : CGPoint(x: victim.pos.x, y: victim.pos.y + ToyTextures.duckSize.height / 2)
            burst(victim.area, center, victim.radius)
            victim.node.removeFromParent()
        }
        objects.removeAll { object in victims.contains { $0 === object } }
    }

    private func collectStack(_ object: SnowObject, into list: inout [SnowObject]) {
        guard !list.contains(where: { $0 === object }) else { return }
        list.append(object)
        for other in objects where other.restingOn === object { collectStack(other, into: &list) }
    }

    private func lift(above object: SnowObject, by dy: CGFloat) {
        for other in objects where other.restingOn === object {
            other.pos.y += dy
            other.updateSize()
            lift(above: other, by: dy)
        }
    }

    // MARK: 프레임

    func update(dt: CGFloat) {
        if let ball = held { drive(ball, dt: dt) }

        for object in objects where !object.carried {
            let s = support(for: object, at: object.pos.x)
            let bottom = object.bottom
            if bottom > s.y + 0.5 {
                // 받침보다 떠 있으면 떨어진다
                object.resting = false
                object.restingSurface = nil
                object.restingOn = nil
                object.vy -= gravity * dt
                object.pos.y += object.vy * dt
                if object.bottom <= s.y { land(object, on: s) }
            } else {
                land(object, on: s)
            }
            // 쌓인 눈덩이는 아래 눈덩이 가운데로 조금씩 맞춘다
            if let below = object.restingOn {
                object.pos.x += (below.pos.x - object.pos.x) * min(1, 6 * dt)
            }
            object.updateSize()
        }
        // 화면 아래로 빠진 것은 정리한다
        objects.removeAll { object in
            guard object.pos.y < -200 else { return false }
            object.node.removeFromParent()
            return true
        }
        updateSnowmen()
        updateCursor()
    }

    private func land(_ object: SnowObject, on s: (y: CGFloat, surface: SnowSurface?, ball: SnowObject?)) {
        let dy = s.y - object.bottom
        object.pos.y += dy
        // 받침이 올라가면 (예: 제설기 앞 둔덕에 올라탐) 위에 쌓인 것도 같이 올린다
        if dy > 0 { lift(above: object, by: dy) }
        object.vy = 0
        object.resting = true
        object.restingSurface = s.surface
        object.restingOn = s.ball
    }

    /// 잡고 있는 눈덩이: 커서가 받침보다 한참 위면 들고 다니고, 아니면 커서 쪽으로 굴리며 눈을 묻혀 키운다
    private func drive(_ ball: SnowObject, dt: CGFloat) {
        guard let p = pointer else { return }
        let target = CGPoint(x: p.x - grabOffset.x, y: p.y - grabOffset.y)
        let s = support(for: ball, at: target.x)
        let lifted = target.y - ball.radius > s.y + ball.radius + 20

        if lifted {
            ball.carried = true
            ball.resting = false
            ball.pos = CGPoint(x: min(max(target.x, ball.radius), ground.width - ball.radius), y: target.y)
            ball.vy = 0
            ball.updateSize()
            return
        }

        if ball.carried {
            // 들고 있다가 내려놓는 중이면 바로 굴리기로 돌아간다
            ball.carried = false
            ball.resting = false
        }
        let maxStep = 500 * dt
        // 화면 밖으로 굴러 나가지 않게 가장자리에서 멈춘다
        let targetX = min(max(target.x, ball.radius), ground.width - ball.radius)
        let dx = min(max(targetX - ball.pos.x, -maxStep), maxStep)
        guard abs(dx) > 0.05 else { return }
        let oldX = ball.pos.x
        ball.pos.x += dx
        ball.body.zRotation -= dx / ball.radius

        // 굴러간 자리(접점)의 눈을 묻혀 온다. 지나간 자리에는 파인 자국이 남는다.
        if let surface = ball.restingSurface, ball.radius < maxBallRadius {
            // 면 밖으로 나간 부분은 잘라 낸다 (잘라 낸 범위가 비면 건너뛴다)
            let i0 = max(0, surface.column(min(oldX, ball.pos.x)))
            let i1 = min(surface.count - 1, surface.column(max(oldX, ball.pos.x)))
            var gained: CGFloat = 0
            for i in stride(from: i0, through: i1, by: 1) where surface.visible[i] {
                let take = surface.heights[i] * 0.7
                surface.heights[i] -= take
                gained += take * SnowSurface.colWidth
            }
            if gained > 0 {
                surface.markChanged()
                ball.area += gained
            }
        }
        ball.updateSize()
    }

    /// 눈덩이 위에 눈덩이가 놓이면 눈사람이 된다: 맨 위에는 얼굴, 그 아래에는 팔과 단추
    private func updateSnowmen() {
        for ball in objects where ball.kind == .ball {
            let above = objects.first { $0.kind == .ball && $0.restingOn === ball && $0.resting }
            let aboveIsHead = above.map { head in
                !objects.contains { $0.kind == .ball && $0.restingOn === head && $0.resting }
            } ?? false
            let onBall = ball.restingOn != nil && ball.resting
            // 0: 장식 없음, 1: 얼굴(맨 위), 2: 팔·단추(머리 바로 아래)
            let key = onBall && above == nil ? 1 : (aboveIsHead ? 2 : 0)
            // 크기가 많이 변하면 다시 그린다
            let sizeKey = key * 1000 + Int(ball.radius)
            guard sizeKey != ball.decorKey else { continue }
            ball.decorKey = sizeKey
            ball.decor.removeAllChildren()
            let r = ball.radius
            if key == 1 {
                for side in [-1.0, 1.0] {
                    let eye = SKSpriteNode(texture: Textures.dot, size: CGSize(width: r * 0.18, height: r * 0.18))
                    eye.color = .black
                    eye.colorBlendFactor = 1
                    eye.position = CGPoint(x: side * r * 0.3, y: r * 0.25)
                    ball.decor.addChild(eye)
                }
                let nose = SKSpriteNode(texture: ToyTextures.carrot, size: CGSize(width: r * 0.6, height: r * 0.2))
                nose.anchorPoint = CGPoint(x: 0, y: 0.5)
                nose.position = CGPoint(x: 0, y: r * 0.02)
                ball.decor.addChild(nose)
                for k in 0..<5 {
                    let a = CGFloat.pi * (1.2 + 0.15 * CGFloat(k))
                    let dot = SKSpriteNode(texture: Textures.dot, size: CGSize(width: r * 0.09, height: r * 0.09))
                    dot.color = .black
                    dot.colorBlendFactor = 1
                    dot.position = CGPoint(x: cos(a) * r * 0.45, y: sin(a) * r * 0.45 - r * 0.02)
                    ball.decor.addChild(dot)
                }
            } else if key == 2 {
                for side in [-1.0, 1.0] {
                    let arm = SKSpriteNode(texture: ToyTextures.twig, size: CGSize(width: r * 1.1, height: r * 0.5))
                    arm.anchorPoint = CGPoint(x: 0, y: 0.3)
                    arm.position = CGPoint(x: side * r * 0.8, y: r * 0.2)
                    arm.xScale = side
                    arm.zRotation = side * 0.35
                    ball.decor.addChild(arm)
                }
                for k in 0..<3 {
                    let button = SKSpriteNode(texture: Textures.dot, size: CGSize(width: r * 0.13, height: r * 0.13))
                    button.color = .black
                    button.colorBlendFactor = 1
                    button.position = CGPoint(x: 0, y: r * (0.4 - 0.35 * CGFloat(k)))
                    ball.decor.addChild(button)
                }
            }
        }
    }

    // MARK: 도구 커서

    private func updateCursorTexture() {
        switch tool {
        case .hand:
            cursor.isHidden = true
        case .glove:
            cursor.texture = ToyTextures.glove
            cursor.size = ToyTextures.gloveSize
            cursor.anchorPoint = CGPoint(x: 0.35, y: 0.1)
        case .duck:
            cursor.texture = ToyTextures.tongs
            cursor.size = ToyTextures.tongsSize
            // 오리 틀 가운데가 커서에 오도록
            cursor.anchorPoint = CGPoint(x: 0.18, y: 0.4)
        }
    }

    private func updateCursor() {
        guard tool != .hand, let p = pointer else {
            cursor.isHidden = true
            return
        }
        cursor.isHidden = false
        cursor.position = CGPoint(x: p.x + 6, y: p.y - 6)
    }
}

/// 눈덩이·눈오리·도구 그림
enum ToyTextures {
    static let duckSize = CGSize(width: 26, height: 20)
    static let gloveSize = CGSize(width: 20, height: 24)
    static let tongsSize = CGSize(width: 56, height: 26)

    private static let snowLight = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    private static let snowShade = CGColor(red: 0.8, green: 0.86, blue: 0.95, alpha: 1)

    /// 둥근 눈덩이. 굴러갈 때 돌아가는 게 보이도록 작은 얼룩을 넣는다.
    static let ball = Textures.make(CGSize(width: 64, height: 64)) { ctx, rect in
        ctx.addEllipse(in: rect.insetBy(dx: 1, dy: 1))
        ctx.clip()
        let colors = [snowLight, snowLight, snowShade] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors,
                              locations: [0, 0.45, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 24, y: 42), startRadius: 0,
                                   endCenter: CGPoint(x: 32, y: 32), endRadius: 33, options: [.drawsAfterEndLocation])
        }
        ctx.setFillColor(CGColor(red: 0.78, green: 0.84, blue: 0.93, alpha: 0.7))
        for (x, y, r) in [(18.0, 20.0, 2.5), (40.0, 46.0, 2.0), (46.0, 22.0, 3.0), (28.0, 34.0, 1.5),
                          (22.0, 50.0, 1.8), (36.0, 12.0, 2.2)] {
            ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
    }

    /// 눈오리 (오른쪽을 보고 앉아 있다)
    static let duck = Textures.make(duckSize, scale: 3) { ctx, _ in
        func blob(_ rect: CGRect) {
            ctx.fillEllipse(in: rect)
        }
        // 그림자 쪽 윤곽을 먼저 조금 크게 칠해 테두리처럼 보이게 한다
        ctx.setFillColor(snowShade)
        blob(CGRect(x: 0.5, y: 0.5, width: 20, height: 12))
        blob(CGRect(x: 12.5, y: 8.5, width: 10, height: 10))
        ctx.setFillColor(snowLight)
        blob(CGRect(x: 1.2, y: 1.2, width: 18.6, height: 10.6))
        blob(CGRect(x: 13.2, y: 9.2, width: 8.6, height: 8.6))
        // 꼬리
        ctx.move(to: CGPoint(x: 1.5, y: 6))
        ctx.addLine(to: CGPoint(x: 0, y: 11))
        ctx.addLine(to: CGPoint(x: 5, y: 8))
        ctx.closePath()
        ctx.fillPath()
        // 부리
        ctx.setFillColor(CGColor(red: 0.93, green: 0.95, blue: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 20, y: 11, width: 5.5, height: 3.2))
        // 날개 자국과 눈
        ctx.setStrokeColor(snowShade)
        ctx.setLineWidth(0.8)
        ctx.addArc(center: CGPoint(x: 9, y: 7), radius: 4, startAngle: .pi * 0.1, endAngle: .pi * 0.9, clockwise: false)
        ctx.strokePath()
        ctx.setFillColor(CGColor(red: 0.6, green: 0.68, blue: 0.8, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 18, y: 14, width: 1.4, height: 1.4))
    }

    static let carrot = Textures.make(CGSize(width: 30, height: 10)) { ctx, _ in
        ctx.setFillColor(CGColor(red: 1, green: 0.5, blue: 0.1, alpha: 1))
        ctx.move(to: CGPoint(x: 0, y: 1))
        ctx.addLine(to: CGPoint(x: 30, y: 5))
        ctx.addLine(to: CGPoint(x: 0, y: 9))
        ctx.closePath()
        ctx.fillPath()
    }

    static let twig = Textures.make(CGSize(width: 40, height: 18)) { ctx, _ in
        ctx.setStrokeColor(CGColor(red: 0.4, green: 0.25, blue: 0.12, alpha: 1))
        ctx.setLineCap(.round)
        ctx.setLineWidth(2.2)
        ctx.move(to: CGPoint(x: 1, y: 5))
        ctx.addLine(to: CGPoint(x: 38, y: 9))
        ctx.move(to: CGPoint(x: 26, y: 8))
        ctx.addLine(to: CGPoint(x: 33, y: 16))
        ctx.move(to: CGPoint(x: 30, y: 8.5))
        ctx.addLine(to: CGPoint(x: 37, y: 3))
        ctx.strokePath()
    }

    /// 빨간 벙어리장갑
    static let glove = Textures.make(gloveSize, scale: 3) { ctx, _ in
        let red = CGColor(red: 0.85, green: 0.12, blue: 0.15, alpha: 1)
        ctx.setFillColor(red)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 3, y: 5, width: 13, height: 17),
                           cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.fillPath()
        ctx.fillEllipse(in: CGRect(x: 0, y: 9, width: 7, height: 9))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 2.5, y: 1, width: 14, height: 5.5),
                           cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
        ctx.fillPath()
    }

    /// 노란 눈오리 집게 (왼쪽 끝이 오리 틀)
    static let tongs = Textures.make(tongsSize, scale: 3) { ctx, _ in
        let yellow = CGColor(red: 1, green: 0.82, blue: 0.1, alpha: 1)
        let darker = CGColor(red: 0.9, green: 0.66, blue: 0.05, alpha: 1)
        ctx.setLineCap(.round)
        // 손잡이 두 개
        ctx.setStrokeColor(darker)
        ctx.setLineWidth(4)
        ctx.move(to: CGPoint(x: 18, y: 9))
        ctx.addLine(to: CGPoint(x: 54, y: 13))
        ctx.strokePath()
        ctx.setStrokeColor(yellow)
        ctx.move(to: CGPoint(x: 18, y: 13))
        ctx.addLine(to: CGPoint(x: 54, y: 20))
        ctx.strokePath()
        // 오리 틀
        ctx.setFillColor(yellow)
        ctx.fillEllipse(in: CGRect(x: 1, y: 3, width: 18, height: 11))
        ctx.fillEllipse(in: CGRect(x: 2, y: 11, width: 9, height: 9))
        ctx.setFillColor(CGColor(red: 1, green: 0.6, blue: 0.1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: -1, y: 14, width: 4, height: 2.5))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.15, blue: 0.1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 4.5, y: 16, width: 1.4, height: 1.4))
        // 이음 나사
        ctx.setFillColor(CGColor(red: 0.6, green: 0.6, blue: 0.6, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 30, y: 13, width: 3, height: 3))
    }
}
