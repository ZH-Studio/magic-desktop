import Foundation
import simd
import WallpaperKit

/// 索诺玛天际（Sonoma Horizon）全物理场景状态快照：
/// 由本地真实时间精确驱动三维日照轨迹、四段自动曝光大气色板、高空云隙流光、晨昏山谷平流雾、昼行红尾鵟及 J2000 实时星空月相。
public struct SonomaSnapshot: Sendable {
    public let cameraPos: SIMD3<Float>
    public let cameraForward: SIMD3<Float>
    public let cameraRight: SIMD3<Float>
    public let cameraUp: SIMD3<Float>
    public let tanHalfFovY: Float
    public let aspect: Float

    /// 主光源（白天/晨昏为太阳，有月之夜为真实月亮方向）单位向量（-X 左/太平洋侧，+X 右/内陆深谷，+Y 上，+Z 远景海岸山脉）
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

    public let nightFactor: Float        // 0 = 白昼/斜阳，1 = 深夜
    public let goldenFactor: Float       // 0..1 晨昏琥珀金散射强度
    public let fogDensity: Float         // 0.35..1.35 右侧山谷平流雾浓度（清晨辐射冷却最浓，正午消散，傍晚海风回涌）
    public let cloudDeckCoverage: Float  // 0.19..0.70 高空层积云覆盖率与地面游走云影对比度（入夜自动疏透）
    public let windTime: Float           // 森林树梢、草坡与葡萄藤微风连续积分相位秒数
    public let cloudFogTime: Float       // 高空流云、地面云隙光斑与峡谷平流雾连续积分相位秒数
    public let hawkVisibility: Float     // 0..1 昼行红尾鵟可见度（太阳 <= -4° 归巢为 0；快进延时下平滑退场）
    public let homesteadWarmth: Float    // 0..1 橡树下酒庄木屋与远谷农庄暖黄窗光强度

    // J2000 实时天球赤道正交基与 Meeus 月球三维状态
    public let eqAxisX: SIMD3<Float>
    public let eqAxisY: SIMD3<Float>
    public let eqAxisZ: SIMD3<Float>
    public let moonDir: SIMD3<Float>
    public let moonIllumination: Float
    public let trueSunDir: SIMD3<Float>
    public let nightSkyClarity: Float
    public let sceneTrueSunDir: SIMD3<Float>
    public let starVisibility: Float
    public let backgroundStarVisibility: Float
    public let starTrailFactor: Float
    public let livestockVisibility: Float
    public let livestockWalkCommute: Bool

    public var isMorningSun: Bool { sceneTrueSunDir.x > 0.0 }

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
        fogDensity: Float,
        cloudDeckCoverage: Float,
        windTime: Float,
        cloudFogTime: Float,
        hawkVisibility: Float,
        homesteadWarmth: Float,
        eqAxisX: SIMD3<Float> = SIMD3<Float>(1, 0, 0),
        eqAxisY: SIMD3<Float> = SIMD3<Float>(0, 1, 0),
        eqAxisZ: SIMD3<Float> = SIMD3<Float>(0, 0, 1),
        moonDir: SIMD3<Float> = SIMD3<Float>(-0.3, -0.5, 0.8),
        moonIllumination: Float = 0.5,
        trueSunDir: SIMD3<Float>? = nil,
        nightSkyClarity: Float = 1.0,
        sceneTrueSunDir: SIMD3<Float>? = nil,
        starVisibility: Float = 1.0,
        backgroundStarVisibility: Float = 1.0,
        starTrailFactor: Float = 0.0,
        livestockVisibility: Float = 1.0,
        livestockWalkCommute: Bool = true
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
        self.fogDensity = fogDensity
        self.cloudDeckCoverage = cloudDeckCoverage
        self.windTime = windTime
        self.cloudFogTime = cloudFogTime
        self.hawkVisibility = hawkVisibility
        self.homesteadWarmth = homesteadWarmth
        self.eqAxisX = eqAxisX
        self.eqAxisY = eqAxisY
        self.eqAxisZ = eqAxisZ
        self.moonDir = moonDir
        self.moonIllumination = moonIllumination
        self.trueSunDir = trueSunDir ?? sunDir
        self.nightSkyClarity = nightSkyClarity
        self.sceneTrueSunDir = sceneTrueSunDir ?? (nightFactor > 0.5 ? SIMD3<Float>(0, -1, 0) : sunDir)
        self.starVisibility = starVisibility
        self.backgroundStarVisibility = backgroundStarVisibility
        self.starTrailFactor = starTrailFactor
        self.livestockVisibility = livestockVisibility
        self.livestockWalkCommute = livestockWalkCommute
    }
}

