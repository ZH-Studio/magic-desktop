import Foundation
import simd

/// 真三维立体葡萄藤垄、端头牵引木桩、鞍部蜿蜒木栅栏与林荫酒庄小屋构建器
public enum SonomaVineyardBuilder {

    public struct BuildStats: Sendable {
        public let vineRowCount: Int
        public let fencePostCount: Int
    }

    @discardableResult
    public static func appendVineyardsFenceAndHomestead(into acc: inout SonomaMeshAccumulator) -> BuildStats {
        var rowCount = 0

        // 1. 第 1 主葡萄园圆拱山丘：纵向翻越山脊的扇形微弧立体葡萄藤垄
        let mainSpacing: Float = 3.15
        var baseX: Float = -128.0
        while baseX <= 74.0 {
            if appendMainHillVineRow(baseX: baseX, into: &acc) {
                rowCount += 1
            }
            baseX += mainSpacing
        }

        // 2. 第 2 叠中景圆丘：略偏斜交织的第二片立体葡萄藤垄
        let upperSpacing: Float = 3.40
        var uBaseX: Float = -78.0
        while uBaseX <= 92.0 {
            if appendUpperHillVineRow(baseX: uBaseX, into: &acc) {
                rowCount += 1
            }
            uBaseX += upperSpacing
        }

        // 3. 远中景第 3 翠绿草丘左侧局部点缀远景细藤垄，丰富中远景农田细节
        var farBaseX: Float = -56.0
        while farBaseX <= 18.0 {
            if appendFarMeadowVineRow(baseX: farBaseX, into: &acc) {
                rowCount += 1
            }
            farBaseX += 4.6
        }

        // 4. 右下鞍部蜿蜒木桩横栏
        let postCount = appendSaddleRanchFence(into: &acc)

        // 5. 第 2 叠丘橡树群下的石木酒庄小屋与远谷零星农庄窗点
        appendHomesteadAndValleyLights(into: &acc)

        return BuildStats(vineRowCount: rowCount, fencePostCount: postCount)
    }

    // MARK: - 真三维 5 截面圆拱梯形葡萄藤垄挤压（烘焙垄沟 Cavity AO 消除塑料感）

    private static func appendMainHillVineRow(baseX: Float, into acc: inout SonomaMeshAccumulator) -> Bool {
        let zStart: Float = -102.0
        let zEnd: Float = 128.0
        let stepZ: Float = 3.8

        var path: [SIMD3<Float>] = []
        var z = zStart
        while z <= zEnd {
            // 随山势呈现柔和扇形弧度（原片标志性“竖琴弦”微弯走势）
            let x = baseX + 0.065 * (z - 10.0) + 0.00034 * baseX * (z + 85.0) + 2.4 * sin((z + 60.0) * 0.018)
            if SonomaTerrainBuilder.mainVineyardMask(x: x, z: z) > 0.48 {
                let y = SonomaTerrainBuilder.terrainHeight(x: x, z: z)
                path.append(SIMD3<Float>(x, y, z))
            } else if path.count >= 4 {
                break
            } else {
                path.removeAll(keepingCapacity: true)
            }
            z += stepZ
        }

        guard path.count >= 5 else { return false }
        let rowSeed = SonomaNoise.hash2i(Int32(baseX * 10), 17, seed: 301)
        extrudeVineRow(
            path: path,
            halfWidth: 0.72,
            height: 1.22,
            variant: rowSeed * 0.85,
            addEndPosts: true,
            into: &acc
        )
        return true
    }

    private static func appendUpperHillVineRow(baseX: Float, into acc: inout SonomaMeshAccumulator) -> Bool {
        let zStart: Float = 156.0
        let zEnd: Float = 262.0
        let stepZ: Float = 4.5

        var path: [SIMD3<Float>] = []
        var z = zStart
        while z <= zEnd {
            let x = baseX - 0.11 * (z - 210.0) + 1.8 * cos((z - 150.0) * 0.025)
            if SonomaTerrainBuilder.upperVineyardMask(x: x, z: z) > 0.42 {
                let y = SonomaTerrainBuilder.terrainHeight(x: x, z: z)
                path.append(SIMD3<Float>(x, y, z))
            } else if path.count >= 4 {
                break
            } else {
                path.removeAll(keepingCapacity: true)
            }
            z += stepZ
        }

        guard path.count >= 4 else { return false }
        let rowSeed = SonomaNoise.hash2i(Int32(baseX * 10), 53, seed: 347)
        extrudeVineRow(
            path: path,
            halfWidth: 0.76,
            height: 1.26,
            variant: rowSeed * 0.85,
            addEndPosts: false,
            into: &acc
        )
        return true
    }

