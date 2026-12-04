import AppKit
import SpriteKit
import simd

/// 한 화면(모니터)의 눈, 쌓인 눈, 제설기, 눈사람을 담당한다. 조명은 LightsScene이 따로 그린다.
///
/// 쌓인 눈은 SnowSurface 단위다. 화면 바닥(ground) 하나와, 이 화면에 윗변이 있는 창마다 하나(ledges).
/// 마우스와 제설기는 칸의 눈을 덜어 옆 칸으로 옮긴다. 바닥에서 화면 밖으로 옮겨진 눈은 사라지고,
/// 창 끝으로 넘친 눈과 움직인 창에 쌓여 있던 눈은 눈송이가 되어 다시 떨어진다.
///
/// 성능을 위해 눈송이는 SpriteKit 노드가 아니라 flakeInstances 배열로만 내보내고
/// SnowView가 Metal 인스턴싱으로 한 번에 그린다.
final class SnowScene: SKScene {
    var config = SnowConfig() {
        didSet { applyConfig(old: oldValue) }
    }
    weak var overlayWindow: NSWindow?

    private let screenOrigin: CGPoint
    private let menuBarHeight: CGFloat
    /// 주 화면(메뉴바가 있는 화면)인지
    private let isPrimary: Bool
    /// 이 화면에 제설기가 있는지 (주 화면이거나, 모든 모니터에 두는 설정일 때)
    private var hasPlow: Bool { config.plowOn && (isPrimary || config.plowAllScreens) }

    // MARK: 쌓인 눈

    /// 이웃 칸과의 높이 차가 이보다 크면 흘러내린다 (칸 폭 2pt 기준, 약 45도)
    private let reposeLimit: CGFloat = 2.0
    private var ground: SnowSurface!
    /// 창 번호별 창 윗변의 눈
    private var ledges: [Int: SnowSurface] = [:]
    /// 매 프레임 순회용 (ledges가 바뀔 때만 다시 만든다)
    private var ledgeList: [SnowSurface] = []
    private var frameCount = 0

    // MARK: 눈송이

    private struct Flake {
        var pos: SIMD2<Float>
        var vel: SIMD2<Float>
        var fall: Float
        var phase: Float
        var size: Float
        var alpha: Float
        var mass: CGFloat
        /// 하늘에서 내려온 눈(true)인지, 손·제설기·창에서 떨어진 눈(false)인지
        var fresh: Bool
        /// 창 위에 내려앉을 수 있는지. 내리는 눈은 생길 때 설정 비율로 정하고, 나머지는 창을 지나친다.
        var landsOnWindows: Bool
    }

    private var flakes: [Flake] = []
    private var spawnCarry: Double = 0
    /// x, y, 크기, 알파 (pt 단위). SnowView가 매 프레임 그린다.
    private(set) var flakeInstances: [SIMD4<Float>] = []

    // MARK: 마우스

    private var lastMouse: CGPoint?
    private var mouseVel = CGVector.zero

    // MARK: 제설기

    private let plow = PlowNode()
    private var plowX: CGFloat = 160
    private var plowTargetX: CGFloat = 160
    private var draggingPlow = false
    private var grabOffset: CGFloat = 0
    /// 자동 제설 중인지, 지금 어느 쪽 끝으로 밀고 있는지
    private var autoClearing = false
    private var autoDir: CGFloat = -1

    private var lastTime: TimeInterval = 0

    // MARK: 눈덩이·눈사람·눈오리

    private var toys: SnowToys!
    var tool: SnowTool {
        get { toys.tool }
        set { toys.tool = newValue }
    }