public enum SonomaSceneBuilder {
    /// 经典原片定格哨兵时刻：精确锁定 Apple `Sonoma Horizon` 左上方低角暖金斜阳、游走云隙光与右侧蒸腾谷雾
    public static let canonicalHorizonDate = Date(timeIntervalSince1970: 1_792_368_600)

    // 索诺玛山谷地理坐标（38.2919°N, 122.4580°W）；取景朝北偏西 (-12°)：
    // 清晨朝阳从右侧雾谷升起穿透晨雾，下午至黄昏夕阳自然落在画面左上方完美复刻 Apple 原片，正午平滑过渡至高仰角立体光！
    private static let valleyAzimuthOffsetRad: Double = SkySiteConfig.sonomaHorizon.sceneAzimuthOffsetDeg * .pi / 180.0

    public static func makeSnapshot(
        simDate: Date,
        realElapsed: TimeInterval,
        aspect: Float,
        timeZone: TimeZone = .current,
        enableDolly: Bool = true,
        windTimeOverride: Float? = nil,
        cloudFogTimeOverride: Float? = nil,
        hawkVisibility: Float = 1.0,
        starVisibility: Float = 1.0,
        backgroundStarVisibility: Float = 1.0,
        starTrailFactor: Float = 0.0,
        livestockVisibility: Float = 1.0,
        livestockWalkCommute: Bool = true
    ) -> SonomaSnapshot {
        let isCanonical = abs(simDate.timeIntervalSince(canonicalHorizonDate)) < 1.0

        // 1. 240s 周期高空无人机俯瞰推进（高出主山丘 ~120m、远眺 ~500m，宏阔俯瞰整片红杉林海、三叠葡萄园与峡谷云雾）
        let cyclePeriod: Double = 240.0
        let phase = enableDolly ? (0.5 - 0.5 * cos(2.0 * .pi * realElapsed / cyclePeriod)) : 0.0
        let s = Float(phase)

        let camStart = SIMD3<Float>(-28.0, 205.0, -475.0)
        let camEnd   = SIMD3<Float>(-16.0, 195.0, -420.0)
        let camPos   = simd_mix(camStart, camEnd, SIMD3<Float>(repeating: s))

        let yawDeg: Float = 2.2 - s * 1.0
        let pitchDeg: Float = -10.0 + Float(sin(realElapsed * 0.045)) * 0.04
        let fovYDeg: Float = 39.0

        let yaw = yawDeg * .pi / 180.0
        let pitch = pitchDeg * .pi / 180.0
        let forward = simd_normalize(SIMD3<Float>(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)))
        let worldUp = SIMD3<Float>(0, 1, 0)
        let right = simd_normalize(simd_cross(worldUp, forward))
        let up = simd_normalize(simd_cross(forward, right))
        let tanHalfFovY = tan(fovYDeg * 0.5 * .pi / 180.0)

        // 2. 实时 J2000 天球赤道正交基、真太阳位置与西南向观星标架下的 Meeus 月相历算
        let sky = celestialState(at: simDate, timeZone: timeZone)
        let sunDir: SIMD3<Float>
        let sunElDeg: Float
        let trueSunWorld: SIMD3<Float>
        let sceneTrueSunWorld: SIMD3<Float>

