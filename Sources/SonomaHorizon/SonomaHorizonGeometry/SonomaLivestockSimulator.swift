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
        let shelterMid: SIMD2<Float>
        let shelterTarget: SIMD2<Float>
        let shelterCurveLen: Float
        let commuteElLow: Float
        let commuteElSpan: Float
    }

    // 避让右下牧场 5 棵老谷橡树、18 组风化裸岩聚落、2 根倒伏枯木与 2 处高密灌丛核心（对齐 SonomaForestBuilder / SonomaForegroundDetailBuilder）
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
        // 2 根近景风化倒伏枯木 + 2 处高灌丛核心
        ( 82.0, -138.0, 4.6), (114.0,  -82.0, 4.2),
        (122.0,  -16.0, 4.6), (138.0,  -88.0, 4.4),
    ]

    private static let herdSpecs: [AnimalSpec] = {
        var specs: [AnimalSpec] = []
        var placedCenters: [SIMD2<Float>] = []
        var idSeq = 0

        func addGroup(
            count: Int,
            species: Float,
            center: SIMD2<Float>,
            groupRadius: Float,
            stepRadius: Float,
            isFar: Bool,
            scaleRange: ClosedRange<Float>
        ) {
            let minAnchorSpacing: Float = isFar ? 7.5 : (species < 0.5 ? 5.2 : 3.8)
            for k in 0..<count {
                let h1 = SonomaNoise.hash2i(Int32(idSeq), 11, seed: 6101)
                let h2 = SonomaNoise.hash2i(Int32(idSeq), 29, seed: 6121)
                let h3 = SonomaNoise.hash2i(Int32(idSeq), 47, seed: 6143)
                let cycle = 26.0 + h1 * 18.0
                let phase = h2 * cycle + Float(k) * 3.7
                let scale = scaleRange.lowerBound + h3 * (scaleRange.upperBound - scaleRange.lowerBound)

                // 为每个个体分配完全位于障碍净空之外的独立安全草地圆盘，使圆盘内任意两点直线漫步天然无穿石且步速悠闲（~0.35-0.65m/s）
                var chosenAnchor = center
                for attempt in 0..<96 {
                    let cand: SIMD2<Float>
                    if attempt == 0 && k == 0 {
                        cand = center
                    } else if attempt < 24 {
                        let frac = sqrt((Float(k) + 0.5 + Float(attempt) * 0.35) / Float(max(count + 6, 1)))
                        let rDist = min(groupRadius, frac * groupRadius * 0.92)
                        let ang = Float(k * 7 + attempt) * 2.3999632 + species * 1.15
                        cand = center + SIMD2<Float>(cos(ang) * rDist, sin(ang) * rDist * 0.88)
                    } else {
                        let u1 = SonomaNoise.hash2i(Int32(idSeq * 131 + attempt), 5, seed: 6163)
                        let u2 = SonomaNoise.hash2i(Int32(idSeq * 131 + attempt), 19, seed: 6173)
                        let ang = u1 * 2.0 * .pi
                        let rDist = sqrt(u2) * groupRadius * 1.15
                        cand = center + SIMD2<Float>(cos(ang) * rDist, sin(ang) * rDist * 0.90)
                    }

                    guard isSafeGrazingDisk(center: cand, radius: stepRadius, isFarMeadow: isFar) else { continue }
                    let tooClose = placedCenters.contains { simd_distance($0, cand) < minAnchorSpacing }
                    if !tooClose || attempt >= 64 {
                        chosenAnchor = cand
                        break
                    }
                }
                placedCenters.append(chosenAnchor)

                let corridor = buildSafeShelterCorridor(
                    from: chosenAnchor,
                    stepRadius: stepRadius,
                    isFar: isFar,
                    seedId: idSeq
                )
                let shelterCurveLen = simd_distance(chosenAnchor, corridor.mid) + simd_distance(corridor.mid, corridor.target)
                // 质数步长均匀置换 34 个个体仰角槽位，使各片区牛羊在 [-2.00°, +4.50°] 窗口内自然分批错峰归圈/出栏
                let permSlot = (idSeq * 11) % 34
                let slotNorm = (Float(permSlot) + 0.15 + 0.70 * h2) / 34.0
                let commuteElLow = -2.00 + slotNorm * 5.35

                specs.append(AnimalSpec(
                    id: idSeq,
                    speciesFlag: species,
                    homeCenter: chosenAnchor,
                    wanderRadius: stepRadius,
                    isFarMeadow: isFar,
                    cycleDuration: cycle,
                    phaseOffset: phase,
                    scale: scale,
                    coatVariant: h1,
                    shelterMid: corridor.mid,
                    shelterTarget: corridor.target,
                    shelterCurveLen: shelterCurveLen,
                    commuteElLow: commuteElLow,
                    commuteElSpan: 1.15
                ))
                idSeq += 1
            }
        }

        // 右下牧场西翼牛群 (5)、东翼牛群 (4) + 远中景第 3 叠绿草甸牛群 (11) = 20 头牛
        addGroup(count: 5,  species: 0.0, center: SIMD2<Float>( 74.0, -88.0), groupRadius: 24.0, stepRadius: 3.3, isFar: false, scaleRange: 0.92...1.12)
        addGroup(count: 4,  species: 0.0, center: SIMD2<Float>(124.0, -28.0), groupRadius: 24.0, stepRadius: 3.3, isFar: false, scaleRange: 0.92...1.10)
        addGroup(count: 11, species: 0.0, center: SIMD2<Float>(-8.0,  592.0), groupRadius: 52.0, stepRadius: 3.6, isFar: true,  scaleRange: 0.94...1.14)

        // 右下牧场近前羊群 (7) + 中坡羊群 (7) = 14 只羊
        addGroup(count: 7, species: 1.0, center: SIMD2<Float>(68.0, -134.0), groupRadius: 20.0, stepRadius: 2.8, isFar: false, scaleRange: 0.88...1.10)
        addGroup(count: 7, species: 1.0, center: SIMD2<Float>(98.0,  -42.0), groupRadius: 22.0, stepRadius: 2.8, isFar: false, scaleRange: 0.88...1.10)

        return specs
    }()

    public static func simulate(
        windTime: Float,
        sunElevationDeg: Float = 20.0,
        walkCommute: Bool = false,
        isMorning: Bool = false
    ) -> HerdSnapshot {
        let safeSunEl = sunElevationDeg.isFinite ? sunElevationDeg : 20.0
        if walkCommute && safeSunEl <= -2.0 {
            return HerdSnapshot(cattle: [], sheep: [])
        }

        var cattle: [SonomaLivestockInstance] = []
        var sheep: [SonomaLivestockInstance] = []
        cattle.reserveCapacity(20)
        sheep.reserveCapacity(14)

        for spec in herdSpecs {
            guard let inst = evaluateAnimal(
                spec,
                windTime: windTime,
                sunElevationDeg: safeSunEl,
                walkCommute: walkCommute,
                isMorning: isMorning
            ) else {
                continue
            }
            if spec.speciesFlag < 0.5 {
                cattle.append(inst)
            } else {
                sheep.append(inst)
            }
        }
        return HerdSnapshot(cattle: cattle, sheep: sheep)
    }

    private static func evaluateAnimal(
        _ spec: AnimalSpec,
        windTime: Float,
        sunElevationDeg: Float,
        walkCommute: Bool,
        isMorning: Bool
    ) -> SonomaLivestockInstance? {
        if walkCommute && sunElevationDeg <= spec.commuteElLow {
            return nil
        }

        let safeWind = windTime.isFinite ? max(0.0, windTime) : 0.0
        let totalCycles = (Double(safeWind) + Double(spec.phaseOffset)) / Double(spec.cycleDuration)
        let cycleFloor = floor(totalCycles)
        let cycleIdx = Int(cycleFloor)
        let u = Float(totalCycles - cycleFloor)

        let p0 = waypoint(for: spec, cycleIndex: cycleIdx)
        let p1 = waypoint(for: spec, cycleIndex: cycleIdx + 1)

        let dir01 = p1 - p0
        let yaw01 = simd_length_squared(dir01) > 1e-4 ? atan2(dir01.x, dir01.y) : 0.0

        let dayPosXZ: SIMD2<Float>
        let dayYaw: Float
        let dayMoveSpeedNorm: Float
        let dayGrazeAmount: Float

        if u < 0.36 {
            // 缓步从 p0 走往 p1（五次平滑起停；个体安全草地圆盘内凸性保证全段无障碍穿模与零跳变）
            let s = smootherstep(0.0, 0.36, u)
            dayPosXZ = simd_mix(p0, p1, SIMD2<Float>(repeating: s))
            dayYaw = yaw01
            dayMoveSpeedNorm = sin(min(1.0, max(0.0, u / 0.36)) * .pi)
            dayGrazeAmount = 0.0
        } else if u < 0.43 {
            // 到达停稳并低头吃草
            dayPosXZ = p1
            dayYaw = yaw01
            dayMoveSpeedNorm = 0.0
            dayGrazeAmount = SonomaNoise.smoothstep(0.36, 0.43, u)
        } else if u < 0.90 {
            // 低头专心吃草，伴有轻微自然啃草点头（两端平滑收口至 1.0 消除相位衔接跳变）
            dayPosXZ = p1
            dayYaw = yaw01
            dayMoveSpeedNorm = 0.0
            let edgeEnv = SonomaNoise.smoothstep(0.43, 0.49, u) * (1.0 - SonomaNoise.smoothstep(0.84, 0.90, u))
            let nibble = 0.08 * (1.0 - sin((u - 0.43) * 28.0 + Float(spec.id) * 1.7))
            dayGrazeAmount = min(1.0, max(0.78, 1.0 - edgeEnv * nibble))
        } else {
            // 吃饱抬头并提前平滑转向下一段朝向 p1 -> p2
            let p2 = waypoint(for: spec, cycleIndex: cycleIdx + 2)
            let dir12 = p2 - p1
            let yaw12 = simd_length_squared(dir12) > 1e-4 ? atan2(dir12.x, dir12.y) : yaw01
            dayPosXZ = p1
            let turnT = SonomaNoise.smoothstep(0.90, 1.00, u)
            dayYaw = lerpAngle(yaw01, yaw12, t: turnT)
            dayMoveSpeedNorm = 0.0
            dayGrazeAmount = 1.0 - SonomaNoise.smoothstep(0.90, 0.96, u)
        }

        let stepDist = simd_distance(p0, p1)
        let strideFreq: Float = spec.speciesFlag < 0.5 ? 3.2 : 4.8
        let cycleTurns = max(1.0, (stepDist * strideFreq / (2.0 * .pi)).rounded())
        let dayGaitPhase = smootherstep(0.0, 0.36, u) * cycleTurns * 2.0 * .pi

        let posXZ: SIMD2<Float>
        let yaw: Float
        let moveSpeedNorm: Float
        let grazeAmount: Float
        let gaitPhase: Float
        let opacity: Float

        let elHigh = spec.commuteElLow + spec.commuteElSpan
        if walkCommute && sunElevationDeg < elHigh {
            // 晨昏归圈/出栏漫步：沿预校验无障碍二次贝塞尔走廊平滑行进
            let w = min(1.0, max(0.0, (elHigh - sunElevationDeg) / spec.commuteElSpan))
            let s = smootherstep(0.0, 1.0, w)
            let omt = 1.0 - s
            posXZ = omt * omt * dayPosXZ + 2.0 * omt * s * spec.shelterMid + s * s * spec.shelterTarget

            let tangent = 2.0 * omt * (spec.shelterMid - dayPosXZ) + 2.0 * s * (spec.shelterTarget - spec.shelterMid)
            let travelDir = isMorning ? -tangent : tangent
            let commuteYaw = simd_length_squared(travelDir) > 1e-5 ? atan2(travelDir.x, travelDir.y) : dayYaw
            let turnBlend = SonomaNoise.smoothstep(0.0, 0.08, w)
            yaw = lerpAngle(dayYaw, commuteYaw, t: turnBlend)

            let commuteSpeed = max(0.25, sin(w * .pi))
            moveSpeedNorm = dayMoveSpeedNorm + (commuteSpeed - dayMoveSpeedNorm) * SonomaNoise.smoothstep(0.0, 0.06, w)
            grazeAmount = dayGrazeAmount * (1.0 - SonomaNoise.smoothstep(0.0, 0.06, w))

            let signedArc = (isMorning ? -s : s) * spec.shelterCurveLen * strideFreq
            gaitPhase = dayGaitPhase + signedArc
            opacity = w > 0.82 ? (1.0 - SonomaNoise.smoothstep(0.82, 1.0, w)) : 1.0
        } else {
            posXZ = dayPosXZ
            yaw = dayYaw
            moveSpeedNorm = dayMoveSpeedNorm
            grazeAmount = dayGrazeAmount
            gaitPhase = dayGaitPhase
            opacity = 1.0
        }

        // 按前后蹄间距采集精确地形高程与沿纵轴坡度俯仰角
        let fwdXZ = SIMD2<Float>(sin(yaw), cos(yaw))
        let probeHalf: Float = (spec.speciesFlag < 0.5 ? 0.72 : 0.40) * spec.scale
        let pf = posXZ + fwdXZ * probeHalf
        let pb = posXZ - fwdXZ * probeHalf
        let hFront  = SonomaTerrainBuilder.terrainHeight(x: pf.x, z: pf.y)
        let hBack   = SonomaTerrainBuilder.terrainHeight(x: pb.x, z: pb.y)
        let hCenter = SonomaTerrainBuilder.terrainHeight(x: posXZ.x, z: posXZ.y)
        let groundY = min(hCenter + 0.20, max(0.5 * (hFront + hBack) - 0.02, hCenter - 0.14))
        let slopePitch = max(-0.48, min(0.48, atan2(hFront - hBack, 2.0 * probeHalf)))

        return SonomaLivestockInstance(
            position: SIMD3<Float>(posXZ.x, groundY, posXZ.y),
            scale: spec.scale,
            yaw: yaw,
            slopePitch: slopePitch,
            gaitPhase: gaitPhase,
            grazeAmount: grazeAmount,
            moveSpeedNorm: moveSpeedNorm,
            coatVariant: spec.coatVariant,
            speciesFlag: spec.speciesFlag,
            opacity: opacity
        )
    }

    private static func buildSafeShelterCorridor(
        from anchor: SIMD2<Float>,
        stepRadius: Float,
        isFar: Bool,
        seedId: Int
    ) -> (mid: SIMD2<Float>, target: SIMD2<Float>) {
        let h1 = SonomaNoise.hash2i(Int32(seedId), 61, seed: 6301)
        let h2 = SonomaNoise.hash2i(Int32(seedId), 73, seed: 6311)
        let h3 = SonomaNoise.hash2i(Int32(seedId), 89, seed: 6323)

        if isFar {
            let targetX: Float = anchor.x < 0.0 ? (-124.0 - h2 * 10.0) : (116.0 + h2 * 10.0)
            let target = SIMD2<Float>(targetX, anchor.y + (h3 - 0.5) * 28.0)
            let mid = 0.5 * (anchor + target) + SIMD2<Float>(0.0, (h1 - 0.5) * 14.0)
            return (mid, target)
        }

        let baseTarget: SIMD2<Float>
        if anchor.y < -105.0 {
            baseTarget = SIMD2<Float>(186.0 + h2 * 10.0, -148.0 + (h3 - 0.5) * 18.0)
        } else {
            baseTarget = SIMD2<Float>(178.0 + h2 * 10.0, min(30.0, max(-105.0, anchor.y + (h3 - 0.5) * 24.0)))
        }

        func isCorridorClear(mid: SIMD2<Float>, target: SIMD2<Float>, extraPad: Float) -> Bool {
            let sampleCount = 64
            for i in 0...sampleCount {
                let s = Float(i) / Float(sampleCount)
                let omt = 1.0 - s
                let p = omt * omt * anchor + 2.0 * omt * s * mid + s * s * target
                // 三角不等式上界：任意白昼位置距 anchor <= stepRadius，故实际曲线与基准曲线偏差 <= (1-s)^2 * stepRadius
                let startMargin = omt * omt * stepRadius
                let obsPad = extraPad + 0.14 * min(1.0, s * 6.0)

                if p.x <= SonomaTerrainBuilder.fencePathX(z: p.y) + 5.2 + startMargin {
                    return false
                }
                if SonomaTerrainBuilder.mainVineyardMask(x: p.x, z: p.y) >= 0.02 {
                    return false
                }
                if SonomaTerrainBuilder.upperVineyardMask(x: p.x, z: p.y) >= 0.02 {
                    return false
                }
                for obs in rightPastureObstacles {
                    let reqR = obs.r + startMargin + obsPad
                    let dx = p.x - obs.x
                    let dz = p.y - obs.z
                    if dx * dx + dz * dz < reqR * reqR {
                        return false
                    }
                }
            }
            return true
        }

        let zShifts: [Float] = [0, -10, 10, -20, 20, -32, 32, -45, 45, -60, 60]
        let latShifts: [Float] = [0, -8, 8, -16, 16, -24, 24, -34, 34, -46, 46, -58, 58]
        let jitterLat = (h1 - 0.5) * 5.0

        for zOff in zShifts {
            let candTarget = SIMD2<Float>(baseTarget.x, min(32.0, max(-168.0, baseTarget.y + zOff)))
            let chord = candTarget - anchor
            let chordLen = max(simd_length(chord), 1.0)
            let perp = SIMD2<Float>(-chord.y / chordLen, chord.x / chordLen)
            for latOff in latShifts {
                let candMid = 0.5 * (anchor + candTarget) + perp * (latOff + jitterLat)
                if isCorridorClear(mid: candMid, target: candTarget, extraPad: 0.22) {
                    return (candMid, candTarget)
                }
            }
        }

        // 宽域保底搜索（确保极端起点也能找到 100% 无障碍归牧走廊）
        for tz in stride(from: Float(-168.0), through: 32.0, by: 12.0) {
            let candTarget = SIMD2<Float>(186.0, tz)
            let chord = candTarget - anchor
            let chordLen = max(simd_length(chord), 1.0)
            let perp = SIMD2<Float>(-chord.y / chordLen, chord.x / chordLen)
            for latOff in stride(from: Float(-72.0), through: 72.0, by: 9.0) {
                let candMid = 0.5 * (anchor + candTarget) + perp * latOff
                if isCorridorClear(mid: candMid, target: candTarget, extraPad: 0.08) {
                    return (candMid, candTarget)
                }
            }
        }

        return (0.5 * (anchor + baseTarget), baseTarget)
    }

    private static func waypoint(for spec: AnimalSpec, cycleIndex: Int) -> SIMD2<Float> {
        let seedBase = Int32(truncatingIfNeeded: spec.id &* 97 &+ cycleIndex &* 31)
        for attempt in 0..<16 {
            let r1 = SonomaNoise.hash2i(seedBase &+ Int32(attempt * 13), 3, seed: 6203)
            let r2 = SonomaNoise.hash2i(seedBase &+ Int32(attempt * 17), 7, seed: 6217)
            // 相邻周期沿个人草地片区准对向漫步（2.8m..6.8m 悠闲步幅）
            let ang = Float(spec.id) * 1.91 + Float(cycleIndex) * 2.35 + (r1 - 0.5) * 1.35 + Float(attempt) * 0.45
            let dist = (0.58 + 0.42 * r2) * spec.wanderRadius
            let cand = spec.homeCenter + SIMD2<Float>(cos(ang) * dist, sin(ang) * dist * 0.88)
            if isSafePasturePoint(cand, isFarMeadow: spec.isFarMeadow) {
                return cand
            }
        }
        return spec.homeCenter
    }

    private static func isSafeGrazingDisk(center: SIMD2<Float>, radius: Float, isFarMeadow: Bool) -> Bool {
        if !isFarMeadow {
            if center.x > 160.0 - radius || center.y < -172.0 + radius || center.y > 38.0 - radius { return false }
            if center.x < SonomaTerrainBuilder.fencePathX(z: center.y) + 5.5 + radius { return false }
            for obs in rightPastureObstacles {
                let clearR = obs.r + radius + 0.25
                let dx = center.x - obs.x
                let dz = center.y - obs.z
                if dx * dx + dz * dz < clearR * clearR { return false }
            }
        }
        let probes: [SIMD2<Float>] = [
            center,
            center + SIMD2<Float>( radius, 0),
            center + SIMD2<Float>(-radius, 0),
            center + SIMD2<Float>(0,  radius),
            center + SIMD2<Float>(0, -radius),
        ]
        for q in probes where !isSafePasturePoint(q, isFarMeadow: isFarMeadow) {
            return false
        }
        return true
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
                if dx * dx + dz * dz < obs.r * obs.r { return false }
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
