import AppKit
import Dispatch
import Metal
import QuartzCore
import ScreenSaver
import WallpaperKit
import SolarSystemPlugin
import GoldenGatePlugin
import SonomaHorizonPlugin

/// 多壁纸动态屏保壳：根据 bundle 内 `config.json` 自动挂载当前选中的 `WallpaperPlugin`（太阳系 / 金门日落），
/// 并以 macOS 26 `legacyScreenSaver.appex` 验证稳定的 GCD 24fps + 三缓冲 IOSurface 零拷贝通道流畅呈现。
@objc(SolarSaverView)
final class SolarSaverView: ScreenSaverView {

    private let device: MTLDevice?
    private let plugins: [WallpaperPlugin]
    private var activePlugin: WallpaperPlugin?
    private var clock: SimulationClock?
    private var lastLoadedConfig: SaverSharedConfig?
    private var frameCounter: UInt64 = 0

    private var metalLayer: CAMetalLayer?
    private var imageSublayer: CALayer?
    private var isAttached = false
    private var activity: NSObjectProtocol?

    private var frameLoop: DispatchSourceTimer?
    private let frameQueue = DispatchQueue(label: "com.zoyanhui.solarsaver.frames", qos: .userInteractive)

    private var surfaces: [IOSurface] = []
    private var surfaceTextures: [MTLTexture] = []
    private var surfaceIndex = 0

    override init?(frame: NSRect, isPreview: Bool) {
        let saverBundle = Bundle(for: SolarSaverView.self)
        let dev = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.plugins = [
            SolarSystemPlugin(resourceBundle: saverBundle),
            GoldenGatePlugin(resourceBundle: saverBundle),
            SonomaHorizonPlugin(resourceBundle: saverBundle),
        ]
        super.init(frame: frame, isPreview: isPreview)
        reloadActivePluginIfNeeded(force: true)

        wantsLayer = true
        isAttached = window != nil
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "SolarSaver 24fps screensaver animation"
        )
        startFrameLoop()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("saver 不经归档构造") }

    private func reloadActivePluginIfNeeded(force: Bool) {
        guard let device else { return }
        let saverBundle = Bundle(for: SolarSaverView.self)
        let cfg: SaverSharedConfig
        if let url = saverBundle.url(forResource: "config", withExtension: "json") {
            cfg = SaverSharedConfig.load(from: url)
        } else {
            cfg = SaverSharedConfig(wallpaper: "solar", timeMode: "day")
        }
        if !force, cfg == lastLoadedConfig, activePlugin != nil {
            return
        }
        lastLoadedConfig = cfg

        let target = plugins.first(where: { $0.id == cfg.wallpaper }) ?? plugins[0]
        do {
            try target.prepare(device: device)
            activePlugin = target
            let opt = target.clockSpec.option(for: cfg.timeMode)
            if let clock {
                clock.resetForPlugin(option: opt, mode: .smooth)
            } else {
                let c = SimulationClock(initialOption: opt)
                c.setMode(.smooth)
                clock = c
            }
        } catch {
            print("saver: 插件 \(target.id) 初始化失败: \(error)")
        }
    }

    override var wantsUpdateLayer: Bool { true }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .rgba8Unorm
        layer.framebufferOnly = false
        layer.maximumDrawableCount = 3
        layer.presentsWithTransaction = false
        metalLayer = layer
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
        let nativeScale = convertToBacking(NSRect(x: 0, y: 0, width: 1, height: 1)).width
        let longEdge = max(frame.width, frame.height) * nativeScale
        let scale = (longEdge > 2560 && max(frame.width, frame.height) > 0)
            ? (2560.0 / max(frame.width, frame.height))
            : nativeScale
        layer.contentsScale = scale
        layer.frame = CGRect(origin: .zero, size: frame.size)
        layer.drawableSize = CGSize(width: round(frame.width * scale), height: round(frame.height * scale))
        makeImageSublayer()
        imageSublayer?.frame = CGRect(origin: .zero, size: layer.bounds.size)
        renderOneFrame()
    }

    override func startAnimation() {
        super.startAnimation()
        animationTimeInterval = 1.0 / 24.0
        reloadActivePluginIfNeeded(force: true)
        startFrameLoop()
    }

    private func startFrameLoop() {
        frameLoop?.cancel()
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "SolarSaver 24fps screensaver animation"
            )
        }
        let t = DispatchSource.makeTimerSource(queue: frameQueue)
        t.schedule(deadline: .now(), repeating: 1.0 / 24.0)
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

    override func stopAnimation() {
        super.stopAnimation()
        stopFrameLoop()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        isAttached = newWindow != nil
        if newWindow == nil {
            stopFrameLoop()
        } else {
            reloadActivePluginIfNeeded(force: true)
        }
    }

    deinit { stopFrameLoop() }

    override func animateOneFrame() { renderOneFrame() }
    override var hasConfigureSheet: Bool { false }

    private func rebuildSurfaces(w: Int, h: Int) {
        guard let device else { return }
        let dict: [CFString: Any] = [
            kIOSurfaceWidth: w,
            kIOSurfaceHeight: h,
            kIOSurfaceBytesPerElement: 4,
            kIOSurfacePixelFormat: kCVPixelFormatType_32RGBA,
        ]
        surfaces = (0..<3).compactMap { _ in IOSurfaceCreate(dict as CFDictionary) }
        surfaceTextures = surfaces.compactMap { s in
            device.makeTexture(
                descriptor: MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false
                ),
                iosurface: s,
                plane: 0
            )
        }
        surfaceIndex = 0
    }

    private func makeImageSublayer() {
        guard imageSublayer == nil, let layer = metalLayer else { return }
        let img = CALayer()
        img.frame = CGRect(origin: .zero, size: layer.bounds.size)
        img.contentsGravity = .resize
        layer.addSublayer(img)
        imageSublayer = img
    }

    private func renderOneFrame() {
        guard isAttached, let layer = metalLayer else { return }
        // 每 48 帧（约 2 秒）轻量重检一次 config.json，常驻 appex 无需杀进程也能实时响应壁纸切换
        frameCounter &+= 1
        if frameCounter % 48 == 1 {
            reloadActivePluginIfNeeded(force: false)
        }
        guard let plugin = activePlugin, let clock else { return }

        let w = Int(layer.drawableSize.width), h = Int(layer.drawableSize.height)
        guard w > 0, h > 0 else { return }
        if surfaceTextures.isEmpty || surfaceTextures[0].width != w || surfaceTextures[0].height != h {
            rebuildSurfaces(w: w, h: h)
        }
        guard surfaceIndex < surfaceTextures.count, surfaceIndex < surfaces.count else { return }
        let tex = surfaceTextures[surfaceIndex]
        let now = Date()
        guard let cmd = try? plugin.encodeFrame(
            simDate: clock.simulatedDate(at: now),
            realElapsed: clock.realElapsed(at: now),
            rate: clock.effectiveRate,
            to: tex
        ) else {
            return
        }
        cmd.commit()
        cmd.waitUntilCompleted()
        imageSublayer?.contents = surfaces[surfaceIndex]
        surfaceIndex = (surfaceIndex + 1) % surfaces.count
    }
}