    private static func appendFarMeadowVineRow(baseX: Float, into acc: inout SonomaMeshAccumulator) -> Bool {
        var path: [SIMD3<Float>] = []
        var z: Float = 565.0
        while z <= 675.0 {
            let x = baseX + 0.08 * (z - 610.0)
            let y = SonomaTerrainBuilder.terrainHeight(x: x, z: z)
            path.append(SIMD3<Float>(x, y, z))
            z += 8.0
        }
        guard path.count >= 4 else { return false }
        let rowSeed = SonomaNoise.hash2i(Int32(baseX * 10), 89, seed: 389)
        extrudeVineRow(
            path: path,
            halfWidth: 0.90,
            height: 1.25,
            variant: 0.55 + rowSeed * 0.35,
            addEndPosts: false,
            into: &acc
        )
        return true
    }

    /// 5 节点横截面挤压：左根(AO=0.25) -> 左肩(AO=0.80) -> 垄冠顶(AO=1.0) -> 右肩(AO=0.80) -> 右根(AO=0.25)
    private static func extrudeVineRow(
        path: [SIMD3<Float>],
        halfWidth: Float,
        height: Float,
        variant: Float,
        addEndPosts: Bool,
        into acc: inout SonomaMeshAccumulator
    ) {
        let profileCols = 5
        let baseIdx = UInt32(acc.vertices.count)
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
            let dirZ = tLen > 1e-4 ? tangent / tLen : SIMD3<Float>(0, 0, 1)
            let side = SIMD3<Float>(-dirZ.z, 0, dirZ.x) // 指向垄右侧
            let groundUp = SonomaTerrainBuilder.terrainNormal(x: p.x, z: p.z)

            // 首尾 2 个节点自然收矮圆滑落地，避免生硬切面
            let endTaper: Float
            if i == 0 || i == nPts - 1 {
                endTaper = 0.42
            } else if i == 1 || i == nPts - 2 {
                endTaper = 0.84
            } else {
                endTaper = 1.0
            }

            // 藤冠自然蓬松微起伏
            let puff = 0.90 + 0.22 * SonomaNoise.valueNoise2D(p.x * 0.35, p.z * 0.35, seed: 419)
            let h = height * endTaper * puff
            let hw = halfWidth * (0.85 + 0.15 * endTaper)

            let offsets: [(sx: Float, sy: Float, nx: Float, ny: Float, ao: Float, u: Float)] = [
                (-hw,        -0.12, -0.88, 0.47, 0.25, 0.00),
                (-hw * 0.68, h * 0.76, -0.68, 0.73, 0.80, 0.25),
                ( 0.0,       h,         0.00, 1.00, 1.00, 0.50),
                ( hw * 0.68, h * 0.76,  0.68, 0.73, 0.80, 0.75),
                ( hw,        -0.12,  0.88, 0.47, 0.25, 1.00),
            ]

            for prof in offsets {
                let pos = p + side * prof.sx + SIMD3<Float>(0, prof.sy, 0)
                let nrm = simd_normalize(side * prof.nx + groundUp * prof.ny)
                acc.vertices.append(SonomaVertex(
                    position: pos,
                    normal: nrm,
                    uv: SIMD2<Float>(prof.u, cumDist * 0.32),
                    material: .vineFoliage,
                    variant: variant,
                    ao: prof.ao
                ))
            }
        }

        let stride = UInt32(profileCols)
        for i in 0..<(nPts - 1) {
            let row0 = baseIdx + UInt32(i) * stride
            let row1 = row0 + stride
            for c in 0..<(profileCols - 1) {
                let a = row0 + UInt32(c)
                let b = a + 1
                let d = row1 + UInt32(c)
                let e = d + 1
                acc.indices.append(contentsOf: [a, d, e, a, e, b])
            }
        }

