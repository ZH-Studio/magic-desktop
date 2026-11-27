import Foundation
import simd

/// 索诺玛草原牧群（牛与羊）确定性无状态漫步、吃草与实时地形贴地模拟器
public enum SonomaLivestockSimulator {

    public struct HerdSnapshot: Sendable {
        public let cattle: [SonomaLivestockInstance]
        public let sheep: [SonomaLivestockInstance]
    }

    private struct AnimalSpec {
        let id: Int
        let speciesFlag: Float // 0 = 牛, 1 = 羊
        let homeCenter: SIMD2<Float>
        let wanderRadius: Float
        let isFarMeadow: Bool
        let cycleDuration: Float
        let phaseOffset: Float
        let scale: Float
        let coatVariant: Float
    }

    // 避让右下牧场 5 棵老橡树中心及近旁主要树干基座
    private static let rightPastureOakObstacles: [(x: Float, z: Float, r: Float)] = [
        ( 58.0, -68.0, 6.2),
        ( 71.0, -78.0, 5.0),
        ( 49.0, -82.0, 4.8),
        ( 94.0, -64.0, 5.4),
        (114.0, -88.0, 5.4),
    ]

    private static let herdSpecs: [AnimalSpec] = {
        var specs: [AnimalSpec] = []
        var idSeq = 0

        func addGroup(count: Int, species: Float, center: SIMD2<Float>, radius: Float, isFar: Bool, scaleRange: ClosedRange<Float>) {
            for k in 0..<count {
                let h1 = SonomaNoise.hash2i(Int32(idSeq), 11, seed: 6101)
                let h2 = SonomaNoise.hash2i(Int32(idSeq), 29, seed: 6121)
                let h3 = SonomaNoise.hash2i(Int32(idSeq), 47, seed: 6143)
                let cycle = 26.0 + h1 * 18.0
                let phase = h2 * cycle + Float(k) * 3.7
                let scale = scaleRange.lowerBound + h3 * (scaleRange.upperBound - scaleRange.lowerBound)
                specs.append(AnimalSpec(
                    id: idSeq,
                    speciesFlag: species,
                    homeCenter: center,
                    wanderRadius: radius,
                    isFarMeadow: isFar,
                    cycleDuration: cycle,
                    phaseOffset: phase,
                    scale: scale,
                    coatVariant: h1
                ))
                idSeq += 1
            }
        }

        // 右下牧场西翼牛群 (5)、东翼牛群 (4) + 远中景第 3 叠绿草甸牛群 (11) = 20 头牛
        addGroup(count: 5,  species: 0.0, center: SIMD2<Float>( 74.0, -88.0), radius: 22.0, isFar: false, scaleRange: 0.92...1.12)
        addGroup(count: 4,  species: 0.0, center: SIMD2<Float>(124.0, -24.0), radius: 24.0, isFar: false, scaleRange: 0.92...1.10)
        addGroup(count: 11, species: 0.0, center: SIMD2<Float>(-8.0,  592.0), radius: 48.0, isFar: true,  scaleRange: 0.94...1.14)

        // 右下牧场近前羊群 (7) + 中坡羊群 (7) = 14 只羊
        addGroup(count: 7, species: 1.0, center: SIMD2<Float>(66.0, -124.0), radius: 18.0, isFar: false, scaleRange: 0.88...1.10)
        addGroup(count: 7, species: 1.0, center: SIMD2<Float>(98.0,  -42.0), radius: 20.0, isFar: false, scaleRange: 0.88...1.10)

        return specs
    }()

    public static func simulate(windTime: Float) -> HerdSnapshot {
        var cattle: [SonomaLivestockInstance] = []
        var sheep: [SonomaLivestockInstance] = []
        cattle.reserveCapacity(20)
        sheep.reserveCapacity(14)

        for spec in herdSpecs {
            let inst = evaluateAnimal(spec, windTime: windTime)
            if spec.speciesFlag < 0.5 {
                cattle.append(inst)
            } else {
                sheep.append(inst)
            }
        }
        return HerdSnapshot(cattle: cattle, sheep: sheep)
    }

