import Foundation
import simd

/// 索诺玛 4K 实拍级 VSP 立式棚架葡萄园（Vertical Shoot Positioned Trellis Vineyard）、牧场木栅栏与酒庄农舍构建器：
/// 对照 3840×2160 原片 1:1 微距像素解剖：
/// - 彻底废除像“菜地红薯垄”的肥厚贴地绿管！
/// - 真实物理构造 = 地面「行间鲜绿覆盖草皮 + 株下红褐除草泥带」（连续地形片元高精度渲染）
///                + 离地悬空 (0.58m..1.18m) 窄精老藤横蔓与秋残叶冠线 (halfWidth 仅 0.22m)
///                + 每隔 2.2m 一株深黑老葡萄藤直立主干 (T-Vine Trunks) + 每隔 6.6m 高出藤线的棚架立柱 (Trellis Line Posts)！
public enum SonomaVineyardBuilder {

    public struct BuildStats: Sendable {
        public let vineRowCount: Int
        public let fencePostCount: Int
    }

    public static let mainRowSpacing: Float = 3.10
    public static let upperRowSpacing: Float = 2.10

    /// 主山丘横向波浪葡萄行的曲线坐标 Z_row(x, baseZ) —— 与片元着色器行间草带严格共享同一数学方程！
    @inline(__always)
    public static func mainRowCurveZ(x: Float, baseZ: Float) -> Float {
        baseZ - 0.00078 * (x + 12.0) * (x + 12.0) + 1.8 * sin((x + 80.0) * 0.022)
    }

    @discardableResult
    public static func appendVineyardsFenceAndHomestead(
        into acc: inout SonomaMeshAccumulator,
        vineFoliageInto vineAcc: inout SonomaMeshAccumulator
    ) -> BuildStats {
        var rowCount = 0

        // 1. 第 1 主葡萄园：约 68 排精巧架空 VSP 立式葡萄棚架（留出第 14 排 z≈18.9m 作为原片横向米黄拖拉机作业道！）
        var baseZ: Float = -120.0
        var rowIndex = 0
        while baseZ <= 96.0 {
            let isTractorHeadland = (abs(baseZ - 18.6) < 1.8)
            if !isTractorHeadland, appendMainHillTrellisRow(baseZ: baseZ, rowIndex: rowIndex, opaqueInto: &acc, vineInto: &vineAcc) {
                rowCount += 1
            }
            baseZ += mainRowSpacing
            rowIndex += 1
        }

        // 左肩峰顶原片标志性细木电线杆 (含顶部横担)
        let poleX: Float = -68.0, poleZ: Float = 36.0
        let poleY = SonomaTerrainBuilder.terrainHeight(x: poleX, z: poleZ)
        acc.addBox(center: SIMD3<Float>(poleX, poleY + 5.2, poleZ), size: SIMD3<Float>(0.18, 10.6, 0.18), material: .woodPostFence, variant: 0.78, bottomAO: 0.4, topAO: 1.0)
        acc.addBox(center: SIMD3<Float>(poleX, poleY + 9.9, poleZ), size: SIMD3<Float>(1.35, 0.12, 0.12), material: .woodPostFence, variant: 0.78, bottomAO: 0.8, topAO: 1.0)

        // 2. 第 2 叠中景圆丘：1:1 复刻原片从左下鞍口向右上大橡树群呈 ~28° 优雅斜向铺展的细密葡萄行！
        var uRowIdx = 0
        var uInterceptZ: Float = 132.0
        while uInterceptZ <= 276.0 {
            if appendUpperHillTrellisRow(interceptZ: uInterceptZ, rowIndex: uRowIdx, vineInto: &vineAcc) {
                rowCount += 1
            }
            uInterceptZ += 2.35
            uRowIdx += 1
        }

        // 3. 右下山坳 42° 黄金斜线劈木栅栏
        let postCount = appendSaddleRanchFence(into: &acc)

        // 4. 第 2 叠丘巨型谷橡树荫下的石木酒庄小屋与远谷零星暖窗
        appendHomesteadAndValleyLights(into: &acc)

        return BuildStats(vineRowCount: rowCount, fencePostCount: postCount)
    }

    @discardableResult
    public static func appendVineyardsFenceAndHomestead(into acc: inout SonomaMeshAccumulator) -> BuildStats {
        var vineAcc = SonomaMeshAccumulator()
        let stats = appendVineyardsFenceAndHomestead(into: &acc, vineFoliageInto: &vineAcc)
        let base = UInt32(acc.vertices.count)
        acc.vertices.append(contentsOf: vineAcc.vertices)
        acc.indices.append(contentsOf: vineAcc.indices.map { $0 + base })
        return stats
    }