        if isCanonical {
            // 原片黄金斜阳：太阳从左侧低角 (-96°, 仰角 11.5°) 斜掠山脊，将左红杉左缘、主山丘马鞍右峰与第 2 叠丘染成醇厚金琥珀！
            let el: Float = 11.5 * .pi / 180.0
            let az: Float = -96.0 * .pi / 180.0
            let d = simd_normalize(SIMD3<Float>(sin(az) * cos(el), sin(el), cos(az) * cos(el)))
            sunDir = d
            trueSunWorld = d
            sceneTrueSunWorld = d
            sunElDeg = 11.5
        } else {
            sunElDeg = Float(sky.sunElevationRad * 180.0 / .pi)
            trueSunWorld = sky.moonLitSunDir
            sceneTrueSunWorld = sky.sceneTrueSunDir
            let clampedEl = Float(max(sky.sunElevationRad, -2.5 * .pi / 180.0))
            var rawAz = Float(sky.sunAzimuthRad - valleyAzimuthOffsetRad)
            // 归一化到 [-π, π]；正午前后太阳转至镜头后方 (±π) 时，平滑抬升等效入射仰角至 >=62° 高顶光，既避免平顺光死角又彻底消除 ±π 方位翻转跳变！
            while rawAz > .pi { rawAz -= 2.0 * .pi }
            while rawAz < -.pi { rawAz += 2.0 * .pi }
            let maxBackAngle: Float = 112.0 * .pi / 180.0
            let backMix = smoothstep(maxBackAngle, .pi, abs(rawAz))
            let sculptedEl = max(clampedEl, 62.0 * .pi / 180.0)
            let effEl = clampedEl + (sculptedEl - clampedEl) * backMix
            let twilightSunDir = simd_normalize(SIMD3<Float>(
                sin(rawAz) * cos(effEl),
                sin(effEl),
                cos(rawAz) * cos(effEl)
            ))
            let starlightDir = simd_normalize(SIMD3<Float>(-0.30, 0.68, 0.67))
            let moonVisWeight = smoothstep(0.0, 0.08, sky.moonDir.y) * smoothstep(0.01, 0.06, sky.moonIllumination)
            let moonLitDir = simd_normalize(SIMD3<Float>(sky.moonDir.x, max(sky.moonDir.y, 0.08), sky.moonDir.z))
            let rawNight = simd_mix(starlightDir, moonLitDir, SIMD3<Float>(repeating: moonVisWeight))
            let nightLightDir = simd_length_squared(rawNight) > 1e-6 ? simd_normalize(rawNight) : starlightDir
            let nightDirBlend = smoothstep(-5.5, -8.5, sunElDeg)
            if nightDirBlend <= 0.0 {
                sunDir = twilightSunDir
            } else if nightDirBlend >= 1.0 {
                sunDir = nightLightDir
            } else {
                let raw = simd_mix(twilightSunDir, nightLightDir, SIMD3<Float>(repeating: nightDirBlend))
                    + SIMD3<Float>(0, 0.08 * sin(.pi * nightDirBlend), 0)
                sunDir = simd_length_squared(raw) > 1e-6
                    ? simd_normalize(raw)
                    : (nightDirBlend < 0.5 ? twilightSunDir : nightLightDir)
            }
        }

        // 3. 四段相机自动曝光大气色板与夜间月光耦合
        var palette = computeAtmospherePalette(sunElevationDeg: sunElDeg, solarDir: sceneTrueSunWorld, isCanonical: isCanonical)
        let moonAboveWeight = smoothstep(-0.015, 0.16, sky.moonDir.y)
        let activeMoonLight = moonAboveWeight * pow(sky.moonIllumination, 1.15)
        if palette.nightFactor > 0.05 && !isCanonical {
            let nightBlend = smoothstep(0.25, 0.95, palette.nightFactor)
            let overheadDamp = 1.0 - 0.80 * smoothstep(0.20, 0.85, sky.moonDir.y)
            let moonSunBoost = SIMD3<Float>(0.48, 0.58, 0.80) * activeMoonLight * overheadDamp
            palette.sunColor = simd_mix(palette.sunColor, palette.sunColor * 0.85 + moonSunBoost, SIMD3<Float>(repeating: nightBlend))
            let moonSkyGlow = SIMD3<Float>(0.011, 0.018, 0.035) * activeMoonLight * nightBlend
            palette.zenithWest  += moonSkyGlow * 0.75
            palette.zenithEast  += moonSkyGlow * 0.75
            palette.horizonWest += moonSkyGlow * 1.12
            palette.horizonEast += moonSkyGlow * 1.05
            palette.hazeWarm    += moonSkyGlow * 0.85
            palette.hazeCool    += moonSkyGlow * 0.95
            palette.ambientSky  += moonSkyGlow * 1.40
        }
        let nightSkyClarity: Float = 1.0 - 0.36 * activeMoonLight

