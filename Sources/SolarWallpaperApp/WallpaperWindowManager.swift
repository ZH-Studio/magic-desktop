import AppKit
import Metal
import QuartzCore
import SceneMapper
import WallpaperRenderer

// MARK: - 窗口控制器

/// 壁纸窗口控制器：每屏一个无框窗口，钉在「桌面图标层之下、系统壁纸图之上」，常驻所有 Space、忽略鼠标。
///
/// 窗口层级实测结论（macOS 26 / Darwin 27，CGWindowListCopyWindowInfo 探测，见 Task 12 审查记录）：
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

    /// 壁纸窗层级（候选值对比见类注释）：图标层 - 1
    static let wallpaperLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)

    init(renderer: MetalRenderer) {
        self.renderer = renderer
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// 屏幕重配置的窗口手术必须挪出通知分发路径：同步 close+create 会踩坏
    /// AppKit 显示配置更新（_NSCGSDisplayConfigurationUpdateAndInvokeObservers）
    /// 正在处理的内部屏幕数组——「显示器数量变化」类事件（镜像合并/合盖移除内屏）
    /// 4/4 次在回调内 NSArray 过度释放 SIGSEGV（2026-11-10 镜像测试复现）；
    /// 分辨率切换（屏数不变）与息屏不触发，勿因「没见过崩溃」回退成同步。
    @objc func screensChanged() { DispatchQueue.main.async { self.rebuild() } }

    /// 关旧窗 → 每屏一窗重建。屏幕 frame 是全局坐标；多显示器时 NSScreen.screens 全量覆盖。
    ///
    /// 历史：曾对 occlusionState 做 KVO 实现「被全屏 App 遮挡 → 暂停」（spec §5），
    /// 实测在 macOS 26A434 上该信号对壁纸层窗口恒为 occluded（切回桌面也不解除，
    /// 调度器永久暂停、壁纸冻结），且 KVO 回调在 Dock 消息处理路径中反复
    /// EXC_BAD_ACCESS（三份同签名崩溃报告）。已整体移除——遮挡暂停由
    /// App 层的 Space 切换通知 + 睡眠/手动暂停替代（见 AppDelegate 注释）。
    func rebuild() {
        for w in windows {
            w.orderOut(nil)
            w.close()
        }
        windows.removeAll()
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
            window.orderFrontRegardless()
            windows.append(window)
        }
    }
}

// MARK: - Metal 视图

/// 每屏的壁纸 Metal 视图：NSView + makeBackingLayer 提供 CAMetalLayer（layer-backed 托管）。
///
/// 弃 MTKView 的原因（macOS 26A434，2026-11-10 二分定位）：「显示器数量变化」类事件
/// （镜像合并/合盖移除内屏）下 AppKit 搬移窗口的内部 NSArray 过度释放 SIGSEGV。二分证据
/// （镜像测试）：零窗口、纯 NSView（无 layer）变体存活；MTKView、layer-hosting（自设
/// layer）、layer-backed（makeBackingLayer）、裸 CALayer 变体必崩——**任何带 layer 的
/// 桌面层级窗口都触发**，是 AppKit/WindowServer 侧 bug，观察者 async 化无法绕过（搬移
/// 先于任何观察者代码）。残留崩溃由看门狗 LaunchAgent 自动拉起兜底（见 Scripts/）；
/// 去层化（离屏纹理+drawRect）为候选根治方案，backlog。
/// MTKView 换 NSView 是净删减：其自动渲染三件套本就全关（帧由外部调度器驱动
/// drawSnapshot），实际承担呈现的只有 CAMetalLayer。
///
/// 避坑点（原 MTKView 版语义等价迁移）：
/// 1. pixelFormat 必须显式 `.rgba8Unorm` —— CAMetalLayer 默认 `.bgra8Unorm`，而
///    `MetalRenderer.encode` 的守卫要求目标纹理是 `.rgba8Unorm`（管线按此格式创建），
///    不设会静默画不出（encode 抛错被丢弃）。
/// 2. drawableSize = 逻辑尺寸 × backingScaleFactor —— borderless 壁纸窗无 contentsScale
///    协商，不设会以 1x 渲染再放大，糊；窗口尺寸变化经 setFrameSize 同步。
/// 3. 坑（实测定案，原 MTKView 版坑 4）：不能复用同一 drawable —— 必须每帧经
///    CAMetalLayer.nextDrawable() 取池子里的新 drawable（上一帧 present 退役后归还池，
///    3 个缓冲轮转），重复 present 已上屏的 drawable 不触发重新合成，屏幕冻结。
final class WallpaperMetalView: NSView {
    var renderer: MetalRenderer?
    private let metalLayer = CAMetalLayer()

    init(frame: CGRect, screen: NSScreen, device: MTLDevice) {
        super.init(frame: frame)
        metalLayer.device = device
        metalLayer.pixelFormat = .rgba8Unorm       // 坑 1
        let scale = screen.backingScaleFactor
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: frame.width * scale, height: frame.height * scale)   // 坑 2
        wantsLayer = true
    }

    override func makeBackingLayer() -> CALayer { metalLayer }
    required init(coder: NSCoder) { fatalError("init(coder:) 未支持") }

    /// 窗口尺寸变化（分辨率切换/新屏）时保持 drawable 物理像素精确。
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        metalLayer.frame = CGRect(origin: .zero, size: newSize)
        let scale = metalLayer.contentsScale
        metalLayer.drawableSize = CGSize(width: newSize.width * scale, height: newSize.height * scale)
    }

    /// 渲染一帧并呈现：encode（不提交）→ present(drawable) → commit。
    /// 呈现走 drawable 像素尺寸（res uniform 按目标纹理宽高打包，物理像素精确 1:1）。
    /// 返回是否真的出了一帧（drawable / renderer / encode 任一失败 → false，调用方可重试）。
    ///
    /// 坑（实测定案）：不能复用同一 drawable——必须每帧经 CAMetalLayer.nextDrawable()
    /// 取池子里的新 drawable（上一帧 present 退役后归还池，3 个缓冲轮转），重复 present
    /// 已上屏的 drawable 不触发重新合成，屏幕冻结。
    @discardableResult
    func drawSnapshot(_ snapshot: SceneSnapshot) -> Bool {
        guard let renderer,
              let drawable = metalLayer.nextDrawable(),
              let cmd = try? renderer.encode(snapshot: snapshot, to: drawable.texture) else { return false }
        cmd.present(drawable)
        cmd.commit()
        return true
    }
}
