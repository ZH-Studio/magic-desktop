import Foundation
import Metal
import SceneMapper
import WallpaperKit
import WallpaperRenderer

/// 太阳系动态壁纸插件：将原有 `SceneMapper` + `MetalRenderer` 薄适配到公用 `WallpaperPlugin` 协议。
/// 太阳系三子模块内部算法与着色器零改动，严格保障视觉与性能零回归。
public final class SolarSystemPlugin: WallpaperPlugin {
    public let id = "solar"
    public let displayName = "太阳系 (Solar System)"
    public let headerTitle = "太阳系动态壁纸"
    public let defaultPerformanceMode: PerformanceMode = .saver

    public let clockSpec = ClockSpec(
        submenuTitle: "时间流速",
        options: [
            ClockOption(id: "real", title: "真实", behavior: .scaled(rate: 1), autoPromoteSmooth: false),
            ClockOption(id: "tenMin", title: "1秒 = 10分钟", behavior: .scaled(rate: 600), autoPromoteSmooth: true),
            ClockOption(id: "hour", title: "1秒 = 1小时", behavior: .scaled(rate: 3600), autoPromoteSmooth: true),
            ClockOption(id: "day", title: "1秒 = 1天", behavior: .scaled(rate: 86400), autoPromoteSmooth: true),
            ClockOption(id: "week", title: "1秒 = 1周", behavior: .scaled(rate: 604800), autoPromoteSmooth: true),
        ],
        defaultOptionID: "real"
    )

    public var extraMenuSections: [MenuSection] { [] }

    private let mapper = SceneMapper()
    private var renderer: MetalRenderer?
    private let explicitResourceBundle: Bundle?

    public struct InitError: LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }

    public init(resourceBundle: Bundle? = nil) {
        self.explicitResourceBundle = resourceBundle
    }

    public func prepare(device: MTLDevice) throws {
        if renderer != nil { return }
        guard let r = MetalRenderer(device: device, resourceBundle: explicitResourceBundle) else {
            let msg = MetalRenderer.lastInitError?.localizedDescription ?? "太阳系渲染器初始化失败"
            throw InitError(message: msg)
        }
        renderer = r
    }

    public func saverFrameInterval(simDate: Date, rate: Double, aspect: Double) -> TimeInterval {
        let snap = mapper.snapshot(date: simDate, aspect: aspect)
        return FrameScheduler.renderInterval(maxVisualAngularSpeed: snap.maxVisualAngularSpeed * rate)
    }

    public func encodeFrame(simDate: Date, realElapsed: TimeInterval, rate: Double, to target: MTLTexture) throws -> MTLCommandBuffer {
        if renderer == nil {
            try prepare(device: target.device)
        }
        guard let renderer else {
            throw InitError(message: "太阳系渲染器未就绪")
        }
        let aspect = Double(target.width) / Double(max(target.height, 1))
        let snap = mapper.snapshot(date: simDate, aspect: aspect)
        return try renderer.encode(snapshot: snap, to: target)
    }
}
