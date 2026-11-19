import AppKit
import Dispatch
import Metal
import QuartzCore
import ScreenSaver
import SceneMapper
import WallpaperRenderer

/// 太阳系动态屏保：壁纸渲染三模块（EphemerisKit/SceneMapper/WallpaperRenderer）的第二个壳。
/// 系统每屏实例化一个 view；恒流畅档（屏保激活时全程可见，是观赏场景）。
/// 时间流速读共享配置域（与壁纸 App 一致），模拟时钟 = simAnchor + 真实流逝 × 倍率。
///
/// 帧驱动（26A434 实测教训，三级递进）：
/// - 引擎不调 animateOneFrame（老 ScreenSaverView 定时回调零驱动）
/// - runloop Timer 不可用：屏保跑在 legacyScreenSaver.appex（全屏）/系统设置（预览）
///   宿主里，主 runloop 可能跑私有 mode——default 与 .common 注册均不 fire
/// - 终方案 GCD DispatchSourceTimer 挂独立队列 + 后台渲染（绕开 runloop；
///   Metal 编码/提交与 SceneMapper 快照均线程安全，AppKit 属性经缓存快照进后台）
///
/// 壁纸壳同款三坑平移（WallpaperWindowManager 壁纸视图注释的坑 1/2/3）：
/// 1. CAMetalLayer.pixelFormat 必须显式 .rgba8Unorm（encode 守卫要求）；
/// 2. drawableSize = 逻辑尺寸 × scale，尺寸变化同步；
/// 3. 每帧经 nextDrawable() 取新 drawable，不复用。
@objc(SolarSaverView)
final class SolarSaverView: ScreenSaverView {

    private var renderer: MetalRenderer?
    private let mapper = SceneMapper()

    // 模拟时钟：屏保激活时从当前时刻起算（屏保会话短，锚定真实当前时刻即可）。
    private let simAnchor = Date()
    private let realAnchor = Date()
    private let timeScale: Double

    // 后台渲染线程专用快照（主线程写）：CAMetalLayer 对象引用线程安全
    // （nextDrawable/Metal 编码跨线程合法），但 NSView.layer 属性访问非主线程
    // 不可靠（实测 GCD 线程里恒拿不到 → 每帧静默早退 → 画面冻结在首帧）。
    private var metalLayer: CAMetalLayer?
    private var aspect: Double = 1.6
    private var isAttached = false

    // App Nap 禁制（26A434 实测定案）：屏保宿主 appex 被系统施以 AppNap adapter
    // assertion（统一日志实锤）——GCD 计时器被间歇冻结，本地 harness（无 App Nap）
    // 同一代码精确 24fps。持有 userInitiated activity 断言禁掉 App Nap；系统睡眠
    // 仍放行（屏保随显示器睡眠结束是正确语义）。
    private var activity: NSObjectProtocol?

