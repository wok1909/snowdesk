import AppKit
import CoreGraphics

/// 다른 앱 창의 위치. 창 위에 눈을 쌓는 데 쓴다.
struct TrackedWindow {
    let id: Int
    /// Cocoa 전역 좌표 (주 화면 왼쪽 아래 원점)
    let frame: CGRect
    /// 윗변 중 앞에 있는 창에 가리지 않은 x 구간들 (전역 좌표)
    let visibleTop: [ClosedRange<CGFloat>]
}

enum WindowTracker {
    /// 창의 둥근 모서리 위에는 눈이 떠 보이므로 양 끝은 비운다
    private static let cornerInset: CGFloat = 8

    /// 화면에 보이는 일반 창들을 앞에서부터 순서대로 읽는다.
    /// 창 위치·크기만 쓰므로 화면 기록 권한이 필요 없다.
    static func snapshot() -> [TrackedWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]],
              let primary = NSScreen.screens.first else { return [] }
        let primaryTop = primary.frame.maxY
        let myPID = ProcessInfo.processInfo.processIdentifier

        var inFront: [CGRect] = []
        var result: [TrackedWindow] = []
        for info in list {
            guard info[kCGWindowLayer as String] as? Int == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.1 else { continue }
            // CoreGraphics는 왼쪽 위 원점, 아래로 증가
            let frame = CGRect(x: bounds.minX, y: primaryTop - bounds.maxY,
                               width: bounds.width, height: bounds.height)
            defer { inFront.append(frame) }

            let pid = info[kCGWindowOwnerPID as String] as? Int32
            guard pid != myPID, frame.width >= 80, frame.height >= 40,
                  let id = info[kCGWindowNumber as String] as? Int else { continue }

            // 윗변 바로 위 점을 덮는 앞 창들을 빼고 남은 구간
            let probeY = frame.maxY + 1
            var segments = [(frame.minX + cornerInset)...(frame.maxX - cornerInset)]
            for front in inFront where front.minY <= probeY && front.maxY >= probeY {
                segments = subtract(front.minX...front.maxX, from: segments)
                if segments.isEmpty { break }
            }
            result.append(TrackedWindow(id: id, frame: frame, visibleTop: segments))
        }
        return result
    }

    private static func subtract(_ cut: ClosedRange<CGFloat>,
                                 from segments: [ClosedRange<CGFloat>]) -> [ClosedRange<CGFloat>] {
        var out: [ClosedRange<CGFloat>] = []
        for s in segments {
            if cut.upperBound <= s.lowerBound || cut.lowerBound >= s.upperBound {
                out.append(s)
                continue
            }
            if cut.lowerBound > s.lowerBound { out.append(s.lowerBound...cut.lowerBound) }
            if cut.upperBound < s.upperBound { out.append(cut.upperBound...s.upperBound) }
        }
        return out
    }
}
