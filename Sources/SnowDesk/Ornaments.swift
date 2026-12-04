import SpriteKit

/// 크리스마스 테마에서 전선에 매다는 장식들. 모두 CoreGraphics로 직접 그린 단순한 그림이다.
/// 좌표는 각 그림 상자 안의 pt, 원점은 왼쪽 아래.
enum Ornament: CaseIterable {
    case santa, candyCane, cookie, rudolph, tree, star, gift, bell

    /// 그림 상자 크기 (pt)
    var size: CGSize {
        switch self {
        case .santa: CGSize(width: 30, height: 34)
        case .candyCane: CGSize(width: 20, height: 34)
        case .cookie: CGSize(width: 28, height: 34)
        case .rudolph: CGSize(width: 30, height: 36)
        case .tree: CGSize(width: 28, height: 36)
        case .star: CGSize(width: 26, height: 26)
        case .gift: CGSize(width: 24, height: 26)
        case .bell: CGSize(width: 24, height: 26)
        }
    }

    /// 루돌프 코처럼 따로 빛나는 점 (그림 상자 기준 위치, 색)
    var glowSpot: (point: CGPoint, color: NSColor)? {
        switch self {
        case .rudolph: (CGPoint(x: 15, y: 9.5), NSColor(calibratedRed: 1, green: 0.1, blue: 0.1, alpha: 1))
        case .star: (CGPoint(x: 13, y: 13), NSColor(calibratedRed: 1, green: 0.85, blue: 0.3, alpha: 1))
        default: nil
        }
    }

    var texture: SKTexture { Self.textures[self]! }

    private static let textures: [Ornament: SKTexture] = Dictionary(uniqueKeysWithValues: allCases.map { kind in
        (kind, Textures.make(kind.size, scale: 3) { ctx, _ in kind.draw(ctx) })
    })

    // MARK: 그리기

    private func draw(_ ctx: CGContext) {
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch self {
        case .santa: drawSanta(ctx)
        case .candyCane: drawCandyCane(ctx)
        case .cookie: drawCookie(ctx)
        case .rudolph: drawRudolph(ctx)
        case .tree: drawTree(ctx)
        case .star: drawStar(ctx)
        case .gift: drawGift(ctx)
        case .bell: drawBell(ctx)
        }
    }

    private static let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    private static let red = CGColor(red: 0.86, green: 0.1, blue: 0.13, alpha: 1)
    private static let green = CGColor(red: 0.1, green: 0.55, blue: 0.25, alpha: 1)
    private static let gold = CGColor(red: 1, green: 0.8, blue: 0.2, alpha: 1)
    private static let black = CGColor(red: 0.1, green: 0.08, blue: 0.08, alpha: 1)

    private func circle(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: CGColor) {
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }

    private func line(_ ctx: CGContext, _ points: [CGPoint], width: CGFloat, color: CGColor) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.addLines(between: points)
        ctx.strokePath()
    }

    private func starPath(center: CGPoint, outer: CGFloat, inner: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for k in 0..<10 {
            let r = k % 2 == 0 ? outer : inner
            let a = CGFloat.pi / 2 + CGFloat(k) * .pi / 5
            let p = CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
            if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    private func drawSanta(_ ctx: CGContext) {
        let skin = CGColor(red: 1, green: 0.84, blue: 0.72, alpha: 1)
        // 모자
        let hat = CGMutablePath()
        hat.move(to: CGPoint(x: 6, y: 23))
        hat.addQuadCurve(to: CGPoint(x: 23, y: 32), control: CGPoint(x: 11, y: 35))
        hat.addLine(to: CGPoint(x: 25, y: 23))
        hat.closeSubpath()
        ctx.setFillColor(Self.red)
        ctx.addPath(hat)
        ctx.fillPath()
        // 얼굴
        circle(ctx, 15, 16, 9, skin)
        // 수염
        for (x, y, r) in [(9.0, 10.0, 5.0), (15.0, 7.0, 6.0), (21.0, 10.0, 5.0), (15.0, 11.0, 6.0)] {
            circle(ctx, x, y, r, Self.white)
        }
        ctx.setFillColor(Self.white)
        ctx.fillEllipse(in: CGRect(x: 9, y: 12.5, width: 6, height: 3.5))
        ctx.fillEllipse(in: CGRect(x: 15, y: 12.5, width: 6, height: 3.5))
        // 모자 테두리와 방울
        ctx.addPath(CGPath(roundedRect: CGRect(x: 4, y: 20.5, width: 22, height: 4.5),
                           cornerWidth: 2.2, cornerHeight: 2.2, transform: nil))
        ctx.fillPath()
        circle(ctx, 23.5, 31.5, 3, Self.white)
        // 눈, 코, 볼
        circle(ctx, 12, 18.5, 1.1, Self.black)
        circle(ctx, 18, 18.5, 1.1, Self.black)
        circle(ctx, 15, 16, 1.6, CGColor(red: 0.95, green: 0.55, blue: 0.5, alpha: 1))
        circle(ctx, 10.5, 15.5, 1.8, CGColor(red: 1, green: 0.5, blue: 0.5, alpha: 0.5))
        circle(ctx, 19.5, 15.5, 1.8, CGColor(red: 1, green: 0.5, blue: 0.5, alpha: 0.5))
    }

    private func drawCandyCane(_ ctx: CGContext) {
        let cane = CGMutablePath()
        cane.move(to: CGPoint(x: 13, y: 3))
        cane.addLine(to: CGPoint(x: 13, y: 24))
        cane.addArc(center: CGPoint(x: 8.5, y: 24), radius: 4.5, startAngle: 0, endAngle: .pi, clockwise: false)
        cane.addLine(to: CGPoint(x: 4, y: 20))
        // 테두리 → 흰 바탕 → 빨간 줄무늬
        ctx.setLineWidth(7)
        ctx.setStrokeColor(CGColor(red: 0.8, green: 0.8, blue: 0.82, alpha: 1))
        ctx.addPath(cane)
        ctx.strokePath()
        ctx.setLineWidth(5.5)
        ctx.setStrokeColor(Self.white)
        ctx.addPath(cane)
        ctx.strokePath()
        ctx.setLineCap(.butt)
        ctx.setLineDash(phase: 0, lengths: [3, 3])
        ctx.setStrokeColor(Self.red)
        ctx.addPath(cane)
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
    }

    private func drawCookie(_ ctx: CGContext) {
        let dough = CGColor(red: 0.74, green: 0.46, blue: 0.22, alpha: 1)
        line(ctx, [CGPoint(x: 5, y: 19), CGPoint(x: 23, y: 19)], width: 6, color: dough)
        line(ctx, [CGPoint(x: 11, y: 12), CGPoint(x: 7, y: 4)], width: 6, color: dough)
        line(ctx, [CGPoint(x: 17, y: 12), CGPoint(x: 21, y: 4)], width: 6, color: dough)
        ctx.setFillColor(dough)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 8, y: 9, width: 12, height: 14),
                           cornerWidth: 5, cornerHeight: 5, transform: nil))
        ctx.fillPath()
        circle(ctx, 14, 27, 6, dough)
        // 아이싱
        let icing = Self.white
        circle(ctx, 12, 28, 1, icing)
        circle(ctx, 16, 28, 1, icing)
        ctx.setStrokeColor(icing)
        ctx.setLineWidth(0.9)
        ctx.addArc(center: CGPoint(x: 14, y: 26.5), radius: 2.4, startAngle: .pi * 1.15, endAngle: .pi * 1.85,
                   clockwise: false)
        ctx.strokePath()
        circle(ctx, 14, 18, 1.2, Self.red)
        circle(ctx, 14, 14, 1.2, Self.green)
        line(ctx, [CGPoint(x: 6, y: 17), CGPoint(x: 4.8, y: 19), CGPoint(x: 6, y: 21)], width: 0.9, color: icing)
        line(ctx, [CGPoint(x: 22, y: 17), CGPoint(x: 23.2, y: 19), CGPoint(x: 22, y: 21)], width: 0.9, color: icing)
        line(ctx, [CGPoint(x: 5.5, y: 5.5), CGPoint(x: 8.5, y: 6.5)], width: 0.9, color: icing)
        line(ctx, [CGPoint(x: 22.5, y: 5.5), CGPoint(x: 19.5, y: 6.5)], width: 0.9, color: icing)
    }

    private func drawRudolph(_ ctx: CGContext) {
        let antler = CGColor(red: 0.42, green: 0.26, blue: 0.12, alpha: 1)
        let fur = CGColor(red: 0.62, green: 0.39, blue: 0.2, alpha: 1)
        line(ctx, [CGPoint(x: 11, y: 24), CGPoint(x: 6, y: 33)], width: 2.2, color: antler)
        line(ctx, [CGPoint(x: 8.2, y: 28.5), CGPoint(x: 3, y: 30)], width: 2.2, color: antler)
        line(ctx, [CGPoint(x: 19, y: 24), CGPoint(x: 24, y: 33)], width: 2.2, color: antler)
        line(ctx, [CGPoint(x: 21.8, y: 28.5), CGPoint(x: 27, y: 30)], width: 2.2, color: antler)
        ctx.setFillColor(fur)
        ctx.fillEllipse(in: CGRect(x: 3, y: 19, width: 8, height: 4.5))
        ctx.fillEllipse(in: CGRect(x: 19, y: 19, width: 8, height: 4.5))
        ctx.fillEllipse(in: CGRect(x: 7, y: 7, width: 16, height: 19))
        ctx.setFillColor(CGColor(red: 0.86, green: 0.7, blue: 0.52, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 9.5, y: 5.5, width: 11, height: 8.5))
        circle(ctx, 11.8, 18.5, 2.2, Self.white)
        circle(ctx, 18.2, 18.5, 2.2, Self.white)
        circle(ctx, 12.1, 18.3, 1.1, Self.black)
        circle(ctx, 17.9, 18.3, 1.1, Self.black)
        circle(ctx, 15, 9.5, 3, CGColor(red: 0.95, green: 0.08, blue: 0.08, alpha: 1))
        circle(ctx, 14, 10.5, 0.9, CGColor(red: 1, green: 0.7, blue: 0.7, alpha: 0.9))
    }

    private func drawTree(_ ctx: CGContext) {
        ctx.setFillColor(CGColor(red: 0.45, green: 0.28, blue: 0.12, alpha: 1))
        ctx.fill(CGRect(x: 12, y: 1, width: 4, height: 6))
        ctx.setFillColor(Self.green)
        for (base, top, half) in [(6.0, 18.0, 12.0), (13.0, 24.0, 10.0), (19.5, 30.0, 8.0)] {
            ctx.move(to: CGPoint(x: 14 - half, y: base))
            ctx.addLine(to: CGPoint(x: 14 + half, y: base))
            ctx.addLine(to: CGPoint(x: 14, y: top))
            ctx.closePath()
            ctx.fillPath()
        }
        for (x, y, color) in [(9.0, 9.0, Self.red), (19.0, 10.0, Self.gold),
                              (12.0, 16.0, CGColor(red: 0.3, green: 0.6, blue: 1, alpha: 1)),
                              (17.0, 20.0, Self.red), (13.0, 24.0, CGColor(red: 1, green: 0.45, blue: 0.85, alpha: 1))] {
            circle(ctx, x, y, 1.4, color)
        }
        ctx.setFillColor(Self.gold)
        ctx.addPath(starPath(center: CGPoint(x: 14, y: 31.5), outer: 4.2, inner: 1.8))
        ctx.fillPath()
    }

    private func drawStar(_ ctx: CGContext) {
        ctx.setFillColor(Self.gold)
        ctx.addPath(starPath(center: CGPoint(x: 13, y: 13), outer: 12, inner: 5))
        ctx.fillPath()
        ctx.setFillColor(CGColor(red: 1, green: 0.95, blue: 0.6, alpha: 1))
        ctx.addPath(starPath(center: CGPoint(x: 13, y: 13), outer: 6, inner: 2.5))
        ctx.fillPath()
    }

    private func drawGift(_ ctx: CGContext) {
        ctx.setFillColor(Self.red)
        ctx.fill(CGRect(x: 3, y: 2, width: 18, height: 13))
        ctx.setFillColor(CGColor(red: 0.72, green: 0.06, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 2, y: 14, width: 20, height: 4.5))
        ctx.setFillColor(Self.gold)
        ctx.fill(CGRect(x: 10.5, y: 2, width: 3, height: 16.5))
        ctx.fill(CGRect(x: 3, y: 7.5, width: 18, height: 2.5))
        ctx.saveGState()
        ctx.translateBy(x: 12, y: 20.5)
        for angle in [CGFloat.pi * 0.2, -CGFloat.pi * 0.2] {
            ctx.saveGState()
            ctx.rotate(by: angle)
            ctx.fillEllipse(in: CGRect(x: -2.5, y: 0, width: 5, height: 5.5))
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    private func drawBell(_ ctx: CGContext) {
        let bell = CGMutablePath()
        bell.move(to: CGPoint(x: 3, y: 6))
        bell.addQuadCurve(to: CGPoint(x: 8, y: 19), control: CGPoint(x: 6.5, y: 8))
        bell.addQuadCurve(to: CGPoint(x: 16, y: 19), control: CGPoint(x: 12, y: 24))
        bell.addQuadCurve(to: CGPoint(x: 21, y: 6), control: CGPoint(x: 17.5, y: 8))
        bell.closeSubpath()
        ctx.setFillColor(Self.gold)
        ctx.addPath(bell)
        ctx.fillPath()
        ctx.setFillColor(CGColor(red: 1, green: 0.93, blue: 0.6, alpha: 0.8))
        ctx.fillEllipse(in: CGRect(x: 8, y: 9, width: 2.5, height: 7))
        circle(ctx, 12, 4.5, 2.5, CGColor(red: 0.8, green: 0.6, blue: 0.1, alpha: 1))
        // 호랑가시나무 잎과 열매
        ctx.setFillColor(Self.green)
        ctx.fillEllipse(in: CGRect(x: 5.5, y: 19.5, width: 7, height: 3.5))
        ctx.fillEllipse(in: CGRect(x: 11.5, y: 19.5, width: 7, height: 3.5))
        circle(ctx, 11, 22.5, 1.5, Self.red)
        circle(ctx, 13.2, 23, 1.5, Self.red)
    }
}
