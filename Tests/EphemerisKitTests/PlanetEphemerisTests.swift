import Testing
import Foundation
@testable import EphemerisKit

@Test func earthPerihelionDistanceEarlyJanuary() {
    // 地球近日点距 ≈ 0.9833 AU（每年 1 月初）
    let d = Date(timeIntervalSince1970: 1767225600) // 2026-01-01
    let r = PlanetEphemeris.position(planet: .earth, date: d).distance
    #expect(abs(r - 0.9833) < 0.005)
}

@Test func earthAphelionDistanceEarlyJuly() {
    let d = Date(timeIntervalSince1970: 1751328000) // 2025-07-01（远日点 7 月初）
    let r = PlanetEphemeris.position(planet: .earth, date: d).distance
    #expect(abs(r - 1.0167) < 0.006)
}

@Test func mercuryOrbitalPeriod() {
    // 88 天后水星黄经应回到原处（±3°）
    let d0 = Date(timeIntervalSince1970: 946728000)
    let d1 = d0.addingTimeInterval(88 * 86400)
    let l0 = PlanetEphemeris.position(planet: .mercury, date: d0).eclipticLongitude
    let l1 = PlanetEphemeris.position(planet: .mercury, date: d1).eclipticLongitude
    var delta = l1 - l0
    while delta > .pi { delta -= 2 * .pi }
    while delta < -.pi { delta += 2 * .pi }
    #expect(abs(delta) < 0.06)
}

@Test func neptuneDistanceIn2026() {
    let d = Date(timeIntervalSince1970: 1793433600)
    let r = PlanetEphemeris.position(planet: .neptune, date: d).distance
    #expect(abs(r - 30.0) < 0.5)
}

@Test func allPlanetsWithinEclipticZBounds() {
    let d = Date(timeIntervalSince1970: 1793433600)
    for p in Planet.allCases {
        let pos = PlanetEphemeris.position(planet: p, date: d)
        #expect(abs(pos.z / pos.distance) < sin(0.4))
    }
}

@Test func absoluteEclipticLongitudes() {
    // 绝对指向黄金值（独立 Meeus 太阳公式交叉验证，±2° 容差防旋转矩阵符号错误）
    let d = Date(timeIntervalSince1970: 1793433600) // 2026-10-31
    let earth = PlanetEphemeris.position(planet: .earth, date: d).eclipticLongitude * 180 / .pi
    #expect(abs(earth - 37.5) < 2.0)
    let jupiter = PlanetEphemeris.position(planet: .jupiter, date: d).eclipticLongitude * 180 / .pi
    #expect(abs(jupiter - 133.6) < 2.0)
    let saturn = PlanetEphemeris.position(planet: .saturn, date: d).eclipticLongitude * 180 / .pi
    #expect(abs(saturn - 11.9) < 2.0)
}
