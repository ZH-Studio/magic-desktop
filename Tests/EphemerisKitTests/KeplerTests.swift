import Foundation
import Testing
@testable import EphemerisKit

@Test func circularZeroEccentricity() {
    #expect(abs(Ephemeris.solveKepler(meanAnomaly: 1.234, eccentricity: 0) - 1.234) < 1e-12)
}

@Test func roundTrip() {
    // E → M(E) → 解回 E
    let E = 1.1, e = 0.7
    let M = E - e * sin(E)
    #expect(abs(Ephemeris.solveKepler(meanAnomaly: M, eccentricity: e) - E) < 1e-10)
}

@Test func highEccentricityConverges() {
    let e = 0.9, M = 0.2
    let E = Ephemeris.solveKepler(meanAnomaly: M, eccentricity: e)
    #expect(abs(E - e * sin(E) - M) < 1e-10)
}
