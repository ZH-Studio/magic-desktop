import Foundation
import simd

/// 索诺玛高精无闪烁混交森林构建器：
/// 采用「多叉分形锯齿羽枝几何面片（Feathered Serrated Bough Geometry）」+ 真实可见树枝木骨架，
/// 既彻底消灭椭球体块的“汉堡圆包感”，又无需 Alpha 镂空阈值跳变，在 4x MSAA 航拍运镜下 100% 丝滑零闪烁且 GPU 极速！
public enum SonomaForestBuilder {

    public struct ForestData: Sendable {
        public let nearRedwoodMesh: SonomaMeshAccumulator
        public let nearOakMesh: SonomaMeshAccumulator
        public let redwoodMesh: SonomaMeshAccumulator
        public let oakMesh: SonomaMeshAccumulator
        public let redwoodInstances: [SonomaTreeInstance]
        public let oakInstances: [SonomaTreeInstance]
    }

    public static func buildForest() -> ForestData {
        let nearRedwoodMesh = buildDetailedRedwoodPrototype(boughCount: 46, addWoodBranches: true)
        let nearOakMesh     = buildDetailedOakPrototype(sprayCount: 44, limbDetail: true)
        let redwoodMesh     = buildDetailedRedwoodPrototype(boughCount: 24, addWoodBranches: false)
        let oakMesh         = buildDetailedOakPrototype(sprayCount: 22, limbDetail: false)
        let (redwoods, oaks) = populateForestInstances()
        return ForestData(
            nearRedwoodMesh: nearRedwoodMesh,
            nearOakMesh: nearOakMesh,
            redwoodMesh: redwoodMesh,
            oakMesh: oakMesh,
            redwoodInstances: redwoods,
            oakInstances: oaks
        )
    }

    // MARK: - 海岸红杉 / 道格拉斯冷杉：苍劲红褐主干 + 侧生木枝 + 多叉锯齿羽状松针枝群（零圆包感、零闪烁！）

    private static func buildDetailedRedwoodPrototype(boughCount: Int, addWoodBranches: Bool) -> SonomaMeshAccumulator {
        var acc = SonomaMeshAccumulator(reserveVertices: boughCount * 22, reserveIndices: boughCount * 48)

        appendTaperedCylinder(
            baseCenter: SIMD3<Float>(0, -0.05, 0),
            topCenter: SIMD3<Float>(0, 0.92, 0),
            baseRadius: 0.033,
            topRadius: 0.007,
            sides: addWoodBranches ? 6 : 5,
            material: .treeTrunk,
            aoBottom: 0.08,
            aoTop: 0.28,
            into: &acc
        )

        let goldenAngle: Float = 2.3999632
        for i in 0..<boughCount {
            let fi = Float(i) / Float(max(boughCount - 1, 1))
            let y0 = 0.07 + pow(fi, 0.92) * 0.83
            let az = Float(i) * goldenAngle + (SonomaNoise.hash2i(Int32(i), 7, seed: 503) - 0.5) * 0.30

            let jitter = 0.76 + 0.54 * SonomaNoise.hash2i(Int32(i), 19, seed: 521)
            let env = pow(1.0 - fi * 0.74, 0.66) * jitter
            let boughLen = 0.38 * env + 0.062
            let halfW = boughLen * 0.58

            let pitch = (-0.10 + fi * 0.66) + (jitter - 1.0) * 0.22
            let roll  = (SonomaNoise.hash2i(Int32(i), 31, seed: 547) - 0.5) * 0.58

            if addWoodBranches && i % 2 == 0 && fi < 0.82 {
                let bEnd = SIMD3<Float>(cos(az) * boughLen * 0.62, y0 + sin(pitch) * boughLen * 0.45, sin(az) * boughLen * 0.62)
                appendTaperedCylinder(
                    baseCenter: SIMD3<Float>(0, y0, 0),
                    topCenter: bEnd,
                    baseRadius: 0.010 * env + 0.003,
                    topRadius: 0.003,
                    sides: 4,
                    material: .treeTrunk,
                    aoBottom: 0.10,
                    aoTop: 0.22,
                    into: &acc
                )
            }

            // 每根侧枝由 3 片呈品字形分叉的尖叶羽片（Trifurcated Needle Fronds）构成参差细碎的真针叶几何剪影！
            appendTrifurcatedNeedleSpray(
                origin: SIMD3<Float>(0, y0, 0),
                azimuth: az,
                pitch: pitch,
                roll: roll,
                length: boughLen,
                halfWidth: halfW,
                canopyCenter: SIMD3<Float>(0, 0.48, 0),
                heightNorm: fi,
                material: .redwoodFoliage,
                seed: UInt32(700 + i * 23),
                into: &acc
            )
        }

        // 顶端 6 簇参差耸立的细碎针叶导梢
        for k in 0..<6 {
            let az = Float(k) * (2.0 * .pi / 6.0) + 0.2
            appendTrifurcatedNeedleSpray(
                origin: SIMD3<Float>(0, 0.82 + Float(k % 3) * 0.03, 0),
                azimuth: az,
                pitch: 1.22 - Float(k % 2) * 0.18,
                roll: 0.18,
                length: 0.17,
                halfWidth: 0.075,
                canopyCenter: SIMD3<Float>(0, 0.58, 0),
                heightNorm: 0.97,
                material: .redwoodFoliage,
                seed: UInt32(960 + k * 13),
                into: &acc
            )
        }

        return acc
    }