    init(size: CGSize, screenOrigin: CGPoint, menuBarHeight: CGFloat, isPrimary: Bool) {
        self.screenOrigin = screenOrigin
        self.menuBarHeight = menuBarHeight
        self.isPrimary = isPrimary
        super.init(size: size)
        backgroundColor = .clear
        scaleMode = .fill
        setUp()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setUp() {
        ground = SnowSurface(originX: 0, baseY: 0, width: size.width + SnowSurface.colWidth,
                             regionHeight: min(size.height, 700), spills: false)

        toys = SnowToys(ground: ground)
        toys.spray = { [unowned self] mass, p, dir in
            spray(mass: mass, from: p, dir: dir == 0 ? (Bool.random() ? 1 : -1) : dir, power: 0.6)
        }
        toys.burst = { [unowned self] area, center, radius in burst(area: area, at: center, radius: radius) }
        addChild(toys.root)

        plow.zPosition = 10
        plow.position = CGPoint(x: plowX, y: 0)
        addChild(plow)
        applyConfig(old: nil)
    }

    private func applyConfig(old: SnowConfig?) {
        visualChange = true
        plow.isHidden = !hasPlow
        if !config.plowAuto && autoClearing {
            autoClearing = false
            plowTargetX = plowX
        }
        if let old, old.maxPile > config.maxPile {
            ground.unsettled = true
        }
        if !config.windowSnow {
            removeAllLedges()
        }
    }

    func clearPile() {
        toys.clear()
        ground.clear()
        for ledge in ledgeList { ledge.clear() }
    }

    // MARK: 렌더링 필요 여부 (SnowView가 그리기를 건너뛸지 판단)

    /// 마지막으로 그린 뒤 화면이 바뀌었는지
    private var visualChange = true

    /// 매 프레임 움직이는 것이 있음: 눈송이, 흘러내리는 눈, 움직이는 제설기
    var isAnimating: Bool {
        !flakes.isEmpty || ground.unsettled || ledgeList.contains { $0.unsettled }
            || draggingPlow || abs(plowTargetX - plowX) > 0.5 || toys.isAnimating || !avalanches.isEmpty
    }

    /// 제설기 경광등처럼 천천히 깜빡이는 것이 보임 (조명은 LightsScene이 따로 그린다)
    var hasBlinkingDecor: Bool { hasPlow }

    func consumeVisualChange() -> Bool {
        defer { visualChange = false }
        return visualChange
    }

    // MARK: 프레임 루프

    override func update(_ currentTime: TimeInterval) {
        let dt = CGFloat(lastTime == 0 ? 1.0 / 60 : min(currentTime - lastTime, 1.0 / 20))
        lastTime = currentTime
        frameCount += 1

        updateMouse(dt)
        toys.update(dt: dt)
        if config.snowing { spawnFlakes(dt) }
        updateFlakes(Float(dt))
        if hasPlow { updatePlow(dt) }

        var pileChanged = pileLayoutChanged
        if ground.unsettled { ground.relax(limit: reposeLimit, frame: frameCount) }
        if ground.dirty {
            ground.upload()
            pileChanged = true
        }
        updateAvalanches(dt)
        for ledge in ledgeList {
            if config.windowSnowAvalanche { avalancheIfHeavy(ledge) }
            if ledge.unsettled { ledge.relax(limit: reposeLimit, frame: frameCount) }
            dropPendingSpill(from: ledge)
            if ledge.dirty {
                ledge.upload()
                pileChanged = true
            }
        }
        if pileChanged { rebuildPileData() }
    }

    // MARK: 쌓인 눈 그리기 데이터 (SnowView가 Metal로 그린다)

    /// 셰이더의 PileQuad와 같은 배치 (32바이트)
    struct PileQuad {
        var originX: Float
        var baseY: Float
        var width: Float
        var regionHeight: Float
        var offset: UInt32
        var count: UInt32
        var colWidth: Float
        var pad: Float = 0
    }

    private(set) var pileQuads: [PileQuad] = []
    private(set) var pileHeights: [Float] = []
    /// 그리기 데이터가 바뀔 때마다 증가 (SnowView가 버퍼를 다시 만들지 판단)
    private(set) var pileVersion = 0
    /// 창이 생기거나 사라져 면 목록이 바뀜
    private var pileLayoutChanged = true

    private func rebuildPileData() {
        pileQuads.removeAll(keepingCapacity: true)
        pileHeights.removeAll(keepingCapacity: true)
        for surface in [ground!] + ledgeList {
            pileQuads.append(PileQuad(originX: Float(surface.originX), baseY: Float(surface.baseY),
                                      width: Float(surface.width), regionHeight: Float(surface.regionHeight),
                                      offset: UInt32(pileHeights.count), count: UInt32(surface.count),
                                      colWidth: Float(SnowSurface.colWidth)))
            pileHeights.append(contentsOf: surface.drawHeights)
        }
        pileVersion += 1
        pileLayoutChanged = false
        visualChange = true
    }

    // MARK: 창 위의 눈

    /// AppDelegate가 주기적으로 넘겨주는 창 목록으로 창 윗변의 눈을 맞춘다.
    /// 창이 움직이거나 크기가 바뀌면 쌓여 있던 눈이 털려 떨어지고, 창이 사라지면 눈도 사라진다.
    func updateWindows(_ windows: [TrackedWindow]) {
        guard config.windowSnow else { return }
        let screen = CGRect(origin: screenOrigin, size: size)
        var seen = Set<Int>()
        var changed = false

        for window in windows {
            let top = window.frame.maxY
            // 윗변이 이 화면 안에 있는 창만 맡는다
            guard top > screen.minY + 1, top < screen.maxY - 1,
                  window.frame.maxX > screen.minX, window.frame.minX < screen.maxX else { continue }
            let x0 = max(window.frame.minX, screen.minX) - screenOrigin.x
            let x1 = min(window.frame.maxX, screen.maxX) - screenOrigin.x
            let baseY = top - screenOrigin.y
            let count = max(2, Int(((x1 - x0) / SnowSurface.colWidth).rounded(.up)))
            seen.insert(window.id)

            var ledge = ledges[window.id]
            if let old = ledge, old.baseY != baseY || old.originX != x0 || old.count != count {
                shed(old)
                ledge = nil
            }
            if ledge == nil {
                let made = SnowSurface(originX: x0, baseY: baseY, width: x1 - x0,
                                       regionHeight: CGFloat(config.windowSnowMax) * 1.5 + 20, spills: true)
                ledges[window.id] = made
                ledge = made
                changed = true
            }

            // 앞 창에 가려진 칸 표시
            guard let ledge else { continue }
            for i in 0..<ledge.count {
                let x = ledge.columnCenter(i) + screenOrigin.x
                let shown = window.visibleTop.contains { $0.contains(x) }
                if ledge.visible[i] != shown {
                    ledge.visible[i] = shown
                    ledge.dirty = true
                }
            }
        }

        for id in Array(ledges.keys) where !seen.contains(id) {
            ledges[id] = nil
            changed = true
        }
        if changed {
            ledgeList = Array(ledges.values)
            toys.ledges = ledgeList
            pileLayoutChanged = true
        }
    }

    private func removeAllLedges() {
        guard !ledges.isEmpty else { return }
        ledges = [:]
        ledgeList = []
        toys.ledges = []
        pileLayoutChanged = true
    }

    /// 움직인 창 위의 눈을 눈송이로 만들어 떨어뜨린다
    private func shed(_ ledge: SnowSurface) {
        var i = 0
        while i < ledge.count {
            var mass: CGFloat = 0, top: CGFloat = 0
            for k in i..<min(i + 3, ledge.count) where ledge.visible[k] {
                mass += ledge.heights[k]
                top = max(top, ledge.heights[k])
            }
            if mass > 0.3 {
                makeFlake(at: CGPoint(x: ledge.columnCenter(i + 1), y: ledge.baseY + top * 0.5),
                          vel: SIMD2(.random(in: -25...25), .random(in: -10...30)),
                          size: .random(in: 2...4), mass: mass, fresh: false)
            }
            i += 3
        }
    }

    /// 창 위에서 무너지는 중인 눈 한 덩어리
    private final class Avalanche {
        weak var ledge: SnowSurface?
        let lo: Int, hi: Int, center: Int
        /// 시작할 때의 높이와, 지금까지 덜어 낸 비율
        let original: [CGFloat]
        var removedFraction: [CGFloat]
        /// 3칸씩 모아 둔, 아직 눈 뭉치로 떨어뜨리지 않은 눈
        var pending: [CGFloat]
        var elapsed: CGFloat = 0
        let duration: CGFloat

        init(ledge: SnowSurface, lo: Int, hi: Int, center: Int) {
            self.ledge = ledge
            self.lo = lo
            self.hi = hi
            self.center = center
            original = Array(ledge.heights[lo...hi])
            removedFraction = Array(repeating: 0, count: hi - lo + 1)
            pending = Array(repeating: 0, count: (hi - lo) / 3 + 1)
            duration = .random(in: 0.9...1.5)
        }
    }

    private var avalanches: [Avalanche] = []

    /// 창 위 눈이 최대 높이 가까이 쌓이면 무게 때문에 가장 높은 곳 주변이 무너지기 시작한다.
    /// 모든 창이 한꺼번에 무너지지 않도록 무거워진 뒤 조금씩 무작위로 기다린다.
    private func avalancheIfHeavy(_ ledge: SnowSurface) {
        let threshold = CGFloat(config.windowSnowMax) * 0.85
        guard ledge.peak > threshold, Int.random(in: 0..<90) == 0,
              !avalanches.contains(where: { $0.ledge === ledge }) else { return }
        // 30pt 폭 평균이 가장 높은 곳을 찾는다
        let n = ledge.count, w = min(15, n)
        var sum: CGFloat = 0
        for i in 0..<w { sum += ledge.heights[i] }
        var best = sum, bestStart = 0
        var i = w
        while i < n {
            sum += ledge.heights[i] - ledge.heights[i - w]
            if sum > best { best = sum; bestStart = i - w + 1 }
            i += 1
        }
        guard best / CGFloat(w) > threshold else { return }

        let center = bestStart + w / 2
        let half = Int(CGFloat.random(in: 50...110) / SnowSurface.colWidth)
        let lo = max(0, center - half), hi = min(n - 1, center + half)
        guard lo < hi else { return }
        avalanches.append(Avalanche(ledge: ledge, lo: lo, hi: hi, center: center))
    }

    /// 무너지는 중인 눈을 조금씩 덜어 내 눈 뭉치로 떨어뜨린다.
    /// 가운데가 먼저, 가장자리가 나중에 무너지고, 가운데일수록 많이 덜어 내서 경계가 부드럽게 꺼진다.
    private func updateAvalanches(_ dt: CGFloat) {
        guard !avalanches.isEmpty else { return }
        for avalanche in avalanches {
            guard let ledge = avalanche.ledge, ledges.values.contains(where: { $0 === ledge }) else { continue }
            avalanche.elapsed += dt
            let p = min(1, avalanche.elapsed / avalanche.duration)
            let half = CGFloat(max(avalanche.center - avalanche.lo, avalanche.hi - avalanche.center, 1))

            for j in avalanche.lo...avalanche.hi where ledge.visible[j] {
                let k = j - avalanche.lo
                let d = min(1, CGFloat(abs(j - avalanche.center)) / half)
                // 가운데 0.75 → 가장자리 0으로 줄어드는 완만한 모양
                let depth = 0.75 * pow(cos(d * .pi / 2), 2)
                // 가운데는 바로, 가장자리는 절반쯤 지나서 무너지기 시작한다
                let start = d * 0.5
                let t = min(1, max(0, (p - start) / 0.5))
                let target = depth * t * t * (3 - 2 * t)
                let delta = target - avalanche.removedFraction[k]
                guard delta > 0 else { continue }
                let amount = min(ledge.heights[j], avalanche.original[k] * delta)
                ledge.heights[j] -= amount
                avalanche.removedFraction[k] = target
                avalanche.pending[k / 3] += amount
            }
            ledge.markChanged()

            // 모인 눈이 한 뭉치 분량이 되면 떨어뜨린다 (끝나는 순간에는 남은 것을 모두)
            for g in avalanche.pending.indices where avalanche.pending[g] > 1.2 || (p >= 1 && avalanche.pending[g] > 0.05) {
                let mass = avalanche.pending[g]
                avalanche.pending[g] = 0
                let x = ledge.columnCenter(avalanche.lo + g * 3 + 1)
                let y = ledge.baseY - .random(in: 1...6)
                let outward = Float(x < ledge.columnCenter(avalanche.center) ? -1 : 1)
                // 큰 뭉치 하나와 고운 가루 몇 개
                makeFlake(at: CGPoint(x: x, y: y), vel: SIMD2(outward * .random(in: 0...20), .random(in: -30...0)),
                          size: min(7, 2.5 + Float(mass) * 0.8), mass: mass * 0.8, fresh: false)
                for _ in 0..<2 {
                    makeFlake(at: CGPoint(x: x + .random(in: -4...4), y: y + .random(in: -2...3)),
                              vel: SIMD2(.random(in: -25...25), .random(in: -10...25)),
                              size: .random(in: 1.2...2.2), mass: mass * 0.1, fresh: false)
                }
            }
        }
        avalanches.removeAll { $0.ledge == nil || $0.elapsed >= $0.duration }
    }

    /// 창 끝으로 넘친 눈이 어느 정도 모이면 눈송이로 떨어뜨린다
    private func dropPendingSpill(from ledge: SnowSurface) {
        let y = ledge.baseY + 1
        if ledge.pendingSpill.left > 0.6 {
            spill(mass: ledge.pendingSpill.left, at: CGPoint(x: ledge.originX - 1, y: y), dir: -1)
            ledge.pendingSpill.left = 0
        }
        if ledge.pendingSpill.right > 0.6 {
            spill(mass: ledge.pendingSpill.right, at: CGPoint(x: ledge.originX + ledge.width + 1, y: y), dir: 1)
            ledge.pendingSpill.right = 0
        }
    }

    private func spill(mass: CGFloat, at p: CGPoint, dir: CGFloat) {
        guard mass > 0.05 else { return }
        let count = min(Int(mass / 1.5) + 1, 6)
        for _ in 0..<count {
            makeFlake(at: p, vel: SIMD2(Float(dir) * .random(in: 5...30), .random(in: -20...5)),
                      size: .random(in: 2...3.5), mass: mass / CGFloat(count), fresh: false)
        }
    }

    // MARK: 눈송이

    private func makeFlake(at p: CGPoint, vel: SIMD2<Float>?, size s: Float, mass: CGFloat, fresh: Bool) {
        let limit = Int(config.maxFlakeDensity * Double(size.width * size.height) / 1_000_000)
        guard flakes.count < limit else { return }
        let fall = (28 + s * 13) * Float(config.fallSpeed)
        let landsOnWindows = !fresh || Double.random(in: 0..<100) < config.windowCatchPercent
        flakes.append(Flake(pos: SIMD2(Float(p.x), Float(p.y)), vel: vel ?? SIMD2(0, -fall),
                            fall: fall, phase: .random(in: 0...(2 * .pi)), size: s,
                            alpha: fresh ? .random(in: 0.55...1) : 0.95, mass: mass, fresh: fresh,
                            landsOnWindows: landsOnWindows))
    }

    private func spawnFlakes(_ dt: CGFloat) {
        spawnCarry += config.flakesPerSecond * Double(size.width / 1000) * Double(dt)
        let lo = Float(min(config.flakeMinSize, config.flakeMaxSize))
        let hi = Float(max(config.flakeMinSize, config.flakeMaxSize))
        while spawnCarry >= 1 {
            spawnCarry -= 1
            let s = Float.random(in: lo...hi)
            makeFlake(at: CGPoint(x: .random(in: -20...(size.width + 20)), y: size.height + 8),
                      vel: nil, size: s, mass: CGFloat(s) * 0.5, fresh: true)
        }
    }

    /// 부서진 눈사람·눈오리: 대부분은 그 자리 바닥에 쌓인 눈으로 돌아가고, 나머지는 사방으로 퍽 흩날린다.
    private func burst(area: CGFloat, at center: CGPoint, radius: CGFloat) {
        let mass = area / SnowSurface.colWidth
        ground.deposit(mass * 0.7, at: center.x, spread: max(2, Int(radius / SnowSurface.colWidth)))
        let count = min(40, max(8, Int(radius * 1.2)))
        for _ in 0..<count {
            let a = CGFloat.random(in: 0...(2 * .pi))
            let d = CGFloat.random(in: 0...radius)
            let p = CGPoint(x: center.x + cos(a) * d, y: center.y + sin(a) * d)
            let vel = SIMD2(Float(cos(a) * .random(in: 40...170)), Float(abs(sin(a)) * .random(in: 60...240) + 40))
            makeFlake(at: p, vel: vel, size: .random(in: 1.5...4), mass: mass * 0.3 / CGFloat(count), fresh: false)
        }
    }

    /// 손이나 제설기가 밀어낸 눈 일부를 가루로 흩날린다. 가루도 질량을 가지고 다시 쌓인다.
    private func spray(mass: CGFloat, from p: CGPoint, dir: CGFloat, power: CGFloat) {
        guard mass > 0.05 else { return }
        let count = min(Int(mass / 0.5) + 1, 10)
        for _ in 0..<count {
            let vel = SIMD2(Float(dir * .random(in: 30...140) * power + mouseVel.dx * 0.15),
                            Float(CGFloat.random(in: 90...230) * power))
            makeFlake(at: p, vel: vel, size: .random(in: 1.5...3.5), mass: mass / CGFloat(count), fresh: false)
        }
    }

    /// 눈송이가 내려앉을 면. 창 윗변을 먼저 보고, 없으면 바닥.
    /// 이번 프레임에 눈 표면을 위에서 아래로 지나간 경우만 내려앉는다 (창 안쪽에서 올라온 눈은 통과).
    private func landingSurface(x: CGFloat, fromY: CGFloat, toY: CGFloat, size: CGFloat,
                                onWindows: Bool) -> SnowSurface? {
        for ledge in ledgeList where onWindows && x >= ledge.originX && x < ledge.originX + ledge.width
            && fromY >= ledge.baseY {
            if let top = ledge.surfaceY(at: x), toY <= top + size * 0.3, fromY >= top - 2 {
                return ledge
            }
        }
        return toY <= ground.height(at: x) + size * 0.3 ? ground : nil
    }

    private func updateFlakes(_ dt: Float) {
        let wind = Float(config.wind)
        let k = min(1, 2.8 * dt)
        let width = Float(size.width)
        let accumulation = CGFloat(config.accumulation)

        // 커서 바람은 옵션이 켜져 있고 커서가 움직일 때만 계산한다
        var mouse: SIMD2<Float>?
        let mv = SIMD2(Float(mouseVel.dx), Float(mouseVel.dy))
        if config.mouseWindOnFlakes, let m = lastMouse, simd_length(mv) > 40 {
            mouse = SIMD2(Float(m.x), Float(m.y))
        }

        flakeInstances.removeAll(keepingCapacity: true)
        var i = 0
        while i < flakes.count {
            var f = flakes[i]
            let fromY = CGFloat(f.pos.y)
            f.phase += dt * 1.4
            let target = SIMD2(sin(f.phase) * f.fall * 0.35 + wind, -f.fall)
            f.vel += (target - f.vel) * k

            if let m = mouse {
                let d = simd_distance(f.pos, m)
                if d < 90 { f.vel += mv * ((1 - d / 90) * min(1, 6 * dt) * 0.6) }
            }

            f.pos += f.vel * dt

            var done = false
            if f.pos.x < -40 || f.pos.x > width + 40 {
                done = true
            } else if f.vel.y < 0 {
                let x = CGFloat(f.pos.x)
                if let surface = landingSurface(x: x, fromY: fromY, toY: CGFloat(f.pos.y), size: CGFloat(f.size),
                                                onWindows: f.landsOnWindows) {
                    var amount = f.mass
                    if f.fresh {
                        // 최대 높이의 80%까지는 그대로 쌓이고, 그 위에서 줄어들어 최대 높이에서 멈춘다
                        let cap = CGFloat(surface === ground ? config.maxPile : config.windowSnowMax)
                        let room = (cap - surface.height(at: x)) / (cap * 0.2)
                        amount *= accumulation * min(1, max(0, room))
                    }
                    let lost = surface.deposit(amount, at: x, spread: 2)
                    if surface.spills {
                        surface.pendingSpill.left += lost.left
                        surface.pendingSpill.right += lost.right
                    }
                    done = true
                }
            }

            if done {
                flakes.swapAt(i, flakes.count - 1)
                flakes.removeLast()
            } else {
                flakes[i] = f
                flakeInstances.append(SIMD4(f.pos.x, f.pos.y, f.size, f.alpha))
                i += 1
            }
        }
    }

    // MARK: 마우스로 쌓인 눈 만지기

    private func updateMouse(_ dt: CGFloat) {
        let global = NSEvent.mouseLocation
        let p = CGPoint(x: global.x - screenOrigin.x, y: global.y - screenOrigin.y)
        let r = CGFloat(config.handRadius)
        let inside = p.x >= -r && p.x <= size.width + r && p.y >= -r && p.y <= size.height + r

        let previous = lastMouse
        if let previous, inside {
            let v = CGVector(dx: (p.x - previous.x) / dt, dy: (p.y - previous.y) / dt)
            mouseVel = CGVector(dx: mouseVel.dx * 0.5 + v.dx * 0.5, dy: mouseVel.dy * 0.5 + v.dy * 0.5)
        } else {
            mouseVel = .zero
        }
        lastMouse = inside ? p : nil

        if draggingPlow && NSEvent.pressedMouseButtons & 1 == 0 { draggingPlow = false }
        let overPlow = hasPlow && plowHitTest(p)
        toys.updatePointer(inside ? p : nil)
        let wantsMouse = draggingPlow || overPlow || toys.wantsMouse(at: p)
        if let window = overlayWindow, window.ignoresMouseEvents == wantsMouse {
            window.ignoresMouseEvents = !wantsMouse
        }

        guard config.pushPile, toys.tool == .hand, inside, !wantsMouse else { return }

        // 빠르게 움직여도 눈을 건너뛰지 않도록 이전 위치부터 경로를 따라 훑는다
        let from = previous ?? p
        let distance = hypot(p.x - from.x, p.y - from.y)
        let steps = max(1, Int(distance / (r * 0.5)))
        let dirX: CGFloat = abs(mouseVel.dx) > 60 ? (mouseVel.dx > 0 ? 1 : -1) : 0
        let lowest = min(from.y, p.y) - r
        for surface in [ground!] + ledgeList where lowest < surface.baseY + surface.peak + 1 {
            for s in 1...steps {
                let t = CGFloat(s) / CGFloat(steps)
                let c = CGPoint(x: from.x + (p.x - from.x) * t, y: from.y + (p.y - from.y) * t)
                // 창 위의 눈은 커서가 창 윗변보다 위에 있을 때만 민다 (제목 막대 클릭 방해 방지)
                if surface.spills && c.y < surface.baseY - 2 { continue }
                handBrush(on: surface, at: c, radius: r, dirX: dirX)
            }
        }
    }

    /// 커서 주변 원 안에 들어온 눈을 덜어 옆으로 밀어낸다.
    /// 옆으로 움직이는 중이면 진행 방향으로, 아니면 원 중심에서 먼 쪽으로 민다.
    private func handBrush(on surface: SnowSurface, at c: CGPoint, radius r: CGFloat, dirX: CGFloat) {
        let i0 = max(0, surface.column(c.x - r)), i1 = min(surface.count - 1, surface.column(c.x + r))
        guard i0 <= i1 else { return }
        let cy = c.y - surface.baseY

        // 밀린 눈이 쌓일 양옆 구간의 원래 높이 (최대 높이 제한은 새로 밀려온 눈에만 적용)
        let spread = 4
        let zones = [CGFloat(-1), CGFloat(1)].map { dir -> (lo: Int, before: [CGFloat]) in
            let center = surface.column(c.x + dir * (r + 6))
            let lo = max(0, center - spread), hi = min(surface.count - 1, center + spread)
            return (lo, lo <= hi ? Array(surface.heights[lo...hi]) : [])
        }

        var left: CGFloat = 0, right: CGFloat = 0
        for i in i0...i1 {
            let dx = surface.columnCenter(i) - c.x
            guard abs(dx) < r else { continue }
            let bottom = max(0, cy - sqrt(r * r - dx * dx))
            let excess = surface.heights[i] - bottom
            guard excess > 0 else { continue }
            surface.heights[i] = bottom
            let side = dirX != 0 ? dirX : (dx < 0 ? -1 : 1)
            if side < 0 { left += excess } else { right += excess }
        }
        guard left + right > 0.01 else { return }
        surface.markChanged()

        let moving = hypot(mouseVel.dx, mouseVel.dy) > 20
        let sprayShare: CGFloat = config.sprayPowder && moving ? 0.12 : 0
        for (amount, dir) in [(left, CGFloat(-1)), (right, CGFloat(1))] where amount > 0 {
            let lost = surface.deposit(amount * (1 - sprayShare), at: c.x + dir * (r + 6), spread: 4)
            if surface.spills {
                surface.pendingSpill.left += lost.left
                surface.pendingSpill.right += lost.right
            }
            spray(mass: amount * sprayShare,
                  from: CGPoint(x: c.x + dir * r * 0.7, y: surface.baseY + surface.height(at: c.x + dir * r) + 2),
                  dir: dir, power: 0.8)
        }

        // 이리저리 밀어도 산이 끝없이 높아지지 않도록, 밀려온 눈은 최대 높이까지만 남긴다 (넘치는 만큼은 흩어져 없어진다)
        let cap = CGFloat(surface.spills ? min(config.handMaxHeight, config.windowSnowMax) : config.handMaxHeight)
        for zone in zones {
            for (k, original) in zone.before.enumerated() {
                let i = zone.lo + k
                let limit = max(cap, original)
                if surface.heights[i] > limit { surface.heights[i] = limit }
            }
        }
    }

    // MARK: 제설기

    private func plowHitTest(_ p: CGPoint) -> Bool {
        plow.calculateAccumulatedFrame().insetBy(dx: -6, dy: -6).contains(p)
    }

    // SnowView가 전달하는 마우스 이벤트 (뷰 좌표 = 씬 좌표)

    func pointerDown(at p: CGPoint) {
        guard hasPlow, plowHitTest(p) else {
            toys.pointerDown(at: p)
            return
        }
        draggingPlow = true
        grabOffset = p.x - plowX
        plowTargetX = plowX
    }

    func pointerDragged(to p: CGPoint) {
        guard draggingPlow else {
            toys.pointerDragged(to: p)
            return
        }
        plowTargetX = min(max(p.x - grabOffset, 10), size.width - 10)
    }

    func pointerUp() {
        draggingPlow = false
        toys.pointerUp()
    }

    /// 눈이 시작 높이 이상 쌓이면 한쪽 끝까지 밀고, 반대로 돌아 다른 끝까지 미는 것을 반복한다.
    /// 끝에 닿았을 때 남은 눈이 거의 없으면 멈춘다. 사용자가 끄는 동안에는 쉰다.
    private func updateAutoPlow() {
        guard config.plowAuto, !draggingPlow else { return }
        let edgeLeft: CGFloat = 10, edgeRight = size.width - 10
        if !autoClearing {
            // 매 프레임 계산하지 않도록 최고 높이로 먼저 거르고, 넘으면 평균 높이로 확인한다
            guard ground.peak > CGFloat(config.plowAutoStartHeight),
                  ground.typicalPeak() > CGFloat(config.plowAutoStartHeight) else { return }
            autoClearing = true
            // 가까운 끝 쪽으로 먼저 민다
            autoDir = plowX < size.width / 2 ? -1 : 1
        }
        plowTargetX = autoDir < 0 ? edgeLeft : edgeRight
    }

    /// 자동 제설이 화면 끝에 닿았을 때, 그 프레임에 둔덕을 화면 밖으로 밀어낸 뒤의 실제 눈 높이를 보고
    /// 멈출지 되돌아갈지 정한다. (밀어내기 전 값을 보면 삽 앞 둔덕을 남은 눈으로 착각해 끝없이 왕복한다)
    private func checkAutoPlowEdge() {
        guard autoClearing, config.plowAuto, !draggingPlow else { return }
        let target: CGFloat = autoDir < 0 ? 10 : size.width - 10
        guard abs(plowX - target) < 1 else { return }
        // 눈이 계속 내리는 중에도 끝없이 돌지 않도록, 시작 높이의 절반 아래면 다 치운 것으로 본다
        let remaining = ground.typicalPeak()
        if remaining < max(1, CGFloat(config.plowAutoStartHeight) / 2) {
            autoClearing = false
        } else {
            autoDir = -autoDir
            plowTargetX = autoDir < 0 ? 10 : size.width - 10
        }
    }

    private func updatePlow(_ dt: CGFloat) {
        updateAutoPlow()
        defer { checkAutoPlowEdge() }
        let speed = autoClearing && !draggingPlow ? config.plowAutoSpeed : config.plowSpeed
        let maxStep = CGFloat(speed) * dt
        let delta = min(max(plowTargetX - plowX, -maxStep), maxStep)
        plowX += delta
        if abs(delta) > 0.01 {
            let dir: CGFloat = delta > 0 ? 1 : -1
            if dir != plow.facing { plow.facing = dir }
            plow.roll(by: delta)
        }
        plow.position = CGPoint(x: plowX, y: 0)

        // 차체 아래와 삽날이 지나간 칸의 눈을 모두 모아 삽날 앞에 쌓는다.
        // 삽날이 화면 끝을 넘어가면 그 눈은 화면 밖으로 밀려나 사라진다.
        let dir = plow.facing
        let front = plowX + dir * PlowNode.frontOffset
        let rear = plowX - dir * PlowNode.rearOffset
        if abs(delta) > 0.01 {
            toys.crumbleAhead(frontX: front, plowX: plowX, dir: dir)
        }
        let i0 = max(0, ground.column(min(front, rear))), i1 = min(ground.count - 1, ground.column(max(front, rear)))
        guard i0 <= i1 else { return }
        var collected: CGFloat = 0
        for i in i0...i1 {
            collected += ground.heights[i]
            ground.heights[i] = 0
        }
        guard collected > 0.01 else { return }
        ground.markChanged()

        // 삽 앞 구간의 원래 눈 높이를 기억해 둔다 (높이 제한은 새로 밀려온 눈에만 적용)
        let start = ground.column(front + dir * 2)
        let end = ground.column(front + dir * 400)
        let lo = max(0, min(start, end)), hi = min(ground.count - 1, max(start, end))
        let before = lo <= hi ? Array(ground.heights[lo...hi]) : []

        let sprayShare: CGFloat = config.sprayPowder && abs(delta) > 0.5 && collected > 1 ? 0.06 : 0
        ground.deposit(collected * (1 - sprayShare), at: front + dir * 9, spread: 5)
        spray(mass: collected * sprayShare,
              from: CGPoint(x: front, y: max(ground.height(at: front + dir * 6), 36)),
              dir: dir, power: 1.1)

        // 밀린 눈이 바늘처럼 솟지 않도록 삽날 앞 구간만 여러 번 무너뜨려 쐐기 모양 둔덕을 만든다.
        // 삽날 뒤로는 흘러가지 않게 삽날 바로 앞 칸부터만 계산한다.
        ground.relaxRange(lo, hi, limit: 1.0, iterations: 24)
        capBerm(lo, before: before)
    }

    /// 삽 앞에 새로 밀려온 눈이 최대 높이를 넘지 않게 자른다. 넘치는 만큼은 실제 제설차처럼
    /// 옆으로 밀려난 것으로 보고 없앤다. 원래 있던 눈은 그 높이까지 그대로 두므로
    /// 둔덕은 삽 바로 앞이 가장 높은 산(쐐기) 모양이 되고, 화면 끝에서 솟구치지도 않는다.
    private func capBerm(_ lo: Int, before: [CGFloat]) {
        let cap = CGFloat(config.plowMaxBerm)
        for (k, original) in before.enumerated() {
            let i = lo + k
            let limit = max(cap, original)
            if ground.heights[i] > limit { ground.heights[i] = limit }
        }
        ground.markChanged()
    }
}
