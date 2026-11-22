import Foundation
import simd

/// 实拍级海岸红杉/道格拉斯冷杉与自然碎簇加州谷橡树原型建模及高郁闭度 GPU 实例群构建器
public enum SonomaForestBuilder {

    public struct ForestData: Sendable {
        public let redwoodMesh: SonomaMeshAccumulator
        public let oakMesh: SonomaMeshAccumulator
        public let redwoodInstances: [SonomaTreeInstance]
        public let oakInstances: [SonomaTreeInstance]
    }

    public static func buildForest() -> ForestData {
        let redwoodMesh = buildRedwoodPrototype()
        let oakMesh = buildValleyOakPrototype()
        let (redwoods, oaks) = populateForestInstances()
        return ForestData(
            redwoodMesh: redwoodMesh,
            oakMesh: oakMesh,
            redwoodInstances: redwoods,
            oakInstances: oaks
        )
    }

    // MARK: - 原型 1：海岸红杉 / 道格拉斯冷杉（9 层宽厚参差松针分叉枝簇，底层贴地全郁闭，消除稀疏圆锥感）

    private static func buildRedwoodPrototype() -> SonomaMeshAccumulator {
        var acc = SonomaMeshAccumulator(reserveVertices: 768, reserveIndices: 2_304)

        appendTaperedCylinder(
            baseCenter: SIMD3<Float>(0, -0.05, 0),
            topCenter: SIMD3<Float>(0, 0.80, 0),
            baseRadius: 0.032,
            topRadius: 0.008,
            sides: 6,
            material: .treeTrunk,
            aoBottom: 0.16,
            aoTop: 0.38,
            into: &acc
        )

        let tiers = 9
        let lobes = 8
        for t in 0..<tiers {
            let ft = Float(t) / Float(tiers - 1)
            let yApex = 0.19 + ft * 0.75
            let ySkirt = 0.04 + ft * 0.72
            // 宽厚裙摆使相邻针叶树完全交织郁闭，遮蔽林下秃坡
            let maxR = 0.35 * pow(1.0 - ft * 0.78, 0.88) + 0.035
            let tierPhase = Float(t) * 1.17

            let ringCount = lobes * 2
            let apexIdx = UInt32(acc.vertices.count)
            let apexAO: Float = 0.28 + 0.72 * pow(ft, 1.9)
            acc.vertices.append(SonomaVertex(
                position: SIMD3<Float>(0, yApex, 0),
                normal: SIMD3<Float>(0, 1, 0),
                uv: SIMD2<Float>(0.5, ft * 2.5),
                material: .redwoodFoliage,
                variant: ft * 0.90,
                ao: apexAO
            ))

            let outerBase = UInt32(acc.vertices.count)
            for k in 0..<ringCount {
                let ang = Float(k) / Float(ringCount) * (2.0 * .pi) + tierPhase
                let isTip = (k % 2 == 0)
                let jitter = 0.78 + 0.42 * SonomaNoise.hash2i(Int32(t), Int32(k), seed: 509)
                let r = maxR * (isTip ? 1.12 : 0.54) * jitter
                let droop: Float = isTip ? (-0.036 * (1.0 - ft * 0.45) + (jitter - 1.0) * 0.03) : 0.022
                let px = cos(ang) * r
                let pz = sin(ang) * r
                let py = ySkirt + droop

                let outDir = simd_normalize(SIMD3<Float>(cos(ang), isTip ? 0.36 : 0.58, sin(ang)))
                let outerAO: Float = isTip ? (0.72 + 0.28 * ft) : (0.26 + 0.28 * ft)
                acc.vertices.append(SonomaVertex(
                    position: SIMD3<Float>(px, py, pz),
                    normal: outDir,
                    uv: SIMD2<Float>(Float(k) / Float(ringCount) * 3.0, ft * 3.0),
                    material: .redwoodFoliage,
                    variant: ft * 0.92,
                    ao: outerAO
                ))
            }

            for k in 0..<ringCount {
                let c0 = outerBase + UInt32(k)
                let c1 = outerBase + UInt32((k + 1) % ringCount)
                acc.indices.append(contentsOf: [apexIdx, c1, c0])
            }

            let underCenterIdx = UInt32(acc.vertices.count)
            acc.vertices.append(SonomaVertex(
                position: SIMD3<Float>(0, ySkirt + 0.015, 0),
                normal: SIMD3<Float>(0, -1, 0),
                uv: SIMD2<Float>(0.5, ft),
                material: .redwoodFoliage,
                variant: ft * 0.4,
                ao: 0.14
            ))
            let underRingBase = UInt32(acc.vertices.count)
            for k in 0..<ringCount {
                let topV = acc.vertices[Int(outerBase) + k]
                acc.vertices.append(SonomaVertex(
                    position: topV.position,
                    normal: simd_normalize(SIMD3<Float>(topV.normal.x * 0.35, -0.88, topV.normal.z * 0.35)),
                    uv: topV.uv,
                    material: .redwoodFoliage,
                    variant: ft * 0.4,
                    ao: 0.18
                ))
            }
            for k in 0..<ringCount {
                let u0 = underRingBase + UInt32(k)
                let u1 = underRingBase + UInt32((k + 1) % ringCount)
                acc.indices.append(contentsOf: [underCenterIdx, u0, u1])
            }
        }

        appendSpireTip(baseY: 0.88, topY: 1.04, radius: 0.048, into: &acc)
        return acc
    }