    // MARK: - 加州谷橡树 / 月桂 / 多物种灌丛：二级扭曲虬枝 + 多叉锯齿碎叶枝簇（通透细腻零土豆圆球！）

    private static func buildDetailedOakPrototype(sprayCount: Int, limbDetail: Bool) -> SonomaMeshAccumulator {
        var acc = SonomaMeshAccumulator(reserveVertices: sprayCount * 22, reserveIndices: sprayCount * 48)

        appendTaperedCylinder(
            baseCenter: SIMD3<Float>(0, -0.05, 0),
            topCenter: SIMD3<Float>(0.02, 0.29, -0.01),
            baseRadius: 0.056,
            topRadius: 0.035,
            sides: limbDetail ? 6 : 5,
            material: .treeTrunk,
            aoBottom: 0.08,
            aoTop: 0.18,
            into: &acc
        )

        let limbs: [(SIMD3<Float>, SIMD3<Float>, Float)] = [
            (SIMD3<Float>(0.01, 0.24, 0.00), SIMD3<Float>(-0.25, 0.50,  0.10), 0.014),
            (SIMD3<Float>(0.02, 0.25, 0.00), SIMD3<Float>( 0.27, 0.48, -0.09), 0.014),
            (SIMD3<Float>(0.00, 0.26, 0.01), SIMD3<Float>( 0.05, 0.55,  0.23), 0.013),
            (SIMD3<Float>(0.01, 0.24,-0.01), SIMD3<Float>(-0.08, 0.49, -0.23), 0.013),
            (SIMD3<Float>(0.00, 0.27, 0.00), SIMD3<Float>(-0.14, 0.62, -0.06), 0.011),
            (SIMD3<Float>(0.01, 0.27, 0.00), SIMD3<Float>( 0.15, 0.60,  0.08), 0.011),
        ]
        let limbLimit = limbDetail ? limbs.count : 4
        for i in 0..<limbLimit {
            let l = limbs[i]
            appendTaperedCylinder(baseCenter: l.0, topCenter: l.1, baseRadius: 0.024, topRadius: l.2, sides: 4, material: .treeTrunk, aoBottom: 0.10, aoTop: 0.18, into: &acc)
        }

        let canopyCenter = SIMD3<Float>(0, 0.46, 0)
        let goldenAngle: Float = 2.3999632
        for i in 0..<sprayCount {
            let fi = Float(i) / Float(max(sprayCount - 1, 1))
            let az = Float(i) * goldenAngle
            let elev = -0.18 + pow(fi, 0.80) * 1.54
            let roll = (SonomaNoise.hash2i(Int32(i), 23, seed: 613) - 0.5) * 1.6
            let jitter = 0.78 + 0.44 * SonomaNoise.hash2i(Int32(i), 41, seed: 631)

            let dir = SIMD3<Float>(cos(az) * cos(elev), sin(elev), sin(az) * cos(elev))
            let origin = canopyCenter + dir * SIMD3<Float>(0.11, 0.07, 0.11)
            let len: Float = (0.34 - 0.07 * fi) * jitter

            appendTrifurcatedNeedleSpray(
                origin: origin,
                azimuth: az,
                pitch: elev * 0.75,
                roll: roll,
                length: len,
                halfWidth: len * 0.72,
                canopyCenter: canopyCenter,
                heightNorm: min(0.96, max(0.16, 0.28 + sin(elev) * 0.68)),
                material: .oakFoliage,
                seed: UInt32(1100 + i * 31),
                into: &acc
            )
        }

        return acc
    }

