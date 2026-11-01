import AppKit
import MetalKit
import SceneMapper
import WallpaperRenderer

// MARK: - 窗口控制器

/// 壁纸窗口控制器：每屏一个无框窗口，钉在「桌面图标层之下、系统壁纸图之上」，常驻所有 Space、忽略鼠标。
///
/// 窗口层级实测结论（macOS 26 / Darwin 27，CGWindowListCopyWindowInfo 探测，见 main.swift 冒烟）：
/// 本机上系统壁纸图已不归 Finder / 不在 kCGDesktopWindowLevel——由 WindowManager/Wallpaper 进程持有，
/// 在 layer -2147483625 / -2147483624；Finder 只剩桌面图标窗（layer = kCGDesktopIconWindowLevel = -2147483603）。
/// 另有 WindowManager 自有窗口占据 layer -2147483622（恰为 desktopWindow+1 候选层）。
///
/// | 候选值                          | 实际 layer 值 | 与系统壁纸图(-2147483624)关系 | 与图标层(-2147483603)关系 | 结论 |
/// |---------------------------------|--------------|------------------------------|--------------------------|------|
/// | `desktopWindow`                 | -2147483623  | 之上，但仅高 1 层（贴脸）     | 之下 ✓                   | 可用但层距太薄 |
/// | `desktopWindow + 1`             | -2147483622  | 之上 ✓                       | 之下 ✓                   | 与 WindowManager 自有窗口同层，z 顺序不定 → 弃 |
/// | `desktopIconWindow - 1`（选定） | -2147483604  | 之上 ✓（高 19 层，余量足）    | 之下 ✓（恰好低 1 层）     | ✓ 语义即「图标之下」 |
///
/// 实测锚点：SolarWallpaperApp 窗口 layer -2147483604，Finder 图标窗 -2147483603（恰高 1 层压住我们），
/// 壁纸图 -2147483624（低 19 层被我们盖住）——「壁纸在系统壁纸图之上、图标层之下」成立。
final class WallpaperWindowController: NSObject, NSWindowDelegate {
    let renderer: MetalRenderer
    var windows: [NSWindow] = []
    var renderTrigger: (() -> Void)?
    /// 任一壁纸窗口被全屏 App 遮挡 → true（spec §5 暂停条件）
    var onOcclusionChange: ((Bool) -> Void)?
    private var occludedCount = 0
    private static let occlusionKVO = "occlusionState"

    /// 壁纸窗层级（候选值对比见类注释）：图标层 - 1
    static let wallpaperLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)

    init(renderer: MetalRenderer) {
        self.renderer = renderer
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    deinit {
        for w in windows { w.removeObserver(self, forKeyPath: Self.occlusionKVO) }
    }

    @objc func screensChanged() { rebuild() }

    /// NSWindow.occlusionState 是 KVO 兼容的（Apple 文档确认）；
    /// 每个「被全屏 App 完全遮挡」的窗口计 1，任一被遮挡即回调 true。
    override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                               change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        guard keyPath == Self.occlusionKVO, let w = object as? NSWindow else { return }
        let visible = w.occlusionState.contains(.visible)
        let wasCount = occludedCount
        if !visible { occludedCount += 1 } else { occludedCount = max(occludedCount - 1, 0) }
        if occludedCount != wasCount {
            onOcclusionChange?(occludedCount > 0)
        }
    }

    /// 关旧窗（先移除 KVO，避免关窗触发的 occlusion 变化打乱计数）→ 每屏一窗重建。
    /// 屏幕 frame 是全局坐标；多显示器时 NSScreen.screens 全量覆盖。
    func rebuild() {
        for w in windows {
            w.removeObserver(self, forKeyPath: Self.occlusionKVO)
            w.orderOut(nil)
            w.close()
        }
        windows.removeAll()
        occludedCount = 0
        for screen in NSScreen.screens {
            let window = NSWindow(
                contentRect: screen.frame,
                styleMask: .borderless,
                backing: .buffered, defer: false)
            window.level = Self.wallpaperLevel
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            window.ignoresMouseEvents = true
            window.isOpaque = true
            window.backgroundColor = .black
            window.hasShadow = false
            window.delegate = self

            let view = WallpaperMetalView(frame: NSRect(origin: .zero, size: screen.frame.size),
                                          screen: screen, device: renderer.device)
            view.renderer = renderer
            window.contentView = view
            window.addObserver(self, forKeyPath: Self.occlusionKVO, options: [.new], context: nil)
            window.orderFrontRegardless()
            windows.append(window)
        }
    }
}

// MARK: - Metal 视图

/// 每屏的壁纸 Metal 视图（手动驱动渲染，不走 MTKView 自动循环）。
/// 三个已避坑点：
/// 1. colorPixelFormat 必须显式 `.rgba8Unorm` —— MTKView 默认 `.bgra8Unorm`，而 `MetalRenderer.encode`
///    的守卫要求目标纹理是 `.rgba8Unorm`（管线按此格式创建），不设会静默画不出（encode 抛错被丢弃）。
/// 2. `preferredFramesPerSecond = 0` + `isPaused = true` + `enableSetNeedsDisplay = false`
///    —— 三件套关掉自动渲染，帧由外部（Task 13 帧调度器）调用 `drawSnapshot(_:)` 驱动。
/// 3. drawableSize 必须显式 = 逻辑尺寸 × backingScaleFactor —— MTKView 的 drawable 不自动跟随
///    屏幕缩放（borderless 壁纸窗无 contentsScale 协商），不设会以 1x 渲染再放大，糊。
final class WallpaperMetalView: MTKView {
    var renderer: MetalRenderer?
    var snapshotProvider: (() -> SceneSnapshot?)?

    init(frame: CGRect, screen: NSScreen, device: MTLDevice) {
        super.init(frame: frame, device: device)
        colorPixelFormat = .rgba8Unorm      // 坑 1
        sampleCount = 1                     // drawable 纹理 1x；encode 按目标 sampleCount 挑 1x 管线（4x 管线留给离屏 MSAA 测试）
        preferredFramesPerSecond = 0        // 坑 2
        isPaused = true
        enableSetNeedsDisplay = false
        let scale = screen.backingScaleFactor
        drawableSize = CGSize(width: frame.width * scale, height: frame.height * scale)   // 坑 3
    }
    required init(coder: NSCoder) { fatalError("init(coder:) 未支持") }

    /// 渲染一帧并呈现：encode（不提交）→ present(drawable) → commit。
    /// 呈现走 drawable 像素尺寸（res uniform 按目标纹理宽高打包，物理像素精确 1:1）。
    /// 返回是否真的出了一帧（drawable / renderer / encode 任一失败 → false，调用方可重试）。
    @discardableResult
    func drawSnapshot(_ snapshot: SceneSnapshot) -> Bool {
        guard let drawable = currentDrawable, let renderer,
              let cmd = try? renderer.encode(snapshot: snapshot, to: drawable.texture) else { return false }
        cmd.present(drawable)
        cmd.commit()
        return true
    }
}
