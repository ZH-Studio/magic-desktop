import AppKit
import ServiceManagement
import SceneMapper
import WallpaperRenderer

// 菜单栏 App 壳（纯 AppKit）：NSStatusItem + NSMenu，main.swift 负责 AppKit 引导
// （runloop + .accessory 激活策略，无 Dock 图标）。
// 弃用 SwiftUI MenuBarExtra 的原因（实测，环境问题非代码问题）：本机 macOS 26 +
// swift.org 6.0.3 工具链 + macOS 14 SDK 组合下 MenuBarExtra 不渲染状态栏图标（进程
// 无状态项注册，最小复现同样失败）；NSStatusItem 是经典路径，可靠性无争议。
// 渲染驱动仍在本类：按 FrameScheduler 的间隔/暂停状态用 Timer 按需出帧。

// MARK: - AppDelegate：状态栏 + 窗口 + 调度 + 系统事件

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static var shared: AppDelegate?
    var renderer: MetalRenderer?
    var windowController: WallpaperWindowController?
    let scheduler = FrameScheduler()
    let mapper = SceneMapper()
    var renderTimer: Timer?
    private var statusItem: NSStatusItem?
    /// 登录项菜单项：开菜单时回读真实状态（用户可能从系统设置里移除登录项，UI 需自愈）
    private var loginMenuItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        buildStatusBar()

        guard let renderer = MetalRenderer() else {
            // 失败原因真实化：读 lastInitError（缺贴图 / MSL 编译诊断 / Metal 不可用），不再硬编码
            let a = NSAlert()
            a.messageText = "Solar Wallpaper 无法启动"
            let reason = MetalRenderer.lastInitError?.localizedDescription ?? "未知原因"
            a.informativeText = "启动失败：\(reason)\n\n若是贴图资源问题请重新安装应用；若是 Metal 不可用，本设备不受支持（设计文档 §6）。"
            a.runModal()
            NSApplication.shared.terminate(nil)
            return
        }
        self.renderer = renderer
        let wc = WallpaperWindowController(renderer: renderer)
        wc.onOcclusionChange = { [weak self] occluded in
            guard let self else { return }
            // rebuild 后窗口未映射时可能瞬时伪报 true——暂停路径幂等廉价（Set 语义），KVO 自愈。
            if occluded { self.enterPause(.occluded) }
            else { self.exitPause(.occluded) }
        }
        windowController = wc
        wc.rebuild()
        if wc.windows.isEmpty { scheduler.pause(reason: .hidden) }

        // 菜单持久值同步（NSMenu 的勾选态在 makeMenu 时已回显；此处同步调度器——
        // 持久值加载不触发任何回调）。先同步再打日志：否则启动日志恒报 saver
        // （持久 smooth 档被晚到的 setMode 覆盖前就输出了）。
        if UserDefaults.standard.bool(forKey: "paused") { scheduler.pause(reason: .manual) }
        if UserDefaults.standard.object(forKey: "mode") as? String == "smooth" { scheduler.setMode(.smooth) }
        #if DEBUG
        print("app: \(wc.windows.count) 个壁纸窗已上屏，模式 \(scheduler.mode == .smooth ? "smooth" : "saver")")
        #endif

        // 系统事件（spec §5）
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sessionWake), name: NSWorkspace.didWakeNotification, object: nil)
        // .hidden 恢复（Fix 3）：wc.screensChanged 自己 rebuild 但不会通知调度器——
        // 零屏启动时 pause(.hidden) 撤了 timer，屏幕接回后若无人 resume 则永远黑屏。
        // 本观察者注册晚于 wc（注册顺序在前者先收）→ 回调时窗口集合已是新值。
        NotificationCenter.default.addObserver(self, selector: #selector(screensParametersChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // 首帧：saver 间隔经 clamp 多为 60s，若只靠调度器桌面要黑一分钟 → 立即出帧 +
        // 短延迟补一帧（窗口经 window server 上屏可能晚于首个 drawable，冒烟测试同款兜底）。
        renderOnce()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.renderOnce() }
        scheduleNextRender()
    }

    // MARK: - 状态栏（NSStatusItem + NSMenu）

    /// 注册状态栏项：图标 sun.and.horizon.fill（SF Symbols 4，macOS 13+ 与包最低平台一致），
    /// 符号拿不到时退化为 "☀" 文本。
    private func buildStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let img = NSImage(systemSymbolName: "sun.and.horizon.fill", accessibilityDescription: "Solar Wallpaper") {
            item.button?.image = img
        } else {
            item.button?.title = "☀"
        }
        let menu = makeMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    private func makeMenu() -> NSMenu {
        let m = NSMenu()
        let title = NSMenuItem(title: "太阳系动态壁纸", action: nil, keyEquivalent: "")
        title.isEnabled = false
        m.addItem(title)

        m.addItem(.separator())

        let pauseItem = NSMenuItem(title: "暂停", action: #selector(togglePaused(_:)), keyEquivalent: "p")
        pauseItem.target = self
        pauseItem.state = UserDefaults.standard.bool(forKey: "paused") ? .on : .off
        m.addItem(pauseItem)

        let modeMenu = NSMenu()
        modeMenu.title = "性能档"
        let saver = NSMenuItem(title: "省电（按需帧）", action: #selector(pickMode(_:)), keyEquivalent: "")
        saver.target = self
        saver.tag = 0
        let smooth = NSMenuItem(title: "流畅（24fps 观赏）", action: #selector(pickMode(_:)), keyEquivalent: "")
        smooth.target = self
        smooth.tag = 1
        let cur = UserDefaults.standard.string(forKey: "mode") ?? "saver"
        saver.state = (cur == "saver") ? .on : .off
        smooth.state = (cur == "smooth") ? .on : .off
        modeMenu.addItem(saver)
        modeMenu.addItem(smooth)
        let modeItem = NSMenuItem(title: "性能档", action: nil, keyEquivalent: "")
        modeItem.submenu = modeMenu
        m.addItem(modeItem)

        m.addItem(.separator())

        let loginItem = NSMenuItem(title: "登录时启动", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        m.addItem(loginItem)
        loginMenuItem = loginItem

        m.addItem(.separator())

        let quit = NSMenuItem(title: "退出", action: #selector(quitApp(_:)), keyEquivalent: "q")
        quit.target = self
        m.addItem(quit)
        return m
    }

    /// 开菜单时刷新登录项勾选态（等价旧 SwiftUI 版 .task 每次开面板重读：
    /// 用户可能从系统设置移除登录项，makeMenu 时的一次性快照会过期）。
    func menuNeedsUpdate(_ menu: NSMenu) {
        loginMenuItem?.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
    }

    // MARK: - 菜单动作

    @objc private func togglePaused(_ sender: NSMenuItem) {
        let p = !UserDefaults.standard.bool(forKey: "paused")
        UserDefaults.standard.set(p, forKey: "paused")
        sender.state = p ? .on : .off
        setPaused(p)
    }

    @objc private func pickMode(_ sender: NSMenuItem) {
        let mode = sender.tag == 1 ? "smooth" : "saver"
        UserDefaults.standard.set(mode, forKey: "mode")
        if let menu = sender.menu {
            for it in menu.items { it.state = .off }
        }
        sender.state = .on
        setMode(mode)
    }

    /// 登录项开关（SMAppService.mainApp，macOS 13+）。
    /// NSMenu 无 onChange 语义 → 旧 SwiftUI 版的防 ping-pong（syncing 标志）在此天然不需要：
    /// 状态只由用户点击翻转，程序化改 state 不触发回调。失败时回读真实 status 回滚
    /// （register 在裸可执行文件下可能静默装上不抛错——「回滚到真实状态」对此也自愈）。
    @objc private func toggleLogin(_ sender: NSMenuItem) {
        let svc = SMAppService.mainApp
        do {
            if sender.state == .on { try svc.unregister() } else { try svc.register() }
            sender.state = (svc.status == .enabled) ? .on : .off
        } catch {
            NSLog("SMAppService 失败: \(error.localizedDescription)")
            sender.state = (svc.status == .enabled) ? .on : .off  // 失败回滚到真实状态
        }
    }

    @objc private func quitApp(_ sender: Any?) {
        NSApplication.shared.terminate(nil)
    }

    // MARK: - 暂停三件套

    /// 暂停三件套（review Fix 1，收敛 occluded / screenSleep / manual 三处重复）：
    /// 只 pause 调度器不停 Timer 的话，smooth 档被全屏 App 盖住仍 24fps 空转渲染。
    /// 幂等（Set 语义 + timer nil 化），伪报/重入安全。
    private func enterPause(_ reason: FrameScheduler.PauseReason) {
        scheduler.pause(reason: reason)
        renderTimer?.invalidate()
        renderTimer = nil
    }

    /// 解除某一暂停源：恢复调度器并立即重臂下一帧（saver 间隔经 clamp ≤60s，
    /// 帧间内容差 <0.25px，无需额外立即出帧）。
    private func exitPause(_ reason: FrameScheduler.PauseReason) {
        scheduler.resume(reason: reason)
        scheduleNextRender()
    }

    @objc func screensSleep() { enterPause(.screenSleep) }
    @objc func screensWake() { exitPause(.screenSleep) }
    @objc func sessionWake() { exitPause(.screenSleep) }

    /// 屏幕参数变化（接回/断开显示器、分辨率变更）。wc.screensChanged 已 rebuild（或本
    /// 回调先到则自行兜底 rebuild），此处把 .hidden 的「零屏」语义同步给调度器：
    /// 零屏 → 暂停并撤 timer（否则 smooth 档对着 0 个窗口 24fps 空转）；有屏 →
    /// 解除 .hidden、新窗口立即出首帧（否则 saver 档下新屏要黑屏等最长 60s 的下一 tick）。
    @objc func screensParametersChanged() {
        if windowController?.windows.isEmpty == true { windowController?.rebuild() }   // 观察者顺序不保证，兜底
        if windowController?.windows.isEmpty == true {
            enterPause(.hidden)
        } else {
            scheduler.resume(reason: .hidden)
            renderOnce()
            scheduleNextRender()
        }
    }

    func setPaused(_ p: Bool) {
        if p { enterPause(.manual) }
        else { exitPause(.manual) }
    }

    func setMode(_ m: String) {
        scheduler.setMode(m == "smooth" ? .smooth : .saver)
        scheduleNextRender()
    }

    /// 重臂下一帧：先撤旧 timer；smooth = 24fps 循环 timer；saver = 按
    /// maxVisualAngularSpeed 算单次 timer（0.25px 位移阈值，clamp [2, 60]s）。
    func scheduleNextRender() {
        renderTimer?.invalidate()
        guard !scheduler.paused, renderer != nil else { return }
        if scheduler.mode == .smooth {
            renderTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24.0, repeats: true) { [weak self] _ in self?.renderOnce() }
            return
        }
        // 快照只为取 maxVisualAngularSpeed（µs 量级、每 ≤60s 一次，开销可忽略）——
        // 不值得为算 interval 单独开轻量 API，保持整份快照。
        let snap = mapper.snapshot(date: Date(), aspect: 1.6)
        let interval = FrameScheduler.renderInterval(maxVisualAngularSpeed: snap.maxVisualAngularSpeed)
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            self?.renderOnce()
            self?.scheduleNextRender()
        }
        timer.tolerance = 1.0   // 60s 级间隔给 1s 容差：允许系统合并唤醒省电（smooth 档不设，保帧率稳定）
        renderTimer = timer
    }

    /// 每窗一帧（按窗高宽比喂 snapshot；aspect 当前仅保留参数）。
    func renderOnce() {
        guard let wc = windowController else { return }
        // .hidden 恢复路径（Fix 3）：零屏时被 pause(.hidden) 且 timer 已撤——任何到达
        // 此处的调用（启动直呼 / +1.2s 补帧 / 屏参回调）都是恢复机会：解除 hidden 并重建；
        // 仍零屏则重新暂停。若 screensParametersChanged 已 rebuild 过则 windows 非空、此分支无操作。
        if wc.windows.isEmpty {
            scheduler.resume(reason: .hidden)
            wc.rebuild()
            if wc.windows.isEmpty {
                scheduler.pause(reason: .hidden)
                return
            }
        }
        for window in wc.windows {
            guard let v = window.contentView as? WallpaperMetalView else { continue }
            let aspect = window.frame.width / max(window.frame.height, 1)
            let snap = mapper.snapshot(date: Date(), aspect: aspect)
            _ = v.drawSnapshot(snap)
        }
    }
}