    override init?(frame: NSRect, isPreview: Bool) {
        // 配置通道定案（appex 实测三连败：UserDefaults(suite) 解析到容器、
        // ScreenSaverDefaults 读不到 ByHost 全局值、统一日志全丢）——唯一实证
        // 可靠的跨沙盒读取路径是 **bundle 文件**（贴图读取即证据）：壁纸 App 写
        // config.json 进 .saver 的 Resources/，屏保读之。make-saver.sh 重装时保留。
        let raw: String
        if let url = Bundle(for: SolarSaverView.self).url(forResource: "config", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String],
           let v = obj["timeScale"] {
            raw = v
        } else {
            raw = "real"
        }
        switch raw {
        case "hour": timeScale = 3600
        case "day": timeScale = 86_400
        case "week": timeScale = 604_800
        default: timeScale = 1
        }
        super.init(frame: frame, isPreview: isPreview)
        renderer = MetalRenderer()
        if renderer == nil { print("saver: MetalRenderer init 失败（贴图缺失/MSL 编译失败）") }
        wantsLayer = true
        isAttached = window != nil
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "SolarSaver 24fps screensaver animation")
        startFrameLoop()
    }

    required init?(coder: NSCoder) { fatalError("saver 不经归档构造") }

    override var wantsUpdateLayer: Bool { true }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.device = renderer?.device
        layer.pixelFormat = .rgba8Unorm       // 坑 1：encode 守卫要求，默认 bgra8 会静默画不出
        // appex 宿主实测组合（管线走通但画面冻结 → 怀疑 drawable 不退役回池、
        // nextDrawable 循环同一 drawable——重复 present 不触发重合成）：
        // - framebufferOnly=false：drawable 走 CA 常规内容路径（true 的 IOSurface
        //   直通在标准 app 工作但 appex 合成树不消费）
        // - maximumDrawableCount 显式 3：强制池深度
        // - presentsWithTransaction：present 与 CA 事务同步
        // appex 宿主实测组合（管线走通+drawable 轮换但画面冻结在首帧）：
        // - framebufferOnly=false + 独立 present（transaction 同步已证伪——GCD 线程
        //   无 CA 事务上下文，present 挂起等待不进内容）
        // - 渲染执行挪主线程（startFrameLoop 的 handler 经 main.async 派发）：
        //   首帧成功发生在主线程（syncDrawableSize 路径）——主线程的事务/合成
        //   上下文是画面上屏的必要条件
        layer.framebufferOnly = false
        layer.maximumDrawableCount = 3
        layer.presentsWithTransaction = false
        metalLayer = layer   // 缓存引用供后台渲染线程（view.layer 非主线程不可靠）
        return layer
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncDrawableSize()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        syncDrawableSize()
    }

    private func syncDrawableSize() {
        guard let layer = metalLayer else { return }
        let scale = convertToBacking(NSRect(x: 0, y: 0, width: 1, height: 1)).width
        aspect = frame.width / max(frame.height, 1)
        layer.contentsScale = scale
        layer.frame = CGRect(origin: .zero, size: frame.size)
        layer.drawableSize = CGSize(width: frame.width * scale, height: frame.height * scale)   // 坑 2
        makeImageSublayer()
        imageSublayer?.frame = CGRect(origin: .zero, size: layer.bounds.size)
        renderOneFrame()
    }

    // 宿主（LegacyViewController 字符串证据）会调 startAnimation/stopAnimation——
    // 这是宿主→view 的确定回调通道。
    override func startAnimation() {
        super.startAnimation()
        animationTimeInterval = 1.0 / 24.0   // property 非 setter 方法（旧 ObjC 时代记忆有误）
        startFrameLoop()   // 幂等（init 已启动过则重建）
    }

    // MARK: - 帧驱动（GCD）

    private var frameLoop: DispatchSourceTimer?
    private let frameQueue = DispatchQueue(label: "com.zoyanhui.solarsaver.frames", qos: .userInteractive)

    private func startFrameLoop() {
        frameLoop?.cancel()
        let t = DispatchSource.makeTimerSource(queue: frameQueue)
        t.schedule(deadline: .now(), repeating: 1.0 / 24.0)
        // GCD timer 保底 fire（runloop 无关）；渲染执行派发主线程——首帧成功
        // 于主线程（syncDrawableSize），Metal present 在主线程的事务/合成上下文
        // 里才被 appex 合成树消费（GCD 线程 present 实测全部被丢弃）
        t.setEventHandler { [weak self] in
            DispatchQueue.main.async { self?.renderOneFrame() }
        }
        t.resume()
        frameLoop = t
    }

    private func stopFrameLoop() {
        frameLoop?.cancel()
        frameLoop = nil
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    /// 屏保会话结束必须停渲染循环：宿主进程常驻、view 不销毁——循环不停
    /// 就泄漏（实测每屏一个 24fps Metal 循环叠加把机器拖卡）。stopAnimation 与
    /// viewWillMoveToWindow(nil) 双保险。
    override func stopAnimation() {
        super.stopAnimation()
        stopFrameLoop()
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        isAttached = newWindow != nil
        if newWindow == nil { stopFrameLoop() }
    }
    deinit { stopFrameLoop() }

    /// 老回调路径（引擎不调，保留以兼容老系统）；也覆盖预览窗。
    override func animateOneFrame() { renderOneFrame() }

    override var hasConfigureSheet: Bool { false }


    // MARK: - 去层化渲染（IOSurface 零拷贝，appex 宿主定案）
    // CAMetalLayer 的 drawable present 路径在屏保 appex 合成树里不消费（管线走通、
    // drawable 轮换、present/commit 全成功，画面仍冻结在首帧——而普通 CALayer 的
    // contents 路径实测上屏正常）。故渲染走：IOSurface 背书纹理（Metal 直接渲染）→
    // layer.contents 直接引用 surface（零 CPU 拷贝——读回 30MB/帧实测卡成跳帧，
    // 拷贝从关键路径整体消除）。三缓冲轮换：CA 读旧 surface 时 GPU 已写下一个。
    // MetalRenderer 零改动（encode 本就接受任意 rgba8Unorm 纹理目标）。

    private var surfaces: [IOSurface] = []
    private var surfaceTextures: [MTLTexture] = []
    private var surfaceIndex = 0

    private func rebuildSurfaces(w: Int, h: Int) {
        guard let device = renderer?.device else { return }
        var dict: [CFString: Any] = [
            kIOSurfaceWidth: w, kIOSurfaceHeight: h,
            kIOSurfaceBytesPerElement: 4,
            kIOSurfacePixelFormat: kCVPixelFormatType_32RGBA,
        ]
        surfaces = (0..<3).compactMap { _ in
            IOSurfaceCreate(dict as CFDictionary)
        }
        surfaceTextures = surfaces.compactMap { s in
            device.makeTexture(descriptor: MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false), iosurface: s, plane: 0)
        }
        surfaceIndex = 0
    }

    private func renderOneFrame() {
        guard isAttached, let renderer, let layer = metalLayer else { return }
        let w = Int(layer.drawableSize.width), h = Int(layer.drawableSize.height)
        guard w > 0, h > 0 else { return }
        if surfaceTextures.isEmpty || surfaceTextures[0].width != w || surfaceTextures[0].height != h {
            rebuildSurfaces(w: w, h: h)
        }
        guard surfaceIndex < surfaceTextures.count, surfaceIndex < surfaces.count else { return }
        let tex = surfaceTextures[surfaceIndex]
        let simNow = simAnchor.addingTimeInterval(Date().timeIntervalSince(realAnchor) * timeScale)
        let snap = mapper.snapshot(date: simNow, aspect: aspect)
        guard let cmd = try? renderer.encode(snapshot: snap, to: tex) else {
                return
        }
        cmd.commit()
        cmd.waitUntilCompleted()   // CA 即将引用此 surface，GPU 写入须落定
        // 画面上屏走「子层 contents」路径（HUD 同机制，appex 唯一实证可靠通道）；
        // contents 直接引用 IOSurface（CALayer 原生支持，零拷贝）
        imageSublayer?.contents = surfaces[surfaceIndex]
        surfaceIndex = (surfaceIndex + 1) % surfaces.count
    }

    /// 太阳系画面承载子层（与 HUD 块同路径——appex 里唯一实测可靠的上屏通道）。
    private var imageSublayer: CALayer?

    private func makeImageSublayer() {
        guard imageSublayer == nil, let layer = metalLayer else { return }
        let img = CALayer()
        img.frame = CGRect(origin: .zero, size: layer.bounds.size)
        img.contentsGravity = .resize
        layer.addSublayer(img)
        imageSublayer = img
    }

    /// 渲染一帧并呈现：encode（不提交）→ present(drawable) → commit。
    /// 坑 3：每帧经 nextDrawable() 取池里的新 drawable，重复 present 已上屏的
    /// drawable 不触发重新合成，屏幕冻结。
}

// Bundle.module shim：屏保编译单元专用（swiftc 对象链接无 SwiftPM generated accessor）。
// 与 WallpaperRenderer 源码里的 Bundle.module 引用对接，指向 .saver 主 bundle——
// 贴图由 make-saver.sh 拍平拷入 Resources/（对应 SwiftPM .process 行为）。
// SwiftPM 主构建不含此文件（Sources/SolarSaver 不在 Package.swift target path）。
extension Bundle {
    static var module: Bundle { Bundle(for: SolarSaverView.self) }
}
