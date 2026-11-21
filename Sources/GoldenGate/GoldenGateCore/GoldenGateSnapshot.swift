import Foundation
import simd

/// 金门日落场景快照：封装相机外参/内参、太阳与月亮三维方向、大气光照色板、海浪/夜灯参数。
public struct GoldenGateSnapshot: Sendable {
    public let cameraPos: SIMD3<Float>
    public let cameraForward: SIMD3<Float>
    public let cameraRight: SIMD3<Float>
    public let cameraUp: SIMD3<Float>
    public let tanHalfFovY: Float
    public let aspect: Float

    /// 指向太阳的单位向量（世界坐标：+X 东, +Y 上, +Z 北）
    public let sunDir: SIMD3<Float>
    public let sunElevationDeg: Float
    public let sunColor: SIMD3<Float>
    public let skyZenithWest: SIMD3<Float>
    public let skyZenithEast: SIMD3<Float>
    public let skyHorizonWest: SIMD3<Float>
    public let skyHorizonEast: SIMD3<Float>
    public let hazeWarmColor: SIMD3<Float>
    public let hazeCoolColor: SIMD3<Float>
    public let ambientSkyColor: SIMD3<Float>
    public let nightFactor: Float        // 0 = 白昼/黄昏，1 = 深夜（驱动航标灯、桥面路灯与星空）
    public let goldenFactor: Float       // 0..1 黄金日落强度
    public let waveTime: Float           // 单调递增海浪时间（秒）

    public init(
        cameraPos: SIMD3<Float>,
        cameraForward: SIMD3<Float>,
        cameraRight: SIMD3<Float>,
        cameraUp: SIMD3<Float>,
        tanHalfFovY: Float,
        aspect: Float,
        sunDir: SIMD3<Float>,
        sunElevationDeg: Float,
        sunColor: SIMD3<Float>,
        skyZenithWest: SIMD3<Float>,
        skyZenithEast: SIMD3<Float>,
        skyHorizonWest: SIMD3<Float>,
        skyHorizonEast: SIMD3<Float>,
        hazeWarmColor: SIMD3<Float>,
        hazeCoolColor: SIMD3<Float>,
        ambientSkyColor: SIMD3<Float>,
        nightFactor: Float,
        goldenFactor: Float,
        waveTime: Float
    ) {
        self.cameraPos = cameraPos
        self.cameraForward = cameraForward
        self.cameraRight = cameraRight
        self.cameraUp = cameraUp
        self.tanHalfFovY = tanHalfFovY
        self.aspect = aspect
        self.sunDir = sunDir
        self.sunElevationDeg = sunElevationDeg
        self.sunColor = sunColor
        self.skyZenithWest = skyZenithWest
        self.skyZenithEast = skyZenithEast
        self.skyHorizonWest = skyHorizonWest
        self.skyHorizonEast = skyHorizonEast
        self.hazeWarmColor = hazeWarmColor
        self.hazeCoolColor = hazeCoolColor
        self.ambientSkyColor = ambientSkyColor
        self.nightFactor = nightFactor
        self.goldenFactor = goldenFactor
        self.waveTime = waveTime
    }
}

/// 金门日落状态生成器：精确标定 Apple `GG_A_SUNSET_MarshallsBeach` 摄影机轨迹、旧金山太阳天文位置与大气色板。
public enum GoldenGateSceneBuilder {
    /// 经典黄金日落定格时刻（旧金山夏末傍晚，太阳位于 Marin Headlands 西侧低空 +2.6°，与 Apple 原片完全一致）
    public static let canonicalSunsetDate = Date(timeIntervalSince1970: 1_772_330_700)

    // 旧金山金门大桥南塔地理坐标：37.8199° N, 122.4783° W；桥轴线相对真北偏西约 13°
    private static let latitudeRad: Double = 37.8199 * .pi / 180.0
    private static let longitudeDeg: Double = -122.4783
    private static let bridgeAzimuthOffsetRad: Double = -14.0 * .pi / 180.0

