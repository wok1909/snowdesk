import AppKit
import SpriteKit

enum Textures {
    /// size(pt)를 scale배 픽셀 비트맵에 그려 텍스처로 만든다. 좌표 원점은 왼쪽 아래.
    static func make(_ size: CGSize, scale: CGFloat = 2, _ draw: (CGContext, CGRect) -> Void) -> SKTexture {
        let width = max(1, Int((size.width * scale).rounded(.up)))
        let height = max(1, Int((size.height * scale).rounded(.up)))
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return SKTexture()
        }
        ctx.scaleBy(x: scale, y: scale)
        draw(ctx, CGRect(origin: .zero, size: size))
        guard let image = ctx.makeImage() else { return SKTexture() }
        return SKTexture(cgImage: image)
    }

    /// 흰색 방사형 그라데이션. stops는 (위치, 밝기, 알파)
    static func radial(_ ctx: CGContext, center: CGPoint, radius: CGFloat,
                       stops: [(CGFloat, CGFloat, CGFloat)]) {
        let colors = stops.map { CGColor(red: $0.1, green: $0.1, blue: $0.1, alpha: $0.2) } as CFArray
        let locations = stops.map { $0.0 }
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                        colors: colors, locations: locations) else { return }
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: radius, options: [])
    }

    static let flake = make(CGSize(width: 32, height: 32)) { ctx, rect in
        radial(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
               stops: [(0, 1, 1), (0.4, 1, 0.9), (1, 1, 0)])
    }

    static let glow = make(CGSize(width: 64, height: 64)) { ctx, rect in
        radial(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
               stops: [(0, 1, 0.9), (0.25, 1, 0.4), (1, 1, 0)])
    }

    /// 색을 입히기 위한 회색조 전구. colorBlendFactor로 원하는 색이 된다.
    static let bulb = make(CGSize(width: 24, height: 36)) { ctx, rect in
        let body = CGRect(x: 3, y: 2, width: 18, height: 31)
        ctx.addEllipse(in: body)
        ctx.clip()
        radial(ctx, center: CGPoint(x: 9, y: 22), radius: 22,
               stops: [(0, 1, 1), (0.5, 0.85, 1), (1, 0.55, 1)])
    }

    static let dot = make(CGSize(width: 16, height: 16)) { ctx, rect in
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillEllipse(in: rect)
    }

    static let highlight = make(CGSize(width: 12, height: 16)) { ctx, rect in
        radial(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: 7,
               stops: [(0, 1, 0.85), (1, 1, 0)])
    }
}
