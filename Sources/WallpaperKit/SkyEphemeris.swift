import Foundation
import simd

/// 观测站地理与方位标定参数（支持白昼地理取景方位与夜间天球观星方位独立解耦）。
public struct SkySiteConfig: Sendable, Equatable {
    public let latitudeDeg: Double
    public let solarTimeMeridianOffsetHours: Double
    public let sceneAzimuthOffsetDeg: Double
    public let celestialAzimuthOffsetDeg: Double

    public init(
        latitudeDeg: Double,
        solarTimeMeridianOffsetHours: Double,
        sceneAzimuthOffsetDeg: Double,
        celestialAzimuthOffsetDeg: Double
    ) {
        self.latitudeDeg = latitudeDeg
        self.solarTimeMeridianOffsetHours = solarTimeMeridianOffsetHours
        self.sceneAzimuthOffsetDeg = sceneAzimuthOffsetDeg
        self.celestialAzimuthOffsetDeg = celestialAzimuthOffsetDeg
    }

    /// 金门海岸：37.8199°N, 122.4783°W；白昼桥轴偏西 -14°，天球中心定标 274°（配合相机 -12° 眺望正西偏南 262° 太平洋海空）
    public static let goldenGate = SkySiteConfig(
        latitudeDeg: 37.8199,
        solarTimeMeridianOffsetHours: -0.22,
        sceneAzimuthOffsetDeg: -14.0,
        celestialAzimuthOffsetDeg: 274.0
    )

    /// 索诺玛天际：38.2919°N, 122.4580°W；白昼谷轴偏西 -12°，天球中心定标 256°（配合相机 +1.6° 眺望正西偏南 257.6° 海岸天际）
    public static let sonomaHorizon = SkySiteConfig(
        latitudeDeg: 38.2919,
        solarTimeMeridianOffsetHours: -0.164,
        sceneAzimuthOffsetDeg: -12.0,
        celestialAzimuthOffsetDeg: 256.0
    )
}

/// 统一天球坐标与 Meeus 月相历算结果（白昼太阳方向与西南向观星标架正交自洽）。
public struct SkyEphemerisState: Sendable, Equatable {
    public let sunElevationRad: Double
    public let sunAzimuthRad: Double
    public let sunElevationDeg: Double
    public let sunAzimuthDeg: Double
    /// 白昼地理取景标架下的未截断太阳单位方向（驱动白昼太阳圆盘）
    public let sceneTrueSunDir: SIMD3<Float>

    /// 观星天球标架下的 J2000 赤道正交基（春分点、RA=6h、北天极）
    public let eqAxisX: SIMD3<Float>
    public let eqAxisY: SIMD3<Float>
    public let eqAxisZ: SIMD3<Float>

    /// 与 eqAxis 同标架的月球三维方向、月相照明比 (0..1)、及同一标架下的太阳照明方向（驱动 3D 月球明暗界线）
    public let moonDir: SIMD3<Float>
    public let moonIllumination: Float
    public let moonLitSunDir: SIMD3<Float>

    /// 真实地平坐标（真北=0°顺时针）
    public let moonAzimuthDeg: Double
    public let moonElevationDeg: Double
}

