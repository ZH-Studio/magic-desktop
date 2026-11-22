import Foundation
import simd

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
    public let cloudDeckCoverage: Float  // 0.25..0.85 高空层积云覆盖率与地面游走云影对比度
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
    }
}

public enum SonomaSceneBuilder {
    /// 经典原片定格哨兵时刻：精确锁定 Apple `Sonoma Horizon` 左上方低角暖金斜阳、游走云隙光与右侧蒸腾谷雾
    public static let canonicalHorizonDate = Date(timeIntervalSince1970: 1_792_368_600)

    // 索诺玛山谷地理坐标（38.2919°N, 122.4580°W）；取景轴朝西南偏南 (-152°) 望向 Petaluma Gap 海岸山脉雾口：
    // 使全天太阳从左侧晨光 -> 左前上方侧逆光(上午/正午) -> 右前侧暖阳(午后/黄昏)划过立体雕塑光弧，彻底杜绝镜头正后方平顺光！
    private static let latitudeRad: Double = 38.2919 * .pi / 180.0
    private static let valleyAzimuthOffsetRad: Double = -152.0 * .pi / 180.0

    public static func makeSnapshot(
        simDate: Date,
        realElapsed: TimeInterval,
        aspect: Float,
        timeZone: TimeZone = .current,
        enableDolly: Bool = true,
        windTimeOverride: Float? = nil,
        cloudFogTimeOverride: Float? = nil,
        hawkVisibility: Float = 1.0
    ) -> SonomaSnapshot {
        let isCanonical = abs(simDate.timeIntervalSince(canonicalHorizonDate)) < 1.0

        // 1. 240s 周期低空航拍缓速三维推进（3D Aerial Dolly）
        let cyclePeriod: Double = 240.0
        let phase = enableDolly ? (0.5 - 0.5 * cos(2.0 * .pi * realElapsed / cyclePeriod)) : 0.0
        let s = Float(phase)

        let camStart = SIMD3<Float>(-16.0, 124.0, -315.0)
        let camEnd   = SIMD3<Float>( -5.0, 119.5, -242.0)
        let camPos   = simd_mix(camStart, camEnd, SIMD3<Float>(repeating: s))

        let yawDeg: Float = 1.8 - s * 1.1
        let pitchDeg: Float = -6.2 + Float(sin(realElapsed * 0.045)) * 0.06
        let fovYDeg: Float = 30.5 // 中长焦航拍镜头压缩感，忠实还原层叠山峦与藤垄比例

        let yaw = yawDeg * .pi / 180.0
        let pitch = pitchDeg * .pi / 180.0
        let forward = simd_normalize(SIMD3<Float>(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)))
        let worldUp = SIMD3<Float>(0, 1, 0)
        let right = simd_normalize(simd_cross(worldUp, forward))
        let up = simd_normalize(simd_cross(forward, right))
        let tanHalfFovY = tan(fovYDeg * 0.5 * .pi / 180.0)

        // 2. 实时 J2000 天球赤道正交基、真太阳位置与 Meeus 月相历算
        let sky = celestialState(at: simDate, timeZone: timeZone)
        let sunDir: SIMD3<Float>
        let sunElDeg: Float
        let trueSunWorld: SIMD3<Float>

        if isCanonical {
            // 原片黄金斜阳：太阳仰角 15.2°、方位角 -88°（同时照亮第 1 主山丘横向丝绒藤垄与第 2 叠山丘暖铜坡面，且无前排杂影）
            let el: Float = 15.2 * .pi / 180.0
            let az: Float = -88.0 * .pi / 180.0
            let d = simd_normalize(SIMD3<Float>(sin(az) * cos(el), sin(el), cos(az) * cos(el)))
            sunDir = d
            trueSunWorld = d
            sunElDeg = 15.2
        } else {
            sunElDeg = Float(sky.sunElevationRad * 180.0 / .pi)
            trueSunWorld = sky.trueSunDir
            if sunElDeg >= -6.5 {
                let clampedEl = Float(max(sky.sunElevationRad, -2.5 * .pi / 180.0))
                let sceneAz = Float(sky.sunAzimuthRad - valleyAzimuthOffsetRad)
                sunDir = simd_normalize(SIMD3<Float>(
                    sin(sceneAz) * cos(clampedEl),
                    sin(clampedEl),
                    cos(sceneAz) * cos(clampedEl)
                ))
            } else if sky.moonDir.y > 0.02 {
                let clampedMoonY = max(sky.moonDir.y, 0.08)
                sunDir = simd_normalize(SIMD3<Float>(sky.moonDir.x, clampedMoonY, sky.moonDir.z))
            } else {
                sunDir = simd_normalize(SIMD3<Float>(-0.30, 0.68, 0.67))
            }
        }