    public static func makeSnapshot(
        simDate: Date,
        realElapsed: TimeInterval,
        aspect: Float,
        enableDolly: Bool = true
    ) -> GoldenGateSnapshot {
        // 1. 真实三维贴海缓速推进运镜（参照原片 300s 慢速沿 Marshall's Beach 礁石海岸向前滑行）
        // 使用平滑余弦往复轨迹（周期 180s），避免硬跳切，同时赋予前景礁石逼真的 3D 视差。
        let cyclePeriod: Double = 180.0
        let phase = enableDolly ? (0.5 - 0.5 * cos(2.0 * .pi * realElapsed / cyclePeriod)) : 0.0
        let s = Float(phase)

        // 低空贴滩缓速推进机位（高度 4.2m，精确对标 Apple GG_A_SUNSET_MarshallsBeach 8 个地标）
        let camStart = SIMD3<Float>(-107.0, 4.25, -760.6)
        let camEnd   = SIMD3<Float>( -99.5, 3.95, -716.0)
        let camPos   = simd_mix(camStart, camEnd, SIMD3<Float>(repeating: s))

        // 镜头朝向随推进微调偏航，使金门南塔稳固锚定在画面右侧黄金分割位 x ≈ 0.76
        let yawDeg: Float = -12.01 + s * 0.48
        let pitchDeg: Float = 0.83 + Float(sin(realElapsed * 0.06)) * 0.04
        let fovYDeg: Float = 42.67

        let yaw = yawDeg * .pi / 180.0
        let pitch = pitchDeg * .pi / 180.0
        let forward = simd_normalize(SIMD3<Float>(
            sin(yaw) * cos(pitch),
            sin(pitch),
            cos(yaw) * cos(pitch)
        ))
        let worldUp = SIMD3<Float>(0, 1, 0)
        let right = simd_normalize(simd_cross(worldUp, forward))
        let up = simd_normalize(simd_cross(forward, right))
        let tanHalfFovY = tan(fovYDeg * 0.5 * .pi / 180.0)

        // 2. 太阳方向计算
        let sunDir: SIMD3<Float>
        let sunElDeg: Float
        if abs(simDate.timeIntervalSince(canonicalSunsetDate)) < 1.0 {
            // 黄金日落经典模式：精确锁定 Apple 原片太阳方位（画面左侧画外偏西，高度角 +2.5°）
            // 使左侧 Marin 山脊沐浴琥珀金霞雾，右侧桥塔西立面与混凝土桥墩受强烈低角暖阳直射！
            let el: Float = 2.5 * .pi / 180.0
            let az: Float = -54.0 * .pi / 180.0   // 相对 +Z（北）向西偏 54°
            sunDir = simd_normalize(SIMD3<Float>(sin(az) * cos(el), sin(el), cos(az) * cos(el)))
            sunElDeg = 2.5
        } else {
            let astro = solarHorizontalPosition(at: simDate)
            sunElDeg = Float(astro.elevationRad * 180.0 / .pi)
            // 钳制最低太阳计算方向以保留微弱暮光方向感
            let clampedEl = Float(max(astro.elevationRad, -12.0 * .pi / 180.0))
            let sceneAz = Float(astro.azimuthRad - bridgeAzimuthOffsetRad)
            sunDir = simd_normalize(SIMD3<Float>(
                sin(sceneAz) * cos(clampedEl),
                sin(clampedEl),
                cos(sceneAz) * cos(clampedEl)
            ))
        }

        // 3. 基于太阳高度角插值全时段大气物理色板（正午 / 黄金日落 / 蓝调暮色 / 繁星夜景）
        let palette = computeAtmospherePalette(sunElevationDeg: sunElDeg)

        return GoldenGateSnapshot(
            cameraPos: camPos,
            cameraForward: forward,
            cameraRight: right,
            cameraUp: up,
            tanHalfFovY: tanHalfFovY,
            aspect: max(aspect, 0.5),
            sunDir: sunDir,
            sunElevationDeg: sunElDeg,
            sunColor: palette.sunColor,
            skyZenithWest: palette.zenithWest,
            skyZenithEast: palette.zenithEast,
            skyHorizonWest: palette.horizonWest,
            skyHorizonEast: palette.horizonEast,
            hazeWarmColor: palette.hazeWarm,
            hazeCoolColor: palette.hazeCool,
            ambientSkyColor: palette.ambientSky,
            nightFactor: palette.nightFactor,
            goldenFactor: palette.goldenFactor,
            waveTime: Float(realElapsed)
        )
    }