public enum SkyEphemeris {
    public static func compute(
        at date: Date,
        timeZone: TimeZone = .current,
        site: SkySiteConfig
    ) -> SkyEphemerisState {
        let jd = date.timeIntervalSince1970 / 86400.0 + 2440587.5
        let n = jd - 2451545.0
        let tCent = n / 36525.0
        let deg2rad = Double.pi / 180.0
        let latRad = site.latitudeDeg * deg2rad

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
        let comps = cal.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let localHours = Double(comps.hour ?? 12)
            + Double(comps.minute ?? 0) / 60.0
            + Double(comps.second ?? 0) / 3600.0
            + Double(comps.nanosecond ?? 0) / 3_600_000_000_000.0

        let bRad = 2.0 * .pi * (n - 81.0) / 365.0
        let eotMinutes = 9.87 * sin(2.0 * bRad) - 7.53 * cos(bRad) - 1.5 * sin(bRad)
        let solarTimeHours = localHours + eotMinutes / 60.0 + site.solarTimeMeridianOffsetHours
        let ha = (solarTimeHours - 12.0) * (15.0 * deg2rad)

        // 本地恒星时 LST = RA_sun + HA_sun，确保太阳、星空与月亮在本地表盘时间下严格自洽
        let lst = sunRA + ha

        let sinEl = sin(latRad) * sin(dec) + cos(latRad) * cos(dec) * cos(ha)
        let el = asin(max(-1.0, min(1.0, sinEl)))
        let yAz = -sin(ha) * cos(dec)
        let xAz = sin(dec) * cos(latRad) - cos(dec) * sin(latRad) * cos(ha)
        let az = atan2(yAz, xAz)

        let cosLat = cos(latRad), sinLat = sin(latRad)
        let cosLST = cos(lst), sinLST = sin(lst)

        func makeBasis(azimuthOffsetDeg: Double) -> (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>) {
            let offRad = azimuthOffsetDeg * deg2rad
            let cosOff = cos(offRad), sinOff = sin(offRad)

            @inline(__always)
            func enuToWorld(e: Double, u: Double, north: Double) -> SIMD3<Float> {
                let wx = e * cosOff - north * sinOff
                let wy = u
                let wz = north * cosOff + e * sinOff
                return simd_normalize(SIMD3<Float>(Float(wx), Float(wy), Float(wz)))
            }

            let ax = enuToWorld(e: -sinLST, u: cosLat * cosLST, north: -sinLat * cosLST)
            let ay = enuToWorld(e:  cosLST, u: cosLat * sinLST, north: -sinLat * sinLST)
            let azAxis = enuToWorld(e: 0.0, u: sinLat, north: cosLat)
            return (ax, ay, azAxis)
        }

        let sceneBasis = makeBasis(azimuthOffsetDeg: site.sceneAzimuthOffsetDeg)
        let celBasis = makeBasis(azimuthOffsetDeg: site.celestialAzimuthOffsetDeg)

        @inline(__always)
        func project(_ basis: (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>), _ qx: Double, _ qy: Double, _ qz: Double) -> SIMD3<Float> {
            simd_normalize(basis.x * Float(qx) + basis.y * Float(qy) + basis.z * Float(qz))
        }

        let sunEqX = cos(sunEclLonRad)
        let sunEqY = cos(obliqRad) * sin(sunEclLonRad)
        let sunEqZ = sin(obliqRad) * sin(sunEclLonRad)
        let sceneTrueSunDir = project(sceneBasis, sunEqX, sunEqY, sunEqZ)
        let moonLitSunDir = project(celBasis, sunEqX, sunEqY, sunEqZ)

        // 2. Meeus 月球黄道轨道历算（6 主黄经摄动项 + 4 主黄纬项）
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
        let moonWorld = project(celBasis, moonEqX, moonEqY, moonEqZ)

        // 真实地平方位与仰角（与标定旋转解耦，供校验跨季节真实轨迹）
        let mEnuE = (-sinLST) * moonEqX + cosLST * moonEqY
        let mEnuU = (cosLat * cosLST) * moonEqX + (cosLat * sinLST) * moonEqY + sinLat * moonEqZ
        let mEnuN = (-sinLat * cosLST) * moonEqX + (-sinLat * sinLST) * moonEqY + cosLat * moonEqZ
        var mAzDeg = atan2(mEnuE, mEnuN) * 180.0 / .pi
        if mAzDeg < 0 { mAzDeg += 360.0 } else if mAzDeg == 0 { mAzDeg = 0.0 }
        let mElDeg = asin(max(-1.0, min(1.0, mEnuU))) * 180.0 / .pi

        // 真实月相照明比例（0=新月，0.5=上下弦月，1=满月）
        let cosElong = -(sunEqX * moonEqX + sunEqY * moonEqY + sunEqZ * moonEqZ)
        let moonIllum = Float(max(0.0, min(1.0, 0.5 * (1.0 + cosElong))))

        var sunAzDeg = az * 180.0 / .pi
        if sunAzDeg < 0 { sunAzDeg += 360.0 } else if sunAzDeg == 0 { sunAzDeg = 0.0 }

        return SkyEphemerisState(
            sunElevationRad: el,
            sunAzimuthRad: az,
            sunElevationDeg: el * 180.0 / .pi,
            sunAzimuthDeg: sunAzDeg,
            sceneTrueSunDir: sceneTrueSunDir,
            eqAxisX: celBasis.x,
            eqAxisY: celBasis.y,
            eqAxisZ: celBasis.z,
            moonDir: moonWorld,
            moonIllumination: moonIllum,
            moonLitSunDir: moonLitSunDir,
            moonAzimuthDeg: mAzDeg,
            moonElevationDeg: mElDeg
        )
    }
}
