import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private struct Overlay {
        let window: OverlayPanel
        let view: SnowView
        let scene: SnowScene
        let lightsWindow: OverlayPanel
        let lightsView: SnowView
        let lights: LightsScene
    }

    private var overlays: [Overlay] = []
    /// 지금 창들을 만들 때 꺼져 있던 모니터 (바뀌면 창을 다시 만든다)
    private var builtFor: [String] = []
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private let settings = Settings()
    private var cancellables: Set<AnyCancellable> = []
    /// 지금 쓰는 도구 (저장하지 않는다: 켤 때는 항상 손)
    private var tool = SnowTool.hand

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildOverlays()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "SnowDesk")
        rebuildMenu()

        settings.$config
            .removeDuplicates()
            .sink { [weak self] config in
                self?.apply(config)
                self?.rebuildMenu(config)
            }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)

        // 창 위에 눈을 쌓기 위해 다른 앱 창들의 위치를 주기적으로 읽는다
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, self.settings.config.windowSnow else { return }
            let windows = WindowTracker.snapshot()
            for overlay in self.overlays { overlay.scene.updateWindows(windows) }
        }

        if CommandLine.arguments.contains("--settings") { openSettings() }
    }

    @objc private func screensChanged() {
        buildOverlays()
    }

    /// 켜진 모니터마다 눈 창(화면 전체)과 조명 창(화면 위쪽 띠)을 만든다
    private func buildOverlays() {
        for overlay in overlays {
            overlay.view.stop()
            overlay.window.orderOut(nil)
            overlay.lightsView.stop()
            overlay.lightsWindow.orderOut(nil)
        }
        overlays = []

        let config = settings.config
        builtFor = config.disabledDisplays
        for screen in NSScreen.screens where !config.disabledDisplays.contains(screen.displayUUID) {
            let menuBarHeight = max(0, screen.frame.maxY - screen.visibleFrame.maxY)

            let lightsHeight = menuBarHeight + 140
            let lightsFrame = CGRect(x: screen.frame.minX, y: screen.frame.maxY - lightsHeight,
                                     width: screen.frame.width, height: lightsHeight)
            let lightsWindow = OverlayPanel(frame: lightsFrame)
            let lights = LightsScene(size: lightsFrame.size, menuBarHeight: menuBarHeight)
            let lightsView = SnowView(frame: CGRect(origin: .zero, size: lightsFrame.size), scene: lights)
            lightsWindow.contentView = lightsView
            lightsWindow.orderFrontRegardless()

            let window = OverlayPanel(screen: screen)
            let scene = SnowScene(size: screen.frame.size, screenOrigin: screen.frame.origin,
                                  menuBarHeight: menuBarHeight, isPrimary: screen == NSScreen.screens.first)
            scene.overlayWindow = window
            let view = SnowView(frame: CGRect(origin: .zero, size: screen.frame.size), scene: scene)
            window.contentView = view
            // 눈송이가 조명 앞에 오도록 눈 창을 나중에 올린다
            window.orderFrontRegardless()

            overlays.append(Overlay(window: window, view: view, scene: scene,
                                    lightsWindow: lightsWindow, lightsView: lightsView, lights: lights))
        }
        apply(config)
    }

    private func apply(_ config: SnowConfig) {
        if config.disabledDisplays != builtFor {
            buildOverlays()
            return
        }
        // 조명을 다른 창 뒤에 둘 때는 바탕화면 아이콘 바로 위 층에 둔다
        let lightsLevel = config.lightsInFront
            ? NSWindow.Level.statusBar
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        for overlay in overlays {
            overlay.scene.config = config
            overlay.scene.tool = tool
            overlay.view.frameRate = config.frameRate
            overlay.view.lowResolution = config.lowResolution
            overlay.lights.config = config
            overlay.lightsView.frameRate = 30
            overlay.lightsView.lowResolution = config.lowResolution
            if overlay.lightsWindow.level != lightsLevel {
                overlay.lightsWindow.level = lightsLevel
                overlay.lightsWindow.orderFrontRegardless()
                overlay.window.orderFrontRegardless()
            }
        }
    }

    private func rebuildMenu(_ config: SnowConfig? = nil) {
        let config = config ?? settings.config
        let menu = NSMenu()

        let snowItem = NSMenuItem(title: "눈 내리기", action: #selector(toggleSnow), keyEquivalent: "")
        snowItem.state = config.snowing ? .on : .off
        menu.addItem(snowItem)

        let lightsItem = NSMenuItem(title: "조명", action: #selector(toggleLights), keyEquivalent: "")
        lightsItem.state = config.lightsOn ? .on : .off
        menu.addItem(lightsItem)

        let plowItem = NSMenuItem(title: "제설기", action: #selector(togglePlow), keyEquivalent: "")
        plowItem.state = config.plowOn ? .on : .off
        menu.addItem(plowItem)

        menu.addItem(.separator())
        let toolMenu = NSMenu()
        for item in SnowTool.allCases {
            let entry = NSMenuItem(title: item.title, action: #selector(selectTool(_:)), keyEquivalent: "")
            entry.tag = item.rawValue
            entry.state = item == tool ? .on : .off
            entry.target = self
            toolMenu.addItem(entry)
        }
        let toolItem = NSMenuItem(title: "도구: \(tool.title)", action: nil, keyEquivalent: "")
        toolItem.submenu = toolMenu
        menu.addItem(toolItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "쌓인 눈·눈사람 모두 치우기", action: #selector(clearSnow), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "종료", action: #selector(quit), keyEquivalent: "q"))

        for item in menu.items where item.action != nil { item.target = self }
        statusItem.menu = menu
    }

    @objc private func toggleSnow() { settings.config.snowing.toggle() }
    @objc private func toggleLights() { settings.config.lightsOn.toggle() }
    @objc private func togglePlow() { settings.config.plowOn.toggle() }

    @objc private func selectTool(_ sender: NSMenuItem) {
        tool = SnowTool(rawValue: sender.tag) ?? .hand
        for overlay in overlays { overlay.scene.tool = tool }
        rebuildMenu()
    }

    @objc private func clearSnow() {
        for overlay in overlays { overlay.scene.clearPile() }
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let root = SettingsView(settings: settings) { [weak self] in self?.clearSnow() }
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.title = "SnowDesk 설정"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 700, height: 480))
            window.isReleasedWhenClosed = false
            // 다른 Space에 열려 안 보이는 일이 없도록 지금 보고 있는 Space로 가져온다
            window.collectionBehavior = [.moveToActiveSpace]
            settingsWindow = window
        }
        // 커서가 있는 화면 가운데에 띄운다
        if let window = settingsWindow, !window.isVisible,
           let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) {
            let area = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2,
                                          y: area.midY - window.frame.height / 2))
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
