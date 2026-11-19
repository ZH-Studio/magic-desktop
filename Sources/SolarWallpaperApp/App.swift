import AppKit
import PaperSaverKit
import ServiceManagement
import SceneMapper
import WallpaperRenderer

// 菜单栏 App 壳（纯 AppKit）：NSStatusItem + NSMenu，main.swift 负责 AppKit 引导
// （runloop + .accessory 激活策略，无 Dock 图标）。
// 弃用 SwiftUI MenuBarExtra 的原因（实测，环境问题非代码问题）：本机 macOS 26 +
// swift.org 6.0.3 工具链 + macOS 14 SDK 组合下 MenuBarExtra 不渲染状态栏图标（进程
// 无状态项注册，最小复现同样失败）；NSStatusItem 是经典路径，可靠性无争议。
// 渲染驱动仍在本类：按 FrameScheduler 的间隔/暂停状态用 Timer 按需出帧；
// 快照时间走「模拟时钟」（simNow = simAnchor + 真实流逝 × timeScale，见 TimeScale）。

// MARK: - 时间流速（模拟时钟倍率）

/// 时间流速（演示速度）：壁纸快照时刻 = 模拟时钟，模拟时钟 = 锚点 + 真实流逝 × 倍率。
/// rawValue = 模拟秒 / 真实秒；raw = UserDefaults 持久化键值（"timeScale"）。
/// 菜单项 tag 直接存 Int(rawValue)，反查用 TimeScale(rawValue:)。
enum TimeScale: Double {
    case real = 1
    case hour = 3600
    case day = 86400
    case week = 604800

    var label: String {
        switch self {
        case .real: return "真实"
        case .hour: return "1秒 = 1小时"
        case .day: return "1秒 = 1天"
        case .week: return "1秒 = 1周"
        }
    }

    /// UserDefaults 反序列化：未知值 / 旧版本缺键一律退回 .real。
    static func from(_ s: String) -> TimeScale {
        switch s {
        case "hour": return .hour
        case "day": return .day
        case "week": return .week
        default: return .real
        }
    }

    var raw: String {
        switch self {
        case .real: return "real"
        case .hour: return "hour"
        case .day: return "day"
        case .week: return "week"
        }
    }
}

// MARK: - 共享配置域（壁纸 App 与屏保两进程共用）

/// 壁纸 App 与 SolarSaver 屏保是两个进程，配置分两条通道：
/// - sharedDefaults（paused/mode/timeScale）：普通 suite 域（壁纸侧读写）
/// - 屏保模块域（timeScale）：屏保跑在沙盒 appex 里，UserDefaults(suiteName:) 解析到
///   容器路径读不到全局值——必须走 ScreenSaverDefaults（系统为屏保开的豁免通道，
///   落盘 ~/Library/Preferences/ByHost/SolarSaver.<UUID>.plist）。Swift 26 SDK 无直导名，
///   经 ObjC 运行时调 defaultsForModuleWithName:。壁纸写流速时双写此域（setTimeScale）。
let sharedDefaults: UserDefaults = {
    // suite 在 launchd（看门狗）环境下可能初始化失败返回 nil——强解包启动即崩
    // （实测 23:29 崩溃报告：Unexpectedly found nil in sharedDefaults init）。
    // 回退 standard：壁纸功能如旧；屏保配置走 bundle 文件不受影响。
    let d = UserDefaults(suiteName: "com.zoyanhui.solarwallpaper") ?? .standard
    for key in ["paused", "mode", "timeScale"] where d.object(forKey: key) == nil {
        if let v = UserDefaults.standard.object(forKey: key) { d.set(v, forKey: key) }
    }
    writeSaverConfig(timeScale: d.string(forKey: "timeScale") ?? "real")
    return d
}()