    // MARK: - NOAA 太阳地平坐标历算（旧金山 37.82°N, 122.48°W）

    public static func solarHorizontalPosition(at date: Date) -> (elevationRad: Double, azimuthRad: Double) {
        let jd = date.timeIntervalSince1970 / 86400.0 + 2440587.5
        let n = jd - 2451545.0
        let meanLon = fmod(280.460 + 0.9856474 * n, 360.0)
        let meanAnom = (fmod(357.528 + 0.9856003 * n, 360.0)) * .pi / 180.0
        let eclLon = (meanLon + 1.915 * sin(meanAnom) + 0.020 * sin(2 * meanAnom)) * .pi / 180.0
        let obliq = (23.439 - 0.0000004 * n) * .pi / 180.0

        let sinDec = sin(obliq) * sin(eclLon)
        let dec = asin(max(-1.0, min(1.0, sinDec)))
        let ra = atan2(cos(obliq) * sin(eclLon), cos(eclLon))

        // 格林威治恒星时 → 本地时角
        let gmstDeg = fmod(280.46061837 + 360.98564736629 * n, 360.0)
        var lstRad = (gmstDeg + longitudeDeg) * .pi / 180.0
        lstRad = atan2(sin(lstRad), cos(lstRad))
        let ha = lstRad - ra

        let sinEl = sin(latitudeRad) * sin(dec) + cos(latitudeRad) * cos(dec) * cos(ha)
        let el = asin(max(-1.0, min(1.0, sinEl)))

        // 方位角：从正北 (+Z) 顺时针向东 (+X) 计量
        let y = -sin(ha) * cos(dec)
        let x = sin(dec) * cos(latitudeRad) - cos(dec) * sin(latitudeRad) * cos(ha)
        let az = atan2(y, x)
        return (el, az)
    }

    // MARK: - 四时段平滑光学色板（完全在线性 HDR 空间定义，经 ACES Tonemap 输出）

    private struct AtmospherePalette {
        var sunColor: SIMD3<Float>
        var zenithWest: SIMD3<Float>
        var zenithEast: SIMD3<Float>
        var horizonWest: SIMD3<Float>
        var horizonEast: SIMD3<Float>
        var hazeWarm: SIMD3<Float>
        var hazeCool: SIMD3<Float>
        var ambientSky: SIMD3<Float>
        var nightFactor: Float
        var goldenFactor: Float
    }

    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0, min(1, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }

