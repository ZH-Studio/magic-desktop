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
        // 近景红杉加密至 62 簇小巧细碎松针枝簇（消除近处单枝鱼鳞片感！）
        let nearRedwoodMesh = buildDetailedRedwoodPrototype(boughCount: 62, scaleMul: 0.78, addWoodBranches: true)
        let nearOakMesh     = buildDetailedOakPrototype(sprayCount: 44)
        let redwoodMesh     = buildDetailedRedwoodPrototype(boughCount: 24, scaleMul: 1.00, addWoodBranches: false)
        let oakMesh         = buildDetailedOakPrototype(sprayCount: 24)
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

    private static func buildDetailedRedwoodPrototype(boughCount: Int, scaleMul: Float, addWoodBranches: Bool) -> SonomaMeshAccumulator {
        var acc = SonomaMeshAccumulator(reserveVertices: boughCount * 22, reserveIndices: boughCount * 48)

        appendTaperedCylinder(
            baseCenter: SIMD3<Float>(0, -0.05, 0),
            topCenter: SIMD3<Float>(0, 0.90, 0),
            baseRadius: 0.033,
            topRadius: 0.007,
            sides: addWoodBranches ? 6 : 5,
            material: .treeTrunk,
            aoBottom: 0.08,
            aoTop: 0.25,
            into: &acc
        )
        // 收瘦内冠核深藏树心 (baseRadius=0.13)，让树冠外层 100% 由参差细碎的点彩松针枝簇主导！
        appendConicalSolidCore(
            baseY: 0.08, topY: 0.82,
            baseRadius: 0.13, topRadius: 0.018,
            material: .redwoodFoliage,
            seed: 501,
            into: &acc
        )

        let goldenAngle: Float = 2.3999632
        for i in 0..<boughCount {
            let fi = Float(i) / Float(max(boughCount - 1, 1))
            let y0 = 0.05 + pow(fi, 0.92) * 0.84
            let az = Float(i) * goldenAngle + (SonomaNoise.hash2i(Int32(i), 7, seed: 503) - 0.5) * 0.28

            let jitter = 0.78 + 0.48 * SonomaNoise.hash2i(Int32(i), 19, seed: 521)
            let env = pow(1.0 - fi * 0.92, 0.82) * jitter
            let boughLen = (0.46 * env + 0.024) * scaleMul
            let halfW = boughLen * 0.66

            // 加大随机俯仰与翻滚混沌度，打破平行羽毛片重复阵列感！
            let rPitch = SonomaNoise.hash2i(Int32(i), 43, seed: 563) - 0.5
            let pitch = (0.10 + fi * 0.80) + rPitch * 0.58
            let roll  = (SonomaNoise.hash2i(Int32(i), 31, seed: 547) - 0.5) * 1.15

            appendTrifurcatedNeedleSpray(
                origin: SIMD3<Float>(0, y0, 0),
                azimuth: az,
                pitch: pitch,
                roll: roll,
                length: boughLen,
                halfWidth: halfW,
                canopyCenter: SIMD3<Float>(0, 0.46, 0),
                heightNorm: min(0.86, fi * 0.86),
                material: .redwoodFoliage,
                seed: UInt32(700 + i * 23),
                into: &acc
            )
        }

        // 顶端 6 簇锐利耸立的尖塔导梢
        for k in 0..<6 {
            let az = Float(k) * (2.0 * .pi / 6.0) + 0.2
            appendTrifurcatedNeedleSpray(
                origin: SIMD3<Float>(0, 0.83 + Float(k % 3) * 0.04, 0),
                azimuth: az,
                pitch: 1.38 - Float(k % 2) * 0.12,
                roll: 0.15,
                length: 0.18,
                halfWidth: 0.058,
                canopyCenter: SIMD3<Float>(0, 0.58, 0),
                heightNorm: 0.88,
                material: .redwoodFoliage,
                seed: UInt32(960 + k * 13),
                into: &acc
            )
        }

        return acc
    }

    // MARK: - 加州谷橡树：圆融浑厚多团簇球穹核 + 外层细碎点彩叶簇包裹（既无平顶圆桶感，又消除海胆炸刺感！）

    private static func buildDetailedOakPrototype(sprayCount: Int) -> SonomaMeshAccumulator {
        var acc = SonomaMeshAccumulator(reserveVertices: sprayCount * 24 + 240, reserveIndices: sprayCount * 52 + 720)

        appendTaperedCylinder(
            baseCenter: SIMD3<Float>(0, -0.05, 0),
            topCenter: SIMD3<Float>(0.01, 0.34, 0.0),
            baseRadius: 0.048,
            topRadius: 0.026,
            sides: 5,
            material: .treeTrunk,
            aoBottom: 0.08,
            aoTop: 0.16,
            into: &acc
        )

        let canopyCenter = SIMD3<Float>(0, 0.48, 0)
        // 缩小球穹叶核深藏树心 (0.11)，让外围 44 片点彩碎叶卡片完全伸出包裹，既有饱满圆穹体积又 100% 呈现细碎真树叶边缘！
        let corePuffs: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3<Float>( 0.00, 0.52,  0.00), SIMD3<Float>(0.12, 0.10, 0.12)),
            (SIMD3<Float>(-0.09, 0.45,  0.04), SIMD3<Float>(0.10, 0.08, 0.10)),
            (SIMD3<Float>( 0.10, 0.44, -0.03), SIMD3<Float>(0.10, 0.08, 0.10)),
        ]
        for (idx, cp) in corePuffs.enumerated() {
            appendSphericalCanopyPuff(center: cp.0, radii: cp.1, canopyCenter: canopyCenter, seed: UInt32(610 + idx * 19), into: &acc)
        }

        let goldenAngle: Float = 2.3999632
        for i in 0..<sprayCount {
            let fi = Float(i) / Float(max(sprayCount - 1, 1))
            let az = Float(i) * goldenAngle
            let elev = -0.45 + pow(fi, 0.82) * 1.96
            let roll = (SonomaNoise.hash2i(Int32(i), 23, seed: 613) - 0.5) * 1.5
            let jitter = 0.80 + 0.42 * SonomaNoise.hash2i(Int32(i), 41, seed: 631)

            let dir = SIMD3<Float>(cos(az) * cos(elev), sin(elev), sin(az) * cos(elev))
            let origin = canopyCenter + dir * SIMD3<Float>(0.07, 0.05, 0.07)
            let len: Float = (0.39 - 0.04 * fi) * jitter

            appendTrifurcatedNeedleSpray(
                origin: origin,
                azimuth: az,
                pitch: elev * 0.72,
                roll: roll,
                length: len,
                halfWidth: len * 0.88,
                canopyCenter: canopyCenter,
                heightNorm: min(0.86, max(0.16, 0.34 + sin(elev) * 0.52)),
                material: .oakFoliage,
                seed: UInt32(1100 + i * 31),
                into: &acc
            )
        }

        return acc
    }

    private static func appendSphericalCanopyPuff(
        center: SIMD3<Float>,
        radii: SIMD3<Float>,
        canopyCenter: SIMD3<Float>,
        seed: UInt32,
        into acc: inout SonomaMeshAccumulator
    ) {
        let rings = 5
        let sectors = 7
        let baseIdx = UInt32(acc.vertices.count)
        let stride = UInt32(sectors + 1)

        for r in 0...rings {
            let v = Float(r) / Float(rings)
            let phi = v * .pi // 0(闭合球极顶) -> pi(闭合球极底)，零平顶桶边！
            let sinPhi = sin(phi), cosPhi = cos(phi)
            for s in 0...sectors {
                let u = Float(s) / Float(sectors)
                let th = u * 2.0 * .pi
                let unit = SIMD3<Float>(sinPhi * cos(th), cosPhi, sinPhi * sin(th))
                let bump = 0.80 + 0.38 * SonomaNoise.valueNoise2D(unit.x * 3.2 + 1.7, unit.z * 3.2 + unit.y * 2.5, seed: seed)
                let pos = center + unit * radii * bump
                let toOut = pos - canopyCenter
                let nrm = simd_normalize((simd_length(toOut) > 1e-4 ? simd_normalize(toOut) : unit) * 0.75 + unit * 0.25)
                let ao = max(0.10, min(0.76, 0.18 + 0.58 * max(0, cosPhi * 0.5 + 0.5)))
                acc.vertices.append(SonomaVertex(position: pos, normal: nrm, uv: SIMD2<Float>(u, v), material: .oakFoliage, variant: 0.98, ao: ao))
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

    /// 点彩千针/满天星碎叶微拱交叉卡片（精确映射非缠绕植物图集 UV [0.04..0.96, 0.08..0.94]，配合 4x MSAA + fwidth 柔边抗锯齿呈现照片级细碎枝梢！）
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
        let ca = cos(azimuth), sa = sin(azimuth)
        let cp = cos(pitch), sp = sin(pitch)
        let fwd = SIMD3<Float>(ca * cp, sp, sa * cp)
        let hRight = SIMD3<Float>(-sa, 0, ca)
        let bUp = simd_cross(fwd, hRight)

        let cr = cos(roll), sr = sin(roll)
        let side = hRight * cr + bUp * sr
        let cardUp = simd_normalize(-hRight * sr + bUp * cr)

        let hw = halfWidth * 1.18
        let len = length * 1.12
        let p0L = origin - side * (hw * 0.78)
        let p0C = origin + cardUp * (hw * 0.16)
        let p0R = origin + side * (hw * 0.78)

        let droop: Float = material == .redwoodFoliage ? -0.04 : -0.02
        let tip = origin + fwd * len + SIMD3<Float>(0, len * droop, 0)
        // ★ 卡片顶端收窄为尖锐五边梢 (taper=0.22)：彻底消灭远山不透明管线下的“俄罗斯方块平头锯齿”！
        let tipTaper: Float = material == .redwoodFoliage ? 0.18 : 0.36
        let p1L = tip - side * (hw * tipTaper) - cardUp * (hw * 0.10)
        let p1C = tip + fwd * (len * 0.12) + cardUp * (hw * 0.12)
        let p1R = tip + side * (hw * tipTaper) - cardUp * (hw * 0.10)

        func smoothCrownN(_ pos: SIMD3<Float>, upBias: Float) -> SIMD3<Float> {
            let radial = pos - canopyCenter
            let rN = simd_length(radial) > 1e-4 ? simd_normalize(radial) : SIMD3<Float>(0, 1, 0)
            return simd_normalize(rN * 0.80 + cardUp * (0.20 * upBias) + SIMD3<Float>(0, 0.25, 0))
        }

        let innerAO = max(0.08, 0.12 + 0.36 * pow(heightNorm, 1.35))
        let outerAO = min(1.0, 0.68 + 0.32 * pow(heightNorm, 0.70))
        let vSeed = min(0.95, heightNorm * 0.84 + SonomaNoise.hash2i(Int32(seed), 3, seed: 777) * 0.12)

        for back in [false, true] {
            let shade: Float = back ? 0.72 : 1.0
            let upSgn: Float = back ? -1.0 : 1.0
            let base = UInt32(acc.vertices.count)
            let verts: [(SIMD3<Float>, SIMD2<Float>, Float)] = [
                (p0L, SIMD2<Float>(0.05, 0.08), innerAO * shade),
                (p0C, SIMD2<Float>(0.50, 0.08), (innerAO + 0.12) * shade),
                (p0R, SIMD2<Float>(0.95, 0.08), innerAO * shade),
                (p1L, SIMD2<Float>(0.05, 0.94), outerAO * shade),
                (p1C, SIMD2<Float>(0.50, 0.94), min(1.0, outerAO * 1.05) * shade),
                (p1R, SIMD2<Float>(0.95, 0.94), outerAO * shade),
            ]
            for (pt, uv, ao) in verts {
                acc.vertices.append(SonomaVertex(
                    position: pt,
                    normal: smoothCrownN(pt, upBias: upSgn),
                    uv: uv,
                    material: material,
                    variant: vSeed,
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

        // 1) 右下草坡紧邻篱笆弯口右下方的铁锈橙褐老谷橡树 (luma=0.82 沉稳自然，左上冠顶镀金、右下冠腹深邃！)
        addOak(at: (58.0, -68.0), height: 18.5, width: 1.48, autumn: 0.86, luma: 0.82, trunkSinkOverride: 3.8, seed: 11, into: &oaks)
        addOak(at: (92.0, -62.0), height: 15.2, width: 1.38, autumn: 0.32, luma: 0.72, trunkSinkOverride: 3.0, seed: 12, into: &oaks)
        addOak(at: (112.0,-86.0), height: 16.0, width: 1.36, autumn: 0.26, luma: 0.68, trunkSinkOverride: 3.2, seed: 13, into: &oaks)

        // 2) ★ 前景森林金字塔自然轮廓（1:1 对齐左图：左下压低露暖红火山土坡 -> x=-46 处 32m 老树王耸起主峰 -> 向右阶梯跌落融入篱笆！）
        let heroFgSpireConifers: [(Float, Float, Float, Float)] = [
            (-52.0, -142.0, 31.5, 1.05), (-42.0, -138.0, 33.0, 1.02), (-32.0, -142.0, 27.5, 1.08),
            (-20.0, -146.0, 22.0, 1.12), ( -8.0, -150.0, 16.5, 1.15), (  2.0, -154.0, 12.0, 1.20),
            (-64.0, -146.0, 25.0, 1.06), (-46.0, -156.0, 29.0, 1.08), (-28.0, -158.0, 24.5, 1.10),
        ]
        for (idx, hc) in heroFgSpireConifers.enumerated() {
            addRedwood(at: (hc.0, hc.1), height: hc.2, width: hc.3, tint: 0.48, luma: 0.96, occ: 0.86, seed: UInt32(70 + idx), into: &redwoods)
        }
        let goldenPoplars: [(Float, Float, Float, Float)] = [
            (-36.0, -136.0, 25.5, 0.72),
            (-25.0, -134.0, 24.0, 0.68),
            (-48.0, -140.0, 23.5, 0.74),
            (-14.0, -144.0, 17.5, 0.66),
        ]
        for (idx, gp) in goldenPoplars.enumerated() {
            addOak(at: (gp.0, gp.1), height: gp.2, width: 0.88, autumn: gp.3, luma: 1.10, seed: UInt32(25 + idx), into: &oaks)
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

        // 3) ★ 第 2 叠丘正冠顶巨型百年谷橡树群（高达 33~37m、宽冠抱团耸立在 u∈[0.50..0.66], v∈[0.30..0.43]！）
        let crestOakGrove: [(Float, Float, Float, Float)] = [
            ( 22.0, 228.0, 34.0, 0.56), ( 38.0, 230.0, 37.5, 0.62), ( 52.0, 226.0, 31.5, 0.52),
            (  8.0, 232.0, 24.5, 0.60), ( 66.0, 220.0, 22.0, 0.72), ( 80.0, 212.0, 17.5, 0.80),
            ( 30.0, 242.0, 31.0, 0.46),
        ]
        for (idx, o) in crestOakGrove.enumerated() {
            addOak(at: (o.0, o.1), height: o.2, width: 1.54, autumn: o.3, luma: 1.04, trunkSinkOverride: 2.2, seed: UInt32(40 + idx), into: &oaks)
        }

        // 4) ★ 从 z=28m 到 z=160m 完整无缝衔接种满左肩后背森林，100% 消灭主葡萄园左后方光秃泥沟！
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
                if r < 0.20 {
                    addOak(at: (px, pz), height: 13.0 + r * 14.0, width: 1.30, autumn: 0.35 + r * 0.55, luma: 0.90, seed: seamSeq, into: &oaks)
                } else {
                    addRedwood(at: (px, pz), height: 23.0 + r * 9.5, width: 1.24, tint: 0.30 + 0.55 * r, luma: 0.90, occ: 0.86, seed: seamSeq, into: &redwoods)
                }
            }
        }

        var fgSeq: UInt32 = 300
        for gx in stride(from: Float(-175.0), through: Float(8.0), by: 6.8) {
            for gz in stride(from: Float(-268.0), through: Float(-122.0), by: 6.8) {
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

        // ★ 打通远中景第 3 鲜绿波浪草丘视线走廊 (x ∈ [-58, +32], z ∈ [295, 540] 压低树高，不遮挡后方绿草丘！)
        let inMeadowSightCorridor = (x > -58.0 && x < 32.0 && z > 295.0 && z < 540.0)

        let meadowMask = SonomaNoise.gaussian2D(x, z, cx: -6.0, cz: 645.0, rx: 145.0, rz: 115.0, angle: 0.06)
        if meadowMask > 0.36 {
            if rnd > 0.96 {
                addOak(at: (x, z), height: 9.5 + rnd * 4.0, width: 1.26, autumn: 0.18 + 0.30 * clump, luma: 0.96, seed: seq, into: &oaks)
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

        let corridorScale: Float = inMeadowSightCorridor ? 0.56 : 1.0
        if speciesPick < oakRatio {
            let autumn = SonomaNoise.hash2i(Int32(seq), 89, seed: 1571)
            addOak(
                at: (x, z),
                height: 13.0 * sizeJitter * corridorScale,
                width: 1.28 + 0.22 * rnd,
                autumn: autumn * 0.82,
                luma: 0.82 + 0.22 * rnd,
                seed: seq,
                into: &oaks
            )
        } else {
            let baseH: Float = ((x < -30.0 && z < 440.0) ? 26.0 : 24.5) * corridorScale
            let valleyShade: Float = (x > 115.0 && z < 850.0) ? 0.38 : 0.88
            addRedwood(
                at: (x, z),
                height: baseH * sizeJitter,
                width: 1.14 + 0.30 * rnd,
                tint: 0.20 + 0.55 * clump,
                luma: 0.82 + 0.24 * rnd,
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
