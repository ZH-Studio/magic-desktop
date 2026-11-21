import Foundation
import simd

/// 海岸红杉/道格拉斯冷杉与秋色加州谷橡树原型建模及 GPU 硬件实例群构建器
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

    // MARK: - 原型 1：海岸红杉 / 道格拉斯冷杉（7 层参差下垂分叉针叶伞簇 + 尖塔顶梢 + 内部深腔 AO）

    private static func buildRedwoodPrototype() -> SonomaMeshAccumulator {
        var acc = SonomaMeshAccumulator(reserveVertices: 512, reserveIndices: 1_536)

        // 1. 笔直收分红杉树干 (y: 0 -> 0.78)
        appendTaperedCylinder(
            baseCenter: SIMD3<Float>(0, -0.04, 0),
            topCenter: SIMD3<Float>(0, 0.78, 0),
            baseRadius: 0.026,
            topRadius: 0.008,
            sides: 6,
            material: .treeTrunk,
            aoBottom: 0.22,
            aoTop: 0.45,
            into: &acc
        )

        // 2. 7 层参差下垂分叉针叶伞簇（从 y=0.16 到 y=0.92 逐层收窄，每层 7 个星状凸起枝瓣，彻底消除圆锥塑料感）
        let tiers = 7
        let lobes = 7
        for t in 0..<tiers {
            let ft = Float(t) / Float(tiers - 1) // 0..1
            let yApex = 0.28 + ft * 0.66
            let ySkirt = 0.13 + ft * 0.62
            let maxR = (0.23 * (1.0 - ft * 0.74) + 0.032)
            let tierPhase = Float(t) * 0.92

            let ringCount = lobes * 2
            let apexIdx = UInt32(acc.vertices.count)
            // 伞簇中心顶（受上层枝叶遮挡，只在最顶层全亮）
            let apexAO: Float = 0.34 + 0.66 * pow(ft, 1.8)
            acc.vertices.append(SonomaVertex(
                position: SIMD3<Float>(0, yApex, 0),
                normal: SIMD3<Float>(0, 1, 0),
                uv: SIMD2<Float>(0.5, ft),
                material: .redwoodFoliage,
                variant: ft * 0.85,
                ao: apexAO
            ))

            let outerBase = UInt32(acc.vertices.count)
            for k in 0..<ringCount {
                let ang = Float(k) / Float(ringCount) * (2.0 * .pi) + tierPhase
                let isTip = (k % 2 == 0)
                let jitter = 0.88 + 0.24 * SonomaNoise.hash2i(Int32(t), Int32(k), seed: 501)
                let r = maxR * (isTip ? 1.05 : 0.62) * jitter
                let droop: Float = isTip ? -0.028 * (1.0 - ft * 0.5) : 0.016
                let px = cos(ang) * r
                let pz = sin(ang) * r
                let py = ySkirt + droop

                let outDir = simd_normalize(SIMD3<Float>(cos(ang), isTip ? 0.42 : 0.62, sin(ang)))
                let outerAO: Float = isTip ? (0.78 + 0.22 * ft) : (0.36 + 0.28 * ft)
                acc.vertices.append(SonomaVertex(
                    position: SIMD3<Float>(px, py, pz),
                    normal: outDir,
                    uv: SIMD2<Float>(Float(k) / Float(ringCount) * 2.0, ft * 2.0),
                    material: .redwoodFoliage,
                    variant: ft * 0.90,
                    ao: outerAO
                ))
            }

            // 上表面受光针叶坡面
            for k in 0..<ringCount {
                let c0 = outerBase + UInt32(k)
                let c1 = outerBase + UInt32((k + 1) % ringCount)
                acc.indices.append(contentsOf: [apexIdx, c1, c0])
            }

            // 下表面深腔暗影底盖（防止仰视角穿帮，且深暗 AO=0.18 拉出重林深邃感）
            let underCenterIdx = UInt32(acc.vertices.count)
            acc.vertices.append(SonomaVertex(
                position: SIMD3<Float>(0, ySkirt + 0.02, 0),
                normal: SIMD3<Float>(0, -1, 0),
                uv: SIMD2<Float>(0.5, ft),
                material: .redwoodFoliage,
                variant: ft * 0.5,
                ao: 0.18
            ))
            let underRingBase = UInt32(acc.vertices.count)
            for k in 0..<ringCount {
                let topV = acc.vertices[Int(outerBase) + k]
                acc.vertices.append(SonomaVertex(
                    position: topV.position,
                    normal: simd_normalize(SIMD3<Float>(topV.normal.x * 0.4, -0.85, topV.normal.z * 0.4)),
                    uv: topV.uv,
                    material: .redwoodFoliage,
                    variant: ft * 0.5,
                    ao: 0.22
                ))
            }
            for k in 0..<ringCount {
                let u0 = underRingBase + UInt32(k)
                let u1 = underRingBase + UInt32((k + 1) % ringCount)
                acc.indices.append(contentsOf: [underCenterIdx, u0, u1])
            }
        }

        // 3. 顶端挺拔针叶导梢（Spire Leader: y 0.88 -> 1.02）
        appendSpireTip(baseY: 0.86, topY: 1.02, radius: 0.045, into: &acc)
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
            variant: 0.95,
            ao: 1.0
        ))
        let baseStart = UInt32(acc.vertices.count)
        for i in 0..<sides {
            let a = Float(i) / Float(sides) * (2.0 * .pi)
            let p = SIMD3<Float>(cos(a) * radius, baseY, sin(a) * radius)
            let n = simd_normalize(SIMD3<Float>(cos(a), 0.35, sin(a)))
            acc.vertices.append(SonomaVertex(
                position: p,
                normal: n,
                uv: SIMD2<Float>(Float(i) / Float(sides), 0.9),
                material: .redwoodFoliage,
                variant: 0.92,
                ao: 0.88
            ))
        }
        for i in 0..<sides {
            let b0 = baseStart + UInt32(i)
            let b1 = baseStart + UInt32((i + 1) % sides)
            acc.indices.append(contentsOf: [tipIdx, b1, b0])
        }
    }

    // MARK: - 原型 2：加州谷橡树 / 秋色阔叶树（分叉枝干 + 9 颗蓬松团簇叶片球 + 半球法线融合）

    private static func buildValleyOakPrototype() -> SonomaMeshAccumulator {
        var acc = SonomaMeshAccumulator(reserveVertices: 640, reserveIndices: 1_920)

        // 主干与三根舒展主分枝
        appendTaperedCylinder(
            baseCenter: SIMD3<Float>(0, -0.04, 0),
            topCenter: SIMD3<Float>(0, 0.38, 0),
            baseRadius: 0.048,
            topRadius: 0.030,
            sides: 6,
            material: .treeTrunk,
            aoBottom: 0.25,
            aoTop: 0.38,
            into: &acc
        )
        let branches: [(SIMD3<Float>, Float)] = [
            (SIMD3<Float>(-0.18, 0.56,  0.08), 0.018),
            (SIMD3<Float>( 0.19, 0.54, -0.09), 0.018),
            (SIMD3<Float>( 0.02, 0.60,  0.17), 0.016),
        ]
        for (bEnd, bRad) in branches {
            appendTaperedCylinder(
                baseCenter: SIMD3<Float>(0, 0.32, 0),
                topCenter: bEnd,
                baseRadius: 0.026,
                topRadius: bRad,
                sides: 5,
                material: .treeTrunk,
                aoBottom: 0.28,
                aoTop: 0.32,
                into: &acc
            )
        }

        // 9 颗非对称蓬松团簇子冠（外扩圆拱伞盖，完美复刻原片加州谷橡树团簇质感）
        let canopyCenter = SIMD3<Float>(0, 0.58, 0)
        let clusters: [(center: SIMD3<Float>, radii: SIMD3<Float>, variant: Float)] = [
            (SIMD3<Float>( 0.00, 0.78,  0.00), SIMD3<Float>(0.26, 0.22, 0.25), 0.55),
            (SIMD3<Float>(-0.22, 0.64,  0.06), SIMD3<Float>(0.24, 0.19, 0.22), 0.32),
            (SIMD3<Float>( 0.23, 0.63, -0.05), SIMD3<Float>(0.24, 0.19, 0.23), 0.74),
            (SIMD3<Float>( 0.04, 0.65,  0.21), SIMD3<Float>(0.22, 0.18, 0.22), 0.46),
            (SIMD3<Float>(-0.05, 0.62, -0.21), SIMD3<Float>(0.23, 0.18, 0.21), 0.62),
            (SIMD3<Float>(-0.16, 0.54, -0.15), SIMD3<Float>(0.19, 0.16, 0.19), 0.25),
            (SIMD3<Float>( 0.17, 0.53,  0.16), SIMD3<Float>(0.20, 0.16, 0.19), 0.82),
            (SIMD3<Float>(-0.29, 0.52, -0.02), SIMD3<Float>(0.17, 0.15, 0.18), 0.38),
            (SIMD3<Float>( 0.28, 0.51,  0.04), SIMD3<Float>(0.17, 0.15, 0.18), 0.68),
        ]

        for (idx, cl) in clusters.enumerated() {
            appendFoliagePuffSphere(
                center: cl.center,
                radii: cl.radii,
                canopyCenter: canopyCenter,
                variant: cl.variant,
                seed: UInt32(600 + idx * 37),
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
            let phi = v * .pi // 0(top) -> pi(bottom)
            let sinPhi = sin(phi), cosPhi = cos(phi)

            for s in 0...sectors {
                let u = Float(s) / Float(sectors)
                let theta = u * 2.0 * .pi
                let unit = SIMD3<Float>(sinPhi * cos(theta), cosPhi, sinPhi * sin(theta))

                // 叠加凹凸叶片团簇起伏，打破光滑球面
                let bump = 0.84 + 0.30 * SonomaNoise.valueNoise2D(unit.x * 2.8 + 4.0, unit.z * 2.8 + unit.y * 2.2, seed: seed)
                let pos = center + unit * radii * bump

                let toOut = pos - canopyCenter
                let globalOut = simd_length(toOut) > 1e-4 ? simd_normalize(toOut) : unit
                // 混合局部球面法线与树冠整体外扩法线，让团簇既立体又如真实大树冠般柔和受光
                let nrm = simd_normalize(unit * 0.55 + globalOut * 0.45)

                // 树冠腹腔与底面压暗 AO (0.24..1.0)
                let heightAO = SonomaNoise.smoothstep(0.36, 0.88, pos.y)
                let shellAO = SonomaNoise.smoothstep(0.08, 0.38, simd_length(toOut))
                let underShade = 0.55 + 0.45 * max(-0.3, unit.y)
                let ao = max(0.22, min(1.0, (0.30 + 0.70 * heightAO * shellAO) * underShade))

                acc.vertices.append(SonomaVertex(
                    position: pos,
                    normal: nrm,
                    uv: SIMD2<Float>(u * 2.0, v * 2.0),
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

    // MARK: - 按原片航拍构图精确布设 ~2,600 棵红杉与秋色谷橡树实例

    private static func populateForestInstances() -> ([SonomaTreeInstance], [SonomaTreeInstance]) {
        var redwoods: [SonomaTreeInstance] = []
        var oaks: [SonomaTreeInstance] = []
        redwoods.reserveCapacity(2_500)
        oaks.reserveCapacity(450)

        // A. 原片标志性英雄树群（定点手调还原构图灵魂！）

        // A1. 右前景牧草斜坡顶端标志性的暖橙红大秋橡树 (u≈0.82, v≈0.61)
        addOak(at: (84.0, -45.0), height: 15.2, width: 1.32, autumn: 0.94, luma: 1.12, seed: 11, into: &oaks)
        addOak(at: (106.0, -78.0), height: 11.5, width: 1.22, autumn: 0.72, luma: 0.95, seed: 12, into: &oaks)
        addOak(at: (122.0, -24.0), height: 12.8, width: 1.25, autumn: 0.45, luma: 0.92, seed: 13, into: &oaks)

        // A2. 第 2 叠葡萄园山丘顶端簇拥的蓬松加州谷橡树群（酒庄小屋林荫背景）
        let crestOaks: [(Float, Float, Float, Float)] = [
            ( 22.0, 260.0, 17.5, 0.58),
            ( 36.0, 266.0, 18.8, 0.66),
            ( 52.0, 262.0, 16.4, 0.48),
            ( 68.0, 254.0, 15.2, 0.76),
            ( 82.0, 246.0, 13.8, 0.84),
            ( -4.0, 268.0, 14.2, 0.52),
            (-18.0, 262.0, 12.6, 0.62),
            ( 44.0, 278.0, 16.0, 0.40),
            ( 28.0, 276.0, 15.5, 0.50),
            ( 95.0, 238.0, 12.4, 0.88),
        ]
        for (idx, o) in crestOaks.enumerated() {
            addOak(at: (o.0, o.1), height: o.2, width: 1.28, autumn: o.3, luma: 1.06, seed: UInt32(30 + idx), into: &oaks)
        }

        // A3. 前景左下与中下近景探冠树群（营造航拍掠过树梢的强烈景深视差）
        let fgConifers: [(Float, Float, Float)] = [
            (-92.0, -172.0, 22.0), (-78.0, -162.0, 24.5), (-64.0, -156.0, 23.0),
            (-48.0, -152.0, 21.5), (-34.0, -148.0, 20.5), (-20.0, -154.0, 19.5),
            ( -8.0, -160.0, 18.5), (-106.0, -150.0, 23.5), (-56.0, -174.0, 22.5),
        ]
        for (idx, c) in fgConifers.enumerated() {
            addRedwood(at: (c.0, c.1), height: c.2, width: 1.06, tint: 0.55, luma: 1.05, occ: 0.92, seed: UInt32(80 + idx), into: &redwoods)
        }
        // 前景左下点缀几丛金橙秋灌木/阔叶树
        let fgOaks: [(Float, Float, Float, Float)] = [
            (-112.0, -168.0, 10.5, 0.86),
            ( -70.0, -182.0, 11.2, 0.78),
            (   4.0, -172.0, 10.8, 0.74),
        ]
        for (idx, o) in fgOaks.enumerated() {
            addOak(at: (o.0, o.1), height: o.2, width: 1.20, autumn: o.3, luma: 0.96, seed: UInt32(110 + idx), into: &oaks)
        }

        // B. 程序化泊松抖动网格植树：覆盖左红杉高脊、右侧深切冷杉谷、远中景环山林带与第 3 草丘散生树
        let cell: Float = 15.5
        var gz: Float = -215.0
        var cellSeq: UInt32 = 1000
        while gz <= 1280.0 {
            // 远距离自动放宽采样步长，兼顾远山林冠饱满度与极低实例顶点数
            let stepZ = gz > 650.0 ? cell * 1.65 : cell
            let spanX: Float = gz > 500.0 ? 640.0 : 540.0
            var gx: Float = -spanX
            while gx <= spanX + 80.0 {
                let stepX = abs(gx) > 300.0 || gz > 650.0 ? cell * 1.55 : cell
                cellSeq &+= 1
                let jx = (SonomaNoise.hash2i(Int32(gx), Int32(gz), seed: 1201) - 0.5) * stepX * 0.86
                let jz = (SonomaNoise.hash2i(Int32(gx), Int32(gz), seed: 1237) - 0.5) * stepZ * 0.86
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
        // 1. 严格保护第 1 主葡萄园、第 2 叠葡萄园及外围缓冲草带不被森林侵占
        if x > -62.0 && x < 48.0 && z > -76.0 && z < 116.0 { return }
        if SonomaTerrainBuilder.mainVineyardMask(x: x, z: z) > 0.05 { return }
        if SonomaTerrainBuilder.upperVineyardMask(x: x, z: z) > 0.06 { return }

        // 2. 保护右下牧草斜坡与蜿蜒木栅栏视野开阔
        let fx = SonomaTerrainBuilder.fencePathX(z: z)
        if z < 88.0 && x > fx - 12.0 && x < 175.0 { return }

        // 3. 保护酒庄小屋院落空地
        if hypot(x - 8.0, z - 264.0) < 14.0 { return }

        let rnd = SonomaNoise.hash2i(Int32(x * 3.0), Int32(z * 3.0), seed: 1409)
        let clump = SonomaNoise.fbm2D(x * 0.011, z * 0.011, octaves: 3, seed: 1451)

        // 4. 远中景第 3 翠绿草丘中央保持大片明亮绿茵，仅按低概率点缀散生树行
        let meadowMask = SonomaNoise.gaussian2D(x, z, cx: 4.0, cz: 645.0, rx: 108.0, rz: 108.0, angle: 0.08)
        if meadowMask > 0.34 {
            if rnd > 0.90 {
                addOak(at: (x, z), height: 11.0 + rnd * 5.0, width: 1.18, autumn: 0.30 + 0.45 * clump, luma: 1.04, seed: seq, into: &oaks)
            }
            return
        }

        // 5. 区域森林密度计算
        var density: Float = 0.0
        var oakRatio: Float = 0.10

        // 左前景与左中景海岸红杉山梁（原片左侧标志性金色尖塔树林）
        if x < -36.0 && z > -215.0 && z < 480.0 {
            let ridgeBand = SonomaNoise.smoothstep(-38.0, -72.0, x)
            density = max(density, ridgeBand * (0.72 + 0.26 * clump))
            oakRatio = x > -78.0 ? 0.22 : 0.08
        }

        // 右侧深切针叶林幽谷与远右冷杉大山坡（原片右侧墨绿密林，承托乳白海雾）
        if x > 92.0 && z > 35.0 {
            let rightRamp = SonomaNoise.smoothstep(92.0, 148.0, x)
            density = max(density, rightRamp * (0.82 + 0.18 * clump))
            oakRatio = x < 145.0 ? 0.24 : 0.05
        }

        // 第 2 叠山丘与第 3 草丘之间的中远景环抱森林带
        if z >= 285.0 {
            let belt = SonomaNoise.smoothstep(285.0, 345.0, z)
            density = max(density, belt * (0.68 + 0.28 * clump))
            oakRatio = 0.16
        }

        guard rnd < density else { return }

        let sizeJitter = 0.80 + 0.46 * SonomaNoise.hash2i(Int32(seq), 71, seed: 1511)
        let speciesPick = SonomaNoise.hash2i(Int32(seq), 19, seed: 1553)

        if speciesPick < oakRatio {
            let autumn = SonomaNoise.smoothstep(0.32, 0.78, clump) * 0.88
            addOak(
                at: (x, z),
                height: 13.5 * sizeJitter,
                width: 1.15 + 0.22 * rnd,
                autumn: autumn,
                luma: 0.90 + 0.20 * rnd,
                seed: seq,
                into: &oaks
            )
        } else {
            // 左侧迎阳山脊树冠更高挺、暖绿透亮；右侧深谷冷杉沉稳苍翠
            let baseH: Float = (x < -30.0 && z < 420.0) ? 24.5 : 22.0
            let valleyShade: Float = (x > 160.0 && z < 620.0) ? 0.78 : 0.94
            addRedwood(
                at: (x, z),
                height: baseH * sizeJitter,
                width: 0.92 + 0.26 * rnd,
                tint: 0.25 + 0.55 * clump,
                luma: 0.88 + 0.22 * rnd,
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
        let y = SonomaTerrainBuilder.terrainHeight(x: xz.0, z: xz.1) - 0.35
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
        let y = SonomaTerrainBuilder.terrainHeight(x: xz.0, z: xz.1) - 0.25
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
            windFlex: 0.68,
            groundOcclusion: 0.96
        ))
    }
}
