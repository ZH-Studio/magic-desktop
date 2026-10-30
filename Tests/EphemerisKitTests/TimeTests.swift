import Testing
import Foundation
@testable import EphemerisKit

@Test func j2000EpochIs2451545() {
    // 2000-01-01 12:00 UTC（忽略 69s TT 偏差，v1 精度足够）
    let d = Date(timeIntervalSince1970: 946728000)
    #expect(abs(Ephemeris.julianDay(d) - 2451545.0) < 0.001)
}

@Test func knownDateJD() {
    // 2026-10-31 00:00 UTC = JD 2461344.5
    // 注：计划原稿写 2461316.5 / 1793433600，经标准 Gregorian→JD 公式核对
    // （JDN = 31 + 214 + 365·6826 + 1706 − 68 + 17 − 32045 = 2461345，故 00:00 UT 为 2461344.5）
    // 以公式结果修正为 1793404800 / 2461344.5。
    let d = Date(timeIntervalSince1970: 1793404800)
    #expect(abs(Ephemeris.julianDay(d) - 2461344.5) < 0.001)
}

@Test func centuries() {
    let d = Date(timeIntervalSince1970: 946728000)
    #expect(abs(Ephemeris.centuriesSinceJ2000(d)) < 1e-9)
}

@Test func clampsBeyond3000Years() {
    // 远超 +3000 年的日期应被 clamp 到恰好 +30 个儒略世纪（轨道根数线性外推的适用域）
    let d = Date(timeIntervalSince1970: 946728000 + 4000 * 365.25 * 86400)
    #expect(abs(Ephemeris.centuriesSinceJ2000(d) - 30.0) < 1e-9)
    let early = Date(timeIntervalSince1970: 946728000 - 4000 * 365.25 * 86400)
    #expect(abs(Ephemeris.centuriesSinceJ2000(early) + 30.0) < 1e-9)
}
