import AppKit
import Metal
import PaperSaverKit
import ServiceManagement
import WallpaperKit
import SolarSystemPlugin
import GoldenGatePlugin
import SonomaHorizonPlugin

// MARK: - 共享配置域（UserDefaults + 屏保 config.json 双同步）

let sharedDefaults: UserDefaults = {
    let d = UserDefaults(suiteName: "com.zhstudio.solarwallpaper") ?? .standard
    // 平滑迁移旧版 com.zoyanhui.solarwallpaper 偏好配置，升级后保留用户当前选中的壁纸与流速
    if d.object(forKey: "wallpaper") == nil,
       let legacySuite = UserDefaults(suiteName: "com.zoyanhui.solarwallpaper") {
        let migrateKeys = [
            "wallpaper", "paused", "mode", "timeScale",
            "solar.timeMode", "solar.mode",
            "goldengate.timeMode", "goldengate.mode",
            "sonoma.timeMode", "sonoma.mode",
        ]
        for key in migrateKeys where d.object(forKey: key) == nil {
            if let v = legacySuite.object(forKey: key) { d.set(v, forKey: key) }
        }
    }
    for key in ["paused", "mode", "timeScale"] where d.object(forKey: key) == nil {
        if let v = UserDefaults.standard.object(forKey: key) { d.set(v, forKey: key) }
    }
    // 兼容迁移 v1.0.x 的无前缀键到 solar 专属命名空间
    if d.object(forKey: "solar.timeMode") == nil, let legacyScale = d.string(forKey: "timeScale") {
        d.set(legacyScale, forKey: "solar.timeMode")
    }
    if d.object(forKey: "solar.mode") == nil, let legacyMode = d.string(forKey: "mode") {
        d.set(legacyMode, forKey: "solar.mode")
    }
    return d
}()