        // 4. 索诺玛山谷平流雾与辐射雾日周期：清晨(5-9h)最浓，正午(11-15h)消散通透，傍晚太平洋海风翻越海岸山脉回涌；入夜云层疏透
        let fogDensity: Float
        let cloudDeckCoverage: Float
        if isCanonical {
            fogDensity = 1.05
            cloudDeckCoverage = 0.68
        } else {
            fogDensity = computeValleyFogDensity(at: simDate, sunElevationDeg: sunElDeg, timeZone: timeZone)
            // 全天保持丰富的加州海岸层积云与地面游走巨幅云影（白天 ~0.58..0.70，入夜平滑疏透至 0.19 以显露星河月相）
            let dayCloud = 0.58 + 0.12 * palette.goldenFactor
            let nightCloudFactor = Self.smoothstep(0.15, 0.85, palette.nightFactor)
            cloudDeckCoverage = dayCloud * (1.0 - nightCloudFactor) + 0.19 * nightCloudFactor
        }

        // 5. 红尾鵟昼行生物钟、牧群昼夜归圈可见度与农舍夜间暖窗点亮
        let diurnalHawk = isCanonical ? Float(1.0) : smoothstep(-4.0, 2.0, sunElDeg)
        let effectiveHawkVis = hawkVisibility * diurnalHawk
        let homesteadWarmth = isCanonical ? Float(0.18) : smoothstep(2.5, -5.5, sunElDeg)

        let effectiveWalkCommute = isCanonical ? false : livestockWalkCommute
        let effectiveLivestockVis: Float
        if isCanonical {
            effectiveLivestockVis = 1.0
        } else if effectiveWalkCommute {
            effectiveLivestockVis = sunElDeg <= -2.0 ? 0.0 : livestockVisibility
        } else {
            let diurnalLivestock = smoothstep(-2.0, 3.5, sunElDeg)
            effectiveLivestockVis = livestockVisibility * diurnalLivestock
        }

        let wTime = windTimeOverride ?? Float(realElapsed)
        let cfTime = cloudFogTimeOverride ?? wTime

