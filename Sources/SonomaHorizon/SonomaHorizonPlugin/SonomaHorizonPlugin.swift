import Foundation
import Metal
import WallpaperKit
import SonomaHorizonCore
import SonomaHorizonRenderer

/// 索诺玛天际动态壁纸插件：默认随系统真实当前时间联动全天日照、游走云隙光与山谷平流雾，亦可一键定格经典黄金斜阳或快进观赏。
public final class SonomaHorizonPlugin: WallpaperPlugin {
    public let id = "sonoma"
    public let displayName = "索诺玛天际 (Sonoma Horizon)"
    public let headerTitle = "索诺玛天际动态壁纸"
    public let defaultPerformanceMode: PerformanceMode = .smooth

    public let clockSpec = ClockSpec(
        submenuTitle: "时间模式",
        options: [
            ClockOption(id: "real", title: "真实时间（日照与谷雾联动）",
                        behavior: .scaled(rate: 1), autoPromoteSmooth: false),
            ClockOption(id: "horizon", title: "黄金斜阳（经典原片定格）",
                        behavior: .pinned(SonomaSceneBuilder.canonicalHorizonDate),
                        autoPromoteSmooth: false),
            ClockOption(id: "tenMin", title: "1秒 = 10分钟（柔和延时观景）",
                        behavior: .scaled(rate: 600), autoPromoteSmooth: true),
            ClockOption(id: "hour", title: "1秒 = 1小时（快进云海/日夜）",
                        behavior: .scaled(rate: 3600), autoPromoteSmooth: true),
            ClockOption(id: "day", title: "1秒 = 1天",
                        behavior: .scaled(rate: 86400), autoPromoteSmooth: true),
        ],
        defaultOptionID: "real"
    )

    public var extraMenuSections: [MenuSection] { [] }

    private var renderer: SonomaMetalRenderer?
    private let explicitResourceBundle: Bundle?

