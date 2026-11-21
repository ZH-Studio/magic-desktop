import AppKit
import Foundation
import Metal
import SolarSystemPlugin
import Testing
@testable import WallpaperKit

@Suite("WallpaperKit 基础设施与插件契约")
struct WallpaperKitTests {
    @Test("SimulationClock 在倍率切换时保持模拟时刻连续不跳变")
    func clockContinuityAcrossRateSwitch() {
        let realOpt = ClockOption(id: "real", title: "真实", behavior: .scaled(rate: 1), autoPromoteSmooth: false)
        let hourOpt = ClockOption(id: "hour", title: "1s=1h", behavior: .scaled(rate: 3600), autoPromoteSmooth: true)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = SimulationClock(initialOption: realOpt, now: t0)

        let t1 = t0.addingTimeInterval(10)
        #expect(abs(clock.simulatedDate(at: t1).timeIntervalSince(t0) - 10) < 1e-6)

        // 在 t1 切换到 3600x，t1 瞬间模拟时刻不应跳变
        clock.selectOption(hourOpt, at: t1)
        #expect(abs(clock.simulatedDate(at: t1).timeIntervalSince(t0) - 10) < 1e-6)

        // 再过 2 秒真实时间，模拟时间应前进 7200 秒，且 realElapsed 仍为 12 秒
        let t2 = t1.addingTimeInterval(2)
        #expect(abs(clock.simulatedDate(at: t2).timeIntervalSince(t0) - 7210) < 1e-6)
        #expect(abs(clock.realElapsed(at: t2) - 12) < 1e-6)
    }

    @Test("SimulationClock 支持定格时刻同时保留真实动画秒表流逝")
    func pinnedClockKeepsElapsedTimeFlowing() {
        let sunset = Date(timeIntervalSince1970: 1_763_686_200)
        let pinned = ClockOption(id: "sunset", title: "黄金日落", behavior: .pinned(sunset), autoPromoteSmooth: false)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = SimulationClock(initialOption: pinned, now: t0)

        let tLater = t0.addingTimeInterval(45.5)
        #expect(clock.simulatedDate(at: tLater) == sunset)
        #expect(abs(clock.realElapsed(at: tLater) - 45.5) < 1e-6)
    }

    @Test("MenuRegistry 按激活插件动态切换标题、时间菜单与壁纸专属项")
    @MainActor
    func menuRegistrySwitchesPluginMenus() {
        final class MockPlugin: WallpaperPlugin {
            let id: String
            let displayName: String
            let headerTitle: String
            let defaultPerformanceMode: PerformanceMode = .smooth
            let clockSpec: ClockSpec
            let extraMenuSections: [MenuSection]
            init(id: String, name: String, header: String, clock: ClockSpec, extra: [MenuSection]) {
                self.id = id
                self.displayName = name
                self.headerTitle = header
                self.clockSpec = clock
                self.extraMenuSections = extra
            }
            func prepare(device: MTLDevice) throws {}
            func saverFrameInterval(simDate: Date, rate: Double, aspect: Double) -> TimeInterval { 60 }
            func encodeFrame(simDate: Date, realElapsed: TimeInterval, to target: MTLTexture) throws -> MTLCommandBuffer {
                fatalError("unused in menu test")
            }
        }

        var customTriggered = false
        let p1 = MockPlugin(
            id: "solar",
            name: "太阳系",
            header: "太阳系动态壁纸",
            clock: ClockSpec(options: [ClockOption(id: "real", title: "真实", behavior: .scaled(rate: 1), autoPromoteSmooth: false)], defaultOptionID: "real"),
            extra: []
        )
        let p2 = MockPlugin(
            id: "goldengate",
            name: "金门日落",
            header: "金门日落动态壁纸",
            clock: ClockSpec(submenuTitle: "时间模式", options: [
                ClockOption(id: "sunset", title: "黄金日落（经典定格）", behavior: .pinned(Date()), autoPromoteSmooth: false),
                ClockOption(id: "real", title: "真实时间", behavior: .scaled(rate: 1), autoPromoteSmooth: false),
            ], defaultOptionID: "sunset"),
            extra: [MenuSection(submenuTitle: "镜头模式", items: [
                MenuItemSpec(id: "dolly", title: "海岸推进运镜", isChecked: { true }, action: { customTriggered = true })
            ])]
        )

        let registry = MenuRegistry(
            plugins: [p1, p2],
            actions: .init(
                onSelectWallpaper: { _ in },
                onTogglePause: {},
                onSelectMode: { _ in },
                onSelectClockOption: { _ in },
                onToggleLogin: {},
                onToggleScreenSaver: {},
                onQuit: {}
            )
        )
        let menu = NSMenu()
        registry.populate(
            menu: menu,
            state: .init(activePluginID: "goldengate", isPaused: false, mode: .smooth, activeClockOptionID: "sunset", isLoginEnabled: false, isSaverActive: true)
        )

        #expect(menu.items.first?.title == "金门日落动态壁纸")
        #expect(menu.items.contains(where: { $0.title == "切换壁纸" }))
        #expect(menu.items.contains(where: { $0.title == "时间模式" }))
        #expect(menu.items.contains(where: { $0.title == "镜头模式" }))
        #expect(menu.items.contains(where: { $0.title == "取消设置为屏保" }))
        _ = customTriggered
    }

