import Foundation
import simd
import WallpaperKit

/// 金门场景全物理状态快照：由当前时间精确驱动三维日照轨迹、大气散射色温、月光夜灯以及 NOAA 混合半日潮潮位。
public struct GoldenGateSnapshot: Sendable {
    public let cameraPos: SIMD3<Float>
    public let cameraForward: SIMD3<Float>
    public let cameraRight: SIMD3<Float>
    public let cameraUp: SIMD3<Float>
    public let tanHalfFovY: Float
    public let aspect: Float

    /// 指向太阳（夜晚为月亮主光方向）的单位向量（+X 东/湾区, +Y 上, +Z 北/Marin, -X 西/太平洋）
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

    public let nightFactor: Float        // 0 = 白昼/日落，1 = 深夜（驱动桥塔洗墙灯、路灯、航标灯与星空）
    public let goldenFactor: Float       // 0..1 晨昏黄金散射强度
    public let tideHeight: Float         // 真实天文潮高（米，相对平均海平面 MSL：约 -0.85m 退潮 .. +0.95m 涨潮）
    public let tideEnergy: Float         // 涨落潮波浪能量调制（0.82 退潮平缓 .. 1.25 大潮澎湃）
    public let waveTime: Float           // 海浪/水花连续积分相位秒数
    public let maritimeTime: Float       // 远洋船只与平流海雾连续积分相位秒数
    public let birdVisibility: Float     // 0..1 海鸥可见度（夜晚归巢为 0；快进延时摄影下亦退场避免乱闪）
    public let shipVisibility: Float     // 0..1 船只与航迹波可见度（1s=1d 超快进下退场）
    public let trafficTrailFactor: Float // 0..1 桥面双向车流延时摄影长曝光红白光带拉伸系数

    // J2000 实时天球赤道基向量与真实月球/深空星系天文状态
    public let eqAxisX: SIMD3<Float>     // RA=0h, Dec=0° 春分点在当前场景世界系中的三维单位向量
    public let eqAxisY: SIMD3<Float>     // RA=6h, Dec=0° 在当前场景世界系中的三维单位向量
    public let eqAxisZ: SIMD3<Float>     // Dec=+90° 北天极（北极星轴心）在当前场景世界系中的三维单位向量
    public let moonDir: SIMD3<Float>     // 月球在当前场景世界系中的真实三维单位方向（y > 0 即位于地平线以上）
    public let moonIllumination: Float   // 真实朔望月相照明比（0 = 新月朔，0.5 = 上/下弦月，1 = 满月望）
    public let trueSunDir: SIMD3<Float>  // 与 moonDir 同标架（西南观星标架）的真实太阳三维世界方向（驱动月球 3D 球面明暗界线）
    public let sceneTrueSunDir: SIMD3<Float> // 白昼地理取景标架下的未截断真实太阳三维世界方向（驱动白昼太阳圆盘）
    public let nightSkyClarity: Float    // 夜空银河与星系清晰度（无月晴夜 = 1.0，满月当空受月光散射压制为 0.64）
    public let starVisibility: Float           // 0..1 主星表星座可见度
    public let backgroundStarVisibility: Float // 0..1 暗背景散星/微星沙可见度（仅 1x=1.0，快进淡出免下雪感）
    public let starTrailFactor: Float          // 0..1 恒星沿周日旋转切向微拖尾（1s=1h=0.45）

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
        tideHeight: Float,
        tideEnergy: Float,
        waveTime: Float,
        maritimeTime: Float? = nil,
        birdVisibility: Float = 1.0,
        shipVisibility: Float = 1.0,
        trafficTrailFactor: Float = 0.0,
        eqAxisX: SIMD3<Float> = SIMD3<Float>(1, 0, 0),
        eqAxisY: SIMD3<Float> = SIMD3<Float>(0, 1, 0),
        eqAxisZ: SIMD3<Float> = SIMD3<Float>(0, 0, 1),
        moonDir: SIMD3<Float> = SIMD3<Float>(-0.4, -0.5, 0.7),
        moonIllumination: Float = 0.5,
        trueSunDir: SIMD3<Float>? = nil,
        sceneTrueSunDir: SIMD3<Float>? = nil,
        nightSkyClarity: Float = 1.0,
        starVisibility: Float = 1.0,
        backgroundStarVisibility: Float = 1.0,
        starTrailFactor: Float = 0.0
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
        self.tideHeight = tideHeight
        self.tideEnergy = tideEnergy
        self.waveTime = waveTime
        self.maritimeTime = maritimeTime ?? waveTime
        self.birdVisibility = birdVisibility
        self.shipVisibility = shipVisibility
        self.trafficTrailFactor = trafficTrailFactor
        self.eqAxisX = eqAxisX
        self.eqAxisY = eqAxisY
        self.eqAxisZ = eqAxisZ
        self.moonDir = moonDir
        self.moonIllumination = moonIllumination
        self.trueSunDir = trueSunDir ?? sunDir
        self.sceneTrueSunDir = sceneTrueSunDir ?? (nightFactor > 0.5 ? SIMD3<Float>(0, -1, 0) : sunDir)
        self.nightSkyClarity = nightSkyClarity
        self.starVisibility = starVisibility
        self.backgroundStarVisibility = backgroundStarVisibility
        self.starTrailFactor = starTrailFactor
    }
}

