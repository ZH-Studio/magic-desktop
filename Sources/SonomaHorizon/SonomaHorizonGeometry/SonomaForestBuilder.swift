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
        let nearRedwoodMesh = buildDetailedRedwoodPrototype(whorlCount: 14, branchesPerWhorl: 4, detailed: false)
        let nearOakMesh     = buildDetailedOakPrototype(lobeDetail: 7, detailed: true)
        let redwoodMesh     = buildDetailedRedwoodPrototype(whorlCount: 9, branchesPerWhorl: 3, detailed: false)
        let oakMesh         = buildDetailedOakPrototype(lobeDetail: 4, detailed: false)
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

    // MARK: - 海岸红杉 / 道格拉斯冷杉：饱满连绵窄圆锥尖塔（上冠加密包裹树干，彻底消灭细长鱼刺光杆顶！）

    private static func buildDetailedRedwoodPrototype(whorlCount: Int, branchesPerWhorl: Int, detailed: Bool) -> SonomaMeshAccumulator {
        var acc = SonomaMeshAccumulator(reserveVertices: whorlCount * branchesPerWhorl * 20, reserveIndices: whorlCount * branchesPerWhorl * 40)

        // 树干最高停在 0.80（绝不戳出树顶变成天线光杆！）
        appendTaperedCylinder(
            baseCenter: SIMD3<Float>(0, -0.05, 0),
            topCenter: SIMD3<Float>(0, 0.80, 0),
            baseRadius: 0.028,
            topRadius: 0.006,
            sides: detailed ? 6 : 5,
            material: .treeTrunk,
            aoBottom: 0.08,
            aoTop: 0.25,
            into: &acc
        )

        // 饱满柔和的树心遮光锥核（锁住树冠中轴浓密体积感，彻底杜绝看到孤立单根主干穿出鱼骨刺！）
        appendConicalSolidCore(
            baseY: 0.08, topY: 0.84,
            baseRadius: 0.115, topRadius: 0.022,
            material: .redwoodFoliage,
            seed: 501,
            into: &acc
        )

        let goldenAngle: Float = 2.3999632
        var idxSeq = 0
        for w in 0..<whorlCount {
            let fw = Float(w) / Float(max(whorlCount - 1, 1))
            let whorlY = 0.06 + pow(fw, 0.90) * 0.85
            let whorlRot = Float(w) * goldenAngle

            // 真实海岸红杉窄圆锥尖塔冠廓线：下部丰满，向上稳步收束为挺拔锐利的松柏塔尖（消除圆头灌木感，同时包裹住 0.80 主干不露鱼刺！）
            let coneEnv = 0.08 + 0.92 * pow(max(0.0, 1.0 - fw * 0.94), 0.78)

            for b in 0..<branchesPerWhorl {
                idxSeq += 1
                let azJitter = (SonomaNoise.hash2i(Int32(idxSeq), 7, seed: 503) - 0.5) * 0.45
                let az = whorlRot + Float(b) * (2.0 * .pi / Float(branchesPerWhorl)) + azJitter
                let yJit = (SonomaNoise.hash2i(Int32(idxSeq), 13, seed: 509) - 0.5) * 0.032
                let y0 = max(0.05, whorlY + yJit)

                let lenJitter = 0.76 + 0.48 * SonomaNoise.hash2i(Int32(idxSeq), 19, seed: 521)
                let boughLen = (0.29 * coneEnv + 0.024) * lenJitter
                let halfW = boughLen * 0.64

                let basePitch: Float = -0.10 + fw * 0.74
                let pitch = basePitch + (SonomaNoise.hash2i(Int32(idxSeq), 43, seed: 563) - 0.5) * 0.22
                let roll = (SonomaNoise.hash2i(Int32(idxSeq), 31, seed: 547) - 0.5) * 0.42

                appendConiferBoughCluster(
                    origin: SIMD3<Float>(0, y0, 0),
                    azimuth: az,
                    pitch: pitch,
                    roll: roll,
                    length: boughLen,
                    halfWidth: halfW,
                    canopyCenter: SIMD3<Float>(0, 0.46, 0),
                    heightNorm: min(0.94, fw * 0.92),
                    crossFin: false,
                    seed: UInt32(700 + idxSeq * 17),
                    into: &acc
                )
            }
        }

        // 顶端挺拔尖锐的红杉导梢簇（形成鲜明锯齿尖塔天际线！）
        let spireCount = detailed ? 6 : 4
        for k in 0..<spireCount {
            let fk = Float(k) / Float(spireCount)
            let az = Float(k) * goldenAngle + 0.3
            appendConiferBoughCluster(
                origin: SIMD3<Float>(0, 0.83 + fk * 0.09, 0),
                azimuth: az,
                pitch: 1.15 + fk * 0.28,
                roll: (fk - 0.5) * 0.35,
                length: 0.15 * (1.0 - fk * 0.35),
                halfWidth: 0.048 * (1.0 - fk * 0.30),
                canopyCenter: SIMD3<Float>(0, 0.62, 0),
                heightNorm: 0.96,
                crossFin: false,
                seed: UInt32(960 + k * 13),
                into: &acc
            )
        }

        return acc
    }

    // MARK: - 加州谷橡树 / 混交阔叶树：Y 形分叉虬枝 + 多子团蓬松花椰菜云朵叶冠（零塑料实心球、零海胆直刺！）

    private static func buildDetailedOakPrototype(lobeDetail: Int, detailed: Bool) -> SonomaMeshAccumulator {
        var acc = SonomaMeshAccumulator(reserveVertices: lobeDetail * 7 * 24 + 96, reserveIndices: lobeDetail * 7 * 48 + 192)

        // 主树干与 3 条斜伸虬曲分叉主木枝
        appendTaperedCylinder(
            baseCenter: SIMD3<Float>(0, -0.05, 0),
            topCenter: SIMD3<Float>(0.01, 0.34, 0.0),
            baseRadius: 0.044,
            topRadius: 0.024,
            sides: 5,
            material: .treeTrunk,
            aoBottom: 0.08,
            aoTop: 0.18,
            into: &acc
        )
        if detailed {
            let limbs: [(SIMD3<Float>, SIMD3<Float>, Float)] = [
                (SIMD3<Float>(0.0, 0.28, 0.0), SIMD3<Float>(-0.14, 0.50,  0.05), 0.016),
                (SIMD3<Float>(0.0, 0.30, 0.0), SIMD3<Float>( 0.15, 0.48, -0.04), 0.015),
                (SIMD3<Float>(0.0, 0.31, 0.0), SIMD3<Float>( 0.02, 0.56,  0.11), 0.014),
            ]
            for lb in limbs {
                appendTaperedCylinder(baseCenter: lb.0, topCenter: lb.1, baseRadius: lb.2, topRadius: lb.2 * 0.45, sides: 4, material: .treeTrunk, aoBottom: 0.14, aoTop: 0.24, into: &acc)
            }
        }

        let canopyCenter = SIMD3<Float>(0, 0.39, 0)
        // 7 团低伏宽展的谷橡树亚冠团簇（树冠下缘自然垂拂至 0.22，彻底消除高脚棒棒糖感，塑造浑厚抱团老橡树冠！）
        let subCanopyLobes: [(center: SIMD3<Float>, radius: Float, hBias: Float)] = [
            (SIMD3<Float>( 0.00, 0.51,  0.01), 0.19, 0.94),
            (SIMD3<Float>(-0.17, 0.40,  0.06), 0.17, 0.76),
            (SIMD3<Float>( 0.18, 0.39, -0.05), 0.17, 0.74),
            (SIMD3<Float>(-0.06, 0.42, -0.16), 0.16, 0.78),
            (SIMD3<Float>( 0.07, 0.41,  0.16), 0.16, 0.77),
            (SIMD3<Float>(-0.23, 0.29, -0.06), 0.14, 0.52),
            (SIMD3<Float>( 0.22, 0.28,  0.08), 0.14, 0.50),
        ]

        let goldenAngle: Float = 2.3999632
        var cardSeq: UInt32 = 1100
        for (lIdx, lobe) in subCanopyLobes.enumerated() {
            // 每个子叶团由多倾角交错外展叶枝卡片簇拥而成（打破贴球光滑圆壳感，让树冠外缘伸出自然毛茸茸的蓬松碎叶枝梢！）
            for c in 0..<lobeDetail {
                cardSeq &+= 1
                let fc = Float(c) / Float(max(lobeDetail - 1, 1))
                let az = Float(c) * goldenAngle + Float(lIdx) * 1.13
                let elev = -0.30 + fc * 1.60
                let dir = SIMD3<Float>(cos(az) * cos(elev), sin(elev), sin(az) * cos(elev))
                let tiltJit = SIMD3<Float>(
                    (SonomaNoise.hash2i(Int32(cardSeq), 5, seed: 617) - 0.5) * 0.95,
                    (SonomaNoise.hash2i(Int32(cardSeq), 11, seed: 619) - 0.5) * 0.75,
                    (SonomaNoise.hash2i(Int32(cardSeq), 17, seed: 629) - 0.5) * 0.95
                )
                let cardNormalDir = simd_normalize(dir * 0.62 + tiltJit)
                let shellOrigin = lobe.center + dir * (lobe.radius * (0.42 + 0.38 * SonomaNoise.hash2i(Int32(cardSeq), 23, seed: 641)))
                let jitter = 0.86 + 0.42 * SonomaNoise.hash2i(Int32(cardSeq), 19, seed: 631)
                let patchRadius = lobe.radius * 1.18 * jitter
                let hNorm = min(0.95, max(0.14, lobe.hBias * (0.68 + 0.34 * max(0, sin(elev)))))

                appendBillowingOakLeafPatch(
                    center: shellOrigin,
                    outwardDir: cardNormalDir,
                    radius: patchRadius,
                    lobeCenter: lobe.center,
                    canopyCenter: canopyCenter,
                    heightNorm: hNorm,
                    roll: Float(c) * 1.35 + Float(lIdx) * 0.7,
                    into: &acc
                )
            }
        }

        return acc
    }

    /// 海岸红杉水平微垂大羽枝簇（主水平微拱羽枝席 + 可选交叉斜翼针簇，兼具真实水平层叠阶梯感与侧向立体厚度）
    private static func appendConiferBoughCluster(
        origin: SIMD3<Float>,
        azimuth: Float,
        pitch: Float,
        roll: Float,
        length: Float,
        halfWidth: Float,
        canopyCenter: SIMD3<Float>,
        heightNorm: Float,
        crossFin: Bool,
        seed: UInt32,
        into acc: inout SonomaMeshAccumulator
    ) {
        appendSingleNeedleCard(
            origin: origin, azimuth: azimuth, pitch: pitch, roll: roll,
            length: length, halfWidth: halfWidth,
            canopyCenter: canopyCenter, heightNorm: heightNorm, seed: seed, into: &acc
        )
        if crossFin {
            // 叠加一片微窄斜倾 48° 的副针簇，使水平树枝在平视航拍下依然蓬松厚实而不露纸片薄边
            appendSingleNeedleCard(
                origin: origin + SIMD3<Float>(0, length * 0.04, 0),
                azimuth: azimuth + 0.04,
                pitch: pitch + 0.06,
                roll: roll + 0.84,
                length: length * 0.88,
                halfWidth: halfWidth * 0.72,
                canopyCenter: canopyCenter,
                heightNorm: heightNorm,
                seed: seed &+ 7,
                into: &acc
            )
        }
    }

    private static func appendSingleNeedleCard(
        origin: SIMD3<Float>,
        azimuth: Float,
        pitch: Float,
        roll: Float,
        length: Float,
        halfWidth: Float,
        canopyCenter: SIMD3<Float>,
        heightNorm: Float,
        seed: UInt32,
        into acc: inout SonomaMeshAccumulator
    ) {
        let ca = cos(azimuth), sa = sin(azimuth)
        let cp = cos(pitch), sp = sin(pitch)
        let fwd = SIMD3<Float>(ca * cp, sp, sa * cp)
        let hRight = SIMD3<Float>(-sa, 0, ca)
        let bUp = simd_cross(fwd, hRight)

        let cr = cos(roll), sr = sin(roll)
        let side = hRight * cr + bUp * sr
        let cardUp = simd_normalize(-hRight * sr + bUp * cr)

        let hw = halfWidth * 1.15
        let len = length * 1.08
        let p0L = origin - side * (hw * 0.62)
        let p0C = origin + cardUp * (hw * 0.14)
        let p0R = origin + side * (hw * 0.62)

        // 中段拱起、末端自然微垂并收尖
        let mid = origin + fwd * (len * 0.54) + cardUp * (len * 0.07)
        let pML = mid - side * hw - cardUp * (hw * 0.08)
        let pMC = mid + cardUp * (hw * 0.14)
        let pMR = mid + side * hw - cardUp * (hw * 0.08)

        let tip = origin + fwd * len - SIMD3<Float>(0, len * 0.06, 0)
        let p1L = tip - side * (hw * 0.16)
        let p1C = tip + fwd * (len * 0.10) + cardUp * (hw * 0.04)
        let p1R = tip + side * (hw * 0.16)

        func smoothCrownN(_ pos: SIMD3<Float>, upBias: Float) -> SIMD3<Float> {
            let radial = pos - canopyCenter
            let rN = simd_length(radial) > 1e-4 ? simd_normalize(radial) : SIMD3<Float>(0, 1, 0)
            return simd_normalize(rN * 0.68 + cardUp * (0.32 * upBias) + SIMD3<Float>(0, 0.18, 0))
        }

        let innerAO = max(0.06, 0.10 + 0.32 * pow(heightNorm, 1.35))
        let midAO   = min(0.92, 0.42 + 0.40 * pow(heightNorm, 0.90))
        let outerAO = min(1.00, 0.72 + 0.28 * pow(heightNorm, 0.65))
        let vSeed = min(0.92, heightNorm * 0.80 + SonomaNoise.hash2i(Int32(seed), 3, seed: 777) * 0.12)

        for back in [false, true] {
            let shade: Float = back ? 0.68 : 1.0
            let upSgn: Float = back ? -1.0 : 1.0
            let base = UInt32(acc.vertices.count)
            let verts: [(SIMD3<Float>, SIMD2<Float>, Float)] = [
                (p0L, SIMD2<Float>(0.18, 0.06), innerAO * shade),
                (p0C, SIMD2<Float>(0.50, 0.06), (innerAO + 0.08) * shade),
                (p0R, SIMD2<Float>(0.82, 0.06), innerAO * shade),
                (pML, SIMD2<Float>(0.05, 0.54), midAO * shade),
                (pMC, SIMD2<Float>(0.50, 0.54), (midAO + 0.10) * shade),
                (pMR, SIMD2<Float>(0.95, 0.54), midAO * shade),
                (p1L, SIMD2<Float>(0.32, 0.95), outerAO * shade),
                (p1C, SIMD2<Float>(0.50, 0.95), min(1.0, outerAO * 1.04) * shade),
                (p1R, SIMD2<Float>(0.68, 0.95), outerAO * shade),
            ]
            for (pt, uv, ao) in verts {
                acc.vertices.append(SonomaVertex(
                    position: pt,
                    normal: smoothCrownN(pt, upBias: upSgn),
                    uv: uv,
                    material: .redwoodFoliage,
                    variant: vSeed,
                    ao: ao
                ))
            }
            let quads: [(UInt32, UInt32, UInt32, UInt32)] = [
                (0, 3, 4, 1), (1, 4, 5, 2),
                (3, 6, 7, 4), (4, 7, 8, 5),
            ]
            for (q0, q1, q2, q3) in quads {
                if !back {
                    acc.indices.append(contentsOf: [base + q0, base + q1, base + q2, base + q0, base + q2, base + q3])
                } else {
                    acc.indices.append(contentsOf: [base + q0, base + q2, base + q1, base + q0, base + q3, base + q2])
                }
            }
        }
    }

    /// 谷橡树切向微拱碎叶球壳片（贴合亚冠子叶团外表面微拱弯曲，塑造花椰菜云朵状蓬松阔叶冠与团间深腔 AO！）
    private static func appendBillowingOakLeafPatch(
        center: SIMD3<Float>,
        outwardDir: SIMD3<Float>,
        radius: Float,
        lobeCenter: SIMD3<Float>,
        canopyCenter: SIMD3<Float>,
        heightNorm: Float,
        roll: Float,
        into acc: inout SonomaMeshAccumulator
    ) {
        let nOut = simd_length(outwardDir) > 1e-4 ? simd_normalize(outwardDir) : SIMD3<Float>(0, 1, 0)
        let ref = abs(nOut.y) < 0.92 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let b1 = simd_normalize(simd_cross(ref, nOut))
        let b2 = simd_cross(nOut, b1)
        let cr = cos(roll), sr = sin(roll)
        let uAxis = b1 * cr + b2 * sr
        let vAxis = -b1 * sr + b2 * cr

        // 5 顶点微弯碎叶团片（轻微曲率 0.12，外缘完整延展采样 G 通道边缘细碎裂叶，彻底消除光滑土豆圆球感！）
        let cupDepth = radius * 0.12
        let pC  = center + nOut * (cupDepth * 0.5)
        let pBL = center - uAxis * radius - vAxis * radius - nOut * cupDepth
        let pBR = center + uAxis * radius - vAxis * radius - nOut * cupDepth
        let pTR = center + uAxis * radius + vAxis * radius - nOut * cupDepth
        let pTL = center - uAxis * radius + vAxis * radius - nOut * cupDepth

        func lobeNormal(_ pt: SIMD3<Float>, flip: Float) -> SIMD3<Float> {
            let fromCanopy = pt - canopyCenter
            let fromLobe   = pt - lobeCenter
            let nMacro = simd_length(fromCanopy) > 1e-4 ? simd_normalize(fromCanopy) : nOut
            let nSub   = simd_length(fromLobe) > 1e-4 ? simd_normalize(fromLobe) : nOut
            // 55% 树冠整体朝向 + 45% 子叶团独立球面朝向 -> 每个子叶团自带立体高光与团间深沟阴影！
            return simd_normalize(nMacro * 0.52 + nSub * 0.48 + nOut * (0.14 * flip))
        }

        let centerAO = min(1.0, 0.54 + 0.46 * heightNorm)
        let rimAO    = max(0.14, 0.24 + 0.46 * heightNorm)
        let vSeed    = min(0.90, heightNorm * 0.85)

        for back in [false, true] {
            let shade: Float = back ? 0.72 : 1.0
            let flip: Float = back ? -1.0 : 1.0
            let base = UInt32(acc.vertices.count)
            let pts: [(SIMD3<Float>, SIMD2<Float>, Float)] = [
                (pC,  SIMD2<Float>(0.50, 0.52), centerAO * shade),
                (pBL, SIMD2<Float>(0.03, 0.03), rimAO * shade),
                (pBR, SIMD2<Float>(0.97, 0.03), rimAO * shade),
                (pTR, SIMD2<Float>(0.97, 0.97), (rimAO + 0.08) * shade),
                (pTL, SIMD2<Float>(0.03, 0.97), (rimAO + 0.08) * shade),
            ]
            for (pt, uv, ao) in pts {
                acc.vertices.append(SonomaVertex(
                    position: pt,
                    normal: lobeNormal(pt, flip: flip),
                    uv: uv,
                    material: .oakFoliage,
                    variant: vSeed,
                    ao: ao
                ))
            }
            let tris: [(UInt32, UInt32, UInt32)] = [
                (0, 1, 2), (0, 2, 3), (0, 3, 4), (0, 4, 1)
            ]
            for (t0, t1, t2) in tris {
                if !back {
                    acc.indices.append(contentsOf: [base + t0, base + t1, base + t2])
                } else {
                    acc.indices.append(contentsOf: [base + t0, base + t2, base + t1])
                }
            }
        }
    }

    private static func appendConicalSolidCore(
        baseY: Float,
        topY: Float,
        baseRadius: Float,
        topRadius: Float,
        material: SonomaMaterial,
        seed: UInt32,
        into acc: inout SonomaMeshAccumulator
    ) {
        let rings = 4
        let sectors = 7
        let baseIdx = UInt32(acc.vertices.count)
        let stride = UInt32(sectors + 1)
        let center = SIMD3<Float>(0, (baseY + topY) * 0.5, 0)

        for r in 0...rings {
            let v = Float(r) / Float(rings)
            let y = baseY + (topY - baseY) * v
            let ringProfile = sin(v * .pi * 0.88 + 0.12)
            let rad = (baseRadius * (1.0 - v) + topRadius * v) * (0.75 + 0.35 * ringProfile)

            for s in 0...sectors {
                let u = Float(s) / Float(sectors)
                let th = u * 2.0 * .pi
                let bump = 0.76 + 0.44 * SonomaNoise.valueNoise2D(cos(th) * 2.5 + 1.3, v * 3.5 + sin(th) * 2.5, seed: seed)
                let pos = SIMD3<Float>(cos(th) * rad * bump, y, sin(th) * rad * bump)
                let nrm = simd_normalize(pos - center + SIMD3<Float>(0, 0.22, 0))
                let ao = max(0.08, min(0.55, 0.12 + 0.42 * v))
                acc.vertices.append(SonomaVertex(
                    position: pos,
                    normal: nrm,
                    uv: SIMD2<Float>(u, v),
                    material: material,
                    variant: 0.98, // 标记为不透明内冠核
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
                acc.indices.append(contentsOf: [a, d, b, a, c, d])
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

        // 1) 右下草坡紧邻篱笆弯口右下方的疏朗秋金老谷橡树（透光暖杏金叶冠 + 自然矮伴生灌丛，告别深褐石块感！）
        addOak(at: (58.0, -68.0), height: 19.0, width: 1.42, autumn: 0.68, luma: 1.12, trunkSinkOverride: 2.6, seed: 11, into: &oaks)
        addOak(at: (71.0, -78.0), height:  8.5, width: 1.38, autumn: 0.56, luma: 0.92, trunkSinkOverride: 2.4, seed: 14, into: &oaks)
        addOak(at: (49.0, -82.0), height:  6.5, width: 1.36, autumn: 0.44, luma: 0.84, trunkSinkOverride: 2.0, seed: 15, into: &oaks)
        addOak(at: (94.0, -64.0), height: 12.0, width: 1.32, autumn: 0.34, luma: 0.80, trunkSinkOverride: 3.2, seed: 12, into: &oaks)
        addOak(at: (114.0,-88.0), height: 13.0, width: 1.30, autumn: 0.28, luma: 0.76, trunkSinkOverride: 3.4, seed: 13, into: &oaks)

        // 2) ★ 前景混交森林金字塔轮廓：高耸海岸红杉 + 右侧逐步跌落入林缘，自然穿插暖橄榄金阔叶大冠
        let heroFgSpireConifers: [(Float, Float, Float, Float)] = [
            (-58.0, -144.0, 32.5, 0.98), (-46.0, -138.0, 34.5, 0.94), (-26.0, -142.0, 27.5, 1.00),
            (-12.0, -148.0, 23.0, 1.02), ( -4.0, -152.0, 18.0, 1.06), (  6.0, -155.0, 13.5, 1.10),
            (-68.0, -148.0, 27.0, 0.96), (-52.0, -158.0, 29.0, 0.98), (-18.0, -162.0, 24.5, 1.00),
            ( -2.0, -168.0, 19.5, 1.04), ( 12.0, -172.0, 15.5, 1.08), ( 22.0, -176.0, 12.0, 1.12),
        ]
        for (idx, hc) in heroFgSpireConifers.enumerated() {
            addRedwood(at: (hc.0, hc.1), height: hc.2, width: hc.3, tint: 0.62, luma: 1.02, occ: 0.88, seed: UInt32(70 + idx), into: &redwoods)
        }
        let goldenPoplars: [(Float, Float, Float, Float)] = [
            (-36.0, -152.0, 28.5, 0.48),
            (-26.0, -158.0, 25.5, 0.44),
            (-47.0, -154.0, 25.0, 0.52),
            (-16.0, -158.0, 21.5, 0.46),
            (-60.0, -156.0, 22.5, 0.58),
            (-78.0,   48.0, 23.0, 0.28),
            (-94.0,   58.0, 25.0, 0.24),
        ]
        for (idx, gp) in goldenPoplars.enumerated() {
            addOak(at: (gp.0, gp.1), height: gp.2, width: 1.10, autumn: gp.3, luma: 0.92, trunkSinkOverride: 2.4, seed: UInt32(25 + idx), into: &oaks)
        }

        let groveCenters: [(cx: Float, cz: Float, radius: Float, count: Int, baseH: Float, hueCenter: Float)] = [
            ( 78.0, -96.0, 26.0, 26, 2.2, 0.52), // 右坡中段匍匐野草灌丛（留出上方橙红老橡树的独立通透姿态！）
            (138.0, -88.0, 26.0, 22, 4.2, 0.36),
            (122.0, -16.0, 22.0, 16, 4.5, 0.48),
            (164.0,-142.0, 30.0, 22, 4.0, 0.28),
            ( 66.0, -22.0, 14.0, 10, 2.1, 0.46),
            ( 52.0, -80.0, 13.0, 10, 1.9, 0.34),
            ( 38.0,-140.0, 15.0, 12, 2.0, 0.42),
            (106.0,-128.0, 22.0, 20, 2.3, 0.60),
            ( 82.0,-166.0, 22.0, 20, 2.0, 0.36),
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

        // 3) ★ 第 2 叠丘正冠顶巨型百年谷橡树林团（沉稳金褐橄榄秋色，自然融入右山坡树荫）
        let crestOakGrove: [(Float, Float, Float, Float)] = [
            ( 16.0, 229.0, 30.0, 0.62), ( 28.0, 227.0, 34.5, 0.68), ( 40.0, 230.0, 36.0, 0.72),
            ( 52.0, 225.0, 31.0, 0.58), (  4.0, 232.0, 23.0, 0.52), ( 64.0, 219.0, 22.5, 0.76),
            ( 78.0, 211.0, 18.0, 0.80), ( 24.0, 239.0, 29.5, 0.54), ( 46.0, 238.0, 28.5, 0.60),
            ( -8.0, 230.0, 17.5, 0.64),
        ]
        for (idx, o) in crestOakGrove.enumerated() {
            addOak(at: (o.0, o.1), height: o.2, width: 1.68, autumn: o.3, luma: 0.78, trunkSinkOverride: 5.4, seed: UInt32(40 + idx), into: &oaks)
        }

        // 4) ★ 从 z=28m 到 z=160m 完整无缝衔接种满左肩后背森林，高度随山脊由前向后优雅层叠起伏
        var seamSeq: UInt32 = 180
        for gx in stride(from: Float(-185.0), through: Float(-24.0), by: 7.5) {
            for gz in stride(from: Float(28.0), through: Float(162.0), by: 7.5) {
                seamSeq &+= 1
                let px = gx + (SonomaNoise.hash2i(Int32(seamSeq), 3, seed: 809) - 0.5) * 6.0
                let pz = gz + (SonomaNoise.hash2i(Int32(seamSeq), 9, seed: 821) - 0.5) * 6.0
                if px > -56.0 && px < 42.0 && pz > -68.0 && pz < 108.0 { continue }
                if SonomaTerrainBuilder.mainVineyardMask(x: px, z: pz) > 0.22 { continue }
                if SonomaTerrainBuilder.upperVineyardMask(x: px, z: pz) > 0.20 { continue }
                if hypot(px - (-58.0), pz - 152.0) < 8.5 { continue }
                let r = SonomaNoise.hash2i(Int32(seamSeq), 17, seed: 839)
                // 左肩林缘向葡萄园处自然压低过渡，避免形成陡峭木墙
                let edgeSlope: Float = SonomaNoise.smoothstep(-30.0, -95.0, px) * 0.35 + 0.65
                if r < 0.38 {
                    addOak(at: (px, pz), height: (13.0 + r * 13.0) * edgeSlope, width: 1.38, autumn: 0.36 + r * 0.46, luma: 0.88, seed: seamSeq, into: &oaks)
                } else {
                    addRedwood(at: (px, pz), height: (19.5 + r * 10.5) * edgeSlope, width: 1.24, tint: 0.34 + 0.55 * r, luma: 0.94, occ: 0.88, seed: seamSeq, into: &redwoods)
                }
            }
        }

        var fgSeq: UInt32 = 300
        for gx in stride(from: Float(-220.0), through: Float(16.0), by: 7.2) {
            for gz in stride(from: Float(-310.0), through: Float(-122.0), by: 7.2) {
                fgSeq &+= 1
                let jx = (SonomaNoise.hash2i(Int32(gx * 2), Int32(gz * 2), seed: 901) - 0.5) * 5.8
                let jz = (SonomaNoise.hash2i(Int32(gx * 2), Int32(gz * 2), seed: 919) - 0.5) * 5.8
                let x = gx + jx, z = gz + jz

                // 在左下坡腰留出自然暖橙红火山土斜坡窗口，而最底边 z<-185 铺设近景林梢封住画框下沿！
                let redEarthCliff = SonomaNoise.gaussian2D(x, z, cx: -98.0, cz: -152.0, rx: 34.0, rz: 20.0)
                if redEarthCliff > 0.26 { continue }
                if SonomaTerrainBuilder.mainVineyardMask(x: x, z: z) > 0.08 { continue }
                if x > SonomaTerrainBuilder.fencePathX(z: z) - 4.0 { continue }

                // 树高以 x=-45 为主峰向左右自然回落，彻底消除平齐绿篱墙感！
                let peakProfile = 0.62 + 0.48 * exp(-pow((x + 45.0) / 36.0, 2.0))
                let rnd = SonomaNoise.hash2i(Int32(fgSeq), 5, seed: 937)
                if rnd < 0.24 {
                    addOak(at: (x, z), height: (9.5 + rnd * 13.0) * peakProfile, width: 1.25, autumn: 0.25 + 0.65 * rnd, luma: 0.88, seed: fgSeq, into: &oaks)
                } else {
                    let h: Float = (16.0 + (rnd - 0.24) * 14.0) * peakProfile
                    addRedwood(at: (x, z), height: h, width: 1.02 + 0.26 * rnd, tint: 0.28 + 0.55 * rnd, luma: 0.90, occ: 0.82, seed: fgSeq, into: &redwoods)
                }
            }
        }

        let baseCell: Float = 10.6
        var gz: Float = -118.0
        var cellSeq: UInt32 = 2000
        while gz <= 1300.0 {
            let stepZ = gz > 560.0 ? baseCell * 1.75 : baseCell
            let spanX: Float = gz > 480.0 ? 780.0 : 580.0
            var gx: Float = -spanX
            while gx <= spanX + 90.0 {
                let stepX = (abs(gx) > 290.0 || gz > 560.0) ? baseCell * 1.75 : baseCell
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

        // ★ 打通远中景第 3 鲜绿波浪草丘视线走廊 (x ∈ [-58, +32], z ∈ [295, 540] 压低树高，不遮挡后方绿草丘！)
        let inMeadowSightCorridor = (x > -58.0 && x < 32.0 && z > 295.0 && z < 540.0)

        // 保持远中景第 3 鲜绿丝绒草丘的纯净波浪视野（扩大净空区域，彻底消除草丘上的孤立黑树点！）
        let meadowMask = SonomaNoise.gaussian2D(x, z, cx: -6.0, cz: 635.0, rx: 175.0, rz: 155.0, angle: 0.06)
        if meadowMask > 0.22 {
            return
        }

        var density: Float = 0.0
        var oakRatio: Float = 0.24

        if x < -32.0 && z < 500.0 {
            let ridgeBand = SonomaNoise.smoothstep(-32.0, -58.0, x)
            density = max(density, ridgeBand * (0.94 + 0.06 * clump))
            // 左后山脊使用 45% 蓬松阔叶混交林填满针叶树间隙，彻底消灭“竖牙签排队”感！
            oakRatio = x > -92.0 ? 0.46 : 0.36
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

        // 多尺度天然林高波浪起伏（clump 波浪 + 个体方差，消除左山脊与右林谷的整齐木桩阵列感！）
        let standWave = 0.72 + 0.56 * SonomaNoise.fbm2D(x * 0.018 + 3.1, z * 0.018 - 1.7, octaves: 3, seed: 1523)
        let sizeJitter = (0.58 + 0.84 * SonomaNoise.hash2i(Int32(seq), 71, seed: 1511)) * standWave
        let speciesPick = SonomaNoise.hash2i(Int32(seq), 19, seed: 1553)

        let corridorScale: Float = inMeadowSightCorridor ? 0.52 : 1.0
        // 远左上山肩高度压低形成远近层次（让左上方显现出山峰轮廓和层云蓝色天际透隙，不堵成一堵直墙！）
        let farWestTapering: Float = (x < -90.0 && z > 240.0) ? 0.78 : 1.0
        if speciesPick < oakRatio {
            let autumn = SonomaNoise.hash2i(Int32(seq), 89, seed: 1571)
            addOak(
                at: (x, z),
                height: 15.0 * sizeJitter * corridorScale * farWestTapering,
                width: 1.36 + 0.26 * rnd,
                autumn: 0.36 + autumn * 0.54,
                luma: 0.86 + 0.24 * rnd,
                seed: seq,
                into: &oaks
            )
        } else {
            let baseH: Float = ((x < -30.0 && z < 440.0) ? 23.5 : 22.5) * corridorScale * farWestTapering
            let valleyShade: Float = (x > 115.0 && z < 850.0) ? 0.38 : 0.90
            let farBroaden: Float = z > 180.0 ? 1.24 : 1.02
            addRedwood(
                at: (x, z),
                height: baseH * sizeJitter,
                width: (1.02 + 0.32 * rnd) * farBroaden,
                tint: 0.32 + 0.62 * clump,
                luma: 0.88 + 0.28 * rnd,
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
        trunkSinkOverride: Float? = nil,
        seed: UInt32,
        into list: inout [SonomaTreeInstance]
    ) {
        let trunkSink: Float = trunkSinkOverride ?? (height < 5.2 ? (0.30 * height + 0.18) : 0.45)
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