        // 3. 四段相机自动曝光大气色板与夜间月光耦合
        var palette = computeAtmospherePalette(sunElevationDeg: sunElDeg, sunDir: sunDir, isCanonical: isCanonical)
        let moonAboveWeight = smoothstep(-0.01, 0.14, sky.moonDir.y)
        let activeMoonLight = moonAboveWeight * pow(sky.moonIllumination, 1.25)
        if palette.nightFactor > 0.05 && !isCanonical {
            let nightBlend = smoothstep(0.25, 0.95, palette.nightFactor)
            let moonDirectScale = 0.08 + 1.20 * activeMoonLight
            palette.sunColor = simd_mix(palette.sunColor, palette.sunColor * moonDirectScale, SIMD3<Float>(repeating: nightBlend))
            let moonSkyGlow = SIMD3<Float>(0.013, 0.021, 0.040) * activeMoonLight * nightBlend
            palette.zenithWest  += moonSkyGlow * 0.75
            palette.zenithEast  += moonSkyGlow * 0.75
            palette.horizonWest += moonSkyGlow * 1.12
            palette.horizonEast += moonSkyGlow * 1.05
            palette.ambientSky  += moonSkyGlow * 0.92
        }
        let nightSkyClarity: Float = 1.0 - 0.55 * activeMoonLight

        // 4. 索诺玛山谷平流雾与辐射雾日周期：清晨(5-9h)最浓，正午(11-15h)消散通透，傍晚太平洋海风翻越海岸山脉回涌
        let fogDensity: Float
        let cloudDeckCoverage: Float
        if isCanonical {
            fogDensity = 1.05
            cloudDeckCoverage = 0.68
        } else {
            fogDensity = computeValleyFogDensity(at: simDate, sunElevationDeg: sunElDeg, timeZone: timeZone)
            // 全天保持丰富的加州海岸层积云与地面游走巨幅云影（白天也有 ~58% 云量塑造山谷明暗光斑！）
            cloudDeckCoverage = 0.58 + 0.12 * palette.goldenFactor - 0.16 * palette.nightFactor
        }

        // 5. 红尾鵟昼行生物钟与农舍夜间暖窗点亮
        let diurnalHawk = isCanonical ? Float(1.0) : smoothstep(-4.0, 2.0, sunElDeg)
        let effectiveHawkVis = hawkVisibility * diurnalHawk
        let homesteadWarmth = isCanonical ? Float(0.18) : smoothstep(2.5, -5.5, sunElDeg)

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
            moonDir: sky.moonDir,
            moonIllumination: sky.moonIllumination,
            trueSunDir: trueSunWorld,
            nightSkyClarity: nightSkyClarity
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

    // MARK: - 天球历算（真太阳时、自洽本地恒星时 LST、Meeus 月球轨道与月相）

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

