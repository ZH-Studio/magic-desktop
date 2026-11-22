import Foundation
import simd

/// 实拍级细密三维葡萄藤垄（主丘横向顺拱梯田垄 + 次丘顺坡微斜垄）、鞍部牧场细木栅栏与酒庄小屋构建器
public enum SonomaVineyardBuilder {

    public struct BuildStats: Sendable {
        public let vineRowCount: Int
        public let fencePostCount: Int
    }

    @discardableResult
    public static func appendVineyardsFenceAndHomestead(into acc: inout SonomaMeshAccumulator) -> BuildStats {
        var rowCount = 0

        // 1. ★ 第 1 主葡萄园：1:1 复刻原片约 38 排饱满清晰的横向波浪葡萄藤垄（间距 3.15m，垄高 0.92m，带纵向对齐细立柱！）
        let mainRowSpacing: Float = 3.15
        var baseZ: Float = -120.0
        while baseZ <= 112.0 {
            if appendMainHillHorizontalVineRow(baseZ: baseZ, into: &acc) {
                rowCount += 1
            }
            baseZ += mainRowSpacing
        }

        // 左高肩峰顶原片标志性细木电线杆 (u≈0.28, v≈0.41)
        let poleX: Float = -68.0, poleZ: Float = 36.0
        let poleY = SonomaTerrainBuilder.terrainHeight(x: poleX, z: poleZ)
        acc.addBox(center: SIMD3<Float>(poleX, poleY + 4.8, poleZ), size: SIMD3<Float>(0.22, 9.8, 0.22), material: .woodPostFence, variant: 0.72, bottomAO: 0.4, topAO: 1.0)

        // 2. ★ 第 2 叠中景圆丘：1:1 还原原片顺坡向顶端大橡树群微收敛的柔和纵向细藤垄（间距 2.55m，柔和低起伏无摩尔纹！）
        let upperSpacing: Float = 2.55
        var uBaseX: Float = -88.0
        while uBaseX <= 96.0 {
            if appendUpperHillConvergingVineRow(baseX: uBaseX, into: &acc) {
                rowCount += 1
            }
            uBaseX += upperSpacing
        }

        // 3. 右下鞍部蜿蜒牧场低矮细木栅栏
        let postCount = appendSaddleRanchFence(into: &acc)

        // 4. 第 2 叠丘橡树荫下的石木酒庄小屋与远谷零星暖窗
        appendHomesteadAndValleyLights(into: &acc)

        return BuildStats(vineRowCount: rowCount, fencePostCount: postCount)
    }

    // MARK: - 主山丘横向微弧细密葡萄藤垄（横跨 X，随山体微弯，叶片轮廓参差自然）