    // MARK: - 架空 VSP 葡萄棚架挤压（悬空窄藤冠独立进入 vineAcc 走 Alpha-to-Coverage，木桩留 opaqueAcc 保持 100% Early-Z）

    private static func appendMainHillTrellisRow(
        baseZ: Float,
        rowIndex: Int,
        opaqueInto acc: inout SonomaMeshAccumulator,
        vineInto vineAcc: inout SonomaMeshAccumulator
    ) -> Bool {
        let xStart: Float = -152.0
        let xEnd: Float = 104.0
        let stepX: Float = 2.15

        var segment: [SIMD3<Float>] = []
        var addedAny = false
        var x = xStart

        func flushSegment() {
            guard segment.count >= 4 else {
                segment.removeAll(keepingCapacity: true)
                return
            }
            let rowSeed = SonomaNoise.hash2i(Int32(rowIndex), Int32(segment[0].x), seed: 311)
            extrudeElevatedTrellis(
                path: segment,
                cordonBottomY: 0.34,
                cordonTopY: 1.24,
                halfWidth: 0.22,
                variant: rowSeed * 0.95,
                emitTrunksAndPosts: true,
                opaqueInto: &acc,
                vineInto: &vineAcc
            )
            addedAny = true
            segment.removeAll(keepingCapacity: true)
        }

        while x <= xEnd {
            let curveZ = mainRowCurveZ(x: x, baseZ: baseZ)
            if SonomaTerrainBuilder.mainVineyardMask(x: x, z: curveZ) > 0.30 {
                let y = SonomaTerrainBuilder.terrainHeight(x: x, z: curveZ)
                segment.append(SIMD3<Float>(x, y, curveZ))
            } else {
                flushSegment()
            }
            x += stepX
        }
        flushSegment()
        return addedAny
    }

    private static func appendUpperHillTrellisRow(interceptZ: Float, rowIndex: Int, vineInto vineAcc: inout SonomaMeshAccumulator) -> Bool {
        let xStart: Float = -96.0
        let xEnd: Float = 108.0
        let stepX: Float = 3.2

        var segment: [SIMD3<Float>] = []
        var addedAny = false
        var x = xStart

        func flushUpper() {
            guard segment.count >= 4 else {
                segment.removeAll(keepingCapacity: true)
                return
            }
            let rowSeed = SonomaNoise.hash2i(Int32(rowIndex), Int32(segment[0].x), seed: 347)
            var dummyOpaque = SonomaMeshAccumulator(reserveVertices: 0, reserveIndices: 0)
            extrudeElevatedTrellis(
                path: segment,
                cordonBottomY: 0.26,
                cordonTopY: 0.92,
                halfWidth: 0.16,
                variant: 0.45 + rowSeed * 0.45,
                emitTrunksAndPosts: false,
                opaqueInto: &dummyOpaque,
                vineInto: &vineAcc
            )
            addedAny = true
            segment.removeAll(keepingCapacity: true)
        }

        while x <= xEnd {
            // 斜向顺坡弧线：从左前鞍口向右上山脊缓升 (+0.34 斜率 + 微拱弧度)，完美复刻原片第 2 叠葡萄园走向！
            let z = interceptZ + 0.34 * (x + 20.0) - 0.00065 * (x - 12.0) * (x - 12.0)
            if SonomaTerrainBuilder.upperVineyardMask(x: x, z: z) > 0.26 {
                let y = SonomaTerrainBuilder.terrainHeight(x: x, z: z)
                segment.append(SIMD3<Float>(x, y, z))
            } else {
                flushUpper()
            }
            x += stepX
        }
        flushUpper()
        return addedAny
    }

