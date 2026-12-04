import CoreGraphics

/// 눈이 쌓이는 면 하나: 화면 바닥이나 창의 윗변.
///
/// colWidth 폭의 칸마다 높이 하나를 갖는 heightmap이다. 칸 사이 경사가 너무 가파르면
/// 눈이 낮은 쪽으로 흘러내린다(relax). 좌표는 모두 장면 좌표(pt)이고, 높이는 baseY 기준이다.
///
/// 그리기는 drawHeights를 SnowView가 Metal 버퍼로 넘겨 셰이더가 칸 사이를 보간해 그린다.
/// (SpriteKit 텍스처로 올리면 텍스처가 준비되기 전 프레임에 눈 영역이 번쩍여서 쓰지 않는다)
final class SnowSurface {
    static let colWidth: CGFloat = 2

    let originX: CGFloat
    let baseY: CGFloat
    /// 양 끝에서 눈이 흘러 떨어지는지 (창 윗변). 화면 바닥은 끝이 화면 밖이라 그냥 사라진다.
    let spills: Bool
    var heights: [CGFloat]
    /// 앞 창에 가려진 칸은 false. 가려진 칸에는 눈이 내려앉지 않고 그려지지도 않는다.
    var visible: [Bool]
    /// 높이가 바뀌어 텍스처를 다시 올려야 함
    var dirty = true
    /// 아직 흘러내릴 곳이 있을 수 있음. 한 번 안정되면 relax를 건너뛴다.
    var unsettled = false
    /// 마지막 업로드 때의 최고 높이
    private(set) var peak: CGFloat = 0
    /// 끝에서 흘러 떨어지길 기다리는 눈 (조금씩 모았다가 눈송이로 떨어뜨린다)
    var pendingSpill: (left: CGFloat, right: CGFloat) = (0, 0)

    /// 그리기용 높이 (3칸 평균, 가려진 칸은 -1). SnowView가 Metal로 그린다.
    private(set) var drawHeights: [Float]
    /// 그리는 영역 높이 (pt)
    let regionHeight: CGFloat

    init(originX: CGFloat, baseY: CGFloat, width: CGFloat, regionHeight: CGFloat, spills: Bool) {
        let n = max(2, Int((width / Self.colWidth).rounded(.up)))
        self.originX = originX
        self.baseY = baseY
        self.spills = spills
        heights = Array(repeating: 0, count: n)
        visible = Array(repeating: true, count: n)
        drawHeights = Array(repeating: 0, count: n)
        self.regionHeight = regionHeight
        upload()
    }

    var count: Int { heights.count }
    var width: CGFloat { CGFloat(heights.count) * Self.colWidth }

    func column(_ x: CGFloat) -> Int { Int(((x - originX) / Self.colWidth).rounded(.down)) }
    func columnCenter(_ i: Int) -> CGFloat { originX + (CGFloat(i) + 0.5) * Self.colWidth }

    func height(at x: CGFloat) -> CGFloat {
        let i = column(x)
        return heights.indices.contains(i) ? heights[i] : 0
    }

    /// 그 x에서 눈 표면의 장면 y. 면 밖이거나 가려진 칸이면 nil.
    func surfaceY(at x: CGFloat) -> CGFloat? {
        let i = column(x)
        guard heights.indices.contains(i), visible[i] else { return nil }
        return baseY + heights[i]
    }

    func markChanged() {
        dirty = true
        unsettled = true
    }

    func clear() {
        for i in heights.indices { heights[i] = 0 }
        dirty = true
    }

    /// amount(높이×칸 단위)를 x 주변 칸들에 삼각형 분포로 나눠 쌓는다.
    /// 면 밖으로 떨어진 몫을 왼쪽·오른쪽으로 나눠 돌려준다.
    @discardableResult
    func deposit(_ amount: CGFloat, at x: CGFloat, spread: Int) -> (left: CGFloat, right: CGFloat) {
        guard amount > 0 else { return (0, 0) }
        let center = column(x)
        let total = CGFloat((spread + 1) * (spread + 1))
        var lost: (left: CGFloat, right: CGFloat) = (0, 0)
        for k in -spread...spread {
            let i = center + k
            let share = amount * CGFloat(spread + 1 - abs(k)) / total
            if i < 0 {
                lost.left += share
            } else if i >= heights.count {
                lost.right += share
            } else {
                heights[i] += share
            }
        }
        markChanged()
        return lost
    }

