import SwiftUI

/// 설정 창 왼쪽 목록의 카테고리
private enum SettingsCategory: String, CaseIterable, Identifiable {
    case snow, windows, mouse, lights, plow, displays, performance

    var id: Self { self }

    var title: String {
        switch self {
        case .snow: "눈"
        case .windows: "창 위의 눈"
        case .mouse: "마우스"
        case .lights: "조명"
        case .plow: "제설기"
        case .displays: "모니터"
        case .performance: "성능"
        }
    }

    var icon: String {
        switch self {
        case .snow: "snowflake"
        case .windows: "macwindow"
        case .mouse: "cursorarrow.motionlines"
        case .lights: "lightbulb"
        case .plow: "car"
        case .displays: "display.2"
        case .performance: "gauge.with.dots.needle.33percent"
        }
    }
}

private final class CategorySelection: ObservableObject {
    @Published var category: SettingsCategory? = .snow
}

struct SettingsView: View {
    @ObservedObject var settings: Settings
    let clearSnow: () -> Void

    // @State는 매크로라 Command Line Tools 빌드에서 쓸 수 없어서 ObservableObject로 선택을 들고 있는다
    @StateObject private var selection = CategorySelection()
    private var category: SettingsCategory? { selection.category }

    private var c: Binding<SnowConfig> { $settings.config }

    var body: some View {
        NavigationSplitView {
            List(SettingsCategory.allCases, selection: $selection.category) { item in
                Label(item.title, systemImage: item.icon)
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 220)
            .safeAreaInset(edge: .bottom) {
                Button("기본값으로 되돌리기") { settings.config = SnowConfig() }
                    .buttonStyle(.link)
                    .padding(.bottom, 12)
            }
        } detail: {
            Form {
                switch category ?? .snow {
                case .snow: snowSection
                case .windows: windowsSection
                case .mouse: mouseSection
                case .lights: lightsSection
                case .plow: plowSection
                case .displays: displaysSection
                case .performance: performanceSection
                }
            }
            .formStyle(.grouped)
            .navigationTitle((category ?? .snow).title)
        }
        .frame(minWidth: 640, minHeight: 420)
    }

    private var snowSection: some View {
        Section {
            Toggle("눈 내리기", isOn: c.snowing)
            SliderRow("눈의 양", value: c.flakesPerSecond, in: 5...300)
            SliderRow("눈송이 최소 크기", value: c.flakeMinSize, in: 1...10, decimals: 1)
            SliderRow("눈송이 최대 크기", value: c.flakeMaxSize, in: 1...12, decimals: 1)
            SliderRow("떨어지는 속도", value: c.fallSpeed, in: 0.3...3, prefix: "×", decimals: 1)
            SliderRow("바람", value: c.wind, in: -60...60)
            SliderRow("쌓이는 속도", value: c.accumulation, in: 0...5, prefix: "×", decimals: 1)
            SliderRow("최대 쌓이는 높이", value: c.maxPile, in: 20...400, unit: "pt")
            Button("쌓인 눈 모두 치우기", action: clearSnow)
        }
    }

    private var windowsSection: some View {
        Section {
            Toggle("창 위에도 눈 쌓기", isOn: c.windowSnow)
            SliderRow("창 위 최대 높이", value: c.windowSnowMax, in: 5...120, unit: "pt")
                .disabled(!settings.config.windowSnow)
            Toggle("가득 차면 무게로 떨어지기", isOn: c.windowSnowAvalanche)
                .disabled(!settings.config.windowSnow)
            SliderRow("창 위에 내려앉는 비율", value: c.windowCatchPercent, in: 0...100, unit: "%")
                .disabled(!settings.config.windowSnow)
        } footer: {
            Text("내려앉지 않은 눈은 창을 지나 아래 창이나 바닥까지 떨어집니다. 창을 움직이면 쌓인 눈이 털려 떨어지고, 최대 높이 가까이 쌓이면 무게 때문에 한 덩어리씩 떨어집니다.")
        }
    }

    private var mouseSection: some View {
        Section {
            Toggle("커서로 쌓인 눈 밀기", isOn: c.pushPile)
            SliderRow("손 크기", value: c.handRadius, in: 6...60, unit: "pt")
                .disabled(!settings.config.pushPile)
            SliderRow("밀어 모은 눈 최대 높이", value: c.handMaxHeight, in: 5...150, unit: "pt")
                .disabled(!settings.config.pushPile)
            Toggle("밀 때 눈가루 튀기기", isOn: c.sprayPowder)
                .disabled(!settings.config.pushPile)
            Toggle("떨어지는 눈도 커서에 날리기", isOn: c.mouseWindOnFlakes)
        }
    }

