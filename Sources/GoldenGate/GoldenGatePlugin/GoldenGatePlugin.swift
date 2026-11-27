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
            ClockOption(id: "tenMin", title: "1秒 = 10分钟（柔和延时观景）",
                        behavior: .scaled(rate: 600), autoPromoteSmooth: true),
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

    // 帧增量连续相位积分器：确保切换时间流速时海浪、船只、海雾零跳变，并平滑过渡延时摄影快门美学
    private var lastRealElapsed: TimeInterval?
    private var wavePhaseTime: Double = 0
    private var maritimePhaseTime: Double = 0
    private var smoothedBirdVis: Float = 1.0
    private var smoothedShipVis: Float = 1.0
    private var smoothedTrafficTrail: Float = 0.0
    private var smoothedStarVis: Float = 1.0
    private var smoothedBgStarVis: Float = 1.0
    private var smoothedStarTrail: Float = 0.0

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

    /// 根据当前模拟时钟倍率返回延时摄影分级运动目标参数（对数解耦 + 物理快门美学）
    public static func motionTargets(forRate rate: Double) -> (
        waveSpeed: Double,
        maritimeSpeed: Double,
        birdVisibility: Float,
        shipVisibility: Float,
        trafficTrail: Float,
        starVisibility: Float,
        backgroundStarVisibility: Float,
        starTrailFactor: Float
    ) {
        if rate >= 40_000 {
            // 1秒 = 1天（86400x 昼夜交替长曝光延时）：海浪沉稳舒缓，船鸟与离散星点退场，保留平滑银河与跨季节月相，大桥化作双向红白光带
            return (1.12, 6.5, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0)
        } else if rate >= 2_000 {
            // 1秒 = 1小时（3600x 观潮延时）：海浪微提速，货轮/帆船横越海峡，飞鸟与杂星退场免飘雪感，仅留温和一等孤星伴月西沉
            return (1.28, 3.8, 0.0, 1.0, 0.65, 0.28, 0.0, 0.0)
        } else if rate >= 100 {
            // 1秒 = 10分钟（600x 柔和延时观景）：海鸟/货轮保持优雅巡航，车流微拖尾，星座清晰且背景微星柔和减半，天球缓缓推移
            return (1.15, 2.0, 1.0, 1.0, 0.25, 1.0, 0.55, 0.0)
        } else {
            // 真实时间 / 黄金日落定格（1x 实拍电影态）：全部演员与真实天球星空按物理速度呈现
            return (1.0, 1.0, 1.0, 1.0, 0.0, 1.0, 1.0, 0.0)
        }
    }

    public func encodeFrame(simDate: Date, realElapsed: TimeInterval, rate: Double, to target: MTLTexture) throws -> MTLCommandBuffer {
        if renderer == nil {
            try prepare(device: target.device)
        }
        guard let renderer else { throw InitError(message: "金门渲染器未就绪") }

        let targets = Self.motionTargets(forRate: rate)
        if let prev = lastRealElapsed {
            let rawDt = realElapsed - prev
            if rawDt >= 0 && rawDt < 5.0 {
                wavePhaseTime += rawDt * targets.waveSpeed
                maritimePhaseTime += rawDt * targets.maritimeSpeed
                let blend = Float(1.0 - exp(-rawDt * 3.2))
                smoothedBirdVis += (targets.birdVisibility - smoothedBirdVis) * blend
                smoothedShipVis += (targets.shipVisibility - smoothedShipVis) * blend
                smoothedTrafficTrail += (targets.trafficTrail - smoothedTrafficTrail) * blend
                smoothedStarVis += (targets.starVisibility - smoothedStarVis) * blend
                smoothedBgStarVis += (targets.backgroundStarVisibility - smoothedBgStarVis) * blend
                smoothedStarTrail += (targets.starTrailFactor - smoothedStarTrail) * blend
            } else if rawDt < 0 {
                // 壁纸重新激活重置时钟
                wavePhaseTime = realElapsed * targets.waveSpeed
                maritimePhaseTime = realElapsed * targets.maritimeSpeed
                smoothedBirdVis = targets.birdVisibility
                smoothedShipVis = targets.shipVisibility
                smoothedTrafficTrail = targets.trafficTrail
                smoothedStarVis = targets.starVisibility
                smoothedBgStarVis = targets.backgroundStarVisibility
                smoothedStarTrail = targets.starTrailFactor
            } else {
                // 休眠或长间隔恢复：前推小步避免剧烈跳变
                let cappedDt = min(rawDt, 0.25)
                wavePhaseTime += cappedDt * targets.waveSpeed
                maritimePhaseTime += cappedDt * targets.maritimeSpeed
                smoothedBirdVis = targets.birdVisibility
                smoothedShipVis = targets.shipVisibility
                smoothedTrafficTrail = targets.trafficTrail
                smoothedStarVis = targets.starVisibility
                smoothedBgStarVis = targets.backgroundStarVisibility
                smoothedStarTrail = targets.starTrailFactor
            }
        } else {
            wavePhaseTime = realElapsed * targets.waveSpeed
            maritimePhaseTime = realElapsed * targets.maritimeSpeed
            smoothedBirdVis = targets.birdVisibility
            smoothedShipVis = targets.shipVisibility
            smoothedTrafficTrail = targets.trafficTrail
            smoothedStarVis = targets.starVisibility
            smoothedBgStarVis = targets.backgroundStarVisibility
            smoothedStarTrail = targets.starTrailFactor
        }
        lastRealElapsed = realElapsed

        let aspect = Float(target.width) / Float(max(target.height, 1))
        let snap = GoldenGateSceneBuilder.makeSnapshot(
            simDate: simDate,
            realElapsed: realElapsed,
            aspect: aspect,
            waveTimeOverride: Float(wavePhaseTime),
            maritimeTimeOverride: Float(maritimePhaseTime),
            birdVisibility: smoothedBirdVis,
            shipVisibility: smoothedShipVis,
            trafficTrailFactor: smoothedTrafficTrail,
            starVisibility: smoothedStarVis,
            backgroundStarVisibility: smoothedBgStarVis,
            starTrailFactor: smoothedStarTrail
        )
        return try renderer.encode(snapshot: snap, to: target)
    }
}
