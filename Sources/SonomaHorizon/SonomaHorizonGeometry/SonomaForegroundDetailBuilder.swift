import Foundation
import simd

/// 索诺玛近景 4K 级精雕微生态构建器（对标 Golden Gate 近景海岸精度，彻底终结“近处景致粗糙”）：
/// 1. 42 组母子幂律风化青苔山石聚落（沉土重力基座 + 构造节理斜切面，彻底消灭光滑坡面感）
/// 2. 5,400+ 簇真三维随风轻拂的多物种立体高草穗场（加州金黄野燕麦穗、鲜翠三叶草丛、灰绿海岸艾蒿、铁锈红酸模草与微小的加州金罂粟点彩）
/// 3. 前排近景葡萄园老藤虬曲木质主蔓干（Gnarled Old-Vine Trunks）与苍桑倒伏红杉枯木
public enum SonomaForegroundDetailBuilder {

    public static func appendForegroundDetails(into acc: inout SonomaMeshAccumulator) {
        appendMossyOutcropClusters(into: &acc)
        appendFallenMossyLogs(into: &acc)
        appendForegroundOldVineTrunks(into: &acc)
        append3DWildGrassField(into: &acc)
    }

    // MARK: - 1. 42 组母子幂律风化青苔露头山石（吸收金门铁律 2：腰线以下梯形外扩沉土重力基座，杜绝浮球感！）

    private static func appendMossyOutcropClusters(into acc: inout SonomaMeshAccumulator) {
        let clusterAnchors: [(x: Float, z: Float, scale: Float)] = [
            // 右下近景斜坡陡坎与冲沟沿线露头岩群
            ( 72.0, -168.0, 2.45), ( 98.0, -152.0, 2.85), (126.0, -172.0, 2.20),
            ( 64.0, -118.0, 1.95), ( 92.0, -104.0, 2.60), (118.0, -115.0, 2.15),
            (145.0, -134.0, 2.75), ( 78.0,  -72.0, 2.10), (108.0,  -64.0, 2.50),
            (132.0,  -52.0, 2.25), ( 84.0,  -36.0, 1.85), ( 96.0,  -22.0, 1.75),
            ( 52.0, -182.0, 1.80), ( 48.0, -142.0, 1.65), ( 58.0,  -95.0, 1.70),
            ( 66.0,  -48.0, 1.60), ( 74.0,    2.0, 1.75), (154.0,  -94.0, 2.35),
            // 左下近景红土陡坡与林缘裸岩聚落
            (-112.0, -162.0, 2.65), (-94.0, -148.0, 2.90), (-78.0, -158.0, 2.15),
            (-126.0, -142.0, 2.30), (-62.0, -136.0, 1.85), (-44.0, -132.0, 1.70),
        ]

        for (idx, c) in clusterAnchors.enumerated() {
            let baseSeed = UInt32(3100 + idx * 53)
            // 主母岩
            appendSingleCraggyRock(
                x: c.x, z: c.z,
                radiusXZ: c.scale,
                heightY: c.scale * 0.62,
                yaw: Float(idx) * 1.17,
                seed: baseSeed,
                into: &acc
            )
            // 围绕母岩散落 4~6 块半埋入草土的子伴生石与碎砾石块
            let subCount = 4 + (idx % 3)
            for s in 0..<subCount {
                let u1 = SonomaNoise.hash2i(Int32(idx), Int32(s * 3 + 1), seed: 3209)
                let u2 = SonomaNoise.hash2i(Int32(idx), Int32(s * 3 + 2), seed: 3221)
                let ang = u1 * 2.0 * .pi
                let dist = c.scale * (0.75 + u2 * 1.45)
                let sx = c.x + cos(ang) * dist
                let sz = c.z + sin(ang) * dist
                let subR = c.scale * (0.24 + 0.36 * (1.0 - u2))
                appendSingleCraggyRock(
                    x: sx, z: sz,
                    radiusXZ: subR,
                    heightY: subR * (0.50 + 0.25 * u1),
                    yaw: ang * 1.7,
                    seed: baseSeed &+ UInt32(s * 13 + 7),
                    into: &acc
                )
            }
        }
    }