    /// 三分叉五尖齿立体枝叶束（1 枝生出中主羽 + 左斜小羽 + 右斜小羽共 3 枚微拱菱形尖叶簇，正反双面平滑球冠法线）：
    /// 几何剪影本身就像分叉松针/碎树叶般参差破碎，完全无需 Alpha 丢弃即可呈现细腻枝梢并在 4x MSAA 运镜下 100% 零闪烁！
    private static func appendTrifurcatedNeedleSpray(
        origin: SIMD3<Float>,
        azimuth: Float,
        pitch: Float,
        roll: Float,
        length: Float,
        halfWidth: Float,
        canopyCenter: SIMD3<Float>,
        heightNorm: Float,
        material: SonomaMaterial,
        seed: UInt32,
        into acc: inout SonomaMeshAccumulator
    ) {
        let subFronds: [(yawOff: Float, pitchOff: Float, startT: Float, lenScale: Float, widScale: Float)] = [
            ( 0.00,  0.00, 0.00, 1.00, 0.52), // 中央主松针/叶簇舌
            (-0.46,  0.08, 0.22, 0.74, 0.46), // 左侧分叉侧羽束
            ( 0.46, -0.06, 0.26, 0.72, 0.46), // 右侧分叉侧羽束
        ]

        let innerAO = max(0.08, 0.12 + 0.34 * pow(heightNorm, 1.35))
        let outerAO = min(1.0, 0.66 + 0.34 * pow(heightNorm, 0.70))

        for (fIdx, fr) in subFronds.enumerated() {
            let az = azimuth + fr.yawOff
            let pt = pitch + fr.pitchOff
            let ca = cos(az), sa = sin(az)
            let cp = cos(pt), sp = sin(pt)
            let fwd = SIMD3<Float>(ca * cp, sp, sa * cp)
            let hRight = SIMD3<Float>(-sa, 0, ca)
            let bUp = simd_cross(fwd, hRight)

            let cr = cos(roll + Float(fIdx - 1) * 0.22), sr = sin(roll + Float(fIdx - 1) * 0.22)
            let side = hRight * cr + bUp * sr
            let archUp = simd_normalize(-hRight * sr + bUp * cr)

            let subLen = length * fr.lenScale
            let subW   = halfWidth * fr.widScale
            let pBase  = origin + fwd * (length * fr.startT)
            let pMidL  = pBase + fwd * (subLen * 0.48) - side * subW + archUp * (subW * 0.22)
            let pMidR  = pBase + fwd * (subLen * 0.48) + side * subW + archUp * (subW * 0.22)
            let droop: Float = material == .redwoodFoliage ? -0.09 : -0.05
            let pTip   = pBase + fwd * subLen + SIMD3<Float>(0, subLen * droop, 0)

            func smoothCrownN(_ pos: SIMD3<Float>, upBias: Float) -> SIMD3<Float> {
                let radial = pos - canopyCenter
                let rN = simd_length(radial) > 1e-4 ? simd_normalize(radial) : SIMD3<Float>(0, 1, 0)
                return simd_normalize(rN * 0.78 + archUp * (0.22 * upBias) + SIMD3<Float>(0, 0.24, 0))
            }

            let vSeed = min(0.95, heightNorm * 0.82 + SonomaNoise.hash2i(Int32(seed), Int32(fIdx), seed: 777) * 0.14)
            let midAO = (innerAO + outerAO) * 0.52

            // 正面与背面（背面略暗，立体双面封闭感）
            for back in [false, true] {
                let shade: Float = back ? 0.68 : 1.0
                let upSgn: Float = back ? -1.0 : 1.0
                let base = UInt32(acc.vertices.count)
                acc.vertices.append(SonomaVertex(position: pBase, normal: smoothCrownN(pBase, upBias: upSgn), uv: SIMD2<Float>(0.5, 0.0), material: material, variant: vSeed, ao: innerAO * shade))
                acc.vertices.append(SonomaVertex(position: pMidL, normal: smoothCrownN(pMidL, upBias: upSgn), uv: SIMD2<Float>(0.0, 0.5), material: material, variant: vSeed, ao: midAO * shade))
                acc.vertices.append(SonomaVertex(position: pTip,  normal: smoothCrownN(pTip,  upBias: upSgn), uv: SIMD2<Float>(0.5, 1.0), material: material, variant: vSeed, ao: outerAO * shade))
                acc.vertices.append(SonomaVertex(position: pMidR, normal: smoothCrownN(pMidR, upBias: upSgn), uv: SIMD2<Float>(1.0, 0.5), material: material, variant: vSeed, ao: midAO * shade))
                if !back {
                    acc.indices.append(contentsOf: [base + 0, base + 1, base + 2, base + 0, base + 2, base + 3])
                } else {
                    acc.indices.append(contentsOf: [base + 0, base + 2, base + 1, base + 0, base + 3, base + 2])
                }
            }
        }
    }