// MARK: - 菜单栏 App 壳（仅面向 WallpaperKit 插件注册表编程，与具体壁纸内容零耦合）

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static var shared: AppDelegate?

    /// 编译期注册的全部壁纸插件（新增壁纸只需在此数组追加一行实例）
    private let plugins: [WallpaperPlugin] = [
        SolarSystemPlugin(),
        GoldenGatePlugin(),
        SonomaHorizonPlugin(),
    ]

    private var device: MTLDevice?
    private var activePlugin: WallpaperPlugin!
    private var surfaceController: WallpaperSurfaceController?
    private var clock: SimulationClock!
    private var menuRegistry: MenuRegistry?
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private var renderTimer: Timer?
    private var smoothActivity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self

        guard let mtlDevice = MTLCreateSystemDefaultDevice() else {
            presentFatalAlert(reason: "本设备不支持 Metal GPU 加速。")
            return
        }
        self.device = mtlDevice

        // 1. 解析持久化选中的壁纸插件（默认太阳系，亦可从菜单秒切金门日落）
        let savedID = sharedDefaults.string(forKey: "wallpaper") ?? plugins[0].id
        let initialPlugin = plugins.first(where: { $0.id == savedID }) ?? plugins[0]
        do {
            try initialPlugin.prepare(device: mtlDevice)
            activePlugin = initialPlugin
        } catch {
            // 若首选插件资源异常，尝试回退列表内首个可用插件
            if let fallback = plugins.first(where: { (try? $0.prepare(device: mtlDevice)) != nil }) {
                activePlugin = fallback
            } else {
                presentFatalAlert(reason: error.localizedDescription)
                return
            }
        }

        // 2. 恢复该壁纸专属的时间模式与性能档
        let savedOptionID = sharedDefaults.string(forKey: "\(activePlugin.id).timeMode")
        let initialOption = activePlugin.clockSpec.option(for: savedOptionID)
        let savedModeRaw = sharedDefaults.string(forKey: "\(activePlugin.id).mode")
        let initialMode = savedModeRaw.flatMap(PerformanceMode.init(rawValue:)) ?? activePlugin.defaultPerformanceMode

        clock = SimulationClock(initialOption: initialOption)
        clock.setMode(initialMode)
        if sharedDefaults.bool(forKey: "paused") {
            clock.pause(reason: .manual)
        }
        syncSaverConfig()

        // 3. 构建多屏桌面壁纸窗口表面
        let sc = WallpaperSurfaceController(device: mtlDevice)
        surfaceController = sc
        sc.rebuild()
        if sc.windows.isEmpty {
            clock.pause(reason: .hidden)
        }

        // 4. 构建配置式菜单栏
        buildStatusBar()

        // 5. 系统睡眠/唤醒、屏幕插拔与 Space 切换观察者
        let wsnc = NSWorkspace.shared.notificationCenter
        wsnc.addObserver(self, selector: #selector(screensSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(screensWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(sessionWake), name: NSWorkspace.didWakeNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )

        // 首帧立即上屏 + 1.2s 补帧防冷启动窗口合成延迟
        // 注：不启用窗口矩形遮挡自动停帧——macOS 的「显示桌面(F11/手势)」、Stage Manager 与终端背景透明下
        // CGWindowList 仍报告 96% 屏幕覆盖，会导致用户看桌面时误判遮挡使海浪冻结（24fps 整机 CPU 仅 ~0.2%，无需冒冻结风险）。
        renderOnce()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.renderOnce()
        }
        scheduleNextRender()
    }

    private func presentFatalAlert(reason: String) {
        let a = NSAlert()
        a.messageText = "动态壁纸无法启动"
        a.informativeText = "启动失败：\(reason)\n\n若是贴图资源问题请重新安装应用。"
        a.runModal()
        NSApplication.shared.terminate(nil)
    }

    // MARK: - 状态栏与动态菜单刷新

    private func buildStatusBar() {
        let registry = MenuRegistry(
            plugins: plugins,
            actions: .init(
                onSelectWallpaper: { [weak self] id in self?.switchWallpaper(to: id) },
                onTogglePause: { [weak self] in self?.togglePaused() },
                onSelectMode: { [weak self] mode in self?.selectMode(mode) },
                onSelectClockOption: { [weak self] optID in self?.selectClockOption(optID) },
                onToggleLogin: { [weak self] in self?.toggleLogin() },
                onToggleScreenSaver: { [weak self] in self?.toggleScreenSaver() },
                onQuit: { NSApplication.shared.terminate(nil) }
            )
        )
        menuRegistry = registry

        statusMenu.delegate = self
        refreshMenuContents()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let img = NSImage(systemSymbolName: "sun.and.horizon.fill", accessibilityDescription: "Dynamic Wallpaper") {
            item.button?.image = img
        } else {
            item.button?.title = "☀"
        }
        item.menu = statusMenu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshMenuContents()
    }

    private func refreshMenuContents() {
        guard let menuRegistry, let activePlugin, let clock else { return }
        let state = MenuRegistry.StateSnapshot(
            activePluginID: activePlugin.id,
            isPaused: clock.isPaused && clock.pauseReasons.contains(.manual),
            mode: clock.mode,
            activeClockOptionID: clock.currentOption.id,
            isLoginEnabled: SMAppService.mainApp.status == .enabled,
            isSaverActive: Self.isSaverActive()
        )
        menuRegistry.populate(menu: statusMenu, state: state)
    }

    // MARK: - 壁纸热切换与菜单动作

    func switchWallpaper(to pluginID: String) {
        guard pluginID != activePlugin.id,
              let next = plugins.first(where: { $0.id == pluginID }),
              let device else { return }
        do {
            try next.prepare(device: device)
        } catch {
            NSLog("切换壁纸 \(pluginID) 初始化失败: \(error.localizedDescription)")
            return
        }

        activePlugin = next
        sharedDefaults.set(next.id, forKey: "wallpaper")

        let savedOptID = sharedDefaults.string(forKey: "\(next.id).timeMode")
        let nextOpt = next.clockSpec.option(for: savedOptID)
        let savedModeRaw = sharedDefaults.string(forKey: "\(next.id).mode")
        let nextMode = savedModeRaw.flatMap(PerformanceMode.init(rawValue:)) ?? next.defaultPerformanceMode

        clock.resetForPlugin(option: nextOpt, mode: nextMode)
        syncSaverConfig()
        refreshMenuContents()

        // 复用现有桌面窗口直接绘出新壁纸首帧，毫秒级无黑闪切换
        renderOnce()
        scheduleNextRender()
    }

    private func togglePaused() {
        let newPaused = !sharedDefaults.bool(forKey: "paused")
        sharedDefaults.set(newPaused, forKey: "paused")
        if newPaused {
            enterPause(.manual)
        } else {
            exitPause(.manual)
            renderOnce()
        }
        refreshMenuContents()
    }

    private func selectMode(_ mode: PerformanceMode) {
        clock.setMode(mode)
        sharedDefaults.set(mode.rawValue, forKey: "\(activePlugin.id).mode")
        sharedDefaults.set(mode.rawValue, forKey: "mode")
        refreshMenuContents()
        scheduleNextRender()
    }

    private func selectClockOption(_ optionID: String) {
        let opt = activePlugin.clockSpec.option(for: optionID)
        clock.selectOption(opt)
        sharedDefaults.set(opt.id, forKey: "\(activePlugin.id).timeMode")
        if activePlugin.id == "solar" {
            sharedDefaults.set(opt.id, forKey: "timeScale")
        }
        if opt.autoPromoteSmooth && clock.mode == .saver {
            selectMode(.smooth)
        }
        syncSaverConfig()
        refreshMenuContents()
        renderOnce()
        scheduleNextRender()
    }

    private func syncSaverConfig() {
        SaverSharedConfig(wallpaper: activePlugin.id, timeMode: clock.currentOption.id).save()
    }

    private func toggleLogin() {
        let svc = SMAppService.mainApp
        do {
            if svc.status == .enabled { try svc.unregister() }
            else { try svc.register() }
        } catch {
            NSLog("SMAppService 失败: \(error.localizedDescription)")
        }
        refreshMenuContents()
    }

    private static func isSaverActive() -> Bool {
        PaperSaver().getActiveScreensavers().contains("SolarSaver")
    }

    private func toggleScreenSaver() {
        let on = !Self.isSaverActive()
        let ps = PaperSaver()
        syncSaverConfig()
        Task { @MainActor in
            do {
                if on {
                    if ps.getIdleTime() == 0 {
                        try? ps.setIdleTime(seconds: 300)
                    }
                    try await ps.setScreensaverEverywhere(module: "SolarSaver")
                } else {
                    try await ps.clearWallpaperExtension(slot: .screensaver)
                }
            } catch {
                NSLog("屏保设置失败: \(error)")
            }
            self.refreshMenuContents()
        }
    }

    // MARK: - 暂停/唤醒与帧调度

    private func enterPause(_ reason: SimulationClock.PauseReason) {
        clock.pause(reason: reason)
        renderTimer?.invalidate()
        renderTimer = nil
        if let act = smoothActivity {
            ProcessInfo.processInfo.endActivity(act)
            smoothActivity = nil
        }
    }

    private func exitPause(_ reason: SimulationClock.PauseReason) {
        clock.resume(reason: reason)
        scheduleNextRender()
    }

    @objc func screensSleep() { enterPause(.screenSleep) }
    @objc func screensWake() { exitPause(.screenSleep) }
    @objc func sessionWake() { exitPause(.screenSleep) }

    @objc func spaceChanged() {
        guard !clock.isPaused else { return }
        renderOnce()
    }

    @objc func screensParametersChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let sc = self.surfaceController else { return }
            if sc.windows.isEmpty { sc.rebuild() }
            if sc.windows.isEmpty {
                self.enterPause(.hidden)
            } else {
                self.clock.resume(reason: .hidden)
                self.renderOnce()
                self.scheduleNextRender()
            }
        }
    }

    func scheduleNextRender() {
        renderTimer?.invalidate()
        renderTimer = nil
        if let act = smoothActivity {
            ProcessInfo.processInfo.endActivity(act)
            smoothActivity = nil
        }
        guard !clock.isPaused, activePlugin != nil else { return }
        if clock.mode == .smooth {
            // 持有允许系统空闲休眠的 activity 防止 LSUIElement 壁纸进程被 macOS App Nap 间歇冻结帧定时器
            smoothActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Smooth 24fps desktop wallpaper animation"
            )
            let timer = Timer(timeInterval: 1.0 / 24.0, repeats: true) { [weak self] _ in
                self?.renderOnce()
            }
            timer.tolerance = 0.002 // 2ms 精确触发窗口，消除系统默认合并抖动导致海浪忽快忽慢
            RunLoop.main.add(timer, forMode: .common)
            renderTimer = timer
            return
        }
        let now = Date()
        let interval = activePlugin.saverFrameInterval(
            simDate: clock.simulatedDate(at: now),
            rate: clock.effectiveRate,
            aspect: surfaceController?.primaryAspect ?? 1.6
        )
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            self?.renderOnce()
            self?.scheduleNextRender()
        }
        timer.tolerance = min(1.0, interval * 0.2)
        renderTimer = timer
    }

    func renderOnce() {
        guard let sc = surfaceController, let activePlugin else { return }
        if sc.windows.isEmpty {
            clock.resume(reason: .hidden)
            sc.rebuild()
            if sc.windows.isEmpty {
                clock.pause(reason: .hidden)
                return
            }
        }
        let now = Date()
        _ = sc.renderAllScreens(
            using: activePlugin,
            simDate: clock.simulatedDate(at: now),
            realElapsed: clock.realElapsed(at: now),
            rate: clock.effectiveRate
        )
    }
}
