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

        // 1. ★ 第 1 主葡萄园圆拱山丘：严格复刻 Apple 原片从左向右横跨山坡的细密水平微弧藤垄（间距 2.08m，约 92 层细腻横纹！）
        let mainRowSpacing: Float = 2.08
        var baseZ: Float = -96.0
        while baseZ <= 106.0 {
            if appendMainHillHorizontalVineRow(baseZ: baseZ, into: &acc) {
                rowCount += 1
            }
            baseZ += mainRowSpacing
        }

        // 2. 第 2 叠中景圆丘：更细密柔和的秋铜色葡萄藤垄（间距 1.85m，避免远看粗条斑马纹）
        let upperSpacing: Float = 1.85
        var uBaseX: Float = -86.0
        while uBaseX <= 96.0 {
            if appendUpperHillVineRow(baseX: uBaseX, into: &acc) {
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
        let xStart: Float = -142.0
        let xEnd: Float = 96.0
        let stepX: Float = 3.2

        var segment: [SIMD3<Float>] = []
        var addedAny = false
        var x = xStart

        func flushSegment() {
            guard segment.count >= 4 else {
                segment.removeAll(keepingCapacity: true)
                return
            }
            let rowSeed = SonomaNoise.hash2i(Int32(baseZ * 10), Int32(segment[0].x), seed: 311)
            extrudeVineRow(
                path: segment,
                halfWidth: 0.44,
                height: 0.78,
                variant: rowSeed * 0.90,
                addEndPosts: true,
                into: &acc
            )
            addedAny = true
            segment.removeAll(keepingCapacity: true)
        }

        while x <= xEnd {
            // 原片主丘藤垄一气呵成连绵横跨整座圆拱山脊，无生硬人工断口
            let curveZ = baseZ - 0.00082 * (x + 12.0) * (x + 12.0) + 1.5 * sin((x + 80.0) * 0.022)
            if SonomaTerrainBuilder.mainVineyardMask(x: x, z: curveZ) > 0.44 {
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

    private static func appendUpperHillVineRow(baseX: Float, into acc: inout SonomaMeshAccumulator) -> Bool {
        let zStart: Float = 154.0
        let zEnd: Float = 260.0
        let stepZ: Float = 4.2

        var path: [SIMD3<Float>] = []
        var z = zStart
        while z <= zEnd {
            let x = baseX - 0.14 * (z - 208.0) + 1.5 * cos((z - 150.0) * 0.026)
            if SonomaTerrainBuilder.upperVineyardMask(x: x, z: z) > 0.40 {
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
            halfWidth: 0.42,
            height: 0.62,
            variant: 0.58 + rowSeed * 0.38,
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

            // 单株葡萄藤丛高低疏密波动（打破机械均匀长条感！）
            let bushClump = 0.76 + 0.42 * SonomaNoise.valueNoise2D(p.x * 0.55, p.z * 0.55, seed: 419)
            let h = height * endTaper * bushClump
            let hw = halfWidth * (0.82 + 0.26 * bushClump) * (0.85 + 0.15 * endTaper)

            let offsets: [(sx: Float, sy: Float, nx: Float, ny: Float, ao: Float, u: Float)] = [
                (-hw,        -0.10, -0.88, 0.47, 0.22, 0.00),
                (-hw * 0.66, h * 0.74, -0.68, 0.73, 0.78, 0.25),
                ( 0.0,       h,         0.00, 1.00, 1.00, 0.50),
                ( hw * 0.66, h * 0.74,  0.68, 0.73, 0.78, 0.75),
                ( hw,        -0.10,  0.88, 0.47, 0.22, 1.00),
            ]

            for prof in offsets {
                let pos = p + side * prof.sx + SIMD3<Float>(0, prof.sy, 0)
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
            acc.addBox(
                center: p + SIMD3<Float>(0, 0.52, 0),
                size: SIMD3<Float>(0.15, 1.25, 0.15),
                yaw: 0.36,
                material: .woodPostFence,
                variant: 0.45,
                bottomAO: 0.28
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