        if addEndPosts, let first = path.first, let last = path.last {
            acc.addBox(
                center: first + SIMD3<Float>(0, 0.62, 0),
                size: SIMD3<Float>(0.16, 1.45, 0.16),
                material: .woodPostFence,
                variant: 0.2,
                bottomAO: 0.35
            )
            acc.addBox(
                center: last + SIMD3<Float>(0, 0.62, 0),
                size: SIMD3<Float>(0.16, 1.45, 0.16),
                material: .woodPostFence,
                variant: 0.2,
                bottomAO: 0.35
            )
        }
    }

    // MARK: - 右下鞍部蜿蜒牧场木栅栏（Split-Rail Fence）

    private static func appendSaddleRanchFence(into acc: inout SonomaMeshAccumulator) -> Int {
        var posts: [SIMD3<Float>] = []
        var z: Float = -196.0
        while z <= 74.0 {
            let x = SonomaTerrainBuilder.fencePathX(z: z) + 1.35
            let y = SonomaTerrainBuilder.terrainHeight(x: x, z: z)
            posts.append(SIMD3<Float>(x, y, z))
            z += 5.4
        }

        for i in 0..<posts.count {
            let p = posts[i]
            acc.addBox(
                center: p + SIMD3<Float>(0, 0.65, 0),
                size: SIMD3<Float>(0.20, 1.55, 0.20),
                yaw: 0.36,
                material: .woodPostFence,
                variant: 0.45,
                bottomAO: 0.32
            )
            if i + 1 < posts.count {
                let q = posts[i + 1]
                appendFenceRail(from: p + SIMD3<Float>(0, 1.12, 0), to: q + SIMD3<Float>(0, 1.12, 0), into: &acc)
                appendFenceRail(from: p + SIMD3<Float>(0, 0.62, 0), to: q + SIMD3<Float>(0, 0.62, 0), into: &acc)
            }
        }
        return posts.count
    }

    private static func appendFenceRail(from a: SIMD3<Float>, to b: SIMD3<Float>, into acc: inout SonomaMeshAccumulator) {
        let dir = b - a
        let len = simd_length(dir)
        guard len > 0.1 else { return }
        let fwd = dir / len
        let side = simd_normalize(SIMD3<Float>(-fwd.z, 0, fwd.x)) * 0.06
        let up = SIMD3<Float>(0, 0.07, 0)

        // 顶面与两侧面构成轻量立体横栏
        acc.addQuad(a - side + up, b - side + up, b + side + up, a + side + up, material: .woodPostFence, variant: 0.55, ao0: 0.95, ao1: 0.95, ao2: 0.95, ao3: 0.95)
        acc.addQuad(a - side - up, b - side - up, b - side + up, a - side + up, material: .woodPostFence, variant: 0.40, ao0: 0.55, ao1: 0.55, ao2: 0.90, ao3: 0.90)
        acc.addQuad(b + side - up, a + side - up, a + side + up, b + side + up, material: .woodPostFence, variant: 0.40, ao0: 0.55, ao1: 0.55, ao2: 0.90, ao3: 0.90)
    }

    // MARK: - 第 2 叠丘橡树荫下的索诺玛石木酒庄小屋与远谷暖窗

    private static func appendHomesteadAndValleyLights(into acc: inout SonomaMeshAccumulator) {
        let bx: Float = 8.0, bz: Float = 264.0
        let by = SonomaTerrainBuilder.terrainHeight(x: bx, z: bz) - 0.35
        let yaw: Float = -0.24

        // 石木主屋墙体
        acc.addBox(
            center: SIMD3<Float>(bx, by + 2.1, bz),
            size: SIMD3<Float>(9.2, 4.2, 6.4),
            yaw: yaw,
            material: .homesteadWall,
            variant: 0.25,
            bottomAO: 0.38,
            topAO: 0.88
        )

        // 双坡深灰木瓦屋顶
        let c = cos(yaw), s = sin(yaw)
        func xf(_ lx: Float, _ ly: Float, _ lz: Float) -> SIMD3<Float> {
            SIMD3<Float>(bx + lx * c + lz * s, by + ly, bz - lx * s + lz * c)
        }
        let hw: Float = 5.1, hd: Float = 3.65, eaveY: Float = 4.15, ridgeY: Float = 6.25
        let eFL = xf(-hw, eaveY, -hd), eFR = xf(hw, eaveY, -hd)
        let eBL = xf(-hw, eaveY,  hd), eBR = xf(hw, eaveY,  hd)
        let rL  = xf(-hw, ridgeY,  0), rR  = xf(hw, ridgeY,  0)

        acc.addQuad(eFL, eFR, rR, rL, material: .homesteadWall, variant: 0.78, ao0: 0.75, ao1: 0.75, ao2: 1.0, ao3: 1.0)
        acc.addQuad(eBR, eBL, rL, rR, material: .homesteadWall, variant: 0.78, ao0: 0.75, ao1: 0.75, ao2: 1.0, ao3: 1.0)

        // 面向相机一侧（-Z）的 3 扇温暖酒庄小窗
        for wx in [-2.6, 0.0, 2.6] as [Float] {
            let wc = xf(wx, 2.35, -3.24)
            acc.addBox(
                center: wc,
                size: SIMD3<Float>(0.95, 1.15, 0.12),
                yaw: yaw,
                material: .homesteadWindow,
                variant: 0.90,
                bottomAO: 1.0,
                topAO: 1.0
            )
        }

        // 远中景山谷林缘零星散落的农庄微弱夜灯点（白天暗褐木色不显眼，入夜泛起温暖星火）
        let distantCottages: [(Float, Float)] = [
            (-82.0, 485.0), (58.0, 540.0), (-26.0, 745.0), (112.0, 690.0),
            (-165.0, 660.0), (205.0, 820.0), (-95.0, 920.0)
        ]
        for (idx, (cx, cz)) in distantCottages.enumerated() {
            let cy = SonomaTerrainBuilder.terrainHeight(x: cx, z: cz) + 1.4
            acc.addBox(
                center: SIMD3<Float>(cx, cy, cz),
                size: SIMD3<Float>(1.6, 1.3, 1.6),
                yaw: Float(idx) * 0.5,
                material: .homesteadWindow,
                variant: 0.45,
                bottomAO: 0.9,
                topAO: 1.0
            )
        }
    }
}
