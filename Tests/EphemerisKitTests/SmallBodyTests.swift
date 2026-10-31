import Testing
import Foundation
@testable import EphemerisKit

@Test func satellitePeriodsMatchKnownValues() {
    let cases: [(Satellite, Double)] = [
        (.io, 1.769138), (.europa, 3.551181), (.ganymede, 7.154553),
        (.callisto, 16.689017), (.titan, 15.945421), (.titania, 8.705872),
        (.triton, 5.876854), (.moon, 27.321661), (.phobos, 0.31891),
        (.deimos, 1.26244), (.enceladus, 1.370218),
    ]
    for (sat, period) in cases {
        #expect(abs(SatelliteEphemeris.period(sat) - period) < 0.002)
    }
}

@Test func tritonIsRetrograde() {
    let d0 = Date(timeIntervalSince1970: 946728000)
    let d1 = d0.addingTimeInterval(86400.0)
    #expect(SatelliteEphemeris.phaseAngle(.triton, date: d1) <
            SatelliteEphemeris.phaseAngle(.triton, date: d0))
}

@Test func progradeSatellitesAdvance() {
    let d0 = Date(timeIntervalSince1970: 946728000)
    let d1 = d0.addingTimeInterval(86400.0)
    #expect(SatelliteEphemeris.phaseAngle(.io, date: d1) >
            SatelliteEphemeris.phaseAngle(.io, date: d0))
}

@Test func enckePerihelionDistance() {
    // q = a(1-e) ≈ 2.215 × 0.152 ≈ 0.336 AU
    let q = SmallBodyEphemeris.periapsisDistance(.encke)
    #expect(abs(q - 0.336) < 0.02)
}

@Test func plutoInclination() {
    // 冥王星轨道倾角 i=17.16°：黄纬在整圈内于 0↔±i 之间摆动（J2000 瞬时黄纬仅 ~+11°，
    // 单日期断言 >15° 会因历元相位假失败），故扫掠一个周期断言峰值 |z|/r 达到 sin(>15°)
    let d0 = Date(timeIntervalSince1970: 946728000)
    var maxSinLat = 0.0
    for dayOffset in stride(from: 0.0, to: 90560.0, by: 200.0) {
        let pos = SmallBodyEphemeris.position(.pluto, date: d0.addingTimeInterval(dayOffset * 86400))
        maxSinLat = max(maxSinLat, abs(pos.z / pos.distance))
    }
    #expect(maxSinLat > sin(15 * .pi / 180))
    // J2000 锚点：冥王星在黄道上方（z>0），防旋转矩阵 z 符号回归（|·| 断言无法捕获）
    #expect(SmallBodyEphemeris.position(.pluto, date: d0).z > 0)
}

@Test func enckePerihelionDirection() {
    // 恩克近日点 2023-10-22，届时黄经应 ≈ ϖ = 161.1°（±3°）
    let d = Date(timeIntervalSince1970: 1698019200) // 2023-10-23 00:00 UTC
    let pos = SmallBodyEphemeris.position(.encke, date: d)
    let lon = pos.eclipticLongitude * 180 / .pi
    var delta = lon - 161.1
    while delta > 180 { delta -= 360 }
    while delta < -180 { delta += 360 }
    #expect(abs(delta) < 3.0)
    #expect(abs(pos.distance - 0.34) < 0.03)  // 近近日点
}