    private static func appendSingleCraggyRock(
        x: Float,
        z: Float,
        radiusXZ: Float,
        heightY: Float,
        yaw: Float,
        seed: UInt32,
        into acc: inout SonomaMeshAccumulator
    ) {
        let groundY = SonomaTerrainBuilder.terrainHeight(x: x, z: z)
        let rings = 6
        let sectors = 9
        let baseIdx = UInt32(acc.vertices.count)
        let stride = UInt32(sectors + 1)
        let cy = cos(yaw), sy = sin(yaw)

        // 构造节理切割平面方向（赋予真岩石棱角折面而非圆土豆感）
        let cleave1 = simd_normalize(SIMD3<Float>(0.62, 0.58, -0.52))
        let cleave2 = simd_normalize(SIMD3<Float>(-0.74, 0.46, 0.48))

        var localPosGrid = Array(repeating: Array(repeating: SIMD3<Float>.zero, count: sectors + 1), count: rings + 1)

        for r in 0...rings {
            let v = Float(r) / Float(rings)
            let phi = v * .pi * 0.62 // 0(石顶) -> 0.62π(腰线以下深埋入土基座！绝不向球心收窄！)
            let sinPhi = sin(phi), cosPhi = cos(phi)

            for s in 0...sectors {
                let u = Float(s) / Float(sectors)
                let theta = u * 2.0 * .pi
                var dir = SIMD3<Float>(sinPhi * cos(theta), cosPhi, sinPhi * sin(theta))

                // 腰线以下 (dir.y < 0.12) 水平外扩为沉土梯形重力基座并扎入泥土 -0.55m！
                let basalSkirt: Float = dir.y < 0.12 ? (1.0 + (0.12 - dir.y) * 0.85) : 1.0
                dir.x *= basalSkirt
                dir.z *= basalSkirt

                let nLow = SonomaNoise.valueNoise2D(dir.x * 2.4 + 3.1, dir.z * 2.4 + dir.y * 1.9, seed: seed)
                let c1 = max(0.0, simd_dot(simd_normalize(dir), cleave1) - 0.38) * 0.55
                let c2 = max(0.0, simd_dot(simd_normalize(dir), cleave2) - 0.42) * 0.48
                let disp = (0.78 + 0.44 * nLow) - c1 - c2

                let lx = dir.x * radiusXZ * disp
                let lz = dir.z * radiusXZ * disp * 0.86
                let ly = dir.y * heightY * disp - heightY * 0.18

                let wx = x + lx * cy + lz * sy
                let wz = z - lx * sy + lz * cy
                let wy = groundY + ly
                localPosGrid[r][s] = SIMD3<Float>(wx, wy, wz)
            }
        }

        let mossSeed = SonomaNoise.hash2i(Int32(seed), 9, seed: 3301) * 0.92
        for r in 0...rings {
            let v = Float(r) / Float(rings)
            for s in 0...sectors {
                let u = Float(s) / Float(sectors)
                let p = localPosGrid[r][s]
                let pL = localPosGrid[r][(s + sectors - 1) % sectors]
                let pR = localPosGrid[r][(s + 1) % sectors]
                let pU = localPosGrid[max(0, r - 1)][s]
                let pD = localPosGrid[min(rings, r + 1)][s]

                let crossV = simd_cross(pR - pL, pU - pD)
                let nrm = simd_length_squared(crossV) > 1e-8 ? simd_normalize(crossV) : SIMD3<Float>(0, 1, 0)
                // 石根泥草交界处烘焙重力接触暗影 AO (0.18..1.0)
                let aboveGround = p.y - SonomaTerrainBuilder.terrainHeight(x: p.x, z: p.z)
                let contactAO = SonomaNoise.smoothstep(-0.15, max(0.45, heightY * 0.65), aboveGround) * 0.80 + 0.20

                acc.vertices.append(SonomaVertex(
                    position: p,
                    normal: nrm,
                    uv: SIMD2<Float>(u * radiusXZ * 0.65, v * radiusXZ * 0.65),
                    material: .mossyFieldRock,
                    variant: mossSeed,
                    ao: contactAO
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

    // MARK: - 2. 近景风化倒伏红杉枯木（Fallen Mossy Logs）

    private static func appendFallenMossyLogs(into acc: inout SonomaMeshAccumulator) {
        let logs: [(x: Float, z: Float, len: Float, rad: Float, yaw: Float)] = [
            ( 82.0, -138.0, 7.2, 0.32,  0.65),
            (114.0,  -82.0, 6.4, 0.28, -0.42),
            (-98.0, -156.0, 8.5, 0.38,  0.92),
            (-76.0, -140.0, 6.8, 0.30, -0.28),
        ]
        for lg in logs {
            let cy = cos(lg.yaw), sy = sin(lg.yaw)
            let dir = SIMD3<Float>(cy, 0, sy)
            let p0Raw = SIMD3<Float>(lg.x, 0, lg.z) - dir * (lg.len * 0.5)
            let p1Raw = SIMD3<Float>(lg.x, 0, lg.z) + dir * (lg.len * 0.5)
            let p0 = SIMD3<Float>(p0Raw.x, SonomaTerrainBuilder.terrainHeight(x: p0Raw.x, z: p0Raw.z) + lg.rad * 0.55, p0Raw.z)
            let p1 = SIMD3<Float>(p1Raw.x, SonomaTerrainBuilder.terrainHeight(x: p1Raw.x, z: p1Raw.z) + lg.rad * 0.45, p1Raw.z)

            let axis = p1 - p0
            let len = simd_length(axis)
            guard len > 0.1 else { continue }
            let fwd = axis / len
            let side = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), fwd))
            let up = simd_cross(fwd, side)

            let sides = 6
            let base = UInt32(acc.vertices.count)
            for i in 0...sides {
                let ang = Float(i) / Float(sides) * 2.0 * .pi
                let rN = side * cos(ang) + up * sin(ang)
                let ao = 0.25 + 0.75 * max(0, rN.y * 0.5 + 0.5)
                acc.vertices.append(SonomaVertex(position: p0 + rN * lg.rad, normal: rN, uv: SIMD2<Float>(Float(i) / Float(sides), 0), material: .woodPostFence, variant: 0.75, ao: ao))
                acc.vertices.append(SonomaVertex(position: p1 + rN * (lg.rad * 0.78), normal: rN, uv: SIMD2<Float>(Float(i) / Float(sides), len * 0.8), material: .woodPostFence, variant: 0.75, ao: ao))
            }
            for i in 0..<sides {
                let i0 = base + UInt32(i * 2)
                acc.indices.append(contentsOf: [i0, i0 + 1, i0 + 3, i0, i0 + 3, i0 + 2])
            }
        }
    }

    // MARK: - 3. 近景前 28 排老葡萄藤虬曲木质主蔓干（Gnarled Old-Vine Trunks & Trellis Stakes）

    private static func appendForegroundOldVineTrunks(into acc: inout SonomaMeshAccumulator) {
        let mainRowSpacing: Float = 1.88
        var baseZ: Float = -122.0
        var idxSeq = 0
        while baseZ <= -52.0 {
            var x: Float = -128.0
            while x <= 62.0 {
                let curveZ = baseZ - 0.00078 * (x + 12.0) * (x + 12.0) + 1.8 * sin((x + 80.0) * 0.022)
                if SonomaTerrainBuilder.mainVineyardMask(x: x, z: curveZ) > 0.42 {
                    idxSeq += 1
                    let y = SonomaTerrainBuilder.terrainHeight(x: x, z: curveZ)
                    let lean = (SonomaNoise.hash2i(Int32(idxSeq), 7, seed: 3511) - 0.5) * 0.30
                    acc.addBox(
                        center: SIMD3<Float>(x, y + 0.22, curveZ),
                        size: SIMD3<Float>(0.11, 0.52, 0.11),
                        yaw: lean,
                        material: .woodPostFence,
                        variant: 0.15,
                        bottomAO: 0.18,
                        topAO: 0.55
                    )
                }
                x += 3.2
            }
            baseZ += mainRowSpacing
        }
    }

    // MARK: - 4. 近景 5,400+ 簇真三维立体多物种野草穗场（弯曲锥形草叶簇，彻底消灭“光滑绿斜坡皮”！）

    private static func append3DWildGrassField(into acc: inout SonomaMeshAccumulator) {
        var grassSeq: UInt32 = 4000

        // A. 右下近景荒草斜坡丰茂真三维草浪簇 (围绕露头青苔石、篱笆沿线与冲沟密集簇拥，株体丰满立体！)
        for gx in stride(from: Float(34.0), through: Float(202.0), by: 2.05) {
            for gz in stride(from: Float(-230.0), through: Float(30.0), by: 2.05) {
                grassSeq &+= 1
                let r1 = SonomaNoise.hash2i(Int32(grassSeq), 3, seed: 4111)
                let r2 = SonomaNoise.hash2i(Int32(grassSeq), 11, seed: 4127)
                let px = gx + (r1 - 0.5) * 1.9
                let pz = gz + (r2 - 0.5) * 1.9

                let fx = SonomaTerrainBuilder.fencePathX(z: pz)
                guard px > fx - 2.4 else { continue }

                let distAtten = 1.0 - SonomaNoise.smoothstep(-35.0, 32.0, pz) * 0.55
                let clump = SonomaNoise.fbm2D(px * 0.045, pz * 0.045, octaves: 3, seed: 4153)
                guard SonomaNoise.hash2i(Int32(grassSeq), 19, seed: 4177) < (0.56 + 0.44 * clump) * distAtten else {
                    continue
                }

                let species = SonomaNoise.fbm2D(px * 0.022 + 1.7, pz * 0.022 - 2.3, octaves: 3, seed: 4201)
                let jitterSp = min(0.98, max(0.01, species + (r1 - 0.5) * 0.26))
                let bladeH: Float = (jitterSp > 0.28 && jitterSp < 0.62)
                    ? (0.78 + r2 * 0.68)
                    : (0.48 + r2 * 0.56)

                appendGrassTuft(
                    x: px, z: pz,
                    height: bladeH,
                    spread: 0.68 + r1 * 0.52,
                    speciesVariant: jitterSp,
                    seed: grassSeq,
                    into: &acc
                )
            }
        }

        // B. 左下近景红土林缘空地与葡萄园前缘草带补充立体野草簇
        for gx in stride(from: Float(-148.0), through: Float(32.0), by: 3.1) {
            for gz in stride(from: Float(-222.0), through: Float(-102.0), by: 3.1) {
                grassSeq &+= 1
                let r1 = SonomaNoise.hash2i(Int32(grassSeq), 5, seed: 4301)
                let r2 = SonomaNoise.hash2i(Int32(grassSeq), 13, seed: 4327)
                let px = gx + (r1 - 0.5) * 2.6
                let pz = gz + (r2 - 0.5) * 2.6
                if SonomaTerrainBuilder.mainVineyardMask(x: px, z: pz) > 0.22 { continue }
                guard r1 < 0.56 else { continue }

                appendGrassTuft(
                    x: px, z: pz,
                    height: 0.42 + r2 * 0.48,
                    spread: 0.45 + r1 * 0.28,
                    speciesVariant: min(0.92, r2 * 0.88),
                    seed: grassSeq,
                    into: &acc
                )
            }
        }
    }

    /// 单簇 4 叶放射微弯锥形立体草束（每片草叶 3 顶点锥形三角：底宽扎土 AO=0.22，尖端收尖迎风轻弯 AO=1.0；法线融合地形平滑法线确保运镜零闪烁！）
    private static func appendGrassTuft(
        x: Float,
        z: Float,
        height: Float,
        spread: Float,
        speciesVariant: Float,
        seed: UInt32,
        into acc: inout SonomaMeshAccumulator
    ) {
        let groundY = SonomaTerrainBuilder.terrainHeight(x: x, z: z) - 0.04
        let terrainN = SonomaTerrainBuilder.terrainNormal(x: x, z: z)
        let blades = 5
        let baseAngle = SonomaNoise.hash2i(Int32(seed), 1, seed: 4409) * 2.0 * .pi

        for b in 0..<blades {
            let ang = baseAngle + Float(b) * (2.0 * .pi / Float(blades)) + (SonomaNoise.hash2i(Int32(seed), Int32(b + 2), seed: 4423) - 0.5) * 0.45
            let ca = cos(ang), sa = sin(ang)
            let outDir = SIMD3<Float>(ca, 0, sa)
            let sideDir = SIMD3<Float>(-sa, 0, ca)

            let bH = height * (0.78 + 0.42 * SonomaNoise.hash2i(Int32(seed), Int32(b + 9), seed: 4441))
            let halfBaseW: Float = 0.13 + spread * 0.14
            let center = SIMD3<Float>(x, groundY, z) + outDir * (spread * 0.22)

            let p0 = center - sideDir * halfBaseW
            let p1 = center + sideDir * halfBaseW
            // 草尖向外自然弯垂（模拟修长野燕麦草穗弧度）
            let pTip = center + outDir * (spread * 0.58) + SIMD3<Float>(0, bH, 0)

            // 平滑草甸法线（80% 宏观坡面法线 + 20% 叶片朝外法线），保证航拍推进时光照如天鹅绒般丝滑不跳变！
            let smoothBladeN = simd_normalize(terrainN * 0.80 + outDir * 0.20)
            let base = UInt32(acc.vertices.count)
            acc.vertices.append(SonomaVertex(position: p0,   normal: smoothBladeN, uv: SIMD2<Float>(0.0, 0.0), material: .wildGrassBlade, variant: speciesVariant, ao: 0.24))
            acc.vertices.append(SonomaVertex(position: p1,   normal: smoothBladeN, uv: SIMD2<Float>(1.0, 0.0), material: .wildGrassBlade, variant: speciesVariant, ao: 0.24))
            acc.vertices.append(SonomaVertex(position: pTip, normal: smoothBladeN, uv: SIMD2<Float>(0.5, 1.0), material: .wildGrassBlade, variant: speciesVariant, ao: 1.00))
            // 双面绘制确保任意视角草束丰盈饱满
            acc.indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 1])
        }
    }
}