    private static func appendTaperedCylinder(
        baseCenter: SIMD3<Float>,
        topCenter: SIMD3<Float>,
        baseRadius: Float,
        topRadius: Float,
        sides: Int,
        material: SonomaMaterial,
        aoBottom: Float,
        aoTop: Float,
        into acc: inout SonomaMeshAccumulator
    ) {
        let axis = topCenter - baseCenter
        let len = simd_length(axis)
        guard len > 1e-4 else { return }
        let up = axis / len
        let ref = abs(up.y) < 0.92 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let t1 = simd_normalize(simd_cross(ref, up))
        let t2 = simd_cross(up, t1)

        let baseStart = UInt32(acc.vertices.count)
        for i in 0...sides {
            let ang = Float(i) / Float(sides) * (2.0 * .pi)
            let radial = t1 * cos(ang) + t2 * sin(ang)
            let p0 = baseCenter + radial * baseRadius
            let p1 = topCenter + radial * topRadius
            let u = Float(i) / Float(sides)
            acc.vertices.append(SonomaVertex(position: p0, normal: radial, uv: SIMD2<Float>(u, 0), material: material, ao: aoBottom))
            acc.vertices.append(SonomaVertex(position: p1, normal: radial, uv: SIMD2<Float>(u, len * 2.0), material: material, ao: aoTop))
        }
        for i in 0..<sides {
            let i0 = baseStart + UInt32(i * 2)
            acc.indices.append(contentsOf: [i0, i0 + 1, i0 + 3, i0, i0 + 3, i0 + 2])
        }
    }

    // MARK: - 索诺玛真实混交森林与母子抱团乔灌聚落布设