    private static func appendMainHillHorizontalVineRow(baseZ: Float, into acc: inout SonomaMeshAccumulator) -> Bool {
        let xStart: Float = -152.0
        let xEnd: Float = 104.0
        let stepX: Float = 2.1

        var segment: [SIMD3<Float>] = []
        var addedAny = false
        var x = xStart

        func flushSegment() {
            guard segment.count >= 4 else {
                segment.removeAll(keepingCapacity: true)
                return
            }
            let rowSeed = SonomaNoise.hash2i(Int32(baseZ * 10), Int32(segment[0].x), seed: 311)
            // 加宽藤冠半宽至 1.08m（覆盖 70% 坡面，仅在垄间留出深邃细暗缝，消除裸红泥宽条纹感！）
            extrudeVineRow(
                path: segment,
                halfWidth: 1.08,
                height: 0.96,
                variant: rowSeed * 0.95,
                addEndPosts: true,
                into: &acc
            )
            addedAny = true
            segment.removeAll(keepingCapacity: true)
        }

        while x <= xEnd {
            let curveZ = baseZ - 0.00078 * (x + 12.0) * (x + 12.0) + 1.8 * sin((x + 80.0) * 0.022)
            if SonomaTerrainBuilder.mainVineyardMask(x: x, z: curveZ) > 0.32 {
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

    private static func appendUpperHillConvergingVineRow(baseX: Float, into acc: inout SonomaMeshAccumulator) -> Bool {
        let zStart: Float = 148.0
        let zEnd: Float = 258.0
        let stepZ: Float = 3.8

        var path: [SIMD3<Float>] = []
        var z = zStart
        while z <= zEnd {
            let t = (z - zStart) / (zEnd - zStart)
            // 向丘顶大橡树群轻微扇形收束，完美复刻原片中景第 2 叠丘藤垄透视走势！
            let x = baseX * (1.0 - 0.16 * t) + 6.0 * t
            if SonomaTerrainBuilder.upperVineyardMask(x: x, z: z) > 0.32 {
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
            halfWidth: 0.92,
            height: 0.32,
            variant: 0.35 + rowSeed * 0.45,
            addEndPosts: false,
            into: &acc
        )
        return true
    }

    /// 5 节点横截面挤压：左根(AO=0.22) -> 左肩(AO=0.76) -> 参差叶冠顶(AO=1.0) -> 右肩(AO=0.76) -> 右根(AO=0.22)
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
            let dirT = tLen > 1e-4 ? tangent / tLen : SIMD3<Float>(1, 0, 0)
            let side = SIMD3<Float>(-dirT.z, 0, dirT.x)
            let groundUp = SonomaTerrainBuilder.terrainNormal(x: p.x, z: p.z)

            let endTaper: Float
            if i == 0 || i == nPts - 1 {
                endTaper = 0.40
            } else if i == 1 || i == nPts - 2 {
                endTaper = 0.82
            } else {
                endTaper = 1.0
            }

            // 单株葡萄藤丛明显的高低蓬松颗粒感（0.55..1.35），彻底告别光滑塑料软管！
            let nBush = SonomaNoise.valueNoise2D(p.x * 0.78, p.z * 0.78, seed: 419)
            let bushClump = 0.56 + 0.78 * nBush
            let h = height * endTaper * bushClump
            let hw = halfWidth * (0.68 + 0.52 * nBush) * (0.82 + 0.18 * endTaper)
            let lateralWobble = (nBush - 0.5) * 0.24

            let offsets: [(sx: Float, sy: Float, nx: Float, ny: Float, ao: Float, u: Float)] = [
                (-hw,        -0.12, -0.88, 0.47, 0.12, 0.00),
                (-hw * 0.66, h * 0.74, -0.68, 0.73, 0.72, 0.25),
                ( 0.0,       h,         0.00, 1.00, 1.00, 0.50),
                ( hw * 0.66, h * 0.74,  0.68, 0.73, 0.72, 0.75),
                ( hw,        -0.12,  0.88, 0.47, 0.12, 1.00),
            ]

            for prof in offsets {
                let pos = p + side * (prof.sx + lateralWobble) + SIMD3<Float>(0, prof.sy, 0)
                let nrm = simd_normalize(side * prof.nx + groundUp * prof.ny)
                acc.vertices.append(SonomaVertex(
                    position: pos,
                    normal: nrm,
                    uv: SIMD2<Float>(prof.u, cumDist * 0.42),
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
                center: first + SIMD3<Float>(0, 0.45, 0),
                size: SIMD3<Float>(0.12, 1.05, 0.12),
                material: .woodPostFence,
                variant: 0.2,
                bottomAO: 0.32
            )
            acc.addBox(
                center: last + SIMD3<Float>(0, 0.45, 0),
                size: SIMD3<Float>(0.12, 1.05, 0.12),
                material: .woodPostFence,
                variant: 0.2,
                bottomAO: 0.32
            )
        }
    }

    // MARK: - 右下鞍部蜿蜒牧场木栅栏（精致低调深褐细木栏）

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
            let lean = (SonomaNoise.hash2i(Int32(i), 3, seed: 397) - 0.5) * 0.45
            let hJitter = 1.08 + SonomaNoise.hash2i(Int32(i), 9, seed: 401) * 0.34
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
                appendFenceRail(from: p + SIMD3<Float>(0, 0.92, 0), to: q + SIMD3<Float>(0, 0.92, 0), into: &acc)
                appendFenceRail(from: p + SIMD3<Float>(0, 0.48, 0), to: q + SIMD3<Float>(0, 0.48, 0), into: &acc)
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
        let bx: Float = 8.0, bz: Float = 264.0
        let by = SonomaTerrainBuilder.terrainHeight(x: bx, z: bz) - 0.35
        let yaw: Float = -0.24

        acc.addBox(
            center: SIMD3<Float>(bx, by + 1.9, bz),
            size: SIMD3<Float>(8.6, 3.8, 6.0),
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
        let hw: Float = 4.8, hd: Float = 3.4, eaveY: Float = 3.75, ridgeY: Float = 5.65
        let eFL = xf(-hw, eaveY, -hd), eFR = xf(hw, eaveY, -hd)
        let eBL = xf(-hw, eaveY,  hd), eBR = xf(hw, eaveY,  hd)
        let rL  = xf(-hw, ridgeY,  0), rR  = xf(hw, ridgeY,  0)

        acc.addQuad(eFL, eFR, rR, rL, material: .homesteadWall, variant: 0.78, ao0: 0.72, ao1: 0.72, ao2: 0.95, ao3: 0.95)
        acc.addQuad(eBR, eBL, rL, rR, material: .homesteadWall, variant: 0.78, ao0: 0.72, ao1: 0.72, ao2: 0.95, ao3: 0.95)

        for wx in [-2.4, 0.0, 2.4] as [Float] {
            let wc = xf(wx, 2.15, -3.04)
            acc.addBox(
                center: wc,
                size: SIMD3<Float>(0.88, 1.05, 0.12),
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