    private static func extrudeElevatedTrellis(
        path: [SIMD3<Float>],
        cordonBottomY: Float,
        cordonTopY: Float,
        halfWidth: Float,
        variant: Float,
        emitTrunksAndPosts: Bool,
        opaqueInto acc: inout SonomaMeshAccumulator,
        vineInto vineAcc: inout SonomaMeshAccumulator
    ) {
        let cols = 5
        let baseIdx = UInt32(vineAcc.vertices.count)
        let nPts = path.count
        var cumDist: Float = 0.0

        for i in 0..<nPts {
            let p = path[i]
            if i > 0 { cumDist += simd_distance(path[i - 1], p) }

            let prev = path[max(0, i - 1)]
            let next = path[min(nPts - 1, i + 1)]
            var tangent = next - prev
            tangent.y = 0
            let tLen = simd_length(tangent)
            let dirT = tLen > 1e-4 ? tangent / tLen : SIMD3<Float>(1, 0, 0)
            let side = SIMD3<Float>(-dirT.z, 0, dirT.x)
            let groundUp = SonomaTerrainBuilder.terrainNormal(x: p.x, z: p.z)

            let endTaper: Float = (i == 0 || i == nPts - 1) ? 0.58 : 1.0
            let nVine = SonomaNoise.valueNoise2D(p.x * 0.65, p.z * 0.65, seed: 419)
            let nFine = SonomaNoise.hash2i(Int32(i * 7), Int32(baseZHash(p.z)), seed: 433)
            let vinePulse = 0.84 + 0.22 * sin(cumDist * (2.0 * .pi / 2.15) + nVine * 2.5)
            let vineArch = vinePulse * (0.82 + 0.32 * nVine) * (0.90 + 0.18 * nFine)
            let yBot = cordonBottomY * (0.85 + 0.22 * nVine)
            let yTop = (cordonBottomY + (cordonTopY - cordonBottomY) * vineArch) * endTaper
            let yShoulder = yBot + (yTop - yBot) * 0.80
            let hw = halfWidth * (0.80 + 0.36 * nVine) * vinePulse * endTaper

            let profs: [(sx: Float, sy: Float, nx: Float, ny: Float, ao: Float, u: Float)] = [
                (-hw * 0.82, yBot,      -0.95, 0.31, 0.14, 0.00),
                (-hw,        yShoulder, -0.84, 0.54, 0.88, 0.25),
                ( 0.0,       yTop,       0.00, 1.00, 1.00, 0.50),
                ( hw,        yShoulder,  0.84, 0.54, 0.88, 0.75),
                ( hw * 0.82, yBot,       0.95, 0.31, 0.14, 1.00),
            ]

            for pr in profs {
                let pos = p + side * pr.sx + SIMD3<Float>(0, pr.sy, 0)
                let nrm = simd_normalize(side * pr.nx + groundUp * pr.ny)
                vineAcc.vertices.append(SonomaVertex(
                    position: pos,
                    normal: nrm,
                    uv: SIMD2<Float>(pr.u, cumDist * 0.62),
                    material: .vineFoliage,
                    variant: min(0.96, variant * 0.65 + nFine * 0.32),
                    ao: pr.ao
                ))
            }

            // 精巧双面 V 型木牵引桩（每 3 株 = 6.45m 一根，仅 4 三角面极速绘制，微露藤顶呈现原片真实酒庄立桩肌理）
            if emitTrunksAndPosts, i % 3 == 1, p.z < 75.0 {
                let hPost: Float = 1.44
                let rPost: Float = 0.042
                let b0 = p + SIMD3<Float>(-rPost, 0.0, -rPost * 0.5)
                let b1 = p + SIMD3<Float>( 0.0,   0.0,  rPost)
                let b2 = p + SIMD3<Float>( rPost, 0.0, -rPost * 0.5)
                let topShift = SIMD3<Float>((nVine - 0.5) * 0.08, hPost, 0.0)
                acc.addQuad(b0, b1, b1 + topShift, b0 + topShift, material: .woodPostFence, variant: 0.45, ao0: 0.14, ao1: 0.14, ao2: 0.82, ao3: 0.82)
                acc.addQuad(b1, b2, b2 + topShift, b1 + topShift, material: .woodPostFence, variant: 0.35, ao0: 0.14, ao1: 0.14, ao2: 0.75, ao3: 0.75)
            }
        }

        let stride = UInt32(cols)
        for i in 0..<(nPts - 1) {
            let r0 = baseIdx + UInt32(i) * stride
            let r1 = r0 + stride
            for c in 0..<(cols - 1) {
                let a = r0 + UInt32(c)
                let b = a + 1
                let d = r1 + UInt32(c)
                let e = d + 1
                vineAcc.indices.append(contentsOf: [a, d, e, a, e, b])
            }
        }
    }

    @inline(__always)
    private static func baseZHash(_ z: Float) -> Int32 {
        Int32(floor(z * 2.0))
    }

    // MARK: - 右下鞍部 42° 黄金斜线牧场劈木栅栏

    private static func appendSaddleRanchFence(into acc: inout SonomaMeshAccumulator) -> Int {
        var posts: [SIMD3<Float>] = []
        var z: Float = -196.0
        while z <= 74.0 {
            let x = SonomaTerrainBuilder.fencePathX(z: z) + 1.15
            let y = SonomaTerrainBuilder.terrainHeight(x: x, z: z)
            posts.append(SIMD3<Float>(x, y, z))
            z += 4.6
        }

        for i in 0..<posts.count {
            let p = posts[i]
            let lean = (SonomaNoise.hash2i(Int32(i), 3, seed: 397) - 0.5) * 0.35
            let hJitter = 1.08 + SonomaNoise.hash2i(Int32(i), 9, seed: 401) * 0.30
            acc.addBox(
                center: p + SIMD3<Float>(0, hJitter * 0.44, 0),
                size: SIMD3<Float>(0.13, hJitter, 0.13),
                yaw: 0.36 + lean,
                material: .woodPostFence,
                variant: 0.45,
                bottomAO: 0.18
            )
            if i + 1 < posts.count {
                let q = posts[i + 1]
                appendFenceRail(from: p + SIMD3<Float>(0, 0.90, 0), to: q + SIMD3<Float>(0, 0.90, 0), into: &acc)
                appendFenceRail(from: p + SIMD3<Float>(0, 0.46, 0), to: q + SIMD3<Float>(0, 0.46, 0), into: &acc)
            }
        }
        return posts.count
    }