/// 屏保配置通道（appex 实测三连败后定案）：屏保跑在沙盒 appex 里读不到任何
/// 全局 defaults 域（suite 解析到容器、ScreenSaverDefaults 读不到 ByHost 值）——
/// 唯一实证可读的是 **.saver bundle 内文件**（贴图即证据）。壁纸写 config.json
/// 进已安装的 SolarSaver.saver/Contents/Resources/，屏保读之；make-saver.sh
/// 重装时保留该文件。
func writeSaverConfig(timeScale: String) {
    let url = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Screen Savers/SolarSaver.saver/Contents/Resources/config.json")
    guard let data = try? JSONSerialization.data(withJSONObject: ["timeScale": timeScale]) else { return }
    try? data.write(to: url)
}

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
    /// 屏保开关项引用：menuNeedsUpdate 时刷新动态标题（设置/取消设置为屏保）
    private var saverMenuItem: NSMenuItem?
    /// 性能档两项引用：程序化切档（时间流速自动升流畅）时同步勾选态
    private var saverItem: NSMenuItem?
    private var smoothItem: NSMenuItem?
    // 模拟时钟（时间流速）：simNow = simAnchor + (now - realAnchor) × timeScale。
    // 两锚 + 倍率唯一决定模拟时刻；切倍率先算当前 simNow 再重锚，画面不跳变。
    private var simAnchor = Date()          // 模拟时钟锚
    private var realAnchor = Date()         // 真实时钟锚
    private var timeScale: TimeScale = .real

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
        windowController = wc
        wc.rebuild()
        if wc.windows.isEmpty { scheduler.pause(reason: .hidden) }

        // 菜单持久值同步（NSMenu 的勾选态在 makeMenu 时已回显；此处同步调度器——
        // 持久值加载不触发任何回调）。先同步再打日志：否则启动日志恒报 saver
        // （持久 smooth 档被晚到的 setMode 覆盖前就输出了）。
        if sharedDefaults.bool(forKey: "paused") { scheduler.pause(reason: .manual) }
        if sharedDefaults.object(forKey: "mode") as? String == "smooth" { scheduler.setMode(.smooth) }
        // 时间流速启动恢复：只持久化倍率不持久化模拟时钟 → 锚点在此校准为「现在」，
        // 模拟时钟每次启动从真实时刻起跑（上次快进到的日期不跨启动保留）。
        // 此处在首帧（下方 renderOnce）之前 → 首帧即按恢复的倍率出图。
        timeScale = TimeScale.from(sharedDefaults.string(forKey: "timeScale") ?? "real")
        simAnchor = Date()
        realAnchor = Date()
        #if DEBUG
        print("app: \(wc.windows.count) 个壁纸窗已上屏，模式 \(scheduler.mode == .smooth ? "smooth" : "saver")，时间流速 \(timeScale.label)")
        #endif

        // 系统事件（spec §5）
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sessionWake), name: NSWorkspace.didWakeNotification, object: nil)
        // .hidden 恢复（Fix 3）：wc.screensChanged 自己 rebuild 但不会通知调度器——
        // 零屏启动时 pause(.hidden) 撤了 timer，屏幕接回后若无人 resume 则永远黑屏。
        // 本观察者注册晚于 wc（注册顺序在前者先收）→ 回调时窗口集合已是新值。
        NotificationCenter.default.addObserver(self, selector: #selector(screensParametersChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Space 切换 → 立即刷一帧（替代已移除的 occlusion 暂停，见 WallpaperWindowController.rebuild 注释）：
        // 用户滑到桌面 Space 时无论哪个档位都能看到当前时刻的画面（saver 档下一帧最长还要等 60s）。
        // 代价：全屏 App 盖住桌面期间流畅档仍 24fps 渲染（<3% GPU，README 已注明）。
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)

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
        pauseItem.state = sharedDefaults.bool(forKey: "paused") ? .on : .off
        m.addItem(pauseItem)

        let modeMenu = NSMenu()
        modeMenu.title = "性能档"
        let saver = NSMenuItem(title: "省电（按需帧）", action: #selector(pickMode(_:)), keyEquivalent: "")
        saver.target = self
        saver.tag = 0
        let smooth = NSMenuItem(title: "流畅（24fps 观赏）", action: #selector(pickMode(_:)), keyEquivalent: "")
        smooth.target = self
        smooth.tag = 1
        let cur = sharedDefaults.string(forKey: "mode") ?? "saver"
        saver.state = (cur == "saver") ? .on : .off
        smooth.state = (cur == "smooth") ? .on : .off
        modeMenu.addItem(saver)
        modeMenu.addItem(smooth)
        saverItem = saver
        smoothItem = smooth
        let modeItem = NSMenuItem(title: "性能档", action: nil, keyEquivalent: "")
        modeItem.submenu = modeMenu
        m.addItem(modeItem)

        // 时间流速（演示速度）：模拟时钟倍率，tag = Int(TimeScale.rawValue)。
        // 初始勾选回显持久值（启动恢复只改 self.timeScale 不走回调，同 mode 的处理方式）。
        let scaleMenu = NSMenu()
        scaleMenu.title = "时间流速"
        let savedScale = TimeScale.from(sharedDefaults.string(forKey: "timeScale") ?? "real")
        for s in [TimeScale.real, .hour, .day, .week] {
            let it = NSMenuItem(title: s.label, action: #selector(pickTimeScale(_:)), keyEquivalent: "")
            it.target = self
            it.tag = Int(s.rawValue)
            it.state = (s == savedScale) ? .on : .off
            scaleMenu.addItem(it)
        }
        let scaleItem = NSMenuItem(title: "时间流速", action: nil, keyEquivalent: "")
        scaleItem.submenu = scaleMenu
        m.addItem(scaleItem)

        m.addItem(.separator())

        let loginItem = NSMenuItem(title: "登录时启动", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        m.addItem(loginItem)
        loginMenuItem = loginItem

        let saverItem = NSMenuItem(
            title: Self.isSaverActive() ? "取消设置为屏保" : "设置为屏保",
            action: #selector(toggleScreenSaver(_:)), keyEquivalent: "")
        saverItem.target = self
        m.addItem(saverItem)
        saverMenuItem = saverItem

        m.addItem(.separator())

        let quit = NSMenuItem(title: "退出", action: #selector(quitApp(_:)), keyEquivalent: "q")
        quit.target = self
        m.addItem(quit)
        return m
    }

    /// 开菜单时刷新登录项勾选态与屏保项标题（用户可能从系统设置改过，
    /// makeMenu 时的一次性快照会过期）。
    func menuNeedsUpdate(_ menu: NSMenu) {
        loginMenuItem?.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        saverMenuItem?.title = AppDelegate.isSaverActive() ? "取消设置为屏保" : "设置为屏保"
    }

    // MARK: - 屏保开关（26 定案：走 PaperSaverKit 改壁纸统一存储 + 重启 WallpaperAgent；
    // ByHost moduleDict 写入对引擎无效——26 引擎读 ~/Library/Application Support/
    // com.apple.wallpaper/Store/Index.plist，且 WallpaperAgent 仅启动时读取）

    private static func isSaverActive() -> Bool {
        PaperSaver().getActiveScreensavers().contains("SolarSaver")
    }

    @objc private func toggleScreenSaver(_ sender: NSMenuItem) {
        let on = !Self.isSaverActive()
        let ps = PaperSaver()
        Task { @MainActor in
            do {
                if on {
                    // 智能联动：空闲触发为「永不」（0）时顺带设 5 分钟——否则设置成功
                    // 但屏保永不自动启动，用户会以为按钮没生效；用户已有的自定义值不动
                    if ps.getIdleTime() == 0 {
                        try? ps.setIdleTime(seconds: 300)
                    }
                    try await ps.setScreensaverEverywhere(module: "SolarSaver")
                } else {
                    // 清除 = 屏保槽设回系统默认（触发配置不动，归用户管）
                    try await ps.clearWallpaperExtension(slot: .screensaver)
                }
            } catch {
                print("屏保设置失败: \(error)")
            }
            sender.title = Self.isSaverActive() ? "取消设置为屏保" : "设置为屏保"
        }
    }

    // MARK: - 菜单动作

    @objc private func togglePaused(_ sender: NSMenuItem) {
        let p = !sharedDefaults.bool(forKey: "paused")
        sharedDefaults.set(p, forKey: "paused")
        sender.state = p ? .on : .off
        setPaused(p)
    }

    /// 选档走 setMode 单一入口（持久化 + 勾选同步 + 重臂 timer 都在那里）：
    /// 用户点击与程序化切换（时间流速自动升档）行为完全一致。
    @objc private func pickMode(_ sender: NSMenuItem) {
        setMode(sender.tag == 1 ? "smooth" : "saver")
    }

    /// 选时间流速：翻本子菜单勾选（单选）后走 setTimeScale（重锚 + 持久化 + 自动升档）。
    @objc private func pickTimeScale(_ sender: NSMenuItem) {
        guard let s = TimeScale(rawValue: Double(sender.tag)) else { return }
        if let menu = sender.menu {
            for it in menu.items { it.state = .off }
        }
        sender.state = .on
        setTimeScale(s)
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

    /// 暂停（收敛 screenSleep / manual / hidden 各处重复）：只 pause 调度器不停 Timer
    /// 的话，smooth 档睡眠/暂停期间仍 24fps 空转。幂等（Set 语义 + timer nil 化）。
    /// 注：occlusion 暂停已移除（信号恒假 + 崩溃，见 WallpaperWindowController.rebuild 注释）。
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

    /// Space 切换：刷一帧当前时刻（手动暂停/睡眠暂停下不动画面，尊重暂停语义）。
    @objc func spaceChanged() {
        guard !scheduler.paused else { return }
        renderOnce()
    }

    /// 屏幕参数变化（接回/断开显示器、分辨率变更）。wc.screensChanged 已 rebuild（或本
    /// 回调先到则自行兜底 rebuild），此处把 .hidden 的「零屏」语义同步给调度器：
    /// 零屏 → 暂停并撤 timer（否则 smooth 档对着 0 个窗口 24fps 空转）；有屏 →
    /// 解除 .hidden、新窗口立即出首帧（否则 saver 档下新屏要黑屏等最长 60s 的下一 tick）。
    /// 整体 async 延迟：与 wc.screensChanged 同理，窗口手术不得在显示配置通知的
    /// 分发路径内同步执行（NSArray 过度释放 SIGSEGV，见 WallpaperWindowController）；
    /// wc 先注册先入队，本块执行时 rebuild 已完成，顺序语义与同步版一致。
    @objc func screensParametersChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.windowController?.windows.isEmpty == true { self.windowController?.rebuild() }   // 观察者顺序不保证，兜底
            if self.windowController?.windows.isEmpty == true {
                self.enterPause(.hidden)
            } else {
                self.scheduler.resume(reason: .hidden)
                self.renderOnce()
                self.scheduleNextRender()
            }
        }
    }

    func setPaused(_ p: Bool) {
        if p { enterPause(.manual) }
        else { exitPause(.manual) }
    }

    /// 切性能档：持久化 + 同步子菜单勾选 + 重臂。持久化收敛到此（pickMode 原地写
    /// UserDefaults 已移入）：时间流速的「自动升流畅」复用同一入口，跨启动行为一致。
    func setMode(_ m: String) {
        sharedDefaults.set(m, forKey: "mode")
        scheduler.setMode(m == "smooth" ? .smooth : .saver)
        syncModeChecks()
        scheduleNextRender()
    }

    private func syncModeChecks() {
        saverItem?.state = (scheduler.mode == .saver) ? .on : .off
        smoothItem?.state = (scheduler.mode == .smooth) ? .on : .off
    }

    // MARK: - 时间流速（模拟时钟）

    /// 模拟时钟：锚点 + 真实流逝 × 倍率。渲染快照一律取此值而非 Date()。
    /// 暂停期间真实时间照走 → 恢复后画面跳到当前模拟时刻（无可见窗口时发生，无感）。
    private func simNow() -> Date {
        simAnchor.addingTimeInterval(Date().timeIntervalSince(realAnchor) * timeScale.rawValue)
    }

    /// 切时间流速：先取当前模拟时刻再重锚（simAnchor = cur、realAnchor = now），
    /// 切换瞬间 simNow 连续 → 画面不跳变。
    /// 切回 .real 的语义：重锚到「当前模拟时钟」后 1:1 继续走——快进累计的模拟天数
    /// 保留（用户可能快进到某个未来日期想接着真实看），只把倍率降回真实、不回拨日期。
    /// 倍率 ≠ real 时自动升流畅档（saver 的亚像素阈值在快进下间隔恒触 2s 下限，
    /// 0.5fps 是幻灯片不是运动）；用户仍可手动切回省电档——省电档间隔已按倍率缩短
    /// （见 scheduleNextRender），语义自洽。
    private func setTimeScale(_ s: TimeScale) {
        let cur = simNow()                  // 先取当前模拟时刻
        simAnchor = cur
        realAnchor = Date()
        timeScale = s
        sharedDefaults.set(s.raw, forKey: "timeScale")
        writeSaverConfig(timeScale: s.raw)   // bundle 内 config.json（appex 沙盒唯一实证可读通道）
        if s != .real && scheduler.mode == .saver { setMode("smooth") }  // 自动流畅（持久化 mode + 同步勾选）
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
        let snap = mapper.snapshot(date: simNow(), aspect: 1.6)
        // 视觉角速度（px/模拟天）× 倍率 = px/真实天：省电档在快进下仍保住 0.25px 位移
        // 阈值（clamp [2,60]s——快进下恒触 2s 下限，即最慢 0.5fps 的降级观赏模式）。
        let interval = FrameScheduler.renderInterval(maxVisualAngularSpeed: snap.maxVisualAngularSpeed * timeScale.rawValue)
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
            let snap = mapper.snapshot(date: simNow(), aspect: aspect)
            _ = v.drawSnapshot(snap)
        }
    }
}
