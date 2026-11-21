import Foundation
import simd

/// Marshall's Beach 近景海岸、湿润镜面沙滩、右侧海蚀崖角、56 块高细节节理切割海蚀礁石与高密度 3D 海洋网格。
/// 所有坐标均由 Apple 原片 `GG_A_SUNSET_MarshallsBeach` 逆投影精确标定。
public enum MarshallsBeachBuilder {

    // MARK: - 精确标定的海岸线方程

    /// 海岸水线 x 坐标随 z 变化：从相机脚下 (-106.5, -748) 斜向东北延伸至 Fort Point (-22, -520)
    @inline(__always)
    public static func shorelineX(atZ z: Float) -> Float {
        let base = -106.2 + 0.345 * (z + 748.0)
        // 自然海湾微弧度与滩角起伏
        let curve = 3.2 * sin((z + 750.0) * 0.022) + 1.4 * sin((z + 700.0) * 0.065)
        return base + curve
    }

    /// 离岸水平有向距离（米）：> 0 为东侧岸滩陆地，< 0 为西侧太平洋浅滩海域
    @inline(__always)
    public static func inlandDistance(x: Float, z: Float) -> Float {
        (x - shorelineX(atZ: z)) * 0.94
    }

    /// 海岸与浅滩海底高程（米）
    public static func terrainHeight(x: Float, z: Float) -> Float {
        let s = inlandDistance(x: x, z: z)
        // 仅在水线陆地侧加微沙脊，保证 s < 0（海侧）始终在水面以下不冒干沙补丁！
        let ripple = (fbm(x * 0.14, z * 0.09, seed: 61) - 0.5) * 0.08 * smoothstep(-1.0, 2.0, s)
        if s >= 0 {
            let gentleBeach = min(s * 0.048, 1.45)
            let backSlope = smoothstep(10.0, 36.0, s) * 6.5
            return gentleBeach + backSlope + ripple
        } else {
            // 浅滩海底平缓下倾，保证近岸碎浪区水深稳定在 0.25m..2.2m
            let shallowSlope = min(-0.18 + s * 0.052, -0.18)
            let deepDrop = -smoothstep(38.0, 165.0, -s) * 9.5
            return max(shallowSlope, -2.5) + deepDrop
        }
    }

    // MARK: - 沙滩、海底与右侧海岸悬崖网格

    public static func buildBeach() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator(reserveVertices: 24_576, reserveIndices: 73_728)
        let cols = 104, rows = 96
        let x0: Float = -240.0, x1: Float = 26.0
        let z0: Float = -785.0, z1: Float = -485.0

        var heights = Array(repeating: Array(repeating: Float(0), count: cols + 1), count: rows + 1)
        for r in 0...rows {
            let z = z0 + (z1 - z0) * Float(r) / Float(rows)
            for c in 0...cols {
                let x = x0 + (x1 - x0) * Float(c) / Float(cols)
                heights[r][c] = terrainHeight(x: x, z: z)
            }
        }

        let dx = (x1 - x0) / Float(cols)
        let dz = (z1 - z0) / Float(rows)

