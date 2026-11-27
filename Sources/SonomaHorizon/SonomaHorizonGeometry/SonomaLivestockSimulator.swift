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

    // 避让右下牧场 5 棵老谷橡树、18 组风化裸岩聚落与 2 根倒伏红杉枯木（对齐 SonomaForestBuilder / SonomaForegroundDetailBuilder）
    public static let rightPastureObstacles: [(x: Float, z: Float, r: Float)] = [
        // 5 棵老谷橡树及低冠基座
        ( 58.0, -68.0, 6.4), ( 71.0, -78.0, 6.8), ( 49.0, -82.0, 5.4),
        ( 94.0, -64.0, 5.8), (114.0, -88.0, 5.8),
        // 18 组母子风化青苔裸岩聚落（含外围散落子伴生石）
        ( 72.0, -168.0, 7.1), ( 98.0, -152.0, 8.1), (126.0, -172.0, 6.5),
        ( 64.0, -118.0, 5.9), ( 92.0, -104.0, 7.5), (118.0, -115.0, 6.4),
        (145.0, -134.0, 7.8), ( 78.0,  -72.0, 6.2), (108.0,  -64.0, 7.2),
        (132.0,  -52.0, 6.6), ( 84.0,  -36.0, 5.6), ( 96.0,  -22.0, 5.4),
        ( 52.0, -182.0, 5.5), ( 48.0, -142.0, 5.1), ( 58.0,  -95.0, 5.3),
        ( 66.0,  -48.0, 5.0), ( 74.0,    2.0, 5.4), (154.0,  -94.0, 6.8),
        // 2 根近景风化倒伏枯木
        ( 82.0, -138.0, 4.6), (114.0,  -82.0, 4.2),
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

                // 按黄金角在牧群领地内分散个体锚点，避免同组牛羊扎堆重叠
                var subCenter = center
                if k > 0 {
                    let ringDist = radius * 0.46 * sqrt(Float(k) / Float(max(count - 1, 1)))
                    let goldenAng = Float(k) * 2.3999632 + species * 1.15
                    let cand = center + SIMD2<Float>(cos(goldenAng) * ringDist, sin(goldenAng) * ringDist * 0.85)
                    if isSafePasturePoint(cand, isFarMeadow: isFar) {
                        subCenter = cand
                    }
                }

                specs.append(AnimalSpec(
                    id: idSeq,
                    speciesFlag: species,
                    homeCenter: subCenter,
                    wanderRadius: radius * 0.82,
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
        addGroup(count: 7, species: 1.0, center: SIMD2<Float>(68.0, -134.0), radius: 18.0, isFar: false, scaleRange: 0.88...1.10)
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
        let safeWind = windTime.isFinite ? max(0.0, windTime) : 0.0
        let totalCycles = (Double(safeWind) + Double(spec.phaseOffset)) / Double(spec.cycleDuration)
        let cycleFloor = floor(totalCycles)
        let cycleIdx = Int(cycleFloor)
        let u = Float(totalCycles - cycleFloor)

        let p0 = waypoint(for: spec, cycleIndex: cycleIdx)
        let p1 = waypoint(for: spec, cycleIndex: cycleIdx + 1)

        let dir01 = p1 - p0
        let yaw01 = simd_length_squared(dir01) > 1e-4 ? atan2(dir01.x, dir01.y) : 0.0

        let posXZ: SIMD2<Float>
        let yaw: Float
        let moveSpeedNorm: Float
        let grazeAmount: Float

        if u < 0.36 {
            // 缓步从 p0 走往 p1（五次平滑起停，遇裸岩/树干自动弧形绕行）
            let s = smootherstep(0.0, 0.36, u)
            let rawPos = simd_mix(p0, p1, SIMD2<Float>(repeating: s))
            if spec.isFarMeadow {
                posXZ = rawPos
                yaw = yaw01
            } else {
                posXZ = deflectAroundObstacles(rawPos)
                let sPrev = max(0.0, s - 0.025)
                let sNext = min(1.0, s + 0.025)
                let pPrev = deflectAroundObstacles(simd_mix(p0, p1, SIMD2<Float>(repeating: sPrev)))
                let pNext = deflectAroundObstacles(simd_mix(p0, p1, SIMD2<Float>(repeating: sNext)))
                let tangent = pNext - pPrev
                yaw = simd_length_squared(tangent) > 1e-5 ? atan2(tangent.x, tangent.y) : yaw01
            }
            moveSpeedNorm = sin(min(1.0, max(0.0, u / 0.36)) * .pi)
            grazeAmount = 0.0
        } else if u < 0.43 {
            // 到达停稳并低头吃草
            posXZ = p1
            yaw = yaw01
            moveSpeedNorm = 0.0
            grazeAmount = SonomaNoise.smoothstep(0.36, 0.43, u)
        } else if u < 0.90 {
            // 低头专心吃草，伴有轻微自然啃草点头（两端平滑收口至 1.0 消除相位衔接跳变）
            posXZ = p1
            yaw = yaw01
            moveSpeedNorm = 0.0
            let edgeEnv = SonomaNoise.smoothstep(0.43, 0.49, u) * (1.0 - SonomaNoise.smoothstep(0.84, 0.90, u))
            let nibble = 0.08 * (1.0 - sin((u - 0.43) * 28.0 + Float(spec.id) * 1.7))
            grazeAmount = min(1.0, max(0.78, 1.0 - edgeEnv * nibble))
        } else {
            // 吃饱抬头并提前平滑转向下一段朝向 p1 -> p2
            let p2 = waypoint(for: spec, cycleIndex: cycleIdx + 2)
            let dir12 = p2 - p1
            let yaw12 = simd_length_squared(dir12) > 1e-4 ? atan2(dir12.x, dir12.y) : yaw01
            posXZ = p1
            let turnT = SonomaNoise.smoothstep(0.90, 1.00, u)
            yaw = lerpAngle(yaw01, yaw12, t: turnT)
            moveSpeedNorm = 0.0
            grazeAmount = 1.0 - SonomaNoise.smoothstep(0.90, 0.96, u)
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
        let gaitPhase = Float(cycleIdx & 1023) * 12.0 + walkProgress * stepDist * (spec.speciesFlag < 0.5 ? 3.2 : 4.8)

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
        let seedBase = Int32(truncatingIfNeeded: spec.id &* 97 &+ cycleIndex &* 31)
        for attempt in 0..<24 {
            let r1 = SonomaNoise.hash2i(seedBase &+ Int32(attempt * 13), 3, seed: 6203)
            let r2 = SonomaNoise.hash2i(seedBase &+ Int32(attempt * 17), 7, seed: 6217)
            let ang = r1 * 2.0 * .pi
            let dist = sqrt(r2) * spec.wanderRadius
            let cand = spec.homeCenter + SIMD2<Float>(cos(ang) * dist, sin(ang) * dist * 0.85)
            if isSafePasturePoint(cand, isFarMeadow: spec.isFarMeadow) {
                return cand
            }
        }
        return spec.homeCenter
    }

    private static func deflectAroundObstacles(_ p: SIMD2<Float>) -> SIMD2<Float> {
        var out = p
        for _ in 0..<2 {
            for obs in rightPastureObstacles {
                let dx = out.x - obs.x
                let dz = out.y - obs.z
                let d2 = dx * dx + dz * dz
                if d2 < obs.r * obs.r {
                    if d2 > 1e-4 {
                        let invD = obs.r / sqrt(d2)
                        out = SIMD2<Float>(obs.x + dx * invD, obs.z + dz * invD)
                    } else {
                        out = SIMD2<Float>(obs.x + obs.r, obs.z)
                    }
                }
            }
            let minX = SonomaTerrainBuilder.fencePathX(z: out.y) + 5.5
            if out.x < minX { out.x = minX }
        }
        return out
    }

    private static func isSafePasturePoint(_ p: SIMD2<Float>, isFarMeadow: Bool) -> Bool {
        if isFarMeadow {
            let meadowMask = SonomaNoise.gaussian2D(p.x, p.y, cx: -6.0, cz: 635.0, rx: 175.0, rz: 155.0, angle: 0.06)
            if meadowMask <= 0.45 { return false }
        } else {
            if p.x > 160.0 || p.y < -172.0 || p.y > 38.0 { return false }
            if p.x < SonomaTerrainBuilder.fencePathX(z: p.y) + 5.5 { return false }
            for obs in rightPastureObstacles {
                let dx = p.x - obs.x
                let dz = p.y - obs.z
                let clearR = obs.r + 0.4
                if dx * dx + dz * dz < clearR * clearR { return false }
            }
        }

        if SonomaTerrainBuilder.mainVineyardMask(x: p.x, z: p.y) > 0.01 { return false }
        if SonomaTerrainBuilder.upperVineyardMask(x: p.x, z: p.y) > 0.01 { return false }
        if SonomaTerrainBuilder.terrainNormal(x: p.x, z: p.y).y < 0.70 { return false }
        return true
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