public enum GoldenGateSceneBuilder {
    /// 经典原片定格时间戳（哨兵时刻：精确锁定 Apple `Golden Gate Sunset` 的夕阳方位与中低潮露滩水位）
    public static let canonicalSunsetDate = Date(timeIntervalSince1970: 1_772_330_700)

    // 金门海峡桥轴线相对真北偏西约 14°（委托 WallpaperKit.SkySiteConfig.goldenGate 统一标定）
    private static let bridgeAzimuthOffsetRad: Double = SkySiteConfig.goldenGate.sceneAzimuthOffsetDeg * .pi / 180.0

    public static func makeSnapshot(
        simDate: Date,
        realElapsed: TimeInterval,
        aspect: Float,
        timeZone: TimeZone = .current,
        enableDolly: Bool = true,
        waveTimeOverride: Float? = nil,
        maritimeTimeOverride: Float? = nil,
        birdVisibility: Float = 1.0,
        shipVisibility: Float = 1.0,
        trafficTrailFactor: Float = 0.0,
        starVisibility: Float = 1.0,
        backgroundStarVisibility: Float = 1.0,
        starTrailFactor: Float = 0.0
    ) -> GoldenGateSnapshot {
        let isCanonicalSunset = abs(simDate.timeIntervalSince(canonicalSunsetDate)) < 1.0

        // 1. NOAA 四主分潮（M2/K1/O1/S2）计算当前时刻真实潮位（米）与潮汐动能
        let tide: (height: Float, energy: Float)
        if isCanonicalSunset {
            // 原片拍摄于中退潮（潮位 -0.18m，湿沙滩与鹅卵石带恰到好处裸露）
            tide = (-0.18, 1.0)
        } else {
            tide = astronomicalTide(at: simDate)
        }

        // 2. 3D 海岸缓速推进运镜（相机高度随高潮微抬 0.25m 防止巨浪漫镜）
        let cyclePeriod: Double = 180.0
        let phase = enableDolly ? (0.5 - 0.5 * cos(2.0 * .pi * realElapsed / cyclePeriod)) : 0.0
        let s = Float(phase)

        let tideCamLift = max(0, tide.height) * 0.28
        let camStart = SIMD3<Float>(-107.0, 4.25 + tideCamLift, -760.6)
        let camEnd   = SIMD3<Float>( -99.5, 3.95 + tideCamLift, -716.0)
        let camPos   = simd_mix(camStart, camEnd, SIMD3<Float>(repeating: s))

        let yawDeg: Float = -12.01 + s * 0.48
        let pitchDeg: Float = 0.83 + Float(sin(realElapsed * 0.06)) * 0.04
        let fovYDeg: Float = 42.67

        let yaw = yawDeg * .pi / 180.0
        let pitch = pitchDeg * .pi / 180.0
        let forward = simd_normalize(SIMD3<Float>(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)))
        let worldUp = SIMD3<Float>(0, 1, 0)
        let right = simd_normalize(simd_cross(worldUp, forward))
        let up = simd_normalize(simd_cross(forward, right))
        let tanHalfFovY = tan(fovYDeg * 0.5 * .pi / 180.0)