    /// 경사가 limit보다 가파른 곳의 눈을 낮은 쪽으로 흘려보낸다.
    /// spills면 양 끝을 높이 0인 이웃처럼 다뤄서, 끝으로 넘친 눈을 pendingSpill에 모은다.
    func relax(limit: CGFloat, frame: Int) {
        let n = heights.count
        var changedAny = false
        var spillLeft: CGFloat = 0, spillRight: CGFloat = 0
        heights.withUnsafeMutableBufferPointer { h in
            for pass in 0..<3 {
                let forward = (pass + frame) % 2 == 0
                var changed = false
                for j in 0..<(n - 1) {
                    let i = forward ? j : n - 2 - j
                    let d = h[i] - h[i + 1]
                    guard abs(d) > limit else { continue }
                    let move = (abs(d) - limit) * 0.25
                    if d > 0 {
                        h[i] -= move
                        h[i + 1] += move
                    } else {
                        h[i] += move
                        h[i + 1] -= move
                    }
                    changed = true
                }
                if spills {
                    if h[0] > limit {
                        let move = (h[0] - limit) * 0.25
                        h[0] -= move
                        spillLeft += move
                        changed = true
                    }
                    if h[n - 1] > limit {
                        let move = (h[n - 1] - limit) * 0.25
                        h[n - 1] -= move
                        spillRight += move
                        changed = true
                    }
                }
                guard changed else { break }
                changedAny = true
            }
        }
        pendingSpill.left += spillLeft
        pendingSpill.right += spillRight
        if changedAny { dirty = true } else { unsettled = false }
    }

    /// 지정한 칸 범위 안에서만 경사 제한을 적용해 눈을 흘려보낸다. 범위 밖 칸은 건드리지 않는다.
    func relaxRange(_ lo: Int, _ hi: Int, limit: CGFloat, iterations: Int) {
        let lo = max(0, lo), hi = min(heights.count - 1, hi)
        guard lo < hi else { return }
        heights.withUnsafeMutableBufferPointer { h in
            for pass in 0..<iterations {
                var changed = false
                for j in lo..<hi {
                    let i = pass % 2 == 0 ? j : lo + hi - 1 - j
                    let d = h[i] - h[i + 1]
                    guard abs(d) > limit else { continue }
                    let move = (abs(d) - limit) * 0.45
                    if d > 0 {
                        h[i] -= move
                        h[i + 1] += move
                    } else {
                        h[i] += move
                        h[i + 1] -= move
                    }
                    changed = true
                }
                guard changed else { break }
            }
        }
        markChanged()
    }

    /// 눈에 보이는 "쌓인 높이": 30pt 폭 평균 높이 중 가장 높은 값.
    /// 눈송이 몇 개가 겹친 한두 칸짜리 뾰족한 곳에 휘둘리지 않도록 자동 제설 판단에 쓴다.
    func typicalPeak(window: Int = 15) -> CGFloat {
        let n = heights.count
        guard n > 0 else { return 0 }
        let w = min(window, n)
        var sum: CGFloat = 0
        for i in 0..<w { sum += heights[i] }
        var best = sum
        var i = w
        while i < n {
            sum += heights[i] - heights[i - w]
            best = max(best, sum)
            i += 1
        }
        return best / CGFloat(w)
    }

    /// 그리기용 높이를 갱신한다. 칸 경계가 각지게 보이지 않도록 3칸 평균을 쓴다.
    func upload() {
        let n = heights.count
        var top: CGFloat = 0
        heights.withUnsafeBufferPointer { h in
            for i in 0..<n {
                top = max(top, h[i])
                let avg = (h[max(i - 1, 0)] + h[i] + h[min(i + 1, n - 1)]) / 3
                drawHeights[i] = visible[i] ? Float(avg) : -1
            }
        }
        peak = top
        dirty = false
    }
}