    private static func evaluateAnimal(_ spec: AnimalSpec, windTime: Float) -> SonomaLivestockInstance {
        let localT = max(0.0, windTime) + spec.phaseOffset
        let cycleIdx = Int(floor(localT / spec.cycleDuration))
        let u = (localT / spec.cycleDuration) - Float(cycleIdx)

        let p0 = waypoint(for: spec, cycleIndex: cycleIdx)
        let p1 = waypoint(for: spec, cycleIndex: cycleIdx + 1)
        let p2 = waypoint(for: spec, cycleIndex: cycleIdx + 2)

        let dir01 = p1 - p0
        let yaw01 = simd_length_squared(dir01) > 1e-4 ? atan2(dir01.x, dir01.y) : 0.0
        let dir12 = p2 - p1
        let yaw12 = simd_length_squared(dir12) > 1e-4 ? atan2(dir12.x, dir12.y) : yaw01

        let posXZ: SIMD2<Float>
        let yaw: Float
        let moveSpeedNorm: Float
        let grazeAmount: Float

        if u < 0.36 {
            // 缓步从 p0 走往 p1（五次平滑起停）
            let s = smootherstep(0.0, 0.36, u)
            posXZ = simd_mix(p0, p1, SIMD2<Float>(repeating: s))
            yaw = yaw01
            moveSpeedNorm = sin(min(1.0, max(0.0, u / 0.36)) * .pi)
            grazeAmount = 0.0
        } else if u < 0.43 {
            // 到达停稳并低头吃草
            posXZ = p1
            yaw = yaw01
            moveSpeedNorm = 0.0
            grazeAmount = smoothstep(0.36, 0.43, u)
        } else if u < 0.90 {
            // 低头专心吃草，伴有轻微自然啃草点头
            posXZ = p1
            yaw = yaw01
            moveSpeedNorm = 0.0
            let nibble = 0.08 * sin((u - 0.43) * 28.0 + Float(spec.id) * 1.7)
            grazeAmount = min(1.0, max(0.78, 0.92 + nibble))
        } else {
            // 吃饱抬头并提前平滑转向下一段朝向 p1 -> p2
            posXZ = p1
            let turnT = smoothstep(0.90, 1.00, u)
            yaw = lerpAngle(yaw01, yaw12, t: turnT)
            moveSpeedNorm = 0.0
            grazeAmount = 1.0 - smoothstep(0.90, 0.96, u)
        }

        // 按前后蹄间距采集精确地形高程与沿纵轴坡度俯仰角
        let fwdXZ = SIMD2<Float>(sin(yaw), cos(yaw))
        let probeHalf: Float = (spec.speciesFlag < 0.5 ? 0.72 : 0.40) * spec.scale
        let pf = posXZ + fwdXZ * probeHalf
        let pb = posXZ - fwdXZ * probeHalf
        let hFront = SonomaTerrainBuilder.terrainHeight(x: pf.x, z: pf.y)
        let hBack  = SonomaTerrainBuilder.terrainHeight(x: pb.x, z: pb.y)
        let groundY = 0.5 * (hFront + hBack) - 0.02
        let slopePitch = max(-0.48, min(0.48, atan2(hFront - hBack, 2.0 * probeHalf)))

        let stepDist = simd_distance(p0, p1)
        let walkProgress = min(1.0, max(0.0, u / 0.36))
        let gaitPhase = Float(cycleIdx) * 12.0 + walkProgress * stepDist * (spec.speciesFlag < 0.5 ? 3.2 : 4.8)

        return SonomaLivestockInstance(
            position: SIMD3<Float>(posXZ.x, groundY, posXZ.y),
            scale: spec.scale,
            yaw: yaw,
            slopePitch: slopePitch,
            gaitPhase: gaitPhase,
            grazeAmount: grazeAmount,
            moveSpeedNorm: moveSpeedNorm,
            coatVariant: spec.coatVariant,
            speciesFlag: spec.speciesFlag
        )
    }

    private static func waypoint(for spec: AnimalSpec, cycleIndex: Int) -> SIMD2<Float> {
        let seedBase = Int32(spec.id * 97 + cycleIndex * 31)
        for attempt in 0..<12 {
            let r1 = SonomaNoise.hash2i(seedBase + Int32(attempt * 13), 3, seed: 6203)
            let r2 = SonomaNoise.hash2i(seedBase + Int32(attempt * 17), 7, seed: 6217)
            let ang = r1 * 2.0 * .pi
            let dist = sqrt(r2) * spec.wanderRadius
            let cand = spec.homeCenter + SIMD2<Float>(cos(ang) * dist, sin(ang) * dist * 0.85)
            if isSafePasturePoint(cand, isFarMeadow: spec.isFarMeadow) {
                return cand
            }
        }
        return spec.homeCenter
    }

    private static func isSafePasturePoint(_ p: SIMD2<Float>, isFarMeadow: Bool) -> Bool {
        if SonomaTerrainBuilder.mainVineyardMask(x: p.x, z: p.y) > 0.01 { return false }
        if SonomaTerrainBuilder.upperVineyardMask(x: p.x, z: p.y) > 0.01 { return false }
        if SonomaTerrainBuilder.terrainNormal(x: p.x, z: p.y).y < 0.70 { return false }

        if isFarMeadow {
            let meadowMask = SonomaNoise.gaussian2D(p.x, p.y, cx: -6.0, cz: 635.0, rx: 175.0, rz: 155.0, angle: 0.06)
            return meadowMask > 0.45
        } else {
            if p.x < SonomaTerrainBuilder.fencePathX(z: p.y) + 5.5 { return false }
            if p.x > 160.0 || p.y < -172.0 || p.y > 38.0 { return false }
            for obs in rightPastureOakObstacles {
                if hypot(p.x - obs.x, p.y - obs.z) < obs.r { return false }
            }
            return true
        }
    }

    @inline(__always)
    private static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - e0) / (e1 - e0)))
        return t * t * (3.0 - 2.0 * t)
    }

    @inline(__always)
    private static func smootherstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - e0) / (e1 - e0)))
        return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
    }

    @inline(__always)
    private static func lerpAngle(_ a: Float, _ b: Float, t: Float) -> Float {
        var diff = (b - a).truncatingRemainder(dividingBy: 2.0 * .pi)
        if diff > .pi { diff -= 2.0 * .pi }
        if diff < -.pi { diff += 2.0 * .pi }
        return a + diff * t
    }
}
