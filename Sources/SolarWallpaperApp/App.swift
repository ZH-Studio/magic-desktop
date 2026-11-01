import SwiftUI
import AppKit
import ServiceManagement
import SceneMapper
import WallpaperRenderer

// 菜单栏 App 壳（Task 14）：@main SwiftUI App，唯一 Scene 是 MenuBarExtra →
// 系统自动以 accessory 策略运行（无 Dock 图标）。控制面板用 window 样式
// （默认 .menu 会把 VStack 塞进菜单项，padding/minWidth 全失效）。
// 渲染驱动在 AppDelegate：按 FrameScheduler 的间隔/暂停状态用 Timer 按需出帧。

@main
struct SolarWallpaperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        MenuBarExtra("Solar Wallpaper", systemImage: "sun.and.horizon.fill") {
            AppMenu()
        }
        .menuBarExtraStyle(.window)
    }
}

// MARK: - 菜单面板

struct AppMenu: View {
    /// @AppStorage 持久化：relaunch 时菜单 UI 直接回显，AppDelegate 在启动时手动同步调度器
    /// （持久值加载不触发 onChange）。
    @AppStorage("paused") private var paused = false
    @AppStorage("mode") private var mode = "saver"

    var body: some View {
        VStack {
            Text("太阳系动态壁纸").font(.caption).foregroundStyle(.secondary)
            Divider()
            Toggle("暂停", isOn: $paused)
            Picker("性能档", selection: $mode) {
                Text("省电（按需帧）").tag("saver")
                Text("流畅（24fps 观赏）").tag("smooth")
            }
            .pickerStyle(.inline)
            Divider()
            LaunchAtLoginToggle()
            Divider()
            Button("退出") { NSApplication.shared.terminate(nil) }
        }
        .padding(10)
        .frame(minWidth: 240)
        // 工具链实际支持：双参数 onChange 需 macOS 14，包最低平台 macOS 13 →
        // 单参数签名（macOS 14 SDK 下 deprecated，仅告警）。
        .onChange(of: paused) { newValue in AppDelegate.shared?.setPaused(newValue) }
        .onChange(of: mode) { newValue in AppDelegate.shared?.setMode(newValue) }
    }
}

/// 登录项开关（SMAppService.mainApp，macOS 13+）。
/// 加固点（review）：
/// 1. 裸 SwiftPM 可执行文件下 register 在部分系统版本不抛错而是静默装登录项——
///    失败路径不假设「必抛」，catch 里打日志（NSLog 进 Console）并只翻转一次 UI。
/// 2. 防 ping-pong：`syncing` 挡程序化翻转引发的二次 onChange；unregister 前先查
///    status，未注册时跳过（对未注册项 unregister 会抛错 → 又触发回滚翻转 → 死循环）。
struct LaunchAtLoginToggle: View {
    @State private var enabled = false
    @State private var syncing = false

    var body: some View {
        Toggle("登录时启动", isOn: $enabled)
            .task { enabled = (SMAppService.mainApp.status == .enabled) }
            .onChange(of: enabled) { newValue in
                guard !syncing else { return }
                syncing = true
                defer { syncing = false }
                do {
                    if newValue {
                        try SMAppService.mainApp.register()
                    } else if SMAppService.mainApp.status == .enabled {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    // 失败打日志并恢复 UI 状态（防 ping-pong：只翻转一次，不递归）
                    NSLog("SMAppService 失败: \(error.localizedDescription)")
                    enabled = !newValue
                }
            }
    }
}

// MARK: - AppDelegate：窗口 + 调度 + 系统事件

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate?
    var renderer: MetalRenderer?
    var windowController: WallpaperWindowController?
    let scheduler = FrameScheduler()
    let mapper = SceneMapper()
    var renderTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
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

        // 菜单持久值同步（加载不触发 onChange；mode 默认 "saver"）。
        // 先同步再打日志：否则启动日志恒报 saver（持久 smooth 档被晚到的 setMode 覆盖前就输出了）。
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
