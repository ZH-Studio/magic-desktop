import Foundation
import simd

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
    public let waveTime: Float           // 单调流逝动画秒数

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
        self.tideHeight = tideHeight
        self.tideEnergy = tideEnergy
        self.waveTime = waveTime
    }
}

public enum GoldenGateSceneBuilder {
    /// 经典原片定格时间戳（哨兵时刻：精确锁定 Apple `Golden Gate Sunset` 的夕阳方位与中低潮露滩水位）
    public static let canonicalSunsetDate = Date(timeIntervalSince1970: 1_772_330_700)

    // 金门海峡纬度 37.8199°N；桥轴线相对真北偏西约 14°
    private static let latitudeRad: Double = 37.8199 * .pi / 180.0
    private static let bridgeAzimuthOffsetRad: Double = -14.0 * .pi / 180.0

    public static func makeSnapshot(
        simDate: Date,
        realElapsed: TimeInterval,
        aspect: Float,
        timeZone: TimeZone = .current,
        enableDolly: Bool = true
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

        // 3. 真实时间三维太阳/月光轨迹
        let sunDir: SIMD3<Float>
        let sunElDeg: Float
        if isCanonicalSunset {
            let el: Float = 2.4 * .pi / 180.0
            let az: Float = -54.0 * .pi / 180.0
            sunDir = simd_normalize(SIMD3<Float>(sin(az) * cos(el), sin(el), cos(az) * cos(el)))
            sunElDeg = 2.4
        } else {
            let astro = localSolarPosition(at: simDate, timeZone: timeZone)
            sunElDeg = Float(astro.elevationRad * 180.0 / .pi)
            if sunElDeg >= -7.5 {
                let clampedEl = Float(max(astro.elevationRad, -3.5 * .pi / 180.0))
                let sceneAz = Float(astro.azimuthRad - bridgeAzimuthOffsetRad)
                sunDir = simd_normalize(SIMD3<Float>(
                    sin(sceneAz) * cos(clampedEl),
                    sin(clampedEl),
                    cos(sceneAz) * cos(clampedEl)
                ))
            } else {
                // 深夜（太阳 < -7.5°）：切换为海上清冷月光方向（随朔望月相位缓慢移位，照亮海面银波与礁石轮廓）
                let moonPhase = fmod(simDate.timeIntervalSince1970 / (29.53059 * 86400.0), 1.0)
                let moonAz = Float(-0.75 + 0.55 * sin(moonPhase * 2.0 * .pi))
                let moonEl: Float = 19.0 * .pi / 180.0
                sunDir = simd_normalize(SIMD3<Float>(sin(moonAz) * cos(moonEl), sin(moonEl), cos(moonAz) * cos(moonEl)))
            }
        }

        // 4. 基于太阳三维方位（区分东升晨曦 vs 正午蔚蓝 vs 西落琥珀 vs 深夜桥灯）计算全物理大气色板
        let palette = computeAtmospherePalette(sunElevationDeg: sunElDeg, sunDir: sunDir)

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
            waveTime: Float(realElapsed)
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

    // MARK: - 本地太阳时地平坐标历算（使任何时区用户的早/中/傍晚/夜晚均与桌面日照直觉一致）

    public static func localSolarPosition(
        at date: Date,
        timeZone: TimeZone = .current
    ) -> (elevationRad: Double, azimuthRad: Double) {
        let jd = date.timeIntervalSince1970 / 86400.0 + 2440587.5
        let n = jd - 2451545.0

        // 太阳赤纬与均时差（Equation of Time）
        let meanLonDeg = fmod(280.460 + 0.9856474 * n, 360.0)
        let meanAnomRad = (fmod(357.528 + 0.9856003 * n, 360.0)) * .pi / 180.0
        let eclLonRad = (meanLonDeg + 1.915 * sin(meanAnomRad) + 0.020 * sin(2.0 * meanAnomRad)) * .pi / 180.0
        let obliqRad = (23.439 - 0.0000004 * n) * .pi / 180.0
        let dec = asin(max(-1.0, min(1.0, sin(obliqRad) * sin(eclLonRad))))

        // 本地钟表小时（0..24）+ 均时差微调 → 真太阳时角 HA
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.hour, .minute, .second], from: date)
        let localHours = Double(comps.hour ?? 12)
                       + Double(comps.minute ?? 0) / 60.0
                       + Double(comps.second ?? 0) / 3600.0

        let bRad = 2.0 * .pi * (n - 81.0) / 365.0
        let eotMinutes = 9.87 * sin(2.0 * bRad) - 7.53 * cos(bRad) - 1.5 * sin(bRad)
        let solarTimeHours = localHours + eotMinutes / 60.0 - 0.22 // 海岸微西偏使 18:00 恰逢最美日落
        let ha = (solarTimeHours - 12.0) * (15.0 * .pi / 180.0)

        let sinEl = sin(latitudeRad) * sin(dec) + cos(latitudeRad) * cos(dec) * cos(ha)
        let el = asin(max(-1.0, min(1.0, sinEl)))

