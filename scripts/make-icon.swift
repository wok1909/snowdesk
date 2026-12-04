// 앱 아이콘(.iconset)을 그린다: 밤하늘 배경, 아래쪽 쌓인 눈, 가운데 눈송이, 위쪽 전구 줄.
// 사용법: swift scripts/make-icon.swift <출력 .iconset 폴더>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: s / 1024, y: s / 1024)

    // 둥근 사각형 밤하늘
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.addPath(tile)
    ctx.clip()
    let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                         colors: [CGColor(red: 0.05, green: 0.09, blue: 0.24, alpha: 1),
                                  CGColor(red: 0.16, green: 0.3, blue: 0.55, alpha: 1)] as CFArray,
                         locations: [0, 1])!
    ctx.drawLinearGradient(sky, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    // 전구 줄
    ctx.setStrokeColor(CGColor(red: 0.1, green: 0.3, blue: 0.15, alpha: 1))
    ctx.setLineWidth(10)
    ctx.move(to: CGPoint(x: 100, y: 840))
    ctx.addQuadCurve(to: CGPoint(x: 924, y: 840), control: CGPoint(x: 512, y: 700))
    ctx.strokePath()
    let bulbs: [CGColor] = [CGColor(red: 1, green: 0.25, blue: 0.2, alpha: 1),
                            CGColor(red: 1, green: 0.8, blue: 0.2, alpha: 1),
                            CGColor(red: 0.3, green: 0.95, blue: 0.4, alpha: 1),
                            CGColor(red: 0.35, green: 0.6, blue: 1, alpha: 1),
                            CGColor(red: 1, green: 0.45, blue: 0.85, alpha: 1)]
    for k in 0..<5 {
        let t = CGFloat(k + 1) / 6
        let x = 100 + 824 * t
        let y = (1 - t) * (1 - t) * 840 + 2 * (1 - t) * t * 700 + t * t * 840
        ctx.setFillColor(bulbs[k].copy(alpha: 0.35)!)
        ctx.fillEllipse(in: CGRect(x: x - 42, y: y - 92, width: 84, height: 84))
        ctx.setFillColor(bulbs[k])
        ctx.fillEllipse(in: CGRect(x: x - 20, y: y - 76, width: 40, height: 56))
    }

    // 쌓인 눈
    ctx.setFillColor(CGColor(red: 0.96, green: 0.98, blue: 1, alpha: 1))
    ctx.move(to: CGPoint(x: 100, y: 100))
    ctx.addLine(to: CGPoint(x: 100, y: 250))
    ctx.addCurve(to: CGPoint(x: 924, y: 230), control1: CGPoint(x: 350, y: 330), control2: CGPoint(x: 650, y: 170))
    ctx.addLine(to: CGPoint(x: 924, y: 100))
    ctx.closePath()
    ctx.fillPath()

    // 눈송이 (SF Symbol)
    let config = NSImage.SymbolConfiguration(pointSize: 330, weight: .medium)
        .applying(.init(paletteColors: [.white]))
    if let flake = NSImage(systemSymbolName: "snowflake", accessibilityDescription: nil)?
        .withSymbolConfiguration(config),
       let cg = flake.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let scale = 380 / max(w, h)
        ctx.draw(cg, in: CGRect(x: 512 - w * scale / 2, y: 470 - h * scale / 2, width: w * scale, height: h * scale))
    }

    // 작은 눈송이들
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
    for (x, y, r) in [(220.0, 560.0, 12.0), (800.0, 600.0, 10.0), (300.0, 380.0, 9.0), (760.0, 380.0, 13.0),
                      (180.0, 700.0, 8.0), (850.0, 720.0, 9.0), (620.0, 650.0, 7.0)] {
        ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64),
                   ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512),
                   ("512x512", 512), ("512x512@2x", 1024)] {
    try render(px).write(to: output.appendingPathComponent("icon_\(name).png"))
}