        // 3. 实时 J2000 天球赤道基向量、白昼三维太阳轨迹与西南向观星标架下的 Meeus 月球轨道/月相历算
        let sky = celestialState(at: simDate, timeZone: timeZone)
        let sunDir: SIMD3<Float>
        let sunElDeg: Float
        let trueSunWorld: SIMD3<Float>
        let sceneTrueSunWorld: SIMD3<Float>
        if isCanonicalSunset {
            let el: Float = 2.4 * .pi / 180.0
            let az: Float = -54.0 * .pi / 180.0
            let d = simd_normalize(SIMD3<Float>(sin(az) * cos(el), sin(el), cos(az) * cos(el)))
            sunDir = d
            trueSunWorld = d
            sceneTrueSunWorld = d
            sunElDeg = 2.4
        } else {
            sunElDeg = Float(sky.sunElevationRad * 180.0 / .pi)
            trueSunWorld = sky.moonLitSunDir
            sceneTrueSunWorld = sky.sceneTrueSunDir
            let clampedEl = Float(max(sky.sunElevationRad, -3.5 * .pi / 180.0))
            let sceneAz = Float(sky.sunAzimuthRad - bridgeAzimuthOffsetRad)
            let twilightSunDir = simd_normalize(SIMD3<Float>(
                sin(sceneAz) * cos(clampedEl),
                sin(clampedEl),
                cos(sceneAz) * cos(clampedEl)
            ))
            // 无月晴夜采用高空星光漫射方向，月升/月落时平滑过渡到真实月亮照明方向避免阴影硬切
            let starlightDir = simd_normalize(SIMD3<Float>(-0.25, 0.65, 0.72))
            let moonVisWeight = smoothstep(0.0, 0.08, sky.moonDir.y) * smoothstep(0.01, 0.06, sky.moonIllumination)
            let moonLitDir = simd_normalize(SIMD3<Float>(sky.moonDir.x, max(sky.moonDir.y, 0.06), sky.moonDir.z))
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

        // 4. 基于太阳三维方位与夜间真实月光强度计算全物理大气色板
        var palette = computeAtmospherePalette(sunElevationDeg: sunElDeg, solarDir: sceneTrueSunWorld, isCanonical: isCanonicalSunset)
        let moonAboveWeight = smoothstep(-0.015, 0.16, sky.moonDir.y)
        let activeMoonLight = moonAboveWeight * pow(sky.moonIllumination, 1.15)
        if palette.nightFactor > 0.05 && !isCanonicalSunset {
            // 无月晴夜保持深邃靛蓝夜空与清晰海岸礁石轮廓；月升起后随真实月相与仰角叠加适度清冷银白月辉（高仰角适度收束防宛如白昼）
            let nightBlend = smoothstep(0.25, 0.95, palette.nightFactor)
            let overheadDamp = 1.0 - 0.70 * smoothstep(0.25, 0.85, sky.moonDir.y)
            let moonSunBoost = SIMD3<Float>(0.50, 0.60, 0.84) * activeMoonLight * overheadDamp
            palette.sunColor = simd_mix(palette.sunColor, palette.sunColor * 0.85 + moonSunBoost, SIMD3<Float>(repeating: nightBlend))
            let moonSkyGlow = SIMD3<Float>(0.012, 0.019, 0.036) * activeMoonLight * nightBlend
            palette.zenithWest  += moonSkyGlow * 0.75
            palette.zenithEast  += moonSkyGlow * 0.75
            palette.horizonWest += moonSkyGlow * 1.15
            palette.horizonEast += moonSkyGlow * 1.05
            palette.hazeWarm    += moonSkyGlow * 0.85
            palette.hazeCool    += moonSkyGlow * 0.95
            palette.ambientSky  += moonSkyGlow * 1.45
        }
        let nightSkyClarity: Float = 1.0 - 0.36 * activeMoonLight

        // 5. 西部海鸥昼行性生物钟（Diurnal Ecology）：日落后民用暮光末期（太阳 <= -4.0°）全部归巢栖息，夜间绝无飞鸟！
        let diurnalBirdFactor = isCanonicalSunset ? Float(1.0) : smoothstep(-4.0, 1.2, sunElDeg)
        let effectiveBirdVis  = birdVisibility * diurnalBirdFactor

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
            tideHeight: tide.height,
            tideEnergy: tide.energy,
            waveTime: waveTimeOverride ?? Float(realElapsed),
            maritimeTime: maritimeTimeOverride ?? waveTimeOverride ?? Float(realElapsed),
            birdVisibility: effectiveBirdVis,
            shipVisibility: shipVisibility,
            trafficTrailFactor: trafficTrailFactor,
            eqAxisX: sky.eqAxisX,
            eqAxisY: sky.eqAxisY,
            eqAxisZ: sky.eqAxisZ,
            moonDir: isCanonicalSunset ? SIMD3<Float>(0, -1, 0) : sky.moonDir,
            moonIllumination: isCanonicalSunset ? 0.0 : sky.moonIllumination,
            trueSunDir: trueSunWorld,
            sceneTrueSunDir: sceneTrueSunWorld,
            nightSkyClarity: nightSkyClarity,
            starVisibility: starVisibility,
            backgroundStarVisibility: backgroundStarVisibility,
            starTrailFactor: starTrailFactor
        )
    }

    // MARK: - NOAA 金门验潮站（Station 9414290）四主分潮混合半日潮谐波预测

    /// 根据时间戳计算金门海峡真实天文潮高（米，相对 MSL）与涨落潮波浪动能系数。
    /// 包含 M2（主太阴半日 12.42h）、K1（太阴太阳全日 23.93h）、O1（主太阴全日 25.82h）、S2（主太阳半日 12.00h）。
    public static func astronomicalTide(at date: Date) -> (height: Float, energy: Float) {
        // 以 J2000.0 (2000-01-01 12:00 UTC) 为相位起算历元的小时数
        let hours = (date.timeIntervalSince1970 - 946_728_000.0) / 3600.0

        // 角速度（rad/hour）与旧金山金门站实测调和振幅（m）/ 迟角（rad）
        let wM2 = 2.0 * .pi / 12.4206012, aM2 = 0.542, pM2 = 1.92
        let wK1 = 2.0 * .pi / 23.9344696, aK1 = 0.368, pK1 = 3.84
        let wO1 = 2.0 * .pi / 25.8193417, aO1 = 0.230, pO1 = 3.42
        let wS2 = 2.0 * .pi / 12.0000000, aS2 = 0.145, pS2 = 2.05

        let h = aM2 * cos(wM2 * hours - pM2)
              + aK1 * cos(wK1 * hours - pK1)
              + aO1 * cos(wO1 * hours - pO1)
              + aS2 * cos(wS2 * hours - pS2)

        // 潮流量导数（dh/dt，米/小时）：涨落潮急流期与高潮位时海面涌浪更活跃
        let dhdt = -aM2 * wM2 * sin(wM2 * hours - pM2)
                 -  aK1 * wK1 * sin(wK1 * hours - pK1)
                 -  aO1 * wO1 * sin(wO1 * hours - pO1)
                 -  aS2 * wS2 * sin(wS2 * hours - pS2)

        let clampedH = Float(max(-0.85, min(0.95, h)))
        let energy = Float(max(0.80, min(1.28, 0.96 + 0.18 * h + 0.45 * abs(dhdt))))
        return (clampedH, energy)
    }

    // MARK: - 实时本地天球坐标变换、太阳位置与 Meeus 月球轨道/月相历算（委托 WallpaperKit.SkyEphemeris）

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

    public static func localSolarPosition(
        at date: Date,
        timeZone: TimeZone = .current
    ) -> (elevationRad: Double, azimuthRad: Double) {
        let s = celestialState(at: date, timeZone: timeZone)
        return (s.sunElevationRad, s.sunAzimuthRad)
    }

    /// 委托共享 `SkyEphemeris` 解算金门站 J2000 天球赤道基向量、白昼太阳地平坐标及西南观星标架下的 Meeus 月球方位与月相。
    public static func celestialState(
        at date: Date,
        timeZone: TimeZone = .current
    ) -> CelestialState {
        let sky = SkyEphemeris.compute(at: date, timeZone: timeZone, site: .goldenGate)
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

    // MARK: - 全天候光学大气色板（自动适配日出东暖西冷 / 正午碧海晴空 / 日落西暖东蓝 / 星夜月光）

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

    private static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = max(0, min(1, (x - e0) / (e1 - e0)))
        return t * t * (3 - 2 * t)
    }

    private static func computeAtmospherePalette(sunElevationDeg el: Float, solarDir: SIMD3<Float>, isCanonical: Bool) -> AtmospherePalette {
        // 判断晨昏时太阳在西侧（日落，solarDir.x < 0）还是东侧（日出，solarDir.x > 0）：自动镜像东西天际霞光！
        let isSunrise = solarDir.x > 0.05

        let goldenHorizBright = isSunrise ? SIMD3<Float>(1.88, 0.78, 0.34) : SIMD3<Float>(1.95, 0.72, 0.14)
        let goldenHorizOpp    = isSunrise ? SIMD3<Float>(0.15, 0.22, 0.36) : SIMD3<Float>(0.18, 0.21, 0.30)
        let goldenZenBright   = isSunrise ? SIMD3<Float>(0.42, 0.34, 0.46) : SIMD3<Float>(0.42, 0.34, 0.38)
        let goldenZenOpp      = SIMD3<Float>(0.055, 0.115, 0.265)

        let golden = AtmospherePalette(
            sunColor:     isSunrise ? SIMD3<Float>(3.35, 1.58, 0.68) : SIMD3<Float>(3.85, 1.42, 0.34),
            zenithWest:   isSunrise ? goldenZenOpp    : goldenZenBright,
            zenithEast:   isSunrise ? goldenZenBright : goldenZenOpp,
            horizonWest:  isSunrise ? goldenHorizOpp    : goldenHorizBright,
            horizonEast:  isSunrise ? goldenHorizBright : goldenHorizOpp,
            hazeWarm:     isSunrise ? SIMD3<Float>(1.32, 0.62, 0.30) : SIMD3<Float>(1.45, 0.54, 0.12),
            hazeCool:     SIMD3<Float>(0.12, 0.15, 0.22),
            ambientSky:   SIMD3<Float>(0.20, 0.27, 0.39),
            nightFactor:  0.0,
            goldenFactor: 1.0
        )

        // 清晨专属色板（Crisp Coastal Morning：东侧海湾柔和金粉晨光，西侧太平洋清透蔚蓝，空气洁净通透）
        let morning = AtmospherePalette(
            sunColor:     SIMD3<Float>(2.65, 2.08, 1.52),
            zenithWest:   SIMD3<Float>(0.052, 0.145, 0.38),
            zenithEast:   SIMD3<Float>(0.115, 0.195, 0.36),
            horizonWest:  SIMD3<Float>(0.28, 0.40, 0.56),
            horizonEast:  SIMD3<Float>(0.78, 0.56, 0.38),
            hazeWarm:     SIMD3<Float>(0.68, 0.52, 0.38),
            hazeCool:     SIMD3<Float>(0.26, 0.37, 0.50),
            ambientSky:   SIMD3<Float>(0.21, 0.29, 0.40),
            nightFactor:  0.0,
            goldenFactor: 0.35
        )

        // 晴朗白昼色板（模拟真实相机在高太阳仰角下的自动收缩光圈曝光适配，杜绝顶光把沙滩岩石晒成惨白塑料！）
        let day = AtmospherePalette(
            sunColor:     SIMD3<Float>(2.12, 2.00, 1.84),
            zenithWest:   SIMD3<Float>(0.048, 0.145, 0.38),
            zenithEast:   SIMD3<Float>(0.042, 0.132, 0.35),
            horizonWest:  SIMD3<Float>(0.32, 0.44, 0.58),
            horizonEast:  SIMD3<Float>(0.30, 0.42, 0.55),
            hazeWarm:     SIMD3<Float>(0.36, 0.46, 0.58),
            hazeCool:     SIMD3<Float>(0.30, 0.40, 0.52),
            ambientSky:   SIMD3<Float>(0.19, 0.26, 0.35),
            nightFactor:  0.0,
            goldenFactor: 0.0
        )

        // 午后暖斜阳色板（Afternoon Warmth，el ≈ 12°..30° 西斜阳光，雕塑感最强）
        let afternoon = AtmospherePalette(
            sunColor:     SIMD3<Float>(2.68, 2.12, 1.50),
            zenithWest:   SIMD3<Float>(0.068, 0.165, 0.38),
            zenithEast:   SIMD3<Float>(0.045, 0.125, 0.33),
            horizonWest:  SIMD3<Float>(0.58, 0.48, 0.38),
            horizonEast:  SIMD3<Float>(0.26, 0.35, 0.48),
            hazeWarm:     SIMD3<Float>(0.62, 0.48, 0.34),
            hazeCool:     SIMD3<Float>(0.24, 0.32, 0.44),
            ambientSky:   SIMD3<Float>(0.20, 0.27, 0.36),
            nightFactor:  0.0,
            goldenFactor: 0.32
        )

        let dusk = AtmospherePalette(
            sunColor:     isSunrise ? SIMD3<Float>(0.68, 0.30, 0.22) : SIMD3<Float>(0.85, 0.28, 0.14),
            zenithWest:   isSunrise ? SIMD3<Float>(0.020, 0.042, 0.105) : SIMD3<Float>(0.05, 0.07, 0.18),
            zenithEast:   isSunrise ? SIMD3<Float>(0.055, 0.068, 0.165) : SIMD3<Float>(0.02, 0.04, 0.11),
            horizonWest:  isSunrise ? SIMD3<Float>(0.045, 0.070, 0.140) : SIMD3<Float>(0.58, 0.22, 0.14),
            horizonEast:  isSunrise ? SIMD3<Float>(0.62, 0.26, 0.22)    : SIMD3<Float>(0.06, 0.08, 0.15),
            hazeWarm:     isSunrise ? SIMD3<Float>(0.34, 0.18, 0.16)    : SIMD3<Float>(0.36, 0.15, 0.11),
            hazeCool:     SIMD3<Float>(0.04, 0.06, 0.12),
            ambientSky:   SIMD3<Float>(0.07, 0.095, 0.165),
            nightFactor:  0.52,
            goldenFactor: 0.45
        )

        // 夜晚：深邃静谧靛蓝天顶反差、清晰海岸礁石轮廓与旧金山城区微暖夜空辉光；有月夜进一步叠加银白月辉
        let night = AtmospherePalette(
            sunColor:     SIMD3<Float>(0.055, 0.072, 0.125),
            zenithWest:   SIMD3<Float>(0.004, 0.008, 0.022),
            zenithEast:   SIMD3<Float>(0.006, 0.010, 0.026),
            horizonWest:  SIMD3<Float>(0.014, 0.022, 0.045),
            horizonEast:  SIMD3<Float>(0.026, 0.026, 0.046),
            hazeWarm:     SIMD3<Float>(0.030, 0.034, 0.054),
            hazeCool:     SIMD3<Float>(0.018, 0.026, 0.046),
            ambientSky:   SIMD3<Float>(0.048, 0.064, 0.105),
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

        if isCanonical {
            return golden
        }
        if el >= 28.0 {
            return blend(isSunrise ? morning : afternoon, day, smoothstep(28.0, 48.0, el))
        } else if el >= 3.2 {
            return blend(golden, isSunrise ? morning : afternoon, smoothstep(3.2, 24.0, el))
        } else if el >= -4.5 {
            return blend(golden, dusk, smoothstep(3.2, -4.5, el))
        } else {
            return blend(dusk, night, smoothstep(-4.5, -12.0, el))
        }
    }
}