        let y = -sin(ha) * cos(dec)
        let x = sin(dec) * cos(latitudeRad) - cos(dec) * sin(latitudeRad) * cos(ha)
        let az = atan2(y, x)
        return (el, az)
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

    private static func computeAtmospherePalette(sunElevationDeg el: Float, sunDir: SIMD3<Float>) -> AtmospherePalette {
        // 判断晨昏时太阳在西侧（日落，sunDir.x < 0）还是东侧（日出，sunDir.x > 0）：自动镜像东西天际霞光！
        let isSunrise = sunDir.x > 0.05

        let goldenHorizBright = isSunrise ? SIMD3<Float>(1.75, 0.68, 0.26) : SIMD3<Float>(1.95, 0.72, 0.14)
        let goldenHorizOpp    = SIMD3<Float>(0.18, 0.21, 0.30)
        let goldenZenBright   = isSunrise ? SIMD3<Float>(0.44, 0.35, 0.42) : SIMD3<Float>(0.42, 0.34, 0.38)
        let goldenZenOpp      = SIMD3<Float>(0.055, 0.115, 0.265)

        let golden = AtmospherePalette(
            sunColor:     isSunrise ? SIMD3<Float>(3.40, 1.52, 0.55) : SIMD3<Float>(3.85, 1.42, 0.34),
            zenithWest:   isSunrise ? goldenZenOpp    : goldenZenBright,
            zenithEast:   isSunrise ? goldenZenBright : goldenZenOpp,
            horizonWest:  isSunrise ? goldenHorizOpp    : goldenHorizBright,
            horizonEast:  isSunrise ? goldenHorizBright : goldenHorizOpp,
            hazeWarm:     isSunrise ? SIMD3<Float>(1.28, 0.58, 0.24) : SIMD3<Float>(1.45, 0.54, 0.12),
            hazeCool:     SIMD3<Float>(0.12, 0.15, 0.22),
            ambientSky:   SIMD3<Float>(0.20, 0.27, 0.39),
            nightFactor:  0.0,
            goldenFactor: 1.0
        )

        let day = AtmospherePalette(
            sunColor:     SIMD3<Float>(3.25, 3.00, 2.65),
            zenithWest:   SIMD3<Float>(0.065, 0.21, 0.58),
            zenithEast:   SIMD3<Float>(0.055, 0.18, 0.52),
            horizonWest:  SIMD3<Float>(0.44, 0.60, 0.80),
            horizonEast:  SIMD3<Float>(0.40, 0.56, 0.76),
            hazeWarm:     SIMD3<Float>(0.50, 0.64, 0.80),
            hazeCool:     SIMD3<Float>(0.42, 0.56, 0.74),
            ambientSky:   SIMD3<Float>(0.30, 0.42, 0.58),
            nightFactor:  0.0,
            goldenFactor: 0.0
        )

        let dusk = AtmospherePalette(
            sunColor:     SIMD3<Float>(0.85, 0.28, 0.14),
            zenithWest:   isSunrise ? SIMD3<Float>(0.02, 0.04, 0.11) : SIMD3<Float>(0.05, 0.07, 0.18),
            zenithEast:   isSunrise ? SIMD3<Float>(0.05, 0.07, 0.18) : SIMD3<Float>(0.02, 0.04, 0.11),
            horizonWest:  isSunrise ? SIMD3<Float>(0.06, 0.08, 0.15) : SIMD3<Float>(0.58, 0.22, 0.14),
            horizonEast:  isSunrise ? SIMD3<Float>(0.58, 0.22, 0.14) : SIMD3<Float>(0.06, 0.08, 0.15),
            hazeWarm:     SIMD3<Float>(0.36, 0.15, 0.11),
            hazeCool:     SIMD3<Float>(0.04, 0.06, 0.12),
            ambientSky:   SIMD3<Float>(0.06, 0.09, 0.17),
            nightFactor:  0.65,
            goldenFactor: 0.35
        )

        // 夜晚：保留清透海上月光与微弱旧金山城市天际漫射，让礁石、海浪银波与大桥夜景灯光层次分明！
        let night = AtmospherePalette(
            sunColor:     SIMD3<Float>(0.22, 0.28, 0.42),   // 清冷海上月光直射
            zenithWest:   SIMD3<Float>(0.008, 0.014, 0.036),
            zenithEast:   SIMD3<Float>(0.012, 0.018, 0.042),
            horizonWest:  SIMD3<Float>(0.024, 0.036, 0.068),
            horizonEast:  SIMD3<Float>(0.042, 0.040, 0.062),// 东侧旧金山城区微暖夜空辉光
            hazeWarm:     SIMD3<Float>(0.038, 0.042, 0.065),
            hazeCool:     SIMD3<Float>(0.022, 0.030, 0.052),
            ambientSky:   SIMD3<Float>(0.038, 0.052, 0.088),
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
            return blend(golden, day, smoothstep(2.5, 18.0, el))
        } else if el >= -3.5 {
            return blend(golden, dusk, smoothstep(2.5, -3.5, el))
        } else {
            return blend(dusk, night, smoothstep(-3.5, -9.0, el))
        }
    }
}