    private static func populateForestInstances() -> ([SonomaTreeInstance], [SonomaTreeInstance]) {
        var redwoods: [SonomaTreeInstance] = []
        var oaks: [SonomaTreeInstance] = []
        redwoods.reserveCapacity(4_500)
        oaks.reserveCapacity(1_800)

        let heroSlopeTrees: [(Float, Float, Float, Float, Float)] = [
            ( 86.0, -44.0, 13.5, 1.36, 0.84),
            ( 95.0, -51.0,  9.4, 1.32, 0.72),
            ( 78.0, -37.0,  7.0, 1.38, 0.58),
            (134.0, -98.0, 11.8, 1.34, 0.24),
            (146.0, -78.0, 13.0, 1.30, 0.34),
            (118.0, -18.0, 12.0, 1.32, 0.40),
            (158.0,-132.0, 10.8, 1.36, 0.18),
        ]
        for (idx, o) in heroSlopeTrees.enumerated() {
            addOak(at: (o.0, o.1), height: o.2, width: o.3, autumn: o.4, luma: 0.96, seed: UInt32(10 + idx), into: &oaks)
        }

        let groveCenters: [(cx: Float, cz: Float, radius: Float, count: Int, baseH: Float, hueCenter: Float)] = [
            ( 88.0, -44.0, 24.0, 22, 6.2, 0.76),
            (138.0, -88.0, 28.0, 26, 6.8, 0.35),
            (122.0, -16.0, 22.0, 18, 6.4, 0.52),
            (164.0,-142.0, 30.0, 24, 6.0, 0.22),
            ( 68.0, -18.0, 15.0, 12, 3.6, 0.62),
            ( 54.0, -76.0, 13.0, 11, 3.0, 0.18),
            ( 40.0,-138.0, 15.0, 12, 3.2, 0.42),
            (106.0,-128.0, 19.0, 15, 4.0, 0.82),
            ( 82.0,-166.0, 18.0, 14, 3.5, 0.30),
        ]
        var scrubSeq: UInt32 = 500
        for g in groveCenters {
            for _ in 0..<g.count {
                scrubSeq &+= 1
                let u1 = SonomaNoise.hash2i(Int32(scrubSeq), 11, seed: 557)
                let u2 = SonomaNoise.hash2i(Int32(scrubSeq), 29, seed: 569)
                let u3 = SonomaNoise.hash2i(Int32(scrubSeq), 47, seed: 577)

                let ang = u1 * 2.0 * .pi
                let dist = pow(u2, 0.85) * g.radius
                let px = g.cx + cos(ang) * dist
                let pz = g.cz + sin(ang) * dist * 0.85

                let fx = SonomaTerrainBuilder.fencePathX(z: pz)
                guard px > fx - 2.2 else { continue }

                let radialScale = 1.0 - 0.62 * (dist / max(g.radius, 1.0))
                let plantH = max(1.8, g.baseH * radialScale * (0.58 + 0.72 * u3))
                let widthMul: Float = plantH < 3.6 ? 1.58 : 1.34
                let hue = min(0.96, max(0.02, g.hueCenter + (u3 - 0.5) * 0.44))

                addOak(
                    at: (px, pz),
                    height: plantH,
                    width: widthMul,
                    autumn: hue,
                    luma: 0.86 + 0.24 * u1,
                    seed: scrubSeq,
                    into: &oaks
                )
            }
        }

        for sx in stride(from: Float(-145.0), through: Float(-35.0), by: 6.8) {
            for sz in stride(from: Float(-195.0), through: Float(-118.0), by: 6.8) {
                scrubSeq &+= 1
                let r1 = SonomaNoise.hash2i(Int32(scrubSeq), 17, seed: 587)
                guard r1 < 0.46 else { continue }
                let px = sx + (r1 - 0.5) * 5.0
                let pz = sz + (SonomaNoise.hash2i(Int32(scrubSeq), 31, seed: 599) - 0.5) * 5.0
                if SonomaTerrainBuilder.mainVineyardMask(x: px, z: pz) > 0.10 { continue }
                let hue = SonomaNoise.hash2i(Int32(scrubSeq), 43, seed: 607)
                addOak(at: (px, pz), height: 1.6 + r1 * 3.4, width: 1.45, autumn: hue, luma: 0.88, seed: scrubSeq, into: &oaks)
            }
        }

        let crestOakGrove: [(Float, Float, Float, Float)] = [
            ( 22.0, 258.0, 19.5, 0.46), ( 31.0, 263.0, 21.5, 0.56), ( 40.0, 257.0, 18.8, 0.62),
            ( 48.0, 265.0, 20.2, 0.42), ( 56.0, 260.0, 17.2, 0.68), ( 14.0, 264.0, 16.0, 0.50),
            ( 65.0, 251.0, 15.4, 0.74), ( 73.0, 246.0, 13.2, 0.80), (  1.0, 267.0, 14.8, 0.38),
            ( -9.0, 263.0, 13.5, 0.52), ( 35.0, 273.0, 18.0, 0.35), ( 50.0, 274.0, 16.8, 0.46),
            ( 84.0, 237.0, 13.8, 0.82), ( 92.0, 232.0, 11.4, 0.75), (-22.0, 258.0, 12.0, 0.44),
        ]
        for (idx, o) in crestOakGrove.enumerated() {
            addOak(at: (o.0, o.1), height: o.2, width: 1.34, autumn: o.3, luma: 1.02, seed: UInt32(40 + idx), into: &oaks)
        }

        var fgSeq: UInt32 = 300
        for gx in stride(from: Float(-160.0), through: Float(18.0), by: 7.4) {
            for gz in stride(from: Float(-215.0), through: Float(-120.0), by: 7.4) {
                fgSeq &+= 1
                let jx = (SonomaNoise.hash2i(Int32(gx * 2), Int32(gz * 2), seed: 901) - 0.5) * 6.4
                let jz = (SonomaNoise.hash2i(Int32(gx * 2), Int32(gz * 2), seed: 919) - 0.5) * 6.4
                let x = gx + jx, z = gz + jz

                let redEarthClearing = SonomaNoise.gaussian2D(x, z, cx: -96.0, cz: -154.0, rx: 28.0, rz: 20.0)
                if redEarthClearing > 0.42 { continue }
                if SonomaTerrainBuilder.mainVineyardMask(x: x, z: z) > 0.08 { continue }
                if x > SonomaTerrainBuilder.fencePathX(z: z) - 6.0 { continue }

                let rnd = SonomaNoise.hash2i(Int32(fgSeq), 5, seed: 937)
                if rnd < 0.30 {
                    addOak(at: (x, z), height: 6.8 + rnd * 13.0, width: 1.30, autumn: 0.18 + 0.70 * rnd, luma: 0.92, seed: fgSeq, into: &oaks)
                } else {
                    let h: Float = 12.5 + (rnd - 0.30) * 14.0
                    addRedwood(at: (x, z), height: h, width: 1.18, tint: 0.25 + 0.55 * rnd, luma: 0.94, occ: 0.88, seed: fgSeq, into: &redwoods)
                }
            }
        }

        let baseCell: Float = 10.8
        var gz: Float = -118.0
        var cellSeq: UInt32 = 2000
        while gz <= 1300.0 {
            let stepZ = gz > 620.0 ? baseCell * 1.60 : baseCell
            let spanX: Float = gz > 480.0 ? 640.0 : 540.0
            var gx: Float = -spanX
            while gx <= spanX + 90.0 {
                let stepX = (abs(gx) > 290.0 || gz > 620.0) ? baseCell * 1.50 : baseCell
                cellSeq &+= 1
                let jx = (SonomaNoise.hash2i(Int32(gx), Int32(gz), seed: 1201) - 0.5) * stepX * 0.88
                let jz = (SonomaNoise.hash2i(Int32(gx), Int32(gz), seed: 1237) - 0.5) * stepZ * 0.88
                let x = gx + jx
                let z = gz + jz

                placeProceduralTreeIfValid(x: x, z: z, seq: cellSeq, redwoods: &redwoods, oaks: &oaks)
                gx += stepX
            }
            gz += stepZ
        }

        return (redwoods, oaks)
    }

