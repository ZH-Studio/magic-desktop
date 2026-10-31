import Testing
import Foundation
@testable import EphemerisKit

@Test func countsAndDeterminism() {
    let b1 = BeltField.asteroidBelt
    let b2 = BeltField.asteroidBelt
    #expect(b1.objects.count == 220)
    #expect(BeltField.kuiperBelt.objects.count == 260)
    #expect(b1.objects.map(\.theta0) == b2.objects.map(\.theta0))
}

@Test func annulusAndPeriodBounds() {
    for o in BeltField.asteroidBelt.objects {
        #expect(o.a >= 168 && o.a <= 202)
        #expect(o.periodDays >= 1600 && o.periodDays <= 3600)
        #expect(abs(o.yFactor - 1) < 0.07)
        #expect(abs(o.zOffset) < 5)
    }
    for o in BeltField.kuiperBelt.objects {
        #expect(o.a >= 342 && o.a <= 390)
        #expect(o.periodDays >= 60000 && o.periodDays <= 120000)
        #expect(abs(o.zOffset) < 14)
    }
}