    @Test("SaverSharedConfig 序列化与旧版兼容读取")
    func saverConfigRoundTrip() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("saver_cfg_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let cfg = SaverSharedConfig(wallpaper: "goldengate", timeMode: "sunset")
        cfg.save(to: tmp)
        let loaded = SaverSharedConfig.load(from: tmp)
        #expect(loaded.wallpaper == "goldengate")
        #expect(loaded.timeMode == "sunset")

        // 旧版仅含 timeScale 时默认回退到 solar
        try Data("{\"timeScale\":\"day\"}".utf8).write(to: tmp)
        let legacy = SaverSharedConfig.load(from: tmp)
        #expect(legacy.wallpaper == "solar")
        #expect(legacy.timeMode == "day")
    }

    @Test("SolarSystemPlugin 可通过插件协议完整渲染离屏帧")
    func solarPluginRendersFrame() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let plugin = SolarSystemPlugin()
        try plugin.prepare(device: device)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 320, height: 200, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        let tex = try #require(device.makeTexture(descriptor: desc))
        let cmd = try plugin.encodeFrame(simDate: Date(timeIntervalSince1970: 1_700_000_000), realElapsed: 0, to: tex)
        cmd.commit()
        cmd.waitUntilCompleted()
        #expect(cmd.status == .completed)
    }

    @Test("DesktopOcclusionMonitor 精确判定单屏与多屏全屏窗口遮挡休眠条件")
    func desktopOcclusionDetection() {
        let mainScreen = CGRect(x: 0, y: 25, width: 1728, height: 1092)
        let extScreen  = CGRect(x: 1728, y: 0, width: 2560, height: 1440)

        // 小窗口未遮满屏幕 -> 不休眠
        #expect(!DesktopOcclusionMonitor.areAllScreensCovered(
            screenVisibleFrames: [mainScreen],
            onScreenWindowBounds: [CGRect(x: 100, y: 100, width: 1200, height: 800)]
        ))

        // 全屏窗口覆盖主屏，但副屏桌面仍裸露 -> 不休眠
        #expect(!DesktopOcclusionMonitor.areAllScreensCovered(
            screenVisibleFrames: [mainScreen, extScreen],
            onScreenWindowBounds: [CGRect(x: 0, y: 0, width: 1728, height: 1117)]
        ))

        // 所有显示器均被全屏/最大化窗口覆盖 -> 触发 0fps 零功耗休眠
        #expect(DesktopOcclusionMonitor.areAllScreensCovered(
            screenVisibleFrames: [mainScreen, extScreen],
            onScreenWindowBounds: [
                CGRect(x: 0, y: 0, width: 1728, height: 1117),
                CGRect(x: 1728, y: 0, width: 2560, height: 1440)
            ]
        ))
    }
}
