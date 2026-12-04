import AppKit
import Metal
import QuartzCore
import SpriteKit

extension NSScreen {
    /// 모니터를 다시 연결해도 바뀌지 않는 고유 ID
    var displayUUID: String {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else {
            return localizedName
        }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

/// 화면 전체를 덮는 투명 창. 평소에는 클릭이 아래 앱으로 통과하고,
/// 제설기 위에 커서가 있을 때만 SnowScene이 마우스 이벤트를 받도록 바꾼다.
final class OverlayPanel: NSPanel {
    convenience init(screen: NSScreen) {
        self.init(frame: screen.frame)
    }

    init(frame: CGRect) {
        super.init(contentRect: frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        setFrame(frame, display: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// SnowScene을 Metal 레이어에 그리는 뷰.
///
/// SKView의 내부 렌더 루프는 ProMotion(120Hz) 내장 화면에서 첫 프레임 이후 멈추는 문제가 있어서,
/// 화면별 CADisplayLink로 직접 SKRenderer를 돌린다.
/// 눈송이는 SpriteKit 장면을 그린 뒤 인스턴싱 draw call 하나로 그 위에 그린다.
final class SnowView: NSView {
    let scene: SKScene
    /// 눈 장면이면 쌓인 눈·눈송이도 그린다 (조명 장면은 SpriteKit만)
    let snow: SnowScene?
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let renderer: SKRenderer
    private let flakePipeline: MTLRenderPipelineState
    private let pilePipeline: MTLRenderPipelineState
    private var pileBuffers: (version: Int, quads: MTLBuffer, heights: MTLBuffer)?
    private var link: CADisplayLink?
    private var quietFrames = 0
    var frameRate = 60 {
        didSet { applyFrameRate() }
    }
    var lowResolution = false {
        didSet { if lowResolution != oldValue { needsLayout = true } }
    }

    private var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    init(frame: CGRect, scene: SKScene) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            fatalError("Metal을 사용할 수 없습니다")
        }
        self.scene = scene
        snow = scene as? SnowScene
        self.device = device
        self.queue = queue
        renderer = SKRenderer(device: device)
        renderer.scene = scene
        renderer.ignoresSiblingOrder = true
        flakePipeline = Self.makePipeline(device: device, vertex: "flakeVertex", fragment: "flakeFragment")
        pilePipeline = Self.makePipeline(device: device, vertex: "pileVertex", fragment: "pileFragment")
        super.init(frame: frame)
        wantsLayer = true
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct FlakeOut {
        float4 position [[position]];
        float2 uv;
        float alpha;
    };

    // 인스턴스마다 (x, y, 크기, 알파). 좌표는 pt, 원점은 왼쪽 아래.
    vertex FlakeOut flakeVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                const device float4 *flakes [[buffer(0)]],
                                constant float2 &viewSize [[buffer(1)]]) {
        const float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
        float4 f = flakes[iid];
        float2 corner = corners[vid];
        float2 p = f.xy + corner * f.z * 0.5;
        FlakeOut out;
        out.position = float4(p / viewSize * 2.0 - 1.0, 0, 1);
        out.uv = corner;
        out.alpha = f.w;
        return out;
    }

    fragment float4 flakeFragment(FlakeOut in [[stage_in]]) {
        float a = (1.0 - smoothstep(0.4, 1.0, length(in.uv))) * in.alpha;
        return float4(a, a, a, a);
    }

    // 쌓인 눈: 면마다 사각형 하나. heights[offset ..< offset+count]가 칸별 높이(가려진 칸은 -1).
    struct PileQuad {
        float originX;
        float baseY;
        float width;
        float regionHeight;
        uint offset;
        uint count;
        float colWidth;
        float pad;
    };

    struct PileOut {
        float4 position [[position]];
        float2 local;
        uint quad [[flat]];
    };

    vertex PileOut pileVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                              const device PileQuad *quads [[buffer(0)]],
                              constant float2 &viewSize [[buffer(1)]]) {
        const float2 corners[4] = { float2(0, 0), float2(1, 0), float2(0, 1), float2(1, 1) };
        PileQuad q = quads[iid];
        float2 local = corners[vid] * float2(q.width, q.regionHeight);
        float2 p = float2(q.originX, q.baseY) + local;
        PileOut out;
        out.position = float4(p / viewSize * 2.0 - 1.0, 0, 1);
        out.local = local;
        out.quad = iid;
        return out;
    }

    fragment float4 pileFragment(PileOut in [[stage_in]],
                                 const device PileQuad *quads [[buffer(0)]],
                                 const device float *heights [[buffer(1)]]) {
        PileQuad q = quads[in.quad];
        int n = int(q.count);
        float c = in.local.x / q.colWidth - 0.5;
        float i = floor(c);
        float f = c - i;
        float h0 = heights[q.offset + clamp(int(i), 0, n - 1)];
        float h1 = heights[q.offset + clamp(int(i) + 1, 0, n - 1)];
        if ((f < 0.5 ? h0 : h1) < 0.0) return float4(0);
        float h = mix(max(h0, 0.0), max(h1, 0.0), f);
        if (h < 0.3) return float4(0);
        float depth = h - in.local.y;
        float a = clamp(depth + 0.5, 0.0, 1.0) * 0.98;
        float edge = clamp(1.0 - depth / 1.6, 0.0, 1.0);
        float3 col = mix(float3(0.96, 0.975, 1.0), float3(0.75, 0.84, 1.0), edge);
        return float4(col * a, a);
    }
    """

    private static func makePipeline(device: MTLDevice, vertex: String, fragment: String) -> MTLRenderPipelineState {
        do {
            let library = try device.makeLibrary(source: shaderSource, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: vertex)
            desc.fragmentFunction = library.makeFunction(name: fragment)
            let color = desc.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .one
            color.sourceAlphaBlendFactor = .one
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            fatalError("셰이더를 만들 수 없습니다: \(error)")
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.isOpaque = false
        layer.framebufferOnly = true
        return layer
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        applyFrameRate()
    }

    private func applyFrameRate() {
        let fps = Float(frameRate)
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, fps), maximum: fps, preferred: fps)
    }

    override func layout() {
        super.layout()
        let scale = lowResolution ? 1 : window?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }

    @objc private func tick(_ link: CADisplayLink) {
        renderer.update(atTime: CACurrentMediaTime())

        // 화면을 내보내는 비용이 가장 크므로, 움직이는 게 없으면 그리기를 줄이거나 건너뛴다.
        // 조명·경광등 깜빡임만 있을 때는 4프레임에 한 번만 그린다.
        if let snow {
            if snow.isAnimating {
                quietFrames = 0
            } else {
                quietFrames += 1
                let blinking = snow.hasBlinkingDecor
                guard (blinking && quietFrames % 4 == 0) || snow.consumeVisualChange() else { return }
            }
        } else if scene.children.allSatisfy(\.isHidden) {
            // 조명이 꺼져 있으면 한 번 지운 뒤로는 그리지 않는다
            quietFrames += 1
            guard quietFrames < 3 else { return }
        } else {
            quietFrames = 0
        }

        guard let drawable = metalLayer.nextDrawable(),
              let commands = queue.makeCommandBuffer() else { return }
        // 그리는 순서: 쌓인 눈 → SpriteKit(제설기·눈사람 / 조명) → 눈송이
        if snow != nil { drawPiles(into: drawable.texture, commands: commands) }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = snow != nil ? .load : .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        let size = metalLayer.drawableSize
        renderer.render(withViewport: CGRect(origin: .zero, size: size),
                        commandBuffer: commands, renderPassDescriptor: pass)
        if snow != nil { drawFlakes(into: drawable.texture, commands: commands) }
        commands.present(drawable)
        commands.commit()
    }

    /// 화면을 지우고 쌓인 눈(바닥·창 윗변)을 그린다
    private func drawPiles(into texture: MTLTexture, commands: MTLCommandBuffer) {
        guard let scene = snow else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        defer { encoder.endEncoding() }

        // 데이터가 바뀐 경우에만 버퍼를 새로 만든다 (이전 버퍼는 GPU가 다 쓴 뒤 해제된다)
        if pileBuffers?.version != scene.pileVersion {
            let quads = scene.pileQuads, heights = scene.pileHeights
            guard !quads.isEmpty, !heights.isEmpty,
                  let quadBuffer = quads.withUnsafeBytes({
                      device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
                  }),
                  let heightBuffer = heights.withUnsafeBytes({
                      device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
                  }) else { return }
            pileBuffers = (scene.pileVersion, quadBuffer, heightBuffer)
        }
        guard let buffers = pileBuffers else { return }
        var viewSize = SIMD2<Float>(Float(scene.size.width), Float(scene.size.height))
        encoder.setRenderPipelineState(pilePipeline)
        encoder.setVertexBuffer(buffers.quads, offset: 0, index: 0)
        encoder.setVertexBytes(&viewSize, length: MemoryLayout<SIMD2<Float>>.size, index: 1)
        encoder.setFragmentBuffer(buffers.quads, offset: 0, index: 0)
        encoder.setFragmentBuffer(buffers.heights, offset: 0, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                               instanceCount: buffers.quads.length / MemoryLayout<SnowScene.PileQuad>.stride)
    }

    private func drawFlakes(into texture: MTLTexture, commands: MTLCommandBuffer) {
        guard let scene = snow else { return }
        let instances = scene.flakeInstances
        guard !instances.isEmpty,
              let buffer = instances.withUnsafeBytes({
                  device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
              }) else { return }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        var viewSize = SIMD2<Float>(Float(scene.size.width), Float(scene.size.height))
        encoder.setRenderPipelineState(flakePipeline)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setVertexBytes(&viewSize, length: MemoryLayout<SIMD2<Float>>.size, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: instances.count)
        encoder.endEncoding()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func point(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    override func mouseDown(with event: NSEvent) { snow?.pointerDown(at: point(event)) }
    override func mouseDragged(with event: NSEvent) { snow?.pointerDragged(to: point(event)) }
    override func mouseUp(with event: NSEvent) { snow?.pointerUp() }

    func stop() {
        link?.invalidate()
        link = nil
    }
}
