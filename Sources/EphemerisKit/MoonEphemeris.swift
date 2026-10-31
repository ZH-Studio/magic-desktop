import Foundation

public enum MoonEphemeris {
    /// 地心黄经（弧度，Meeus 简化主项，误差 ≤0.5°（Meeus 基角 + 7 主项））
    public static func geocentricLongitude(date: Date) -> Double {
        let d = Ephemeris.julianDay(date) - 2451545.0
        let Lp = normalizeRad(3.8104 + 0.22997150 * d)
        let Mm = normalizeRad(2.3554 + 0.22802714 * d)
        let M = normalizeRad(6.2401 + 0.01720197 * d)
        let D = normalizeRad(5.1984 + 0.21276871 * d)
        let F = normalizeRad(1.6279 + 0.23089572 * d)

        var lon = Lp
        lon += 0.1098 * sin(Mm)
        lon += 0.0222 * sin(2 * D - Mm)
        lon += 0.0115 * sin(2 * D)
        lon += 0.0037 * sin(2 * Mm)
        lon -= 0.0032 * sin(M)
        lon -= 0.0020 * sin(2 * F)
        lon += 0.0010 * sin(2 * D - 2 * Mm)
        return normalizeRad(lon)
    }

    /// 地心黄纬（弧度，误差 ~0.1°）
    public static func geocentricLatitude(date: Date) -> Double {
        let d = Ephemeris.julianDay(date) - 2451545.0
        let Mm = normalizeRad(2.3554 + 0.22802714 * d)
        let D = normalizeRad(5.1984 + 0.21276871 * d)
        let F = normalizeRad(1.6279 + 0.23089572 * d)
        var lat = 0.0895 * sin(F)
        lat += 0.0049 * sin(Mm + F)
        lat -= 0.0048 * sin(F - Mm)
        lat -= 0.0003 * sin(D + F)
        return lat
    }

    /// 相对太阳的距角（弧度，带符号）
    public static func elongationFromSun(date: Date) -> Double {
        normalizeRad(geocentricLongitude(date: date) - sunApparentLongitude(date: date))
    }

    static func sunApparentLongitude(date: Date) -> Double {
        // 低精度太阳黄经（Meeus 25 章），误差 < 0.01°
        let d = Ephemeris.julianDay(date) - 2451545.0
        let M = normalizeRad(6.2401 + 0.01720197 * d)
        let L0 = normalizeRad(4.8952 + 0.01720279 * d)
        var lon = L0 + 0.0334 * sin(M) + 0.00035 * sin(2 * M)
        lon -= 0.0000993  // 光行差 20.5″
        return normalizeRad(lon)
    }

    static func normalizeRad(_ a: Double) -> Double {
        var v = a.truncatingRemainder(dividingBy: 2 * .pi)
        if v < 0 { v += 2 * .pi }
        return v
    }
}