        return SonomaSnapshot(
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
            fogDensity: fogDensity,
            cloudDeckCoverage: cloudDeckCoverage,
            windTime: wTime,
            cloudFogTime: cfTime,
            hawkVisibility: effectiveHawkVis,
            homesteadWarmth: homesteadWarmth,
            eqAxisX: sky.eqAxisX,
            eqAxisY: sky.eqAxisY,
            eqAxisZ: sky.eqAxisZ,
            moonDir: isCanonical ? SIMD3<Float>(0, -1, 0) : sky.moonDir,
            moonIllumination: isCanonical ? 0.0 : sky.moonIllumination,
            trueSunDir: trueSunWorld,
            nightSkyClarity: nightSkyClarity,
            sceneTrueSunDir: sceneTrueSunWorld,
            starVisibility: starVisibility,
            backgroundStarVisibility: backgroundStarVisibility,
            starTrailFactor: starTrailFactor,
            livestockVisibility: effectiveLivestockVis,
            livestockWalkCommute: effectiveWalkCommute
        )
    }

    // MARK: - 索诺玛山谷谷雾日周期模型

    private static func computeValleyFogDensity(at date: Date, sunElevationDeg: Float, timeZone: TimeZone) -> Float {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.hour, .minute], from: date)
        let hour = Float(comps.hour ?? 12) + Float(comps.minute ?? 0) / 60.0

        // 晨间辐射雾峰值约在 07:30，上午至正午右侧深谷仍萦绕清透山林海雾 (~0.68)，傍晚太平洋海风回流加浓
        let morningPeak = exp(-pow((hour - 7.3) / 2.8, 2.0)) * 0.58
        let eveningSurge = exp(-pow((hour - 17.6) / 2.6, 2.0)) * 0.44
        let middayClear = exp(-pow((hour - 13.5) / 2.6, 2.0)) * 0.16
        let nightMist = smoothstep(2.0, -8.0, sunElevationDeg) * 0.18

        let raw = 0.72 + morningPeak + eveningSurge - middayClear + nightMist
        return max(0.54, min(1.32, raw))
    }

    // MARK: - 天球历算（委托 WallpaperKit.SkyEphemeris：真太阳时、自洽本地恒星时 LST、Meeus 月球轨道与月相）

    public struct CelestialState: Sendable {
        public let sunElevationRad: Double
        public let sunAzimuthRad: Double
        public let trueSunDir: SIMD3<Float> // 兼容别名，等价于 moonLitSunDir
        public let sceneTrueSunDir: SIMD3<Float>
        public let moonLitSunDir: SIMD3<Float>
        public let eqAxisX: SIMD3<Float>
        public let eqAxisY: SIMD3<Float>
        public let eqAxisZ: SIMD3<Float>
        public let moonDir: SIMD3<Float>
        public let moonIllumination: Float
    }

    public static func celestialState(at date: Date, timeZone: TimeZone = .current) -> CelestialState {
        let sky = SkyEphemeris.compute(at: date, timeZone: timeZone, site: .sonomaHorizon)
        return CelestialState(
            sunElevationRad: sky.sunElevationRad,
            sunAzimuthRad: sky.sunAzimuthRad,
            trueSunDir: sky.moonLitSunDir,
            sceneTrueSunDir: sky.sceneTrueSunDir,
            moonLitSunDir: sky.moonLitSunDir,
            eqAxisX: sky.eqAxisX,
            eqAxisY: sky.eqAxisY,
            eqAxisZ: sky.eqAxisZ,
            moonDir: sky.moonDir,
            moonIllumination: sky.moonIllumination
        )
    }

    // MARK: - 四段相机自动曝光大气色板（星夜 / 黄金斜阳 / 暖午后 / 正午收缩光圈防过曝）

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

    private static func computeAtmospherePalette(
        sunElevationDeg el: Float,
        solarDir: SIMD3<Float>,
        isCanonical: Bool
    ) -> AtmospherePalette {
        // 1. 静谧星夜基准（深邃天顶反差，兼顾山脊与地形轮廓辨识度）
        let nightSun   = SIMD3<Float>(0.052, 0.070, 0.118)
        let nightZen   = SIMD3<Float>(0.004, 0.008, 0.022)
        let nightHorW  = SIMD3<Float>(0.013, 0.021, 0.044)
        let nightHorE  = SIMD3<Float>(0.010, 0.017, 0.036)
        let nightHazeW = SIMD3<Float>(0.016, 0.024, 0.048)
        let nightHazeC = SIMD3<Float>(0.012, 0.020, 0.040)
        let nightAmb   = SIMD3<Float>(0.050, 0.066, 0.108)

        // 2. 经典索诺玛黄金斜阳（精准对标原片醇厚暖金琥珀色温 + 深邃群青远山 + 温润暗部天光托底）
        let goldSun    = SIMD3<Float>(3.95, 2.32, 0.92)
        let goldZenW   = SIMD3<Float>(0.22, 0.36, 0.62)
        let goldZenE   = SIMD3<Float>(0.10, 0.20, 0.42)
        let goldHorW   = SIMD3<Float>(1.08, 0.86, 0.58)
        let goldHorE   = SIMD3<Float>(0.22, 0.32, 0.52)
        let goldHazeW  = SIMD3<Float>(0.38, 0.42, 0.56)
        let goldHazeC  = SIMD3<Float>(0.07, 0.17, 0.38)
        let goldAmb    = SIMD3<Float>(0.158, 0.195, 0.285)

        // 2B. 破晓鱼肚白与玫瑰朝霞过渡色板（拉慢天亮节奏，营造东方太阳从右方深谷云海缓缓升起的层次感！）
        let isSunrise = solarDir.x > 0.05
        let dawnSun    = isSunrise ? SIMD3<Float>(0.48, 0.24, 0.22) : SIMD3<Float>(0.82, 0.34, 0.18)
        let dawnZenW   = isSunrise ? SIMD3<Float>(0.022, 0.042, 0.105) : SIMD3<Float>(0.058, 0.078, 0.175)
        let dawnZenE   = isSunrise ? SIMD3<Float>(0.046, 0.058, 0.135) : SIMD3<Float>(0.026, 0.046, 0.115)
        let dawnHorW   = isSunrise ? SIMD3<Float>(0.045, 0.072, 0.145) : SIMD3<Float>(0.48, 0.24, 0.16)
        let dawnHorE   = isSunrise ? SIMD3<Float>(0.54, 0.26, 0.24)    : SIMD3<Float>(0.065, 0.095, 0.185)
        let dawnHazeW  = isSunrise ? SIMD3<Float>(0.26, 0.16, 0.18)    : SIMD3<Float>(0.32, 0.18, 0.14)
        let dawnHazeC  = SIMD3<Float>(0.042, 0.072, 0.155)
        let dawnAmb    = SIMD3<Float>(0.078, 0.094, 0.152)

        // 2C. 东方日出玫瑰金朝霞色板（isSunrise 时替代焦糖夕阳，右侧谷雾染暖桃粉金、西侧林带带清晨凉青调）
        let sunriseSun   = SIMD3<Float>(3.45, 1.92, 0.94)
        let sunriseZenW  = SIMD3<Float>(0.10, 0.22, 0.50)
        let sunriseZenE  = SIMD3<Float>(0.22, 0.28, 0.54)
        let sunriseHorW  = SIMD3<Float>(0.22, 0.34, 0.54)
        let sunriseHorE  = SIMD3<Float>(1.18, 0.72, 0.48)
        let sunriseHazeW = SIMD3<Float>(0.52, 0.36, 0.34)
        let sunriseHazeC = SIMD3<Float>(0.09, 0.19, 0.42)
        let sunriseAmb   = SIMD3<Float>(0.145, 0.176, 0.258)

        // 3. 上午/午后清透侧逆光摄影色板（18°..32°：明快通透，阴影自然柔和）
        let warmSun    = SIMD3<Float>(2.75, 2.40, 1.85)
        let warmZenW   = SIMD3<Float>(0.15, 0.36, 0.74)
        let warmZenE   = SIMD3<Float>(0.11, 0.28, 0.62)
        let warmHorW   = SIMD3<Float>(0.64, 0.70, 0.80)
        let warmHorE   = SIMD3<Float>(0.36, 0.50, 0.72)
        let warmHazeW  = SIMD3<Float>(0.36, 0.48, 0.70)
        let warmHazeC  = SIMD3<Float>(0.13, 0.28, 0.56)
        let warmAmb    = SIMD3<Float>(0.135, 0.185, 0.275)

        // 4. 正午风光摄影色板（>32°：自动收缩光圈 <3.6 防过曝，通透清爽）
        let daySun     = SIMD3<Float>(1.88, 1.78, 1.56)
        let dayZen     = SIMD3<Float>(0.12, 0.32, 0.70)
        let dayHorW    = SIMD3<Float>(0.50, 0.62, 0.80)
        let dayHorE    = SIMD3<Float>(0.38, 0.52, 0.74)
        let dayHazeW   = SIMD3<Float>(0.30, 0.44, 0.68)
        let dayHazeC   = SIMD3<Float>(0.14, 0.30, 0.58)
        let dayAmb     = SIMD3<Float>(0.130, 0.180, 0.270)

        if isCanonical {
            return AtmospherePalette(
                sunColor: goldSun,
                zenithWest: goldZenW,
                zenithEast: goldZenE,
                horizonWest: goldHorW,
                horizonEast: goldHorE,
                hazeWarm: goldHazeW,
                hazeCool: goldHazeC,
                ambientSky: goldAmb,
                nightFactor: 0.0,
                goldenFactor: 0.94
            )
        }

        // 五段慢节奏天光演进：
        // - 清晨日出 (isSunrise)：由 -12.5° 至 +21° 缓慢展开 34°+（约 2.5 小时）破晓鱼肚白 -> 玫瑰朝霞 -> 暖金朝阳，彻底告别瞬间天亮；
        // - 傍晚日落 (!isSunrise)：保留黄昏 (-2°..+12°) 充沛漫天晚霞与树林暗部通透度，随后在 -2°..-11° 平滑沉入星夜。
        let tNightToDawn = isSunrise ? smoothstep(-12.5, -3.5, el) : smoothstep(-10.5, -5.0, el)
        let tDawnToGold  = isSunrise ? smoothstep(-3.5, 6.0, el)   : smoothstep(-5.5, 0.8, el)
        let tGoldToWarm  = isSunrise ? smoothstep(8.0, 21.0, el)   : smoothstep(10.0, 22.0, el)
        let tWarmToNoon  = smoothstep(24.0, 46.0, el)

        func mix5(_ n: SIMD3<Float>, _ dw: SIMD3<Float>, _ g: SIMD3<Float>, _ w: SIMD3<Float>, _ d: SIMD3<Float>) -> SIMD3<Float> {
            let s1 = simd_mix(n, dw, SIMD3<Float>(repeating: tNightToDawn))
            let s2 = simd_mix(s1, g, SIMD3<Float>(repeating: tDawnToGold))
            let s3 = simd_mix(s2, w, SIMD3<Float>(repeating: tGoldToWarm))
            return simd_mix(s3, d, SIMD3<Float>(repeating: tWarmToNoon))
        }

        let activeGoldSun  = isSunrise ? sunriseSun  : goldSun
        let activeGoldZenW = isSunrise ? sunriseZenW : goldZenW
        let activeGoldZenE = isSunrise ? sunriseZenE : goldZenE
        let activeGoldHorW = isSunrise ? sunriseHorW : goldHorW
        let activeGoldHorE = isSunrise ? sunriseHorE : goldHorE
        let activeGoldHzW  = isSunrise ? sunriseHazeW : goldHazeW
        let activeGoldHzC  = isSunrise ? sunriseHazeC : goldHazeC
        let activeGoldAmb  = isSunrise ? sunriseAmb  : goldAmb

        // 日落 (!isSunrise) 时仍维持西暖东冷霞光，日出 (isSunrise) 已在 dawn/sunriseHorE 染暖东侧天际
        let horW = mix5(nightHorW, dawnHorW, activeGoldHorW, warmHorW, dayHorW)
        let horE = mix5(nightHorE, dawnHorE, activeGoldHorE, warmHorE, dayHorE)

        let nightFactor = isSunrise ? (1.0 - smoothstep(-11.5, 2.0, el)) : (1.0 - smoothstep(-9.0, 0.5, el))
        let goldenRise = smoothstep(-6.0, 3.5, el) * (1.0 - smoothstep(10.0, 22.0, el))

        return AtmospherePalette(
            sunColor: mix5(nightSun, dawnSun, activeGoldSun, warmSun, daySun),
            zenithWest: mix5(nightZen, dawnZenW, activeGoldZenW, warmZenW, dayZen),
            zenithEast: mix5(nightZen, dawnZenE, activeGoldZenE, warmZenE, dayZen),
            horizonWest: horW,
            horizonEast: horE,
            hazeWarm: mix5(nightHazeW, dawnHazeW, activeGoldHzW, warmHazeW, dayHazeW),
            hazeCool: mix5(nightHazeC, dawnHazeC, activeGoldHzC, warmHazeC, dayHazeC),
            ambientSky: mix5(nightAmb, dawnAmb, activeGoldAmb, warmAmb, dayAmb),
            nightFactor: nightFactor,
            goldenFactor: goldenRise
        )
    }

    @inline(__always)
    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }
}
