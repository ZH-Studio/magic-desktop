import Testing
import Foundation
@testable import SceneMapper
@testable import EphemerisKit

let j2000 = Date(timeIntervalSince1970: 946728000)

@Test func earthRotatesOneRevolutionPerSiderealDay() {
    let m = SceneMapper()
    let t0 = j2000, t1 = j2000.addingTimeInterval(0.99726968 * 86400)
    let r0 = m.snapshot(date: t0, aspect: 1.6).bodies.first { $0.kind == .planet(.earth) }!.rotation
    let r1 = m.snapshot(date: t1, aspect: 1.6).bodies.first { $0.kind == .planet(.earth) }!.rotation
    var delta = r1 - r0
    while delta > .pi { delta -= 2 * .pi }
    while delta < -.pi { delta += 2 * .pi }
    #expect(abs(delta) < 0.02)   // 恰好一圈回到原相位
}

@Test func venusIsRetrograde() {
    let m = SceneMapper()
    let t0 = j2000, t1 = j2000.addingTimeInterval(86400.0)
    let r0 = m.snapshot(date: t0, aspect: 1.6).bodies.first { $0.kind == .planet(.venus) }!.rotation
    let r1 = m.snapshot(date: t1, aspect: 1.6).bodies.first { $0.kind == .planet(.venus) }!.rotation
    var delta = r1 - r0
    while delta > .pi { delta -= 2 * .pi }
    while delta < -.pi { delta += 2 * .pi }
    #expect(delta < 0)   // 逆行：经度偏移减少
}

@Test func jupiterRotatesFast() {
    // 木星 9.9 小时/圈：12 小时后转过 ~1.21 圈 → 与 0.21 圈的相位差 ≈ 0.21×2π
    let m = SceneMapper()
    let t0 = j2000, t1 = j2000.addingTimeInterval(0.5 * 86400)
    let r0 = m.snapshot(date: t0, aspect: 1.6).bodies.first { $0.kind == .planet(.jupiter) }!.rotation
    let r1 = m.snapshot(date: t1, aspect: 1.6).bodies.first { $0.kind == .planet(.jupiter) }!.rotation
    var delta = r1 - r0
    while delta > .pi { delta -= 2 * .pi }
    while delta < -.pi { delta += 2 * .pi }
    #expect(abs(delta - 0.215 * 2 * .pi) < 0.05)   // 0.5/0.41354 = 1.209 圈
}

@Test func moonsDoNotRotate() {
    let snap = SceneMapper().snapshot(date: j2000, aspect: 1.6)
    let moon = snap.bodies.first { $0.kind == .satellite(.moon) }!
    #expect(moon.rotation == 0)
}
