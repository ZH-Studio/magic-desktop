import Foundation

public enum SmallBody: String, CaseIterable, Sendable {
    case ceres, pluto, encke
}

/// 小天体完整开普勒根数（J2000 历元）
public enum SmallBodyEphemeris {
    /// 根数字段公开供 SceneMapper 跨模块读取（Task 8）
    public struct Elements {
        public let a: Double; public let e: Double; public let i: Double
        public let node: Double; public let peri: Double; public let M0: Double  // 全部弧度
        init(a: Double, e: Double, i: Double, node: Double, peri: Double, M0: Double) {
            self.a = a; self.e = e; self.i = i
            self.node = node; self.peri = peri; self.M0 = M0
        }
    }

    public static let elements: [SmallBody: Elements] = [
        .ceres: Elements(a: 2.766, e: 0.0785, i: 10.59 * .pi / 180,
                         node: 80.31 * .pi / 180, peri: 153.9 * .pi / 180, M0: 95 * .pi / 180),
        // 冥王星 M0 = L−ϖ = 238.929−224.069 ≈ 14.86°（JPL/Standish 表 2b J2000 值，与行星历算同源）
        .pluto: Elements(a: 39.48, e: 0.2488, i: 17.16 * .pi / 180,
                         node: 110.30 * .pi / 180, peri: 224.20 * .pi / 180, M0: 14.86 * .pi / 180),
        // 恩克：近日点 T≈2023-10-22.7 TT，P(a=2.215)=1204.1d → J2000 距近日点 8695.2d ≈ 7.2216 周期
        // → J2000 时 M≈280.28°（M0 锚定真实近日点历元；近近日点处 M 误差会被 ~23× 放大到黄经）
        .encke: Elements(a: 2.215, e: 0.848, i: 11.78 * .pi / 180,
                         node: 334.6 * .pi / 180, peri: 161.1 * .pi / 180, M0: 280.28 * .pi / 180),
    ]

    public static func periapsisDistance(_ body: SmallBody) -> Double {
        let el = elements[body]!
        return el.a * (1 - el.e)
    }

    public static func position(_ body: SmallBody, date: Date) -> HelioVector {
        let el = elements[body]!
        let d = Ephemeris.julianDay(date) - 2451545.0
        let periodDays = 365.25 * pow(el.a, 1.5)
        var M = el.M0 + 2 * .pi * d / periodDays
        M = M.truncatingRemainder(dividingBy: 2 * .pi)
        let E = Ephemeris.solveKepler(meanAnomaly: M, eccentricity: el.e)
        let w = el.peri - el.node

        let xp = el.a * (cos(E) - el.e)
        let yp = el.a * sqrt(1 - el.e * el.e) * sin(E)
        let cw = cos(w), sw = sin(w), cn = cos(el.node), sn = sin(el.node), ci = cos(el.i), si = sin(el.i)
        return HelioVector(
            x: (cw * cn - sw * sn * ci) * xp + (-sw * cn - cw * sn * ci) * yp,
            y: (cw * sn + sw * cn * ci) * xp + (-sw * sn + cw * cn * ci) * yp,
            z: (sw * si) * xp + (cw * si) * yp)
    }
}
