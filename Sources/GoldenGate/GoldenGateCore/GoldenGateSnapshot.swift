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
    public let trueSunDir: SIMD3<Float>  // 未截断的真实太阳三维世界方向（驱动月球 3D 球面真实弯月/凸月/满月明暗界线）
    public let nightSkyClarity: Float    // 夜空银河与星系清晰度（无月晴夜 = 1.0，满月当空受月光散射压制为 ~0.42）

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
        nightSkyClarity: Float = 1.0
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
        self.nightSkyClarity = nightSkyClarity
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
        enableDolly: Bool = true,
        waveTimeOverride: Float? = nil,
        maritimeTimeOverride: Float? = nil,
        birdVisibility: Float = 1.0,
        shipVisibility: Float = 1.0,
        trafficTrailFactor: Float = 0.0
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

        // 3. 实时 J2000 天球赤道基向量、三维太阳轨迹与 Meeus 真实月球轨道/月相历算
        let sky = celestialState(at: simDate, timeZone: timeZone)
        let sunDir: SIMD3<Float>
        let sunElDeg: Float
        let trueSunWorld: SIMD3<Float>
        if isCanonicalSunset {
            let el: Float = 2.4 * .pi / 180.0
            let az: Float = -54.0 * .pi / 180.0
            let d = simd_normalize(SIMD3<Float>(sin(az) * cos(el), sin(el), cos(az) * cos(el)))
            sunDir = d
            trueSunWorld = d
            sunElDeg = 2.4
        } else {
            sunElDeg = Float(sky.sunElevationRad * 180.0 / .pi)
            trueSunWorld = sky.trueSunDir
            if sunElDeg >= -6.5 {
                let clampedEl = Float(max(sky.sunElevationRad, -3.5 * .pi / 180.0))
                let sceneAz = Float(sky.sunAzimuthRad - bridgeAzimuthOffsetRad)
                sunDir = simd_normalize(SIMD3<Float>(
                    sin(sceneAz) * cos(clampedEl),
                    sin(clampedEl),
                    cos(sceneAz) * cos(clampedEl)
                ))
            } else if sky.moonDir.y > 0.02 {
                // 深夜且月亮在海平面以上：场景海面银波与礁石轮廓直接由天空中真实位置的月亮照亮！
                let clampedMoonY = max(sky.moonDir.y, 0.06)
                sunDir = simd_normalize(SIMD3<Float>(sky.moonDir.x, clampedMoonY, sky.moonDir.z))
            } else {
                // 无月晴夜（新月或月亮已落海）：采用微弱天顶星光漫射方向，不在海面画假月光柱
                sunDir = simd_normalize(SIMD3<Float>(-0.25, 0.65, 0.72))
            }
        }

        // 4. 基于太阳三维方位与夜间真实月光强度计算全物理大气色板
        var palette = computeAtmospherePalette(sunElevationDeg: sunElDeg, sunDir: sunDir)
        let moonAboveWeight = smoothstep(-0.01, 0.14, sky.moonDir.y)
        let activeMoonLight = moonAboveWeight * pow(sky.moonIllumination, 1.25)
        if palette.nightFactor > 0.05 && !isCanonicalSunset {
            // 夜晚月光直射强度与夜空散射亮度严格随真实月相与月亮仰角变化：满月皎洁银亮，无月夜深邃墨黑、星河最璀璨！
            let nightBlend = smoothstep(0.25, 0.95, palette.nightFactor)
            let moonDirectScale = 0.06 + 1.25 * activeMoonLight
            palette.sunColor = simd_mix(palette.sunColor, palette.sunColor * moonDirectScale, SIMD3<Float>(repeating: nightBlend))
            let moonSkyGlow = SIMD3<Float>(0.014, 0.022, 0.042) * activeMoonLight * nightBlend
            palette.zenithWest  += moonSkyGlow * 0.75
            palette.zenithEast  += moonSkyGlow * 0.75
            palette.horizonWest += moonSkyGlow * 1.15
            palette.horizonEast += moonSkyGlow * 1.05
            palette.ambientSky  += moonSkyGlow * 0.95
        }
        let nightSkyClarity: Float = 1.0 - 0.56 * activeMoonLight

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
            moonDir: sky.moonDir,
            moonIllumination: sky.moonIllumination,
            trueSunDir: trueSunWorld,
            nightSkyClarity: nightSkyClarity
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

    // MARK: - 实时本地天球坐标变换、太阳位置与 Meeus 月球轨道/月相历算

    public struct CelestialState: Sendable {
        public let sunElevationRad: Double
        public let sunAzimuthRad: Double
        public let trueSunDir: SIMD3<Float>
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

    /// 一次性精确解算当前时刻本地恒星时（LST）、J2000 天球正交基向量、太阳地平坐标及 Meeus 月球三维方位与月相。
    public static func celestialState(
        at date: Date,
        timeZone: TimeZone = .current
    ) -> CelestialState {
        let jd = date.timeIntervalSince1970 / 86400.0 + 2440587.5
        let n = jd - 2451545.0
        let tCent = n / 36525.0
        let deg2rad = Double.pi / 180.0

        // 1. 太阳赤经、赤纬与均时差（Equation of Time）
        let meanLonDeg = fmod(280.460 + 0.9856474 * n, 360.0)
        let meanAnomRad = fmod(357.528 + 0.9856003 * n, 360.0) * deg2rad
        let sunEclLonRad = (meanLonDeg + 1.915 * sin(meanAnomRad) + 0.020 * sin(2.0 * meanAnomRad)) * deg2rad
        let obliqRad = (23.43929 - 0.01300 * tCent) * deg2rad

        let sinDec = sin(obliqRad) * sin(sunEclLonRad)
        let dec = asin(max(-1.0, min(1.0, sinDec)))
        let sunRA = atan2(cos(obliqRad) * sin(sunEclLonRad), cos(sunEclLonRad))

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.hour, .minute, .second], from: date)
        let localHours = Double(comps.hour ?? 12)
                       + Double(comps.minute ?? 0) / 60.0
                       + Double(comps.second ?? 0) / 3600.0

        let bRad = 2.0 * .pi * (n - 81.0) / 365.0
        let eotMinutes = 9.87 * sin(2.0 * bRad) - 7.53 * cos(bRad) - 1.5 * sin(bRad)
        let solarTimeHours = localHours + eotMinutes / 60.0 - 0.22
        let ha = (solarTimeHours - 12.0) * (15.0 * deg2rad)

        // 与真太阳时严格自洽的本地恒星时 LST = RA_sun + HA_sun（保证四季星空与昼夜时刻 100% 吻合！）
        let lst = sunRA + ha

        let sinEl = sin(latitudeRad) * sin(dec) + cos(latitudeRad) * cos(dec) * cos(ha)
        let el = asin(max(-1.0, min(1.0, sinEl)))
        let yAz = -sin(ha) * cos(dec)
        let xAz = sin(dec) * cos(latitudeRad) - cos(dec) * sin(latitudeRad) * cos(ha)
        let az = atan2(yAz, xAz)

        // 2. 构造 J2000 赤道基向量在场景世界空间 (X, Y, Z) 中的三维方向（严格正交矩阵）
        let cosLat = cos(latitudeRad), sinLat = sin(latitudeRad)
        let cosLST = cos(lst), sinLST = sin(lst)
        let cosOff = cos(bridgeAzimuthOffsetRad), sinOff = sin(bridgeAzimuthOffsetRad)

        func enuToWorld(e: Double, u: Double, north: Double) -> SIMD3<Float> {
            let wx = e * cosOff - north * sinOff
            let wy = u
            let wz = north * cosOff + e * sinOff
            return simd_normalize(SIMD3<Float>(Float(wx), Float(wy), Float(wz)))
        }

        let eqAxisX = enuToWorld(e: -sinLST, u: cosLat * cosLST, north: -sinLat * cosLST)
        let eqAxisY = enuToWorld(e:  cosLST, u: cosLat * sinLST, north: -sinLat * sinLST)
        let eqAxisZ = enuToWorld(e:  0.0,    u: sinLat,          north:  cosLat)

        func eqToWorld(_ qx: Double, _ qy: Double, _ qz: Double) -> SIMD3<Float> {
            simd_normalize(eqAxisX * Float(qx) + eqAxisY * Float(qy) + eqAxisZ * Float(qz))
        }

        let sunEqX = cos(sunEclLonRad)
        let sunEqY = cos(obliqRad) * sin(sunEclLonRad)
        let sunEqZ = sin(obliqRad) * sin(sunEclLonRad)
        let trueSunWorld = eqToWorld(sunEqX, sunEqY, sunEqZ)

        // 3. Meeus 月球黄道轨道历算（含主椭圆差、出差、二均差与交点黄纬，精度 < 0.3°）
        func normRad(_ deg: Double) -> Double {
            var d = fmod(deg, 360.0)
            if d < 0 { d += 360.0 }
            return d * deg2rad
        }
        let Lp = normRad(218.31645 + 481267.88123 * tCent)
        let D  = normRad(297.85020 + 445267.11140 * tCent)
        let M  = normRad(357.52911 +  35999.05029 * tCent)
        let Mp = normRad(134.96340 + 477198.86751 * tCent)
        let F  = normRad( 93.27210 + 483202.01753 * tCent)

        let moonLonRad = Lp
            + (6.28877 * sin(Mp)
             + 1.27402 * sin(2.0 * D - Mp)
             + 0.65831 * sin(2.0 * D)
             + 0.21362 * sin(2.0 * Mp)
             - 0.18512 * sin(M)
             - 0.11433 * sin(2.0 * F)) * deg2rad

        let moonLatRad = (5.12812 * sin(F)
                        + 0.28060 * sin(Mp + F)
                        + 0.27769 * sin(Mp - F)
                        + 0.17324 * sin(2.0 * D - F)) * deg2rad

        let cosB = cos(moonLatRad), sinB = sin(moonLatRad)
        let cosL = cos(moonLonRad), sinL = sin(moonLonRad)
        let moonEqX = cosB * cosL
        let moonEqY = cos(obliqRad) * cosB * sinL - sin(obliqRad) * sinB
        let moonEqZ = sin(obliqRad) * cosB * sinL + cos(obliqRad) * sinB
        let moonWorld = eqToWorld(moonEqX, moonEqY, moonEqZ)

        // 真实月相照明比例（0=新月，0.5=上下弦月，1=满月）
        let cosElong = -(sunEqX * moonEqX + sunEqY * moonEqY + sunEqZ * moonEqZ)
        let moonIllum = Float(max(0.0, min(1.0, 0.5 * (1.0 + cosElong))))

        return CelestialState(
            sunElevationRad: el,
            sunAzimuthRad: az,
            trueSunDir: trueSunWorld,
            eqAxisX: eqAxisX,
            eqAxisY: eqAxisY,
            eqAxisZ: eqAxisZ,
            moonDir: moonWorld,
            moonIllumination: moonIllum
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

        if el >= 28.0 {
            return blend(isSunrise ? morning : afternoon, day, smoothstep(28.0, 48.0, el))
        } else if el >= 2.5 {
            return blend(golden, isSunrise ? morning : afternoon, smoothstep(2.5, 28.0, el))
        } else if el >= -3.5 {
            return blend(golden, dusk, smoothstep(2.5, -3.5, el))
        } else {
            return blend(dusk, night, smoothstep(-3.5, -9.0, el))
        }
    }
}