    private static func placeProceduralTreeIfValid(
        x: Float,
        z: Float,
        seq: UInt32,
        redwoods: inout [SonomaTreeInstance],
        oaks: inout [SonomaTreeInstance]
    ) {
        if x > -56.0 && x < 42.0 && z > -68.0 && z < 108.0 { return }
        if SonomaTerrainBuilder.mainVineyardMask(x: x, z: z) > 0.12 { return }
        if SonomaTerrainBuilder.upperVineyardMask(x: x, z: z) > 0.10 { return }

        let fx = SonomaTerrainBuilder.fencePathX(z: z)
        if z < 84.0 && x > fx - 8.0 && x < 168.0 { return }
        if hypot(x - 8.0, z - 264.0) < 13.0 { return }

        let rnd = SonomaNoise.hash2i(Int32(x * 3.0), Int32(z * 3.0), seed: 1409)
        let clump = SonomaNoise.fbm2D(x * 0.011, z * 0.011, octaves: 3, seed: 1451)

        let meadowMask = SonomaNoise.gaussian2D(x, z, cx: -6.0, cz: 645.0, rx: 145.0, rz: 115.0, angle: 0.06)
        if meadowMask > 0.40 {
            if rnd > 0.955 {
                addOak(at: (x, z), height: 10.5 + rnd * 4.5, width: 1.26, autumn: 0.18 + 0.30 * clump, luma: 0.96, seed: seq, into: &oaks)
            }
            return
        }

        var density: Float = 0.0
        var oakRatio: Float = 0.22

        if x < -32.0 && z < 500.0 {
            let ridgeBand = SonomaNoise.smoothstep(-32.0, -58.0, x)
            density = max(density, ridgeBand * (0.92 + 0.08 * clump))
            oakRatio = x > -82.0 ? 0.28 : 0.16
        }

        if x > 84.0 && z > 22.0 {
            let rightRamp = SonomaNoise.smoothstep(84.0, 128.0, x)
            density = max(density, rightRamp * (0.94 + 0.06 * clump))
            oakRatio = x < 138.0 ? 0.22 : 0.08
        }

        if z >= 280.0 {
            let belt = SonomaNoise.smoothstep(280.0, 328.0, z)
            density = max(density, belt * (0.88 + 0.12 * clump))
            oakRatio = 0.20
        }

        guard rnd < density else { return }

        let sizeJitter = 0.74 + 0.58 * SonomaNoise.hash2i(Int32(seq), 71, seed: 1511)
        let speciesPick = SonomaNoise.hash2i(Int32(seq), 19, seed: 1553)

        if speciesPick < oakRatio {
            let autumn = SonomaNoise.hash2i(Int32(seq), 89, seed: 1571)
            addOak(
                at: (x, z),
                height: 12.0 * sizeJitter,
                width: 1.30 + 0.22 * rnd,
                autumn: autumn * 0.85,
                luma: 0.86 + 0.22 * rnd,
                seed: seq,
                into: &oaks
            )
        } else {
            let baseH: Float = (x < -30.0 && z < 440.0) ? 23.0 : 20.5
            let valleyShade: Float = (x > 145.0 && z < 720.0) ? 0.62 : 0.90
            addRedwood(
                at: (x, z),
                height: baseH * sizeJitter,
                width: 1.18 + 0.26 * rnd,
                tint: 0.20 + 0.55 * clump,
                luma: 0.84 + 0.24 * rnd,
                occ: valleyShade,
                seed: seq,
                into: &redwoods
            )
        }
    }