    public static func celestialState(at date: Date, timeZone: TimeZone = .current) -> CelestialState {
        let jd = date.timeIntervalSince1970 / 86400.0 + 2440587.5
        let n = jd - 2451545.0
        let tCent = n / 36525.0
        let deg2rad = Double.pi / 180.0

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
        // 索诺玛经度 122.46°W，相对太平洋标准时中央经线 120°W 晚约 9.8 分钟（0.164h）
        let solarTimeHours = localHours + eotMinutes / 60.0 - 0.164
        let ha = (solarTimeHours - 12.0) * (15.0 * deg2rad)

        let lst = sunRA + ha

        let sinEl = sin(latitudeRad) * sin(dec) + cos(latitudeRad) * cos(dec) * cos(ha)
        let el = asin(max(-1.0, min(1.0, sinEl)))
        let yAz = -sin(ha) * cos(dec)
        let xAz = sin(dec) * cos(latitudeRad) - cos(dec) * sin(latitudeRad) * cos(ha)
        let az = atan2(yAz, xAz)

        let cosLat = cos(latitudeRad), sinLat = sin(latitudeRad)
        let cosLST = cos(lst), sinLST = sin(lst)
        let cosOff = cos(valleyAzimuthOffsetRad), sinOff = sin(valleyAzimuthOffsetRad)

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
        sunDir: SIMD3<Float>,
        isCanonical: Bool
    ) -> AtmospherePalette {
        // 1. 静谧星夜基准
        let nightSun   = SIMD3<Float>(0.10, 0.14, 0.24)
        let nightZen   = SIMD3<Float>(0.008, 0.014, 0.032)
        let nightHorW  = SIMD3<Float>(0.018, 0.028, 0.056)
        let nightHorE  = SIMD3<Float>(0.015, 0.024, 0.048)
        let nightHazeW = SIMD3<Float>(0.022, 0.034, 0.064)
        let nightHazeC = SIMD3<Float>(0.016, 0.026, 0.052)
        let nightAmb   = SIMD3<Float>(0.020, 0.030, 0.055)

        // 2. 经典索诺玛黄金斜阳与真实黄昏（通透明艳摄影色板：琥珀暖金斜阳 + 充沛漫天霞光/天穹双色漫射补光，暗部清澈见细节绝不死黑！）
        let goldSun    = SIMD3<Float>(3.55, 2.38, 1.18)
        let goldZenW   = SIMD3<Float>(0.24, 0.42, 0.72)
        let goldZenE   = SIMD3<Float>(0.12, 0.24, 0.48)
        let goldHorW   = SIMD3<Float>(0.98, 0.80, 0.56)
        let goldHorE   = SIMD3<Float>(0.28, 0.38, 0.58)
        let goldHazeW  = SIMD3<Float>(0.46, 0.50, 0.66)
        let goldHazeC  = SIMD3<Float>(0.12, 0.25, 0.52)
        let goldAmb    = SIMD3<Float>(0.165, 0.205, 0.305)

        // 3. 上午/午后清透侧逆光摄影色板（14°..32°：明快通透，阴影自然柔和）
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

        // 延长黄昏民用暮光黄金窗口 (-5.5°..+18°)，日落前后山谷依然沐浴温润霞光而不提早死黑！
        let tDawnToGold = smoothstep(-5.8, 2.5, el)
        let tGoldToWarm = smoothstep(10.0, 22.0, el)
        let tWarmToNoon = smoothstep(24.0, 46.0, el)

        func mix4(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>) -> SIMD3<Float> {
            let ab = simd_mix(a, b, SIMD3<Float>(repeating: tDawnToGold))
            let abc = simd_mix(ab, c, SIMD3<Float>(repeating: tGoldToWarm))
            return simd_mix(abc, d, SIMD3<Float>(repeating: tWarmToNoon))
        }

        let westBias = max(0, -sunDir.x)
        let eastBias = max(0, sunDir.x)
        let baseHorW = mix4(nightHorW, goldHorW, warmHorW, dayHorW)
        let baseHorE = mix4(nightHorE, goldHorE, warmHorE, dayHorE)
        let swapToEast = smoothstep(-0.2, 0.5, eastBias - westBias)

        let horW = simd_mix(baseHorW, baseHorE, SIMD3<Float>(repeating: swapToEast))
        let horE = simd_mix(baseHorE, baseHorW, SIMD3<Float>(repeating: swapToEast))

        let nightFactor = 1.0 - smoothstep(-7.5, 0.5, el)
        let goldenRise = smoothstep(-4.5, 4.0, el) * (1.0 - smoothstep(10.0, 22.0, el))

        return AtmospherePalette(
            sunColor: mix4(nightSun, goldSun, warmSun, daySun),
            zenithWest: mix4(nightZen, goldZenW, warmZenW, dayZen),
            zenithEast: mix4(nightZen, goldZenE, warmZenE, dayZen),
            horizonWest: horW,
            horizonEast: horE,
            hazeWarm: mix4(nightHazeW, goldHazeW, warmHazeW, dayHazeW),
            hazeCool: mix4(nightHazeC, goldHazeC, warmHazeC, dayHazeC),
            ambientSky: mix4(nightAmb, goldAmb, warmAmb, dayAmb),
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