    // 帧增量连续相位积分器：确保切换时间模式/流速时微风、游走云影与山谷流雾零跳变
    private var lastRealElapsed: TimeInterval?
    private var windPhaseTime: Double = 0
    private var cloudFogPhaseTime: Double = 0
    private var smoothedHawkVis: Float = 1.0
    private var smoothedLivestockVis: Float = 1.0
    private var activeWalkCommute: Bool = true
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
        guard let r = SonomaMetalRenderer(device: device, bundle: explicitResourceBundle) else {
            let msg = SonomaMetalRenderer.lastInitError?.localizedDescription ?? "索诺玛渲染器初始化失败"
            throw InitError(message: msg)
        }
        renderer = r
    }

    public func saverFrameInterval(simDate: Date, rate: Double, aspect: Double) -> TimeInterval {
        4.0
    }

    /// 根据模拟时钟倍率返回延时摄影分级运动速率（对数解耦：快进时流云翻涌加速、树梢保持柔和不鬼畜、飞鸟与牧群分级退场免乱闪、星空告别下雪感）
    public static func motionTargets(forRate rate: Double) -> (
        windSpeed: Double,
        cloudFogSpeed: Double,
        hawkVisibility: Float,
        starVisibility: Float,
        backgroundStarVisibility: Float,
        starTrailFactor: Float,
        livestockVisibility: Float,
        livestockWalkCommute: Bool
    ) {
        if rate >= 40_000 {
            // 1秒 = 1天（86400x 昼夜长延时）：云海与光斑翻涌流淌，红尾鵟、牧群与离散星点退场，保留银河与月相轨迹
            return (1.20, 8.5, 0.0, 0.0, 0.0, 0.0, 0.0, false)
        } else if rate >= 2_000 {
            // 1秒 = 1小时（3600x 云海延时）：云影与山谷雾明显流动，红尾鵟、牧群与杂星退场免乱闪与飘雪感，仅留温和一等孤星与流转银河
            return (1.35, 4.6, 0.0, 0.28, 0.0, 0.0, 0.0, false)
        } else if rate >= 100 {
            // 1秒 = 10分钟（600x 柔和延时观景）：红尾鵟盘旋与白昼放牧自然呈现、入暮柔和淡隐免快进飞奔，流云柔和推进，星座清晰可见
            return (1.18, 2.2, 1.0, 1.0, 0.55, 0.0, 1.0, false)
        } else {
            // 真实时间 / 黄金斜阳定格（1x 航拍实拍态）：微风、流云、盘旋红尾鵟、晨昏步行归圈牧群与全部真实星空自然呈现
            return (1.0, 1.0, 1.0, 1.0, 1.0, 0.0, 1.0, true)
        }
    }

    public func encodeFrame(simDate: Date, realElapsed: TimeInterval, rate: Double, to target: MTLTexture) throws -> MTLCommandBuffer {
        if renderer == nil {
            try prepare(device: target.device)
        }
        guard let renderer else { throw InitError(message: "索诺玛渲染器未就绪") }

        let targets = Self.motionTargets(forRate: rate)
        if let prev = lastRealElapsed {
            let rawDt = realElapsed - prev
            if rawDt >= 0 && rawDt < 5.0 {
                windPhaseTime += rawDt * targets.windSpeed
                cloudFogPhaseTime += rawDt * targets.cloudFogSpeed
                let blend = Float(1.0 - exp(-rawDt * 3.2))
                smoothedHawkVis += (targets.hawkVisibility - smoothedHawkVis) * blend
                if targets.livestockVisibility == 0.0 {
                    smoothedLivestockVis += (targets.livestockVisibility - smoothedLivestockVis) * blend
                    if smoothedLivestockVis <= 0.005 {
                        activeWalkCommute = targets.livestockWalkCommute
                    }
                } else if targets.livestockWalkCommute != activeWalkCommute {
                    smoothedLivestockVis += (0.0 - smoothedLivestockVis) * Float(1.0 - exp(-rawDt * 6.0))
                    if smoothedLivestockVis <= 0.03 {
                        activeWalkCommute = targets.livestockWalkCommute
                    }
                } else {
                    smoothedLivestockVis += (targets.livestockVisibility - smoothedLivestockVis) * blend
                }
                smoothedStarVis += (targets.starVisibility - smoothedStarVis) * blend
                smoothedBgStarVis += (targets.backgroundStarVisibility - smoothedBgStarVis) * blend
                smoothedStarTrail += (targets.starTrailFactor - smoothedStarTrail) * blend
            } else if rawDt < 0 {
                windPhaseTime = realElapsed * targets.windSpeed
                cloudFogPhaseTime = realElapsed * targets.cloudFogSpeed
                smoothedHawkVis = targets.hawkVisibility
                smoothedLivestockVis = targets.livestockVisibility
                activeWalkCommute = targets.livestockWalkCommute
                smoothedStarVis = targets.starVisibility
                smoothedBgStarVis = targets.backgroundStarVisibility
                smoothedStarTrail = targets.starTrailFactor
            } else {
                let cappedDt = min(rawDt, 0.25)
                windPhaseTime += cappedDt * targets.windSpeed
                cloudFogPhaseTime += cappedDt * targets.cloudFogSpeed
                smoothedHawkVis = targets.hawkVisibility
                smoothedLivestockVis = targets.livestockVisibility
                activeWalkCommute = targets.livestockWalkCommute
                smoothedStarVis = targets.starVisibility
                smoothedBgStarVis = targets.backgroundStarVisibility
                smoothedStarTrail = targets.starTrailFactor
            }
        } else {
            windPhaseTime = realElapsed * targets.windSpeed
            cloudFogPhaseTime = realElapsed * targets.cloudFogSpeed
            smoothedHawkVis = targets.hawkVisibility
            smoothedLivestockVis = targets.livestockVisibility
            activeWalkCommute = targets.livestockWalkCommute
            smoothedStarVis = targets.starVisibility
            smoothedBgStarVis = targets.backgroundStarVisibility
            smoothedStarTrail = targets.starTrailFactor
        }
        lastRealElapsed = realElapsed

        let aspect = Float(target.width) / Float(max(target.height, 1))
        let snap = SonomaSceneBuilder.makeSnapshot(
            simDate: simDate,
            realElapsed: realElapsed,
            aspect: aspect,
            windTimeOverride: Float(windPhaseTime),
            cloudFogTimeOverride: Float(cloudFogPhaseTime),
            hawkVisibility: smoothedHawkVis,
            starVisibility: smoothedStarVis,
            backgroundStarVisibility: smoothedBgStarVis,
            starTrailFactor: smoothedStarTrail,
            livestockVisibility: smoothedLivestockVis,
            livestockWalkCommute: activeWalkCommute
        )
        return try renderer.encode(snapshot: snap, to: target)
    }
}
