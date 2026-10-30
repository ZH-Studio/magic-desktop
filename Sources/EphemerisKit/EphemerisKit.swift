import Foundation

public enum Ephemeris {
    private static let j2000JD = 2451545.0

    /// 儒略日（TT≈UTC，v1 忽略 69s 偏差）
    public static func julianDay(_ date: Date) -> Double {
        date.timeIntervalSince1970 / 86400.0 + 2440587.5
    }

    /// J2000 起的儒略世纪数。
    /// 开普勒轨道根数按线性变化率外推，只在 J2000 前后约 ±3000 年内有效，越界 clamp。
    public static func centuriesSinceJ2000(_ date: Date) -> Double {
        let jd = julianDay(date)
        let clamped = min(max(jd, j2000JD - 3000 * 365.25), j2000JD + 3000 * 365.25)
        return (clamped - j2000JD) / 36525.0
    }

    /// 开普勒方程 M = E - e·sinE 的偏近点角（弧度，牛顿迭代）
    public static func solveKepler(meanAnomaly M: Double, eccentricity e: Double) -> Double {
        var E = e < 0.8 ? M : .pi
        for _ in 0..<20 {
            let dE = (E - e * sin(E) - M) / (1 - e * cos(E))
            E -= dE
            if abs(dE) < 1e-12 { break }
        }
        return E
    }
}