        for r in 0..<rows {
            let z = z0 + (z1 - z0) * Float(r) / Float(rows)
            let zN = z + dz
            for c in 0..<cols {
                let x = x0 + (x1 - x0) * Float(c) / Float(cols)
                let xN = x + dx
                let h00 = heights[r][c]
                let h10 = heights[r][c + 1]
                let h01 = heights[r + 1][c]
                let h11 = heights[r + 1][c + 1]

                let hL = heights[r][max(c - 1, 0)]
                let hR = heights[r][min(c + 1, cols)]
                let hD = heights[max(r - 1, 0)][c]
                let hU = heights[min(r + 1, rows)][c]
                let n = simd_normalize(SIMD3<Float>(-(hR - hL) / (2 * dx), 1.0, -(hU - hD) / (2 * dz)))

                let hMid = 0.25 * (h00 + h10 + h01 + h11)
                let sMid = inlandDistance(x: x + 0.5 * dx, z: z + 0.5 * dz)
                let isCliffRock = (hMid > 1.55) || (sMid > 15.5)
                let mat: GGMaterial = isCliffRock ? .coastalRock : .wetBeachSand
                let uvScale: Float = isCliffRock ? 0.085 : 0.12
                let ao: Float = isCliffRock ? (0.58 + 0.42 * clamp01(hMid / 16.0)) : 0.94

                m.addQuad(
                    SIMD3<Float>(x, h01, zN),
                    SIMD3<Float>(xN, h11, zN),
                    SIMD3<Float>(xN, h10, z),
                    SIMD3<Float>(x, h00, z),
                    normal: n,
                    uvScale: uvScale,
                    material: mat,
                    ao0: ao, ao1: ao, ao2: ao, ao3: ao
                )
            }
        }
        return (m.vertices, m.indices)
    }

    // MARK: - 56 块高细节三维平面节理切割海蚀礁石与岸滩鹅卵石

    public struct RockSpec {
        public let pos: SIMD3<Float>
        public let radii: SIMD3<Float>
        public let yaw: Float
        public let seed: Int
    }

    public static let rocks: [RockSpec] = {
        var list: [RockSpec] = []
        func add(_ x: Float, _ y: Float, _ z: Float, _ rx: Float, _ ry: Float, _ rz: Float, _ yaw: Float = 0, _ seed: Int) {
            list.append(RockSpec(pos: SIMD3<Float>(x, y, z), radii: SIMD3<Float>(rx, ry, rz), yaw: yaw, seed: seed))
        }

        // 1. 中景地标巨型海蚀主岩群（精确对齐 Apple 原片中左部矗立海中的大黑岩）
        add(-146.0, -1.2, -670.0,  7.4, 6.2, 6.5,  0.4, 101) // King Stack 主峰
        add(-130.5, -1.0, -689.0,  4.6, 3.8, 4.2, -0.5, 102) // Twin Stack 次主岩
        add(-121.5, -0.9, -673.0,  3.2, 2.2, 2.9,  0.9, 103)
        add(-109.0, -0.8, -677.0,  3.5, 2.4, 3.0, -0.3, 104)
        add( -97.0, -0.7, -675.0,  2.8, 1.8, 2.5,  0.6, 105)
        add(-115.5, -0.9, -706.0,  2.6, 1.9, 2.3,  1.1, 106)
        add(-128.0, -1.1, -714.0,  2.1, 1.5, 2.0, -0.8, 107)

        // 2. 近景视觉重心巨石群（距相机 13m ~ 38m，随推进运镜产生强烈真实三维视差！）
        add(-121.6, -0.6, -742.4,  2.5, 2.2, 2.3,  0.35, 201) // 左侧大礁石（拍起金色浪花）
        add(-111.7, -0.5, -743.7,  1.9, 1.75, 1.8, -0.45, 202)// 中前斜切棱角主石
        add(-113.8, -0.6, -749.6,  1.5, 1.15, 1.4,  0.75, 203)// 近底左前礁
        add(-116.5, -0.7, -735.5,  1.1, 0.85, 1.0,  0.15, 204)
        add(-113.0, -0.6, -721.0,  2.6, 2.05, 2.3, -0.60, 205)// 中近景大方石
        add(-120.5, -0.8, -725.0,  1.6, 1.15, 1.5,  0.50, 206)
        add(-108.2, -0.4, -736.0,  1.3, 0.95, 1.2, -0.25, 207)
        add(-105.8, -0.3, -728.0,  1.7, 1.35, 1.5,  0.80, 208)
        add(-101.5, -0.4, -712.0,  2.3, 1.85, 2.1, -0.35, 209)// 推进路径第 2 段主石
        add(-108.5, -0.6, -698.0,  2.9, 2.30, 2.6,  0.25, 210)
        add(-118.0, -0.8, -696.0,  1.8, 1.30, 1.7, -0.70, 211)

        // 3. 中远景浅滩散落暗礁（z = -660 .. -590）
        add( -94.0, -0.6, -648.0,  3.1, 2.1, 2.8,  0.4, 301)
        add( -85.0, -0.5, -636.0,  2.6, 1.8, 2.4, -0.5, 302)
        add(-104.0, -0.8, -638.0,  2.4, 1.6, 2.2,  0.8, 303)
        add( -78.0, -0.5, -618.0,  3.4, 2.3, 3.0, -0.2, 304)
        add( -91.0, -0.7, -612.0,  2.5, 1.6, 2.2,  0.6, 305)
        add( -68.0, -0.5, -598.0,  3.0, 2.0, 2.7, -0.4, 306)

        // 4. 右侧南锚碇挡墙脚下的天然海蚀巨岩悬崖群（替代规则地形坡，呈现原片右侧层叠受光的金褐海岸悬崖！）
        add(-24.0,  2.0, -545.0, 14.0, 13.5, 16.0,  0.30, 501)
        add(-32.0,  1.0, -568.0, 13.0, 11.5, 14.0, -0.45, 502)
        add(-41.0,  0.5, -592.0, 11.5,  9.5, 12.5,  0.65, 503)
        add(-50.0,  0.2, -616.0, 10.0,  7.5, 11.0, -0.25, 504)
        add(-62.0,  0.5, -655.0,  9.5,  6.5, 10.5,  0.50, 505)
        add(-76.0,  0.5, -695.0,  8.5,  5.5,  9.5, -0.40, 506)
        add(-88.0,  0.4, -732.0,  7.5,  4.8,  8.0,  0.35, 507)

        // 5. 右侧湿沙滩与水线边缘密集错落的鹅卵石滩与海滩岩块（96 块多尺度碎石精准落在右下方视锥内！）
        for i in 0..<96 {
            let fi = Float(i)
            let z = -755.0 + fi * 1.35 + sin(fi * 4.1) * 0.8
            let sx = shorelineX(atZ: z)
            let r1 = MarinHeadlandsBuilder.hash2(fi, 7.1, seed: 650 + i)
            let r2 = MarinHeadlandsBuilder.hash2(fi, 13.7, seed: 750 + i)
            // 精准覆盖画面右下角水线与湿沙滩 [-1.2m .. +5.6m]
            let offset = -1.2 + pow(r1, 0.85) * 6.8
            let x = sx + offset
            let groundY = terrainHeight(x: x, z: z)
            let sizeScale: Float = 0.22 + pow(r2, 1.45) * 1.15
            let rx = sizeScale * (1.08 + 0.30 * sin(fi * 2.1))
            let ry = sizeScale * (0.55 + 0.24 * cos(fi * 1.7))
            let rz = sizeScale * (0.95 + 0.28 * sin(fi * 2.9))
            add(x, groundY - ry * 0.22, z, rx, ry, rz, fi * 1.15, 800 + i)
        }

        return list
    }()

    public static func buildRocks() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator(reserveVertices: 48_000, reserveIndices: 120_000)
        for spec in rocks {
            buildCleavedRock(&m, spec: spec)
        }
        return (m.vertices, m.indices)
    }

    /// 生成具有真实地质平面节理切割（Planar Cleavage）与锋利折脊的 3D 海蚀岩网格（3 级细分 = 512 面/块）
    private static func buildCleavedRock(_ m: inout MeshAccumulator, spec: RockSpec) {
        var verts: [SIMD3<Float>] = [
            SIMD3<Float>(0, 1, 0), SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 0, 1),
            SIMD3<Float>(-1, 0, 0), SIMD3<Float>(0, 0, -1), SIMD3<Float>(0, -1, 0)
        ]
        var faces: [(Int, Int, Int)] = [
            (0, 2, 1), (0, 3, 2), (0, 4, 3), (0, 1, 4),
            (5, 1, 2), (5, 2, 3), (5, 3, 4), (5, 4, 1)
        ]

        // 3 级细分（512 三角面，足以刻画硬朗岩石折面与凹凸裂缝）
        for _ in 0..<3 {
            var newFaces: [(Int, Int, Int)] = []
            newFaces.reserveCapacity(faces.count * 4)
            var midCache: [UInt64: Int] = [:]
            func midpoint(_ a: Int, _ b: Int) -> Int {
                let lo = UInt64(min(a, b)), hi = UInt64(max(a, b))
                let key = (hi << 32) | lo
                if let idx = midCache[key] { return idx }
                verts.append(simd_normalize(verts[a] + verts[b]))
                let idx = verts.count - 1
                midCache[key] = idx
                return idx
            }
            for f in faces {
                let ab = midpoint(f.0, f.1)
                let bc = midpoint(f.1, f.2)
                let ca = midpoint(f.2, f.0)
                newFaces.append((f.0, ab, ca))
                newFaces.append((ab, f.1, bc))
                newFaces.append((ca, bc, f.2))
                newFaces.append((ab, bc, ca))
            }
            faces = newFaces
        }

        // 构造 5 个随机节理切割平面，把圆球削切出真实的玄武岩斜劈裂面！
        var planes: [(n: SIMD3<Float>, d: Float)] = []
        for pIdx in 0..<5 {
            let hx = MarinHeadlandsBuilder.hash2(Float(pIdx), 1.1, seed: spec.seed + 17) * 2.0 - 1.0
            let hy = MarinHeadlandsBuilder.hash2(Float(pIdx), 2.3, seed: spec.seed + 31) * 1.4 - 0.3
            let hz = MarinHeadlandsBuilder.hash2(Float(pIdx), 3.7, seed: spec.seed + 47) * 2.0 - 1.0
            let pn = simd_normalize(SIMD3<Float>(hx, hy, hz))
            let pd: Float = 0.68 + 0.22 * MarinHeadlandsBuilder.hash2(Float(pIdx), 5.9, seed: spec.seed + 61)
            planes.append((pn, pd))
        }

        let cosY = cos(spec.yaw), sinY = sin(spec.yaw)
        var displaced: [SIMD3<Float>] = []
        displaced.reserveCapacity(verts.count)

        for dir in verts {
            var r: Float = 1.08
            // 多平面削切：取各半空间上界交集，天然形成锐利岩石棱线！
            for pl in planes {
                let dp = simd_dot(dir, pl.n)
                if dp > 0.15 {
                    r = min(r, pl.d / dp)
                }
            }
            let n1 = MarinHeadlandsBuilder.fbm(dir.x * 2.4 + 3.1, dir.y * 2.4 + dir.z * 2.4, seed: 400 + spec.seed)
            let n2 = MarinHeadlandsBuilder.fbm(dir.x * 6.5, dir.z * 6.5 + dir.y * 4.0, seed: 800 + spec.seed)
            r *= (0.82 + 0.34 * n1 + 0.12 * (n2 - 0.5))
            // 底部略微外扩扎入海床，杜绝上大下小的蘑菇形！
            if dir.y < 0 {
                r *= (1.0 + (-dir.y) * 0.28)
            }

            let lx = dir.x * r * spec.radii.x
            let ly = dir.y * r * spec.radii.y
            let lz = dir.z * r * spec.radii.z
            let wx = lx * cosY - lz * sinY
            let wz = lx * sinY + lz * cosY
            displaced.append(spec.pos + SIMD3<Float>(wx, ly, wz))
        }

        // 采用半硬边折面法线（70% 面法线 + 30% 顶点平均法线）：让岩石棱角在夕阳侧光下刀劈斧削般分明！
        var smoothNorm = Array(repeating: SIMD3<Float>(0, 0, 0), count: displaced.count)
        for f in faces {
            let fn = simd_cross(displaced[f.1] - displaced[f.0], displaced[f.2] - displaced[f.0])
            smoothNorm[f.0] += fn
            smoothNorm[f.1] += fn
            smoothNorm[f.2] += fn
        }

        for f in faces {
            let p0 = displaced[f.0], p1 = displaced[f.1], p2 = displaced[f.2]
            let faceN = simd_normalize(simd_cross(p1 - p0, p2 - p0))
            guard !faceN.x.isNaN else { continue }
            let base = UInt32(m.vertices.count)
            for idx in [f.0, f.1, f.2] {
                let wp = displaced[idx]
                let sN = simd_normalize(smoothNorm[idx] + SIMD3<Float>(0, 1e-4, 0))
                let n = simd_normalize(faceN * 0.68 + sN * 0.32)
                // 世界空间三平面一致性 UV 映射尺度（岩纹密度与岩石真实尺寸正比！）
                let uv = SIMD2<Float>((wp.x + wp.z * 0.6) * 0.22, (wp.y + wp.z * 0.25) * 0.22)
                let ao = 0.52 + 0.48 * clamp01(n.y * 0.6 + 0.4)
                m.vertices.append(GGVertex(position: wp, normal: n, uv: uv, material: .coastalRock, ao: ao))
            }
            m.indices.append(contentsOf: [base, base + 1, base + 2])
        }
    }

    // MARK: - 高密度近滩自适应 3D 海洋网格

    /// 近滩碎浪区（z ∈ [-780, -600]）加密至 0.65m 间距，使立体卷浪与礁石水线交界平滑细腻；远海指数稀疏化。
    public static func buildOceanGrid() -> (vertices: [GGOceanVertex], indices: [UInt32]) {
        var zRows: [Float] = []
        var z: Float = -785.0
        while z < 4800.0 {
            zRows.append(z)
            let d = max(0.0, z - (-745.0))
            let step: Float = (z < -620.0) ? (0.65 + d * 0.012) : max(2.2, d * 0.048)
            z += step
        }

        var xCols: [Float] = []
        var x: Float = -112.0
        while x > -3400.0 {
            xCols.append(x)
            let d = abs(x - (-112.0))
            let step: Float = (d < 85.0) ? (0.75 + d * 0.018) : max(3.0, d * 0.065)
            x -= step
        }
        xCols.reverse()
        x = -112.0 + 0.75
        while x < 950.0 {
            xCols.append(x)
            let d = abs(x - (-112.0))
            let step: Float = (d < 85.0) ? (0.75 + d * 0.018) : max(3.0, d * 0.065)
            x += step
        }

        let rowCount = zRows.count
        let colCount = xCols.count
        var verts: [GGOceanVertex] = []
        verts.reserveCapacity(rowCount * colCount)
        for r in 0..<rowCount {
            let zz = zRows[r]
            for c in 0..<colCount {
                let xx = xCols[c]
                let distCam = sqrt((xx + 107.0) * (xx + 107.0) + (zz + 760.0) * (zz + 760.0))
                let detail = exp(-distCam / 320.0)
                verts.append(GGOceanVertex(x: xx, z: zz, detailWeight: detail))
            }
        }

        var idx: [UInt32] = []
        idx.reserveCapacity((rowCount - 1) * (colCount - 1) * 6)
        for r in 0..<(rowCount - 1) {
            for c in 0..<(colCount - 1) {
                let i0 = UInt32(r * colCount + c)
                let i1 = i0 + 1
                let i2 = UInt32((r + 1) * colCount + c + 1)
                let i3 = i2 - 1
                idx.append(contentsOf: [i0, i1, i2, i0, i2, i3])
            }
        }
        return (verts, idx)
    }

    @inline(__always)
    static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        MarinHeadlandsBuilder.smoothstep(e0, e1, x)
    }
    @inline(__always)
    static func clamp01(_ x: Float) -> Float { max(0, min(1, x)) }
    @inline(__always)
    static func fbm(_ x: Float, _ y: Float, seed: Int) -> Float {
        MarinHeadlandsBuilder.fbm(x, y, seed: seed)
    }
}
