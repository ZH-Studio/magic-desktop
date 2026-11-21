import Foundation
import Metal
import WallpaperKit
import GoldenGateCore
import GoldenGateRenderer

/// 金门海岸动态壁纸插件：默认随系统真实当前时间联动全天日照、桥灯与 NOAA 天文混合半日潮，亦可一键定格黄金日落或快进观赏。
public final class GoldenGatePlugin: WallpaperPlugin {
    public let id = "goldengate"
    public let displayName = "金门海岸 (Golden Gate)"
    public let headerTitle = "金门海岸动态壁纸"
    public let defaultPerformanceMode: PerformanceMode = .smooth

    public let clockSpec = ClockSpec(
        submenuTitle: "时间模式",
        options: [
            ClockOption(id: "real", title: "真实时间（日照与潮汐联动）",
                        behavior: .scaled(rate: 1), autoPromoteSmooth: false),
            ClockOption(id: "sunset", title: "黄金日落（经典原片定格）",
                        behavior: .pinned(GoldenGateSceneBuilder.canonicalSunsetDate),
                        autoPromoteSmooth: false),
            ClockOption(id: "hour", title: "1秒 = 1小时（快进观潮/日夜）",
                        behavior: .scaled(rate: 3600), autoPromoteSmooth: true),
            ClockOption(id: "day", title: "1秒 = 1天",
                        behavior: .scaled(rate: 86400), autoPromoteSmooth: true),
        ],
        defaultOptionID: "real"
    )

    public var extraMenuSections: [MenuSection] { [] }

    private var renderer: GoldenGateMetalRenderer?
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
        guard let r = GoldenGateMetalRenderer(device: device, bundle: explicitResourceBundle) else {
            let msg = GoldenGateMetalRenderer.lastInitError?.localizedDescription ?? "金门渲染器初始化失败"
            throw InitError(message: msg)
        }
        renderer = r
    }

    public func saverFrameInterval(simDate: Date, rate: Double, aspect: Double) -> TimeInterval {
        return 4.0
    }

    public func encodeFrame(simDate: Date, realElapsed: TimeInterval, to target: MTLTexture) throws -> MTLCommandBuffer {
        if renderer == nil {
            try prepare(device: target.device)
        }
        guard let renderer else { throw InitError(message: "金门渲染器未就绪") }
        let aspect = Float(target.width) / Float(max(target.height, 1))
        let snap = GoldenGateSceneBuilder.makeSnapshot(
            simDate: simDate,
            realElapsed: realElapsed,
            aspect: aspect
        )
        return try renderer.encode(snapshot: snap, to: target)
    }
}
