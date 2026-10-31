import Testing
import Foundation
@testable import EphemerisKit

@Test func siderealMonth() {
    let d0 = Date(timeIntervalSince1970: 946728000)
    let d1 = d0.addingTimeInterval(27.321661 * 86400)
    let l0 = MoonEphemeris.geocentricLongitude(date: d0)
    let l1 = MoonEphemeris.geocentricLongitude(date: d1)
    var delta = l1 - l0
    while delta > .pi { delta -= 2 * .pi }
    while delta < -.pi { delta += 2 * .pi }
    // 黄经归一到 [0,2π) 后整圈回归表现为 wrapped 差值 ≈ 0（实测 0.0052 rad）
    #expect(abs(delta) < 0.05)
}

@Test func latitudeBounded() {
    for dayOffset in stride(from: 0.0, to: 60.0, by: 3.0) {
        let lat = MoonEphemeris.geocentricLatitude(date: Date(timeIntervalSince1970: 946728000 + dayOffset * 86400))
        #expect(abs(lat) < 5.5 * .pi / 180)
    }
}

@Test func elongationVariesFullCircle() {
    let d0 = Date(timeIntervalSince1970: 946728000)
    var maxE = 0.0
    for h in 0..<720 {
        let d = d0.addingTimeInterval(Double(h) * 3600)
        let e = MoonEphemeris.elongationFromSun(date: d)
        maxE = max(maxE, abs(e))
    }
    #expect(maxE > 3.0)
}

@Test func newMoonAnchor() {
    // 2000-01-06 18:14 UTC 为真实朔（新月），距角应 ≈ 0（±0.02 rad ≈ ±1.1°）
    let d = Date(timeIntervalSince1970: 947182440)
    let e = MoonEphemeris.elongationFromSun(date: d)
    #expect(abs(e) < 0.02 || abs(abs(e) - 2 * .pi) < 0.02)
}