    private var lightsSection: some View {
        Section {
            Toggle("조명 켜기", isOn: c.lightsOn)
            Toggle("다른 창 앞에 표시", isOn: c.lightsInFront)
            Picker("테마", selection: c.lightTheme) {
                ForEach(LightTheme.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            SliderRow("장식 크기", value: c.ornamentScale, in: 0.6...1.8, prefix: "×", decimals: 1)
                .disabled(settings.config.lightTheme != .christmas)
            SliderRow("전구 간격", value: c.bulbSpacing, in: 20...120, unit: "pt")
            SliderRow("빛 번짐", value: c.lightBrightness, in: 0...1, unit: "%", factor: 100)
            SliderRow("깜빡임 속도", value: c.twinkleSpeed, in: 0...4, prefix: "×", decimals: 1)
        } footer: {
            Text("크리스마스 장식: 산타, 막대사탕, 진저브레드 쿠키, 루돌프, 트리, 별, 선물상자, 종이 작은 전구와 번갈아 매달려 흔들립니다.")
        }
    }

    private var plowSection: some View {
        Section {
            Toggle("제설기 보이기", isOn: c.plowOn)
            Toggle("모든 모니터에 제설기 두기", isOn: c.plowAllScreens)
                .disabled(!settings.config.plowOn)
            SliderRow("삽 앞 최대 눈 높이", value: c.plowMaxBerm, in: 10...150, unit: "pt")
            SliderRow("끌 때 최고 속도", value: c.plowSpeed, in: 100...2000)
            Toggle("자동 제설", isOn: c.plowAuto)
            SliderRow("자동 제설 시작 높이", value: c.plowAutoStartHeight, in: 2...200, unit: "pt")
                .disabled(!settings.config.plowAuto)
            SliderRow("자동 제설 속도", value: c.plowAutoSpeed, in: 50...1000)
                .disabled(!settings.config.plowAuto)
        } footer: {
            Text("제설기를 잡고 좌우로 끌 수도 있습니다. 끄는 동안에는 자동 제설이 쉽니다. 삽 앞에 쌓이는 눈은 산 모양을 유지하고, 최대 높이를 넘는 만큼은 옆으로 밀려나 사라집니다.")
        }
    }

    private var displaysSection: some View {
        Section {
            ForEach(NSScreen.screens, id: \.displayUUID) { screen in
                Toggle(isOn: displayEnabled(screen.displayUUID)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(screen.localizedName + (screen == NSScreen.screens.first ? " (주 모니터)" : ""))
                        Text("\(Int(screen.frame.width)) × \(Int(screen.frame.height))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } footer: {
            Text("끈 모니터에는 눈, 조명, 제설기, 창 위의 눈이 모두 나타나지 않습니다.")
        }
    }

    private func displayEnabled(_ id: String) -> Binding<Bool> {
        Binding(get: { !settings.config.disabledDisplays.contains(id) },
                set: { on in
                    settings.config.disabledDisplays.removeAll { $0 == id }
                    if !on { settings.config.disabledDisplays.append(id) }
                })
    }

    private var performanceSection: some View {
        Section {
            Picker("프레임", selection: c.frameRate) {
                Text("30 fps").tag(30)
                Text("60 fps").tag(60)
            }
            SliderRow("최대 눈송이 밀도 (100만 pt²당)", value: c.maxFlakeDensity, in: 200...6000)
            Toggle("저해상도 렌더링 (Retina 화면 부담 감소)", isOn: c.lowResolution)
        } footer: {
            Text("30 fps로 낮추면 눈이 내리는 동안 CPU 사용량이 가장 많이 줄어듭니다.")
        }
    }
}

/// 슬라이더와 직접 입력 칸. 입력 칸은 Enter나 포커스를 잃을 때 적용되고, 범위 밖 값은 범위로 맞춘다.
private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let prefix: String
    let unit: String
    let decimals: Int
    /// 화면에 보이는 값 = 실제 값 × factor (예: 0~1을 0~100%로 보이기)
    let factor: Double

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>,
         prefix: String = "", unit: String = "", decimals: Int = 0, factor: Double = 1) {
        self.title = title
        _value = value
        self.range = range
        self.prefix = prefix
        self.unit = unit
        self.decimals = decimals
        self.factor = factor
    }

    private var formatter: NumberFormatter {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.minimumFractionDigits = decimals
        f.maximumFractionDigits = decimals
        return f
    }

    /// 입력 칸용: 보이는 단위로 읽고 쓰며, 쓸 때 범위로 맞춘다
    private var displayed: Binding<Double> {
        Binding(get: { value * factor },
                set: { value = min(max($0 / factor, range.lowerBound), range.upperBound) })
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                Slider(value: $value, in: range)
                if !prefix.isEmpty {
                    Text(prefix).foregroundStyle(.secondary)
                }
                TextField("", value: displayed, formatter: formatter)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 64)
                Text(unit)
                    .foregroundStyle(.secondary)
                    .frame(width: 18, alignment: .leading)
            }
        }
    }
}
