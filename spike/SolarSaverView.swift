import AppKit
import Metal
import QuartzCore
import ScreenSaver

/// 屏保 spike：验证 ScreenSaver.framework 在 macOS 26A434 上可用 + Swift 子类接 CAMetalLayer。
/// 渲染 = Metal 清屏色随时间渐变（不带渲染三模块，spike 只验壳）。
/// 帧驱动用 ScreenSaverView 的 animateOneFrame + setAnimationTimeInterval（24fps 对齐壁纸流畅档）。
@objc(SolarSaverView)
final class SolarSaverView: ScreenSaverView {

    private let device: MTLDevice?
    private var queue: MTLCommandQueue?
    private var startTime = Date()

    override init?(frame: NSRect, isPreview: Bool) {
        self.device = MTLCreateSystemDefaultDevice()
        super.init(frame: frame, isPreview: isPreview)
        wantsLayer = true
        queue = device?.makeCommandQueue()
    }

    required init?(coder: NSCoder) {
        fatalError("saver 不经归档构造")
    }

    override var wantsUpdateLayer: Bool { true }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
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
        guard let layer = layer as? CAMetalLayer else { return }
        // NSView 无 backingScaleFactor（那是 NSWindow 的）——1pt 矩形转 backing 尺寸推 scale
        let scale = convertToBacking(NSRect(x: 0, y: 0, width: 1, height: 1)).width
        layer.contentsScale = scale
        layer.drawableSize = CGSize(width: frame.width * scale, height: frame.height * scale)
        startTime = Date()  // 尺寸变化 = 新会话，重置动画相位避免跳变
        render()
    }

    // 屏保系统逐帧回调：间隔由 setAnimationTimeInterval 控制
    override func animateOneFrame() {
        render()
    }

    override var hasConfigureSheet: Bool { false }

    private func render() {
        guard let layer = layer as? CAMetalLayer,
              let drawable = layer.nextDrawable(),
              let queue,
              let cmd = queue.makeCommandBuffer() else { return }
        let t = Float(Date().timeIntervalSince(startTime))
        let pulse = 0.5 + 0.5 * sin(t * Float.pi / 3)   // 6s 呼吸周期
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(
            red: Double(0.03 + 0.27 * pulse),
            green: 0.07,
            blue: 0.22,
            alpha: 1)
        if let enc = cmd.makeRenderCommandEncoder(descriptor: pass) {
            enc.endEncoding()
        }
        cmd.present(drawable)
        cmd.commit()
    }
}
