import Foundation

public enum Ephemeris {
    /// 儒略日（TT≈UTC，v1 忽略 69s 偏差）
    public static func julianDay(_ date: Date) -> Double {
        date.timeIntervalSince1970 / 86400.0 + 2440587.5
    }

    /// J2000 起的儒略世纪数（适用范围 ±3000 年，越界 clamp）
    public static func centuriesSinceJ2000(_ date: Date) -> Double {
        let jd = julianDay(date)
        let clamped = min(max(jd, 2451545.0 - 3000 * 365.25), 2451545.0 + 3000 * 365.25)
        return (clamped - 2451545.0) / 36525.0
    }
}
