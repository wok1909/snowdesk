import Combine
import Foundation

/// 설정 창에서 바꿀 수 있는 모든 값. UserDefaults에 JSON으로 저장된다.
struct SnowConfig: Codable, Equatable {
    // 눈
    var snowing = true
    /// 화면 폭 1000pt당 초당 눈송이 수
    var flakesPerSecond: Double = 55
    var flakeMinSize: Double = 1.5
    var flakeMaxSize: Double = 5
    var fallSpeed: Double = 1
    var wind: Double = 5
    /// 쌓이는 속도 배율
    var accumulation: Double = 1
    var maxPile: Double = 160

    // 마우스 상호작용
    var pushPile = true
    var handRadius: Double = 16
    /// 커서로 밀어 모은 눈 더미의 최대 높이 (원래 쌓여 있던 눈은 그대로 둔다)
    var handMaxHeight: Double = 30
    var sprayPowder = true
    var mouseWindOnFlakes = false

    // 조명
    var lightsOn = true
    var bulbSpacing: Double = 44
    var lightBrightness: Double = 0.6
    var twinkleSpeed: Double = 1
    var lightTheme = LightTheme.classic
    /// 조명을 다른 창 앞에 둘지 (끄면 다른 창 뒤, 바탕화면 바로 위)
    var lightsInFront = true
    /// 크리스마스 장식 크기 배율
    var ornamentScale: Double = 1

    // 제설기
    var plowOn = true
    var plowSpeed: Double = 650
    /// 눈이 쌓이면 제설기가 스스로 좌우로 오가며 치운다
    var plowAuto = true
    /// 가장 높은 곳이 이 높이를 넘으면 자동 제설 시작
    var plowAutoStartHeight: Double = 20
    var plowAutoSpeed: Double = 220
    /// 모든 모니터에 제설기를 하나씩 둔다 (끄면 주 모니터에만)
    var plowAllScreens = true
    /// 삽 앞에 쌓이는 눈의 최대 높이. 넘치는 만큼은 옆으로 밀려난 것으로 보고 없앤다.
    var plowMaxBerm: Double = 40

    // 모니터
    /// 효과를 끈 모니터들의 고유 ID (NSScreen.displayUUID)
    var disabledDisplays: [String] = []

    // 성능
    var frameRate = 60
    /// 화면 넓이 100만 pt²당 최대 눈송이 수. 화면마다 넓이에 비례한 상한을 써서 모니터 간 밀도를 맞춘다.
    var maxFlakeDensity: Double = 2000
    /// Retina 화면에서도 1배 해상도로 그려 GPU·합성 부담을 줄인다
    var lowResolution = false

    // 창 위의 눈
    var windowSnow = true
    var windowSnowMax: Double = 30
    /// 창 위 눈이 최대 높이 가까이 쌓이면 무게 때문에 한 덩어리씩 떨어진다
    var windowSnowAvalanche = true
    /// 내리는 눈 중 창 위에 내려앉는 비율(%). 나머지는 창을 지나 아래로 떨어진다.
    var windowCatchPercent: Double = 30

    init() {}

    /// 버전이 바뀌어 새 항목이 생겨도 기존 저장값을 살리도록, 없는 키는 기본값을 쓴다.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func load<T: Decodable>(_ key: CodingKeys, _ value: inout T) {
            if let v = try? c.decode(T.self, forKey: key) { value = v }
        }
        load(.snowing, &snowing)
        load(.flakesPerSecond, &flakesPerSecond)
        load(.flakeMinSize, &flakeMinSize)
        load(.flakeMaxSize, &flakeMaxSize)
        load(.fallSpeed, &fallSpeed)
        load(.wind, &wind)
        load(.accumulation, &accumulation)
        load(.maxPile, &maxPile)
        load(.pushPile, &pushPile)
        load(.handRadius, &handRadius)
        load(.handMaxHeight, &handMaxHeight)
        load(.sprayPowder, &sprayPowder)
        load(.mouseWindOnFlakes, &mouseWindOnFlakes)
        load(.lightsOn, &lightsOn)
        load(.bulbSpacing, &bulbSpacing)
        load(.lightBrightness, &lightBrightness)
        load(.twinkleSpeed, &twinkleSpeed)
        load(.lightTheme, &lightTheme)
        load(.lightsInFront, &lightsInFront)
        load(.ornamentScale, &ornamentScale)
        load(.plowOn, &plowOn)
        load(.plowSpeed, &plowSpeed)
        load(.plowAuto, &plowAuto)
        load(.plowAutoStartHeight, &plowAutoStartHeight)
        load(.plowAutoSpeed, &plowAutoSpeed)
        load(.plowAllScreens, &plowAllScreens)
        load(.plowMaxBerm, &plowMaxBerm)
        load(.frameRate, &frameRate)
        load(.disabledDisplays, &disabledDisplays)
        load(.maxFlakeDensity, &maxFlakeDensity)
        load(.lowResolution, &lowResolution)
        load(.windowSnow, &windowSnow)
        load(.windowSnowMax, &windowSnowMax)
        load(.windowSnowAvalanche, &windowSnowAvalanche)
        load(.windowCatchPercent, &windowCatchPercent)
    }
}

enum LightTheme: String, Codable, CaseIterable {
    /// 색 전구만
    case classic
    /// 산타·막대사탕·쿠키·루돌프·트리 등 장식과 작은 전구를 번갈아 매단다
    case christmas

    var title: String {
        switch self {
        case .classic: "클래식 전구"
        case .christmas: "크리스마스 장식"
        }
    }
}

final class Settings: ObservableObject {
    private static let key = "SnowConfig"

    @Published var config: SnowConfig {
        didSet {
            guard config != oldValue, let data = try? JSONEncoder().encode(config) else { return }
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    init() {
        // swift run으로 실행하던 때는 실행 파일 이름("SnowDesk") 도메인에 저장됐다. 앱 번들로 처음 실행하면 옮겨 온다.
        if UserDefaults.standard.data(forKey: Self.key) == nil,
           let old = UserDefaults(suiteName: "SnowDesk")?.data(forKey: Self.key) {
            UserDefaults.standard.set(old, forKey: Self.key)
        }
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(SnowConfig.self, from: data) {
            config = saved
        } else {
            config = SnowConfig()
        }
    }
}
