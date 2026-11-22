import Foundation
import simd

/// AAA 级三维交叉植物学枝叶卡片（3D Intersecting Botanical Branch Cards）森林构建器：
/// 彻底废除会产生“泡泡糖/花椰菜/圣诞尖锥感”的球体与圆锥壳，
/// 使用真实分叉松针大枝卡片与波裂橡树碎叶卡片在三维空间立体穿插，呈现航拍实拍级细碎针叶与透空林冠！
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

    // MARK: - 原型 1：海岸红杉 / 道格拉斯冷杉（树干 + 28 组三维拱折松针羽枝卡片 + 5 片直立冠梢卡片）

    private static func buildRedwoodPrototype() -> SonomaMeshAccumulator {
        var acc = SonomaMeshAccumulator(reserveVertices: 420, reserveIndices: 840)

        // 1. 深褐树干 + 浓密不规则内冠叶核（遮蔽树干电线杆感并提供硬件 HSR Early-Z 极速剔除，外轮廓全交给分叉真松针卡片！）
        appendTaperedCylinder(
            baseCenter: SIMD3<Float>(0, -0.05, 0),
            topCenter: SIMD3<Float>(0, 0.86, 0),
            baseRadius: 0.030,
            topRadius: 0.007,
            sides: 5,
            material: .treeTrunk,
            aoBottom: 0.08,
            aoTop: 0.22,
            into: &acc
        )
        appendDenseInnerCore(
            center: SIMD3<Float>(0, 0.48, 0),
            radii: SIMD3<Float>(0.068, 0.28, 0.068),
            taperTop: 0.38,
            material: .redwoodFoliage,
            seed: 501,
            into: &acc
        )

        // 2. 黄金角螺旋排布 32 枝修长挺拔的细碎红杉针叶枝簇（收窄单枝宽度消除大棕榈扇叶感，还原加州海岸红杉挺拔参差针叶冠！）
        let boughCount = 32
        let goldenAngle: Float = 2.3999632
        for i in 0..<boughCount {
            let fi = Float(i) / Float(boughCount - 1)
            let yBase = 0.06 + pow(fi, 0.92) * 0.84
            let az = Float(i) * goldenAngle + (SonomaNoise.hash2i(Int32(i), 7, seed: 503) - 0.5) * 0.32

            let jitter = 0.76 + 0.52 * SonomaNoise.hash2i(Int32(i), 19, seed: 521)
            let crownProfile = pow(1.0 - fi * 0.74, 0.68) * jitter
            let boughLen = 0.33 * crownProfile + 0.058
            let boughHalfW = boughLen * 0.64

            // 下部大枝水平微垂舒展，使相邻红杉枝叶自然交织成片，消除孤立丝柏柱感！
            let pitch = (-0.12 + fi * 0.68) + (jitter - 1.0) * 0.20
            let roll  = (SonomaNoise.hash2i(Int32(i), 31, seed: 547) - 0.5) * 0.65

            appendArchedBoughCard(
                origin: SIMD3<Float>(0, yBase, 0),
                azimuth: az,
                pitch: pitch,
                roll: roll,
                length: boughLen,
                halfWidth: boughHalfW,
                material: .redwoodFoliage,
                heightNorm: min(0.84, fi * 0.84),
                into: &acc
            )
        }

        // 3. 顶端 6 片挺拔细碎松针导梢卡片
        for k in 0..<6 {
            let az = Float(k) * (2.0 * .pi / 6.0) + 0.25
            appendArchedBoughCard(
                origin: SIMD3<Float>(0, 0.80 + Float(k) * 0.022, 0),
                azimuth: az,
                pitch: 1.24 - Float(k % 2) * 0.14,
                roll: 0.20,
                length: 0.18,
                halfWidth: 0.085,
                material: .redwoodFoliage,
                heightNorm: 0.85,
                into: &acc
            )
        }

        return acc
    }

    /// V 型微拱双折面松针/枝叶卡片（正反双面法线，内端树心深暗 AO，外梢明亮透光）
    private static func appendArchedBoughCard(
        origin: SIMD3<Float>,
        azimuth: Float,
        pitch: Float,
        roll: Float,
        length: Float,
        halfWidth: Float,
        material: SonomaMaterial,
        heightNorm: Float,
        into acc: inout SonomaMeshAccumulator
    ) {
        let ca = cos(azimuth), sa = sin(azimuth)
        let cp = cos(pitch), sp = sin(pitch)
        let fwd = SIMD3<Float>(ca * cp, sp, sa * cp)
        let horizRight = SIMD3<Float>(-sa, 0, ca)
        let baseUp = simd_cross(fwd, horizRight)

        let cr = cos(roll), sr = sin(roll)
        let side = horizRight * cr + baseUp * sr
        let cardUp = simd_normalize(-horizRight * sr + baseUp * cr)

        let pRootL = origin - side * (halfWidth * 0.65)
        let pRootC = origin + cardUp * (halfWidth * 0.16)
        let pRootR = origin + side * (halfWidth * 0.65)

        let tipBase = origin + fwd * length - SIMD3<Float>(0, length * 0.08, 0)
        let pTipL  = tipBase - side * halfWidth - cardUp * (halfWidth * 0.12)
        let pTipC  = tipBase + cardUp * (halfWidth * 0.14)
        let pTipR  = tipBase + side * halfWidth - cardUp * (halfWidth * 0.12)

        // 法线融合树冠整体外向球面法线与卡片朝上法线，避免平面硬反光跳变
        let outN = simd_normalize(fwd * 0.52 + SIMD3<Float>(0, 0.68, 0) + cardUp * 0.30)
        let underN = simd_normalize(fwd * 0.42 + SIMD3<Float>(0, -0.55, 0) - cardUp * 0.30)

        let innerAO = max(0.08, 0.12 + 0.36 * pow(heightNorm, 1.4))
        let outerAO = min(1.0, 0.62 + 0.38 * pow(heightNorm, 0.7))

        // UV: u ∈ [0.04, 0.96], v: root=0.06 -> tip=0.95 (严格落在非缠绕安全区内)
        func emitSide(nrm: SIMD3<Float>, flipWinding: Bool, shadeMul: Float) {
            let base = UInt32(acc.vertices.count)
            let v0 = SonomaVertex(position: pRootL, normal: nrm, uv: SIMD2<Float>(0.04, 0.06), material: material, variant: heightNorm, ao: innerAO * shadeMul)
            let v1 = SonomaVertex(position: pRootC, normal: nrm, uv: SIMD2<Float>(0.50, 0.06), material: material, variant: heightNorm, ao: (innerAO + 0.10) * shadeMul)
            let v2 = SonomaVertex(position: pRootR, normal: nrm, uv: SIMD2<Float>(0.96, 0.06), material: material, variant: heightNorm, ao: innerAO * shadeMul)
            let v3 = SonomaVertex(position: pTipL,  normal: nrm, uv: SIMD2<Float>(0.04, 0.95), material: material, variant: heightNorm, ao: outerAO * shadeMul)
            let v4 = SonomaVertex(position: pTipC,  normal: nrm, uv: SIMD2<Float>(0.50, 0.95), material: material, variant: heightNorm, ao: min(1.0, outerAO * 1.06) * shadeMul)
            let v5 = SonomaVertex(position: pTipR,  normal: nrm, uv: SIMD2<Float>(0.96, 0.95), material: material, variant: heightNorm, ao: outerAO * shadeMul)
            acc.vertices.append(contentsOf: [v0, v1, v2, v3, v4, v5])
            if !flipWinding {
                acc.indices.append(contentsOf: [
                    base + 0, base + 3, base + 4, base + 0, base + 4, base + 1,
                    base + 1, base + 4, base + 5, base + 1, base + 5, base + 2,
                ])
            } else {
                acc.indices.append(contentsOf: [
                    base + 0, base + 4, base + 3, base + 0, base + 1, base + 4,
                    base + 1, base + 5, base + 4, base + 1, base + 2, base + 5,
                ])
            }
        }

        emitSide(nrm: outN, flipWinding: false, shadeMul: 1.0)
        emitSide(nrm: underN, flipWinding: true, shadeMul: 0.58)
    }

    // MARK: - 原型 2：加州谷橡树 / 月桂 / 野灌木（分叉苍劲树干 + 26 组三维球冠交错碎叶枝簇卡片）

    private static func buildValleyOakPrototype() -> SonomaMeshAccumulator {
        var acc = SonomaMeshAccumulator(reserveVertices: 420, reserveIndices: 840)

        appendTaperedCylinder(
            baseCenter: SIMD3<Float>(0, -0.05, 0),
            topCenter: SIMD3<Float>(0.02, 0.32, -0.01),
            baseRadius: 0.052,
            topRadius: 0.032,
            sides: 6,
            material: .treeTrunk,
            aoBottom: 0.08,
            aoTop: 0.18,
            into: &acc
        )
        let limbs: [(SIMD3<Float>, SIMD3<Float>, Float)] = [
            (SIMD3<Float>(0.01, 0.25, 0.00), SIMD3<Float>(-0.24, 0.52,  0.09), 0.015),
            (SIMD3<Float>(0.02, 0.26, 0.00), SIMD3<Float>( 0.25, 0.50, -0.08), 0.015),
            (SIMD3<Float>(0.00, 0.27, 0.01), SIMD3<Float>( 0.04, 0.56,  0.22), 0.014),
            (SIMD3<Float>(0.01, 0.25,-0.01), SIMD3<Float>(-0.07, 0.50, -0.22), 0.014),
        ]
        for l in limbs {
            appendTaperedCylinder(baseCenter: l.0, topCenter: l.1, baseRadius: 0.025, topRadius: l.2, sides: 5, material: .treeTrunk, aoBottom: 0.10, aoTop: 0.16, into: &acc)
        }
        appendDenseInnerCore(
            center: SIMD3<Float>(0, 0.48, 0),
            radii: SIMD3<Float>(0.24, 0.17, 0.23),
            taperTop: 0.90,
            material: .oakFoliage,
            seed: 601,
            into: &acc
        )

        // 26 组从树冠中心向三维半球多角度舒展穿插的碎橡叶枝条卡片（variant <= 0.84 走卡片镂空）
        let canopyHub = SIMD3<Float>(0, 0.44, 0)
        let cardCount = 26
        let goldenAngle: Float = 2.3999632
        for i in 0..<cardCount {
            let fi = Float(i) / Float(cardCount - 1)
            let az = Float(i) * goldenAngle
            let elev = -0.20 + pow(fi, 0.82) * 1.56
            let roll = (SonomaNoise.hash2i(Int32(i), 23, seed: 613) - 0.5) * 1.4

            let dir = SIMD3<Float>(cos(az) * cos(elev), sin(elev), sin(az) * cos(elev))
            let startOffset = canopyHub + dir * SIMD3<Float>(0.08, 0.05, 0.08)
            let len: Float = (0.46 - 0.08 * fi) * (0.86 + 0.32 * SonomaNoise.hash2i(Int32(i), 41, seed: 631))

            appendOakFoliageCard(
                origin: startOffset,
                dir: dir,
                roll: roll,
                length: len,
                halfWidth: len * 0.72,
                canopyCenter: canopyHub,
                variant: fi * 0.82,
                into: &acc
            )
        }

        return acc
    }

    private static func appendOakFoliageCard(
        origin: SIMD3<Float>,
        dir: SIMD3<Float>,
        roll: Float,
        length: Float,
        halfWidth: Float,
        canopyCenter: SIMD3<Float>,
        variant: Float,
        into acc: inout SonomaMeshAccumulator
    ) {
        let fwd = simd_normalize(dir)
        let ref = abs(fwd.y) < 0.92 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let r0 = simd_normalize(simd_cross(ref, fwd))
        let u0 = simd_cross(fwd, r0)

        let cr = cos(roll), sr = sin(roll)
        let side = r0 * cr + u0 * sr
        let cardUp = -r0 * sr + u0 * cr

        let p0L = origin - side * (halfWidth * 0.85)
        let p0C = origin + cardUp * (halfWidth * 0.18)
        let p0R = origin + side * (halfWidth * 0.85)

        let tip = origin + fwd * length
        let p1L = tip - side * halfWidth - cardUp * (halfWidth * 0.14)
        let p1C = tip + cardUp * (halfWidth * 0.16)
        let p1R = tip + side * halfWidth - cardUp * (halfWidth * 0.14)

        func canopyNormal(_ p: SIMD3<Float>, biasUp: Float) -> SIMD3<Float> {
            let radial = p - canopyCenter
            let rN = simd_length(radial) > 1e-4 ? simd_normalize(radial) : SIMD3<Float>(0, 1, 0)
            return simd_normalize(rN * 0.78 + SIMD3<Float>(0, biasUp, 0))
        }

        let innerAO = max(0.10, 0.16 + 0.35 * max(0, fwd.y))
        let outerAO = min(1.0, 0.68 + 0.32 * max(0, fwd.y + 0.2))

        for back in [false, true] {
            let shade: Float = back ? 0.68 : 1.0
            let upBias: Float = back ? 0.15 : 0.35
            let base = UInt32(acc.vertices.count)
            let pts: [(SIMD3<Float>, SIMD2<Float>, Float)] = [
                (p0L, SIMD2<Float>(0.05, 0.08), innerAO * shade),
                (p0C, SIMD2<Float>(0.50, 0.08), (innerAO + 0.12) * shade),
                (p0R, SIMD2<Float>(0.95, 0.08), innerAO * shade),
                (p1L, SIMD2<Float>(0.05, 0.94), outerAO * shade),
                (p1C, SIMD2<Float>(0.50, 0.94), min(1.0, outerAO * 1.05) * shade),
                (p1R, SIMD2<Float>(0.95, 0.94), outerAO * shade),
            ]
            for (pt, uv, ao) in pts {
                acc.vertices.append(SonomaVertex(
                    position: pt,
                    normal: canopyNormal(pt, biasUp: upBias),
                    uv: uv,
                    material: .oakFoliage,
                    variant: variant,
                    ao: ao
                ))
            }
            if !back {
                acc.indices.append(contentsOf: [
                    base + 0, base + 3, base + 4, base + 0, base + 4, base + 1,
                    base + 1, base + 4, base + 5, base + 1, base + 5, base + 2,
                ])
            } else {
                acc.indices.append(contentsOf: [
                    base + 0, base + 4, base + 3, base + 0, base + 1, base + 4,
                    base + 1, base + 5, base + 4, base + 1, base + 2, base + 5,
                ])
            }
        }
    }

    /// 不规则凹凸深暗实心叶核（variant = 0.94 标记为不透明内冠核：既让森林浓密厚重不露电线杆，又触发硬件 HSR Early-Z 挡住后方重林！）
    private static func appendDenseInnerCore(
        center: SIMD3<Float>,
        radii: SIMD3<Float>,
        taperTop: Float,
        material: SonomaMaterial,
        seed: UInt32,
        into acc: inout SonomaMeshAccumulator
    ) {
        let rings = 5
        let sectors = 7
        let baseIdx = UInt32(acc.vertices.count)
        let stride = UInt32(sectors + 1)

        for r in 0...rings {
            let v = Float(r) / Float(rings)
            let phi = v * .pi
            let sinPhi = sin(phi), cosPhi = cos(phi)
            let taper = 1.0 - max(0, cosPhi) * (1.0 - taperTop)

            for s in 0...sectors {
                let u = Float(s) / Float(sectors)
                let theta = u * 2.0 * .pi
                let unit = SIMD3<Float>(sinPhi * cos(theta) * taper, cosPhi, sinPhi * sin(theta) * taper)
                let bump = 0.72 + 0.52 * SonomaNoise.valueNoise2D(unit.x * 3.5 + 1.7, unit.z * 3.5 + unit.y * 2.9, seed: seed)
                let pos = center + unit * radii * bump
                let nrm = simd_normalize(unit + SIMD3<Float>(0, 0.25, 0))
                let ao = max(0.08, min(0.58, 0.14 + 0.42 * max(0, cosPhi + 0.3)))
                acc.vertices.append(SonomaVertex(
                    position: pos,
                    normal: nrm,
                    uv: SIMD2<Float>(u * 2.0, v * 2.0),
                    material: material,
                    variant: 0.94,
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

    // MARK: - 索诺玛真实混交森林布设（彻底移除栅栏排队黄球，还原真实红杉/谷橡树/荒坡灌丛！）

    private static func populateForestInstances() -> ([SonomaTreeInstance], [SonomaTreeInstance]) {
        var redwoods: [SonomaTreeInstance] = []
        var oaks: [SonomaTreeInstance] = []
        redwoods.reserveCapacity(4_500)
        oaks.reserveCapacity(1_600)

        // A1. ★ 右前景与左下坡面「四级幂律多物种植物群落」（老谷橡树 -> 中型分枝灌木 -> 鼠尾草/铁锈红矮灌丛 -> 数百簇鲜绿/枯金贴地野草簇！）
        let heroSlopeTrees: [(Float, Float, Float, Float, Float)] = [
            // 苍劲老谷橡树与伴生中型杂木（缩小孤立大球感，三五错落共生）
            ( 86.0, -44.0, 12.8, 1.35, 0.84),
            ( 95.0, -51.0,  8.8, 1.30, 0.72),
            ( 78.0, -37.0,  6.5, 1.36, 0.58),
            (134.0, -98.0, 11.2, 1.32, 0.22),
            (146.0, -78.0, 12.6, 1.28, 0.32),
            (118.0, -18.0, 11.5, 1.30, 0.38),
            (158.0,-132.0, 10.4, 1.34, 0.16),
        ]
        for (idx, o) in heroSlopeTrees.enumerated() {
            addOak(at: (o.0, o.1), height: o.2, width: o.3, autumn: o.4, luma: 0.96, seed: UInt32(10 + idx), into: &oaks)
        }

        // 右下与左下坡面「自然母子聚落多物种乔灌群落」（围绕主橡树群、冲沟凹槽与篱笆沿线抱团共生，杜绝开阔草面孤立黑麻子！）
        let groveCenters: [(cx: Float, cz: Float, radius: Float, count: Int, baseH: Float, hueCenter: Float)] = [
            ( 88.0, -44.0, 24.0, 22, 6.5, 0.78), // 主秋色谷橡树林缘灌木伴生群（橙金 + 铁锈红 + 橄榄）
            (138.0, -88.0, 28.0, 26, 7.2, 0.35), // 右坡中段月桂与鼠尾草混交林丛（灰绿 + 深橄榄 + 金黄）
            (122.0, -16.0, 22.0, 18, 6.8, 0.52), // 右上鞍部常绿栎与秋灌聚落
            (164.0,-142.0, 30.0, 24, 6.2, 0.22), // 右下角鲜绿与灰绿海岸灌木群
            ( 68.0, -18.0, 14.0, 12, 3.4, 0.65), // 篱笆上段金褐野灌丛
            ( 54.0, -76.0, 12.0, 10, 2.8, 0.18), // 篱笆中段鲜绿荆棘矮篱丛
            ( 40.0,-138.0, 14.0, 11, 3.1, 0.42), // 篱笆下段橄榄灌木丛
            (106.0,-128.0, 18.0, 14, 3.8, 0.85), // 右下坡腰铁锈红漆树与金草灌丛
        ]
        var scrubSeq: UInt32 = 500
        for g in groveCenters {
            for _ in 0..<g.count {
                scrubSeq &+= 1
                let u1 = SonomaNoise.hash2i(Int32(scrubSeq), 11, seed: 557)
                let u2 = SonomaNoise.hash2i(Int32(scrubSeq), 29, seed: 569)
                let u3 = SonomaNoise.hash2i(Int32(scrubSeq), 47, seed: 577)

                let ang = u1 * 2.0 * .pi
                // 中心高大密集、外缘低矮渐散的自然母子幂律聚落！
                let dist = pow(u2, 0.85) * g.radius
                let px = g.cx + cos(ang) * dist
                let pz = g.cz + sin(ang) * dist * 0.85

                let fx = SonomaTerrainBuilder.fencePathX(z: pz)
                guard px > fx - 2.2 else { continue }

                let radialScale = 1.0 - 0.62 * (dist / max(g.radius, 1.0))
                let plantH = max(1.6, g.baseH * radialScale * (0.55 + 0.75 * u3))
                let widthMul: Float = plantH < 3.5 ? 1.65 : 1.34
                let hue = min(0.98, max(0.02, g.hueCenter + (u3 - 0.5) * 0.48))

                addOak(
                    at: (px, pz),
                    height: plantH,
                    width: widthMul,
                    autumn: hue,
                    luma: 0.84 + 0.28 * u1,
                    seed: scrubSeq,
                    into: &oaks
                )
            }
        }

        // 左前景红土林间空地同样点缀多色彩野生矮灌木与鲜绿/铁锈红草丛，丰富左下近景生态！
        for sx in stride(from: Float(-145.0), through: Float(-35.0), by: 6.5) {
            for sz in stride(from: Float(-195.0), through: Float(-118.0), by: 6.5) {
                scrubSeq &+= 1
                let r1 = SonomaNoise.hash2i(Int32(scrubSeq), 17, seed: 587)
                guard r1 < 0.48 else { continue }
                let px = sx + (r1 - 0.5) * 5.0
                let pz = sz + (SonomaNoise.hash2i(Int32(scrubSeq), 31, seed: 599) - 0.5) * 5.0
                if SonomaTerrainBuilder.mainVineyardMask(x: px, z: pz) > 0.10 { continue }
                let hue = SonomaNoise.hash2i(Int32(scrubSeq), 43, seed: 607)
                addOak(at: (px, pz), height: 0.85 + r1 * 3.2, width: 1.48, autumn: hue, luma: 0.88, seed: scrubSeq, into: &oaks)
            }
        }

        // A2. 第 2 叠葡萄园山丘顶端浓密苍劲的加州谷橡树群（酒庄小屋林荫背景）
        let crestOakGrove: [(Float, Float, Float, Float)] = [
            ( 22.0, 258.0, 19.5, 0.46), ( 31.0, 263.0, 21.5, 0.56), ( 40.0, 257.0, 18.8, 0.62),
            ( 48.0, 265.0, 20.2, 0.42), ( 56.0, 260.0, 17.2, 0.68), ( 14.0, 264.0, 16.0, 0.50),
            ( 65.0, 251.0, 15.4, 0.74), ( 73.0, 246.0, 13.2, 0.80), (  1.0, 267.0, 14.8, 0.38),
            ( -9.0, 263.0, 13.5, 0.52), ( 35.0, 273.0, 18.0, 0.35), ( 50.0, 274.0, 16.8, 0.46),
            ( 84.0, 237.0, 13.8, 0.82), ( 92.0, 232.0, 11.4, 0.75), (-22.0, 258.0, 12.0, 0.44),
        ]
        for (idx, o) in crestOakGrove.enumerated() {
            addOak(at: (o.0, o.1), height: o.2, width: 1.32, autumn: o.3, luma: 1.02, seed: UInt32(40 + idx), into: &oaks)
        }

        // A3. 前景左下与中下海岸红杉 + 月桂灌木混交林冠（缩小单树体积并加密交织，消解孤立模型树感！）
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
                    addOak(at: (x, z), height: 6.5 + rnd * 13.0, width: 1.28, autumn: 0.15 + 0.72 * rnd, luma: 0.92, seed: fgSeq, into: &oaks)
                } else {
                    let h: Float = 11.5 + (rnd - 0.30) * 13.5
                    addRedwood(at: (x, z), height: h, width: 1.15, tint: 0.25 + 0.55 * rnd, luma: 0.94, occ: 0.88, seed: fgSeq, into: &redwoods)
                }
            }
        }

        // B. 全山谷高郁闭度混交林海（缩小单树尺度至真实航拍比例 14~21m，加密交融为浑然一体的森林绒毯！）
        let baseCell: Float = 10.6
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

        // 远中景第 3 宽缓草甸台地：开阔草坡中央点缀稀疏低矮树行
        let meadowMask = SonomaNoise.gaussian2D(x, z, cx: -6.0, cz: 645.0, rx: 145.0, rz: 115.0, angle: 0.06)
        if meadowMask > 0.40 {
            if rnd > 0.955 {
                addOak(at: (x, z), height: 10.5 + rnd * 4.5, width: 1.24, autumn: 0.18 + 0.30 * clump, luma: 0.96, seed: seq, into: &oaks)
            }
            return
        }

        var density: Float = 0.0
        var oakRatio: Float = 0.18

        if x < -32.0 && z < 500.0 {
            let ridgeBand = SonomaNoise.smoothstep(-32.0, -58.0, x)
            density = max(density, ridgeBand * (0.92 + 0.08 * clump))
            oakRatio = x > -82.0 ? 0.24 : 0.12
        }

        if x > 84.0 && z > 22.0 {
            let rightRamp = SonomaNoise.smoothstep(84.0, 128.0, x)
            density = max(density, rightRamp * (0.94 + 0.06 * clump))
            oakRatio = x < 138.0 ? 0.20 : 0.06
        }

        if z >= 280.0 {
            let belt = SonomaNoise.smoothstep(280.0, 328.0, z)
            density = max(density, belt * (0.88 + 0.12 * clump))
            oakRatio = 0.16
        }

        guard rnd < density else { return }

        let sizeJitter = 0.74 + 0.58 * SonomaNoise.hash2i(Int32(seq), 71, seed: 1511)
        let speciesPick = SonomaNoise.hash2i(Int32(seq), 19, seed: 1553)

        if speciesPick < oakRatio {
            let autumn = SonomaNoise.hash2i(Int32(seq), 89, seed: 1571)
            addOak(
                at: (x, z),
                height: 11.5 * sizeJitter,
                width: 1.28 + 0.22 * rnd,
                autumn: autumn * 0.85,
                luma: 0.86 + 0.22 * rnd,
                seed: seq,
                into: &oaks
            )
        } else {
            let baseH: Float = (x < -30.0 && z < 440.0) ? 23.5 : 21.0
            let valleyShade: Float = (x > 145.0 && z < 720.0) ? 0.62 : 0.90
            addRedwood(
                at: (x, z),
                height: baseH * sizeJitter,
                width: 1.15 + 0.26 * rnd,
                tint: 0.20 + 0.55 * clump,
                luma: 0.84 + 0.24 * rnd,
                occ: valleyShade,
                seed: seq,
                into: &redwoods
            )
        }
    }

    @inline(__always)
    private static func fractFloat(_ v: Float) -> Float {
        v - floor(v)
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
        // 矮灌木与贴地野草簇 (<5m) 将底部树干深埋入地面以下，使枝叶直接从草土中抱地蓬松长出，彻底消除迷你盆栽小木棍感！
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
            windFlex: 0.65,
            groundOcclusion: 0.94
        ))
    }
}