    private static func addRedwood(
        at xz: (Float, Float),
        height: Float,
        width: Float,
        tint: Float,
        luma: Float,
        occ: Float,
        seed: UInt32,
        into list: inout [SonomaTreeInstance]
    ) {
        let y = SonomaTerrainBuilder.terrainHeight(x: xz.0, z: xz.1) - 0.50
        let yaw = SonomaNoise.hash2i(Int32(seed), 3, seed: 1601) * (2.0 * .pi)
        let phase = SonomaNoise.hash2i(Int32(seed), 7, seed: 1609) * (2.0 * .pi)
        list.append(SonomaTreeInstance(
            position: SIMD3<Float>(xz.0, y, xz.1),
            heightScale: height,
            yaw: yaw,
            widthRatio: width,
            autumnTint: tint,
            lumaBias: luma,
            windPhase: phase,
            windFlex: 0.55,
            groundOcclusion: occ
        ))
    }

    private static func addOak(
        at xz: (Float, Float),
        height: Float,
        width: Float,
        autumn: Float,
        luma: Float,
        seed: UInt32,
        into list: inout [SonomaTreeInstance]
    ) {
        let trunkSink: Float = height < 5.2 ? (0.28 * height + 0.15) : 0.38
        let y = SonomaTerrainBuilder.terrainHeight(x: xz.0, z: xz.1) - trunkSink
        let yaw = SonomaNoise.hash2i(Int32(seed), 11, seed: 1709) * (2.0 * .pi)
        let phase = SonomaNoise.hash2i(Int32(seed), 17, seed: 1723) * (2.0 * .pi)
        list.append(SonomaTreeInstance(
            position: SIMD3<Float>(xz.0, y, xz.1),
            heightScale: height,
            yaw: yaw,
            widthRatio: width,
            autumnTint: autumn,
            lumaBias: luma,
            windPhase: phase,
            windFlex: 0.42,
            groundOcclusion: 0.94
        ))
    }
}