    private static func appendSpireTip(baseY: Float, topY: Float, radius: Float, into acc: inout SonomaMeshAccumulator) {
        let sides = 5
        let tipIdx = UInt32(acc.vertices.count)
        acc.vertices.append(SonomaVertex(
            position: SIMD3<Float>(0, topY, 0),
            normal: SIMD3<Float>(0, 1, 0),
            uv: SIMD2<Float>(0.5, 1.0),
            material: .redwoodFoliage,
            variant: 0.96,
            ao: 1.0
        ))
        let baseStart = UInt32(acc.vertices.count)
        for i in 0..<sides {
            let a = Float(i) / Float(sides) * (2.0 * .pi)
            let p = SIMD3<Float>(cos(a) * radius, baseY, sin(a) * radius)
            let n = simd_normalize(SIMD3<Float>(cos(a), 0.32, sin(a)))
            acc.vertices.append(SonomaVertex(
                position: p,
                normal: n,
                uv: SIMD2<Float>(Float(i) / Float(sides), 0.9),
                material: .redwoodFoliage,
                variant: 0.92,
                ao: 0.86
            ))
        }
        for i in 0..<sides {
            let b0 = baseStart + UInt32(i)
            let b1 = baseStart + UInt32((i + 1) % sides)
            acc.indices.append(contentsOf: [tipIdx, b1, b0])
        }
    }

    // MARK: - 原型 2：加州谷橡树（低垂宽阔不规则 14 团碎叶冠，彻底消除“直棍棒棒糖”假感！）

    private static func buildValleyOakPrototype() -> SonomaMeshAccumulator {
        var acc = SonomaMeshAccumulator(reserveVertices: 960, reserveIndices: 2_880)

        // 短粗微弯主干（仅在底部极矮处若隐若现，树冠下摆垂至 y=0.14 自然抱地）
        appendTaperedCylinder(
            baseCenter: SIMD3<Float>(0, -0.05, 0),
            topCenter: SIMD3<Float>(0.02, 0.28, -0.01),
            baseRadius: 0.055,
            topRadius: 0.036,
            sides: 6,
            material: .treeTrunk,
            aoBottom: 0.18,
            aoTop: 0.26,
            into: &acc
        )

        let canopyCenter = SIMD3<Float>(0, 0.46, 0)
        // 14 颗高度不对称、宽扁参差的枝叶团簇，拼合成真实加州老橡树苍劲蓬松树冠
        let clusters: [(center: SIMD3<Float>, radii: SIMD3<Float>, variant: Float)] = [
            (SIMD3<Float>(-0.04, 0.72,  0.03), SIMD3<Float>(0.30, 0.20, 0.28), 0.58),
            (SIMD3<Float>( 0.16, 0.68, -0.06), SIMD3<Float>(0.26, 0.18, 0.24), 0.72),
            (SIMD3<Float>(-0.26, 0.56,  0.08), SIMD3<Float>(0.28, 0.18, 0.25), 0.34),
            (SIMD3<Float>( 0.29, 0.52,  0.05), SIMD3<Float>(0.27, 0.17, 0.26), 0.78),
            (SIMD3<Float>( 0.05, 0.58,  0.26), SIMD3<Float>(0.26, 0.18, 0.24), 0.48),
            (SIMD3<Float>(-0.08, 0.54, -0.25), SIMD3<Float>(0.27, 0.17, 0.24), 0.64),
            (SIMD3<Float>(-0.34, 0.38, -0.08), SIMD3<Float>(0.23, 0.16, 0.22), 0.26),
            (SIMD3<Float>( 0.35, 0.36, -0.10), SIMD3<Float>(0.24, 0.15, 0.22), 0.84),
            (SIMD3<Float>(-0.18, 0.35,  0.24), SIMD3<Float>(0.24, 0.16, 0.22), 0.40),
            (SIMD3<Float>( 0.20, 0.34,  0.23), SIMD3<Float>(0.23, 0.15, 0.21), 0.68),
            (SIMD3<Float>( 0.02, 0.32, -0.30), SIMD3<Float>(0.22, 0.15, 0.20), 0.30),
            (SIMD3<Float>(-0.12, 0.28, -0.04), SIMD3<Float>(0.26, 0.16, 0.25), 0.22),
            (SIMD3<Float>( 0.14, 0.27,  0.06), SIMD3<Float>(0.25, 0.15, 0.24), 0.52),
            (SIMD3<Float>(-0.02, 0.82, -0.05), SIMD3<Float>(0.20, 0.14, 0.19), 0.88),
        ]

        for (idx, cl) in clusters.enumerated() {
            appendFoliagePuffSphere(
                center: cl.center,
                radii: cl.radii,
                canopyCenter: canopyCenter,
                variant: cl.variant,
                seed: UInt32(600 + idx * 41),
                into: &acc
            )
        }
        return acc
    }

