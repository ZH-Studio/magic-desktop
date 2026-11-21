import AppKit
import Metal
import QuartzCore

// MARK: - 桌面层级窗口管理器（公用，不感知具体壁纸内容）

/// 管理所有显示器的桌面壁纸无框窗口与 `CAMetalLayer` 呈现表面。
/// 壁纸切换时复用同一组窗口与图层，仅切换数据源插件并立即重绘首帧，零黑闪。
public final class WallpaperSurfaceController: NSObject, NSWindowDelegate {
    public let device: MTLDevice
    public private(set) var windows: [NSWindow] = []
    public static let wallpaperLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)

    public init(device: MTLDevice) {
        self.device = device
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    @objc private func screensChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.rebuild()
        }
    }

    public func rebuild() {
        for w in windows {
            w.orderOut(nil)
            w.close()
        }
        windows.removeAll()
        for screen in NSScreen.screens {
            let window = NSWindow(
                contentRect: screen.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.level = Self.wallpaperLevel
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            window.ignoresMouseEvents = true
            window.isOpaque = true
            window.backgroundColor = .black
            window.hasShadow = false
            if screen.canRepresent(.p3) {
                window.colorSpace = .displayP3
            }
            window.delegate = self

            let view = WallpaperSurfaceView(
                frame: NSRect(origin: .zero, size: screen.frame.size),
                screen: screen,
                device: device
            )
            window.contentView = view
            window.orderFrontRegardless()
            windows.append(window)
        }
    }

    /// 使用当前激活插件对所有屏幕编码并呈现一帧
    @discardableResult
    public func renderAllScreens(
        using plugin: WallpaperPlugin,
        simDate: Date,
        realElapsed: TimeInterval
    ) -> Bool {
        var anyDrawn = false
        for window in windows {
            guard let view = window.contentView as? WallpaperSurfaceView else { continue }
            if view.drawFrame(using: plugin, simDate: simDate, realElapsed: realElapsed) {
                anyDrawn = true
            }
        }
        return anyDrawn
    }

    /// 主屏幕宽高比（用于省电档帧间隔估算）
    public var primaryAspect: Double {
        guard let w = windows.first else { return 1.6 }
        return Double(w.frame.width / max(w.frame.height, 1))
    }
}

// MARK: - 单屏 CAMetalLayer 宿主视图（沉淀三大避坑定案）

public final class WallpaperSurfaceView: NSView {
    private let metalLayer = CAMetalLayer()

    public init(frame: CGRect, screen: NSScreen, device: MTLDevice) {
        super.init(frame: frame)
        metalLayer.device = device
        metalLayer.pixelFormat = .rgba8Unorm       // 坑 1：统一要求 rgba8Unorm
        if screen.canRepresent(.p3), let p3 = CGColorSpace(name: CGColorSpace.displayP3) {
            metalLayer.colorspace = p3             // 开启 Apple Display P3 广色域输出
        }
        let scale = screen.backingScaleFactor
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: frame.width * scale, height: frame.height * scale) // 坑 2
        wantsLayer = true
    }

    override public func makeBackingLayer() -> CALayer { metalLayer }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未支持") }

    override public func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        metalLayer.frame = CGRect(origin: .zero, size: newSize)
        let scale = metalLayer.contentsScale
        metalLayer.drawableSize = CGSize(width: newSize.width * scale, height: newSize.height * scale)
    }

    @discardableResult
    public func drawFrame(
        using plugin: WallpaperPlugin,
        simDate: Date,
        realElapsed: TimeInterval
    ) -> Bool {
        // 坑 3：每帧取新 drawable，禁止复用已 present 的旧 drawable
        guard let drawable = metalLayer.nextDrawable(),
              let cmd = try? plugin.encodeFrame(simDate: simDate, realElapsed: realElapsed, to: drawable.texture) else {
            return false
        }
        cmd.present(drawable)
        cmd.commit()
        return true
    }
}