    private static func appendFenceRail(from a: SIMD3<Float>, to b: SIMD3<Float>, into acc: inout SonomaMeshAccumulator) {
        let dir = b - a
        let len = simd_length(dir)
        guard len > 0.1 else { return }
        let fwd = dir / len
        let side = simd_normalize(SIMD3<Float>(-fwd.z, 0, fwd.x)) * 0.045
        let up = SIMD3<Float>(0, 0.055, 0)

        acc.addQuad(a - side + up, b - side + up, b + side + up, a + side + up, material: .woodPostFence, variant: 0.55, ao0: 0.90, ao1: 0.90, ao2: 0.90, ao3: 0.90)
        acc.addQuad(a - side - up, b - side - up, b - side + up, a - side + up, material: .woodPostFence, variant: 0.40, ao0: 0.50, ao1: 0.50, ao2: 0.85, ao3: 0.85)
        acc.addQuad(b + side - up, a + side - up, a + side + up, b + side + up, material: .woodPostFence, variant: 0.40, ao0: 0.50, ao1: 0.50, ao2: 0.85, ao3: 0.85)
    }

    private static func appendHomesteadAndValleyLights(into acc: inout SonomaMeshAccumulator) {
        let bx: Float = 8.0, bz: Float = 232.0
        let by = SonomaTerrainBuilder.terrainHeight(x: bx, z: bz) - 0.35
        let yaw: Float = -0.24

        acc.addBox(
            center: SIMD3<Float>(bx, by + 1.9, bz),
            size: SIMD3<Float>(8.2, 3.6, 5.6),
            yaw: yaw,
            material: .homesteadWall,
            variant: 0.25,
            bottomAO: 0.35,
            topAO: 0.85
        )

        let c = cos(yaw), s = sin(yaw)
        func xf(_ lx: Float, _ ly: Float, _ lz: Float) -> SIMD3<Float> {
            SIMD3<Float>(bx + lx * c + lz * s, by + ly, bz - lx * s + lz * c)
        }
        let hw: Float = 4.6, hd: Float = 3.2, eaveY: Float = 3.55, ridgeY: Float = 5.35
        let eFL = xf(-hw, eaveY, -hd), eFR = xf(hw, eaveY, -hd)
        let eBL = xf(-hw, eaveY,  hd), eBR = xf(hw, eaveY,  hd)
        let rL  = xf(-hw, ridgeY,  0), rR  = xf(hw, ridgeY,  0)

        acc.addQuad(eFL, eFR, rR, rL, material: .homesteadWall, variant: 0.78, ao0: 0.72, ao1: 0.72, ao2: 0.95, ao3: 0.95)
        acc.addQuad(eBR, eBL, rL, rR, material: .homesteadWall, variant: 0.78, ao0: 0.72, ao1: 0.72, ao2: 0.95, ao3: 0.95)

        for wx in [-2.2, 0.0, 2.2] as [Float] {
            let wc = xf(wx, 2.05, -2.84)
            acc.addBox(
                center: wc,
                size: SIMD3<Float>(0.85, 1.0, 0.12),
                yaw: yaw,
                material: .homesteadWindow,
                variant: 0.90,
                bottomAO: 1.0,
                topAO: 1.0
            )
        }

        let distantCottages: [(Float, Float)] = [
            (-82.0, 485.0), (58.0, 540.0), (-26.0, 745.0), (112.0, 690.0),
            (-165.0, 660.0), (205.0, 820.0), (-95.0, 920.0)
        ]
        for (idx, (cx, cz)) in distantCottages.enumerated() {
            let cy = SonomaTerrainBuilder.terrainHeight(x: cx, z: cz) + 1.2
            acc.addBox(
                center: SIMD3<Float>(cx, cy, cz),
                size: SIMD3<Float>(1.4, 1.1, 1.4),
                yaw: Float(idx) * 0.5,
                material: .homesteadWindow,
                variant: 0.45,
                bottomAO: 0.9,
                topAO: 1.0
            )
        }
    }
}
