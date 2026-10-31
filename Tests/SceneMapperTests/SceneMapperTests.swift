import Testing
import Foundation
@testable import SceneMapper
@testable import EphemerisKit

let testDate = Date(timeIntervalSince1970: 1793433600) // 2026-10-31

@Test func allBodiesInsideCanvas() {
    let snap = SceneMapper().snapshot(date: testDate, aspect: 720.0 / 450.0)
    for b in snap.bodies {
        #expect(abs(b.center.x) < 360 - 4)
        #expect(abs(b.center.y) < 225 - 4)
    }
}

@Test func noBodyOverlapsSun() {
    let snap = SceneMapper().snapshot(date: testDate, aspect: 720.0 / 450.0)
    let sun = snap.bodies.first { $0.kind == .sun }!
    for b in snap.bodies where b.kind != .sun && b.kind != .comet {
        let d = hypot(b.center.x - sun.center.x, b.center.y - sun.center.y)
        #expect(d > sun.radius + b.radius + 20)
    }
}

@Test func moonNearEarth() {
    let snap = SceneMapper().snapshot(date: testDate, aspect: 720.0 / 450.0)
    let earth = snap.bodies.first { $0.kind == .planet(.earth) }!
    let moon = snap.bodies.first { $0.kind == .satellite(.moon) }!
    let d = hypot(moon.center.x - earth.center.x, moon.center.y - earth.center.y)
    // 压扁椭圆轨道：d ∈ [md·sinT, md]，md = 15×SC ≈ 12.85
    let sinT = sin(12 * Double.pi / 180)
    #expect(d < 15 * 0.857 + 1)
    #expect(d > 15 * 0.857 * sinT - 1)
    // 相位精确断言：d = md·sqrt(cos²φ + sin²φ·sinT²)
    let phase = SatelliteEphemeris.phaseAngle(.moon, date: testDate)
    let expected = 15 * 0.857 * sqrt(cos(phase) * cos(phase) + sin(phase) * sin(phase) * sinT * sinT)
    #expect(abs(d - expected) < 0.5)
}

@Test func planetsOnTheirEllipses() {
    let snap = SceneMapper().snapshot(date: testDate, aspect: 720.0 / 450.0)
    for line in snap.orbits {
        guard case .planetOrbit(let p) = line.kind else { continue }
        let body = snap.bodies.first { $0.kind == .planet(p) }!
        // 点到各线段的最小距离（顶点离散化不再影响度量）
        var minD = Double.greatestFiniteMagnitude
        for i in 0..<line.points.count {
            let a = i == 0 ? line.points[line.points.count - 1] : line.points[i - 1]
            let b = line.points[i]
            let abx = b.x - a.x, aby = b.y - a.y
            let len2 = abx * abx + aby * aby
            let t = len2 > 0 ? max(0, min(1, ((body.center.x - a.x) * abx + (body.center.y - a.y) * aby) / len2)) : 0
            let cx = a.x + t * abx, cy = a.y + t * aby
            minD = min(minD, hypot(body.center.x - cx, body.center.y - cy))
        }
        #expect(minD < 1.0)
    }
}

@Test func visualConstantsMatchSpec() {
    // 防常量漂移：spec §2.2 关键值快照
    #expect(abs(BodySpec.spec(.jupiter).a - 215) < 0.01)
    #expect(abs(BodySpec.spec(.earth).r - 7) < 0.01)
    #expect(abs(BodySpec.spec(.mercury).e - 0.206) < 0.001)
    #expect(abs(BodySpec.spec(.saturn).a - 262) < 0.01)
}

@Test func deterministicSnapshot() {
    let m = SceneMapper()
    let s1 = m.snapshot(date: testDate, aspect: 16.0 / 10.0)
    let s2 = m.snapshot(date: testDate, aspect: 16.0 / 10.0)
    #expect(s1.bodies.map { $0.center.x } == s2.bodies.map { $0.center.x })
}
