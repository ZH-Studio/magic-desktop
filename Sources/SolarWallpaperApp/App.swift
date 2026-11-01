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
/// 裸 SwiftPM 可执行文件无 bundle → register 抛错 → 回滚 UI 状态（打包后自然生效）。
struct LaunchAtLoginToggle: View {
    @State private var enabled = false

    var body: some View {
        Toggle("登录时启动", isOn: $enabled)
            .task { enabled = (SMAppService.mainApp.status == .enabled) }
            .onChange(of: enabled) { newValue in
                do {
                    if newValue { try SMAppService.mainApp.register() }
                    else { try SMAppService.mainApp.unregister() }
                } catch {
                    enabled = !newValue   // dev 无 bundle 时失败回滚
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
            // Metal 不可用（spec §6）：弹提示后退出（菜单栏 App 无 Dock，用 NSAlert）
            let a = NSAlert()
            a.messageText = "Solar Wallpaper 无法启动"
            a.informativeText = "此设备的 Metal 不可用（老 Mac 或虚拟机）。v1 不做降级，见设计文档 §6。"
            a.runModal()
            NSApplication.shared.terminate(nil)
            return
        }
        self.renderer = renderer
        let wc = WallpaperWindowController(renderer: renderer)
        wc.onOcclusionChange = { [weak self] occluded in
            guard let self else { return }
            // rebuild 后窗口未映射时可能瞬时伪报 true——暂停路径幂等廉价（Set 语义），KVO 自愈。
            if occluded { self.scheduler.pause(reason: .occluded) }
            else { self.scheduler.resume(reason: .occluded); self.scheduleNextRender() }
        }
        windowController = wc
        wc.rebuild()
        if wc.windows.isEmpty { scheduler.pause(reason: .hidden) }
        print("app: \(wc.windows.count) 个壁纸窗已上屏，模式 \(scheduler.mode == .smooth ? "smooth" : "saver")")

        // 菜单持久值同步（加载不触发 onChange；mode 默认 "saver"）
        if UserDefaults.standard.bool(forKey: "paused") { scheduler.pause(reason: .manual) }
        if UserDefaults.standard.object(forKey: "mode") as? String == "smooth" { scheduler.setMode(.smooth) }

        // 系统事件（spec §5）
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sessionWake), name: NSWorkspace.didWakeNotification, object: nil)

        // 首帧：saver 间隔经 clamp 多为 60s，若只靠调度器桌面要黑一分钟 → 立即出帧 +
        // 短延迟补一帧（窗口经 window server 上屏可能晚于首个 drawable，冒烟测试同款兜底）。
        renderOnce()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.renderOnce() }
        scheduleNextRender()
    }

    @objc func screensSleep() { scheduler.pause(reason: .screenSleep); renderTimer?.invalidate() }
    @objc func screensWake() { scheduler.resume(reason: .screenSleep); renderOnce(); scheduleNextRender() }
    @objc func sessionWake() { scheduler.resume(reason: .screenSleep); renderOnce(); scheduleNextRender() }

    func setPaused(_ p: Bool) {
        if p { scheduler.pause(reason: .manual); renderTimer?.invalidate() }
        else { scheduler.resume(reason: .manual); scheduleNextRender() }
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
        let snap = mapper.snapshot(date: Date(), aspect: 1.6)
        let interval = FrameScheduler.renderInterval(maxVisualAngularSpeed: snap.maxVisualAngularSpeed)
        renderTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            self?.renderOnce()
            self?.scheduleNextRender()
        }
    }

    /// 每窗一帧（按窗高宽比喂 snapshot；aspect 当前仅保留参数）。
    func renderOnce() {
        guard let wc = windowController else { return }
        for window in wc.windows {
            guard let v = window.contentView as? WallpaperMetalView else { continue }
            let aspect = window.frame.width / max(window.frame.height, 1)
            let snap = mapper.snapshot(date: Date(), aspect: aspect)
            _ = v.drawSnapshot(snap)
        }
    }
}