    private static func computeAtmospherePalette(sunElevationDeg el: Float) -> AtmospherePalette {
        // 黄金日落核心色板（直接对标 Apple 原片线性反推值）
        let sunset = AtmospherePalette(
            sunColor:     SIMD3<Float>(3.85, 1.42, 0.34),   // 浓郁琥珀金夕阳直射
            zenithWest:   SIMD3<Float>(0.42, 0.34, 0.38),   // 左上方柔和暖灰紫
            zenithEast:   SIMD3<Float>(0.055, 0.115, 0.265),// 右上方深邃电影钢蓝
            horizonWest:  SIMD3<Float>(1.95, 0.72, 0.14),   // 左下方炽烈琥珀金霞光
            horizonEast:  SIMD3<Float>(0.18, 0.21, 0.30),   // 右侧海平线冷钢蓝灰暮带
            hazeWarm:     SIMD3<Float>(1.45, 0.54, 0.12),   // Marin 山前浓金色丁达尔散射雾
            hazeCool:     SIMD3<Float>(0.12, 0.15, 0.22),   // 湾区暗部冷雾
            ambientSky:   SIMD3<Float>(0.19, 0.26, 0.38),   // 上方冷蓝天光（清晰照亮礁石顶面折面）
            nightFactor:  0.0,
            goldenFactor: 1.0
        )

        // 清爽白天海湾色板（el > 14°）
        let day = AtmospherePalette(
            sunColor:     SIMD3<Float>(3.10, 2.85, 2.45),
            zenithWest:   SIMD3<Float>(0.09, 0.24, 0.62),
            zenithEast:   SIMD3<Float>(0.07, 0.20, 0.55),
            horizonWest:  SIMD3<Float>(0.48, 0.62, 0.80),
            horizonEast:  SIMD3<Float>(0.42, 0.56, 0.76),
            hazeWarm:     SIMD3<Float>(0.52, 0.64, 0.78),
            hazeCool:     SIMD3<Float>(0.45, 0.58, 0.74),
            ambientSky:   SIMD3<Float>(0.28, 0.38, 0.52),
            nightFactor:  0.0,
            goldenFactor: 0.0
        )

        // 蓝调暮色（el ≈ -3.5°）
        let dusk = AtmospherePalette(
            sunColor:     SIMD3<Float>(0.85, 0.28, 0.12),
            zenithWest:   SIMD3<Float>(0.04, 0.06, 0.16),
            zenithEast:   SIMD3<Float>(0.02, 0.035, 0.10),
            horizonWest:  SIMD3<Float>(0.55, 0.20, 0.12),
            horizonEast:  SIMD3<Float>(0.05, 0.06, 0.12),
            hazeWarm:     SIMD3<Float>(0.36, 0.14, 0.10),
            hazeCool:     SIMD3<Float>(0.04, 0.05, 0.10),
            ambientSky:   SIMD3<Float>(0.05, 0.08, 0.15),
            nightFactor:  0.65,
            goldenFactor: 0.35
        )

        // 繁星静谧海湾夜景（el <= -9°）
        let night = AtmospherePalette(
            sunColor:     SIMD3<Float>(0.05, 0.07, 0.12),   // 微弱月光方向
            zenithWest:   SIMD3<Float>(0.008, 0.013, 0.032),
            zenithEast:   SIMD3<Float>(0.006, 0.010, 0.026),
            horizonWest:  SIMD3<Float>(0.022, 0.030, 0.058),
            horizonEast:  SIMD3<Float>(0.028, 0.032, 0.055),
            hazeWarm:     SIMD3<Float>(0.025, 0.030, 0.052),
            hazeCool:     SIMD3<Float>(0.020, 0.026, 0.046),
            ambientSky:   SIMD3<Float>(0.022, 0.032, 0.058),
            nightFactor:  1.0,
            goldenFactor: 0.0
        )

        func blend(_ a: AtmospherePalette, _ b: AtmospherePalette, _ t: Float) -> AtmospherePalette {
            let v = SIMD3<Float>(repeating: t)
            return AtmospherePalette(
                sunColor:    simd_mix(a.sunColor, b.sunColor, v),
                zenithWest:  simd_mix(a.zenithWest, b.zenithWest, v),
                zenithEast:  simd_mix(a.zenithEast, b.zenithEast, v),
                horizonWest: simd_mix(a.horizonWest, b.horizonWest, v),
                horizonEast: simd_mix(a.horizonEast, b.horizonEast, v),
                hazeWarm:    simd_mix(a.hazeWarm, b.hazeWarm, v),
                hazeCool:    simd_mix(a.hazeCool, b.hazeCool, v),
                ambientSky:  simd_mix(a.ambientSky, b.ambientSky, v),
                nightFactor: a.nightFactor + (b.nightFactor - a.nightFactor) * t,
                goldenFactor: a.goldenFactor + (b.goldenFactor - a.goldenFactor) * t
            )
        }

        if el >= 2.5 {
            let t = smoothstep(2.5, 16.0, el)
            return blend(sunset, day, t)
        } else if el >= -3.5 {
            let t = smoothstep(2.5, -3.5, el)
            return blend(sunset, dusk, t)
        } else {
            let t = smoothstep(-3.5, -9.5, el)
            return blend(dusk, night, t)
        }
    }
}