    private static func appendFoliagePuffSphere(
        center: SIMD3<Float>,
        radii: SIMD3<Float>,
        canopyCenter: SIMD3<Float>,
        variant: Float,
        seed: UInt32,
        into acc: inout SonomaMeshAccumulator
    ) {
        let rings = 6
        let sectors = 9
        let baseIdx = UInt32(acc.vertices.count)
        let stride = UInt32(sectors + 1)

        for r in 0...rings {
            let v = Float(r) / Float(rings)
            let phi = v * .pi
            let sinPhi = sin(phi), cosPhi = cos(phi)

            for s in 0...sectors {
                let u = Float(s) / Float(sectors)
                let theta = u * 2.0 * .pi
                let unit = SIMD3<Float>(sinPhi * cos(theta), cosPhi, sinPhi * sin(theta))

                // 强烈不规则叶片簇凹凸形变（0.68..1.28），消除几何圆球轮廓！
                let n1 = SonomaNoise.valueNoise2D(unit.x * 3.4 + 4.0, unit.z * 3.4 + unit.y * 2.6, seed: seed)
                let n2 = SonomaNoise.valueNoise2D(unit.x * 7.2 - 1.7, unit.y * 7.2 + unit.z * 5.1, seed: seed &+ 19)
                let bump = 0.68 + 0.44 * n1 + 0.20 * n2
                let pos = center + unit * radii * bump

                let toOut = pos - canopyCenter
                let globalOut = simd_length(toOut) > 1e-4 ? simd_normalize(toOut) : unit
                let nrm = simd_normalize(unit * 0.62 + globalOut * 0.38)

                let heightAO = SonomaNoise.smoothstep(0.18, 0.82, pos.y)
                let shellAO = SonomaNoise.smoothstep(0.10, 0.44, simd_length(toOut))
                let underShade = 0.42 + 0.58 * max(-0.25, unit.y)
                let creviceAO = 0.72 + 0.28 * n1
                let ao = max(0.16, min(1.0, (0.20 + 0.80 * heightAO * shellAO) * underShade * creviceAO))

                acc.vertices.append(SonomaVertex(
                    position: pos,
                    normal: nrm,
                    uv: SIMD2<Float>(u * 2.6, v * 2.6),
                    material: .oakFoliage,
                    variant: variant,
                    ao: ao
                ))
            }
        }

        for r in 0..<rings {
            for s in 0..<sectors {
                let a = baseIdx + UInt32(r) * stride + UInt32(s)
                let b = a + 1
                let c = a + stride
                let d = c + 1
                acc.indices.append(contentsOf: [a, b, d, a, d, c])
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

    // MARK: - 高郁闭度成片红杉林海 + 自然母子团簇加州谷橡树群（合计 ~3,850 棵）

    private static func populateForestInstances() -> ([SonomaTreeInstance], [SonomaTreeInstance]) {
        var redwoods: [SonomaTreeInstance] = []
        var oaks: [SonomaTreeInstance] = []
        redwoods.reserveCapacity(3_400)
        oaks.reserveCapacity(550)

        // A1. 右前景牧草坡标志性的暖橙金老谷橡树与散落低矮野灌木丛（丰富右下草坡自然层次！）
        let heroRightOaks: [(Float, Float, Float, Float, Float)] = [
            ( 86.0, -44.0, 14.2, 1.42, 0.90),
            ( 93.5, -49.5, 10.2, 1.35, 0.80),
            ( 79.0, -40.5,  8.8, 1.30, 0.74),
            (114.0, -84.0, 11.8, 1.32, 0.30),
            (125.0, -76.0,  9.2, 1.28, 0.24),
            (138.0, -30.0, 12.6, 1.30, 0.36),
            ( 74.0, -98.0,  6.2, 1.45, 0.42),
            ( 98.0,-118.0,  7.4, 1.38, 0.35),
            ( 62.0,-136.0,  5.8, 1.42, 0.48),
        ]
        for (idx, o) in heroRightOaks.enumerated() {
            addOak(at: (o.0, o.1), height: o.2, width: o.3, autumn: o.4, luma: 1.02, seed: UInt32(10 + idx), into: &oaks)
        }

        // A2. 第 2 叠葡萄园山丘顶端浓密连片的加州谷橡树大林团（紧抱交叠，绝不排成等距单列！）
        let crestOakGrove: [(Float, Float, Float, Float)] = [
            ( 24.0, 260.0, 18.5, 0.48), ( 31.0, 264.0, 20.2, 0.56), ( 39.0, 259.0, 17.8, 0.62),
            ( 46.0, 266.0, 19.4, 0.44), ( 54.0, 261.0, 16.5, 0.68), ( 17.0, 265.0, 15.2, 0.52),
            ( 64.0, 252.0, 14.6, 0.76), ( 71.0, 248.0, 12.4, 0.82), (  2.0, 268.0, 14.0, 0.42),
            ( -7.0, 264.0, 12.8, 0.55), ( 35.0, 273.0, 17.2, 0.38), ( 49.0, 274.0, 16.0, 0.46),
            ( 84.0, 238.0, 13.2, 0.85), ( 90.0, 234.0, 10.5, 0.78),
        ]
        for (idx, o) in crestOakGrove.enumerated() {
            addOak(at: (o.0, o.1), height: o.2, width: 1.36, autumn: o.3, luma: 1.04, seed: UInt32(40 + idx), into: &oaks)
        }

        // A3. 前景左下与中下浓密参差海岸红杉与秋灌木林冠（形成原片左下深邃浓郁的林冠画框）
        var fgSeq: UInt32 = 90
        for gx in stride(from: Float(-155.0), through: Float(12.0), by: 9.5) {
            for gz in stride(from: Float(-215.0), through: Float(-128.0), by: 9.5) {
                fgSeq &+= 1
                let jx = (SonomaNoise.hash2i(Int32(gx), Int32(gz), seed: 901) - 0.5) * 7.5
                let jz = (SonomaNoise.hash2i(Int32(gx), Int32(gz), seed: 919) - 0.5) * 7.5
                let x = gx + jx, z = gz + jz
                // 留出原片左下角标志性的暖赭红火山土裸坡与低矮草灌缝隙
                let redEarthClearing = SonomaNoise.gaussian2D(x, z, cx: -92.0, cz: -156.0, rx: 30.0, rz: 22.0)
                if redEarthClearing > 0.38 { continue }
                if SonomaTerrainBuilder.mainVineyardMask(x: x, z: z) > 0.02 { continue }
                if x > SonomaTerrainBuilder.fencePathX(z: z) - 8.0 { continue }

                let rnd = SonomaNoise.hash2i(Int32(fgSeq), 5, seed: 937)
                if rnd < 0.28 {
                    addOak(at: (x, z), height: 9.5 + rnd * 15.0, width: 1.28, autumn: 0.48 + 0.44 * rnd, luma: 0.92, seed: fgSeq, into: &oaks)
                } else {
                    // 前景树木适度压低高度 (15..22m)，既托住前景画框又不投出遮盖主葡萄园的巨型死黑树影
                    let h: Float = 15.0 + rnd * 7.5
                    addRedwood(at: (x, z), height: h, width: 1.14, tint: 0.40 + 0.45 * rnd, luma: 0.94, occ: 0.88, seed: fgSeq, into: &redwoods)
                }
            }
        }

        // B. 全局高郁闭度泊松抖动森林网格
        let baseCell: Float = 12.2
        var gz: Float = -125.0
        var cellSeq: UInt32 = 2000
        while gz <= 1300.0 {
            let stepZ = gz > 620.0 ? baseCell * 1.62 : baseCell
            let spanX: Float = gz > 480.0 ? 640.0 : 540.0
            var gx: Float = -spanX
            while gx <= spanX + 90.0 {
                let stepX = (abs(gx) > 290.0 || gz > 620.0) ? baseCell * 1.52 : baseCell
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
        // 严格避让主葡萄园核心坡面与次葡萄园
        if x > -60.0 && x < 46.0 && z > -74.0 && z < 112.0 { return }
        if SonomaTerrainBuilder.mainVineyardMask(x: x, z: z) > 0.04 { return }
        if SonomaTerrainBuilder.upperVineyardMask(x: x, z: z) > 0.05 { return }

        // 避让右下开阔牧草斜坡主体（仅右边缘林带植树）
        let fx = SonomaTerrainBuilder.fencePathX(z: z)
        if z < 86.0 && x > fx - 10.0 && x < 172.0 { return }

        // 避让酒庄小屋院落
        if hypot(x - 8.0, z - 264.0) < 13.0 { return }

        let rnd = SonomaNoise.hash2i(Int32(x * 3.0), Int32(z * 3.0), seed: 1409)
        let clump = SonomaNoise.fbm2D(x * 0.011, z * 0.011, octaves: 3, seed: 1451)

        // 远中景第 3 翠绿草丘保持大片清爽绿茵（原片中央偏上那块干净鲜绿草丘！仅边缘林线环抱）
        let meadowMask = SonomaNoise.gaussian2D(x, z, cx: 4.0, cz: 645.0, rx: 102.0, rz: 96.0, angle: 0.08)
        if meadowMask > 0.36 {
            if rnd > 0.955 {
                addOak(at: (x, z), height: 11.5 + rnd * 4.5, width: 1.25, autumn: 0.25 + 0.35 * clump, luma: 1.0, seed: seq, into: &oaks)
            }
            return
        }

        var density: Float = 0.0
        var oakRatio: Float = 0.08

        // 左中景海岸红杉山梁（高密成林，完全覆盖山脊！）
        if x < -34.0 && z < 500.0 {
            let ridgeBand = SonomaNoise.smoothstep(-34.0, -60.0, x)
            density = max(density, ridgeBand * (0.88 + 0.12 * clump))
            oakRatio = x > -72.0 ? 0.16 : 0.05
        }

        // 右侧深切针叶林幽谷与远右冷杉大山坡（100% 郁闭墨绿冷杉海）
        if x > 86.0 && z > 25.0 {
            let rightRamp = SonomaNoise.smoothstep(86.0, 132.0, x)
            density = max(density, rightRamp * (0.92 + 0.08 * clump))
            oakRatio = x < 132.0 ? 0.15 : 0.03
        }

        // 中远景环山森林带
        if z >= 282.0 {
            let belt = SonomaNoise.smoothstep(282.0, 330.0, z)
            density = max(density, belt * (0.84 + 0.16 * clump))
            oakRatio = 0.10
        }

        guard rnd < density else { return }

        let sizeJitter = 0.78 + 0.50 * SonomaNoise.hash2i(Int32(seq), 71, seed: 1511)
        let speciesPick = SonomaNoise.hash2i(Int32(seq), 19, seed: 1553)

        if speciesPick < oakRatio {
            let autumn = SonomaNoise.smoothstep(0.35, 0.80, clump) * 0.85
            addOak(
                at: (x, z),
                height: 14.0 * sizeJitter,
                width: 1.24 + 0.22 * rnd,
                autumn: autumn,
                luma: 0.88 + 0.20 * rnd,
                seed: seq,
                into: &oaks
            )
        } else {
            let baseH: Float = (x < -30.0 && z < 440.0) ? 26.5 : 24.0
            let valleyShade: Float = (x > 145.0 && z < 720.0) ? 0.68 : 0.92
            addRedwood(
                at: (x, z),
                height: baseH * sizeJitter,
                width: 1.04 + 0.28 * rnd,
                tint: 0.22 + 0.52 * clump,
                luma: 0.85 + 0.24 * rnd,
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
        let y = SonomaTerrainBuilder.terrainHeight(x: xz.0, z: xz.1) - 0.55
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
            windFlex: 1.0,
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
        let y = SonomaTerrainBuilder.terrainHeight(x: xz.0, z: xz.1) - 0.45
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
            windFlex: 0.65,
            groundOcclusion: 0.94
        ))
    }
}
