import Foundation
import simd

/// 4K 实拍级 Marshall's Beach 海岸：平滑潮间带湿沙滩、层叠嶙峋海蚀岩崖、深裂理海蚀主礁与右下角密集铺叠的三维海滩鹅卵石群。
public enum MarshallsBeachBuilder {

    @inline(__always)
    public static func shorelineX(atZ z: Float) -> Float {
        let base = -106.0 + 0.345 * (z + 748.0)
        let curve = 3.0 * sin((z + 750.0) * 0.022) + 1.2 * sin((z + 700.0) * 0.065)
        return base + curve
    }

    @inline(__always)
    public static func inlandDistance(x: Float, z: Float) -> Float {
        (x - shorelineX(atZ: z)) * 0.94
    }

    public static func terrainHeight(x: Float, z: Float) -> Float {
        let s = inlandDistance(x: x, z: z)
        // 全域 C∞ 光滑连续海滩-浅海剖面（彻底杜绝分段跳变造成的网格水线锯齿！）：
        // s > 0 缓升为湿沙滩与鹅卵石滩脊；s < 0 平滑下凹进入碎浪浅海床（保证左下角海面水深充足不露底）
        let baseSlope = s * 0.052
        let seaTrough = -smoothstep(-0.5, 14.0, -s) * 0.46 - smoothstep(32.0, 175.0, -s) * 9.8
        let bermRise  = smoothstep(2.2, 15.0, max(s, 0.0)) * (1.75 + 0.42 * fbm(x * 0.08, z * 0.08, seed: 620))
        let cliffCore = smoothstep(9.5, 28.0, max(s, 0.0)) * smoothstep(-640.0, -520.0, z) * 12.5
        let microRipple = (fbm(x * 0.16, z * 0.10, seed: 61) - 0.5) * 0.035 * exp(-abs(s) * 0.12)
        return baseSlope + seaTrough + bermRise + cliffCore + microRipple
    }

    // MARK: - 连续无接缝海岸沙滩基底网格（在 Shader 内按离岸距离与噪声连续过渡至鹅卵石滩，零锯齿！）

    public static func buildBeach() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator(reserveVertices: 48_000, reserveIndices: 144_000)
        let cols = 136, rows = 128
        let x0: Float = -235.0, x1: Float = 24.0
        let z0: Float = -782.0, z1: Float = -478.0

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
            let z = z0 + Float(r) * dz
            let zN = z + dz
            for c in 0..<cols {
                let x = x0 + Float(c) * dx
                let xN = x + dx
                let h00 = heights[r][c]
                let h10 = heights[r][c + 1]
                let h01 = heights[r + 1][c]
                let h11 = heights[r + 1][c + 1]

                let hL = heights[r][max(c - 1, 0)]
                let hR = heights[r][min(c + 1, cols)]
                let hD = heights[max(r - 1, 0)][c]
                let hU = heights[min(r + 1, rows)][c]
                let smoothN = simd_normalize(SIMD3<Float>(-(hR - hL) / (2 * dx), 1.0, -(hU - hD) / (2 * dz)))

                let p0 = SIMD3<Float>(x,  h01, zN)
                let p1 = SIMD3<Float>(xN, h11, zN)
                let p2 = SIMD3<Float>(xN, h10, z)
                let p3 = SIMD3<Float>(x,  h00, z)

                // 统一使用 wetBeachSand 材质，将精确离岸距离 s 编码进 uv.x，z 编码进 uv.y，在片元内丝滑融合沙面与鹅卵石！
                let base = UInt32(m.vertices.count)
                for wp in [p0, p1, p2, p3] {
                    let s = inlandDistance(x: wp.x, z: wp.z)
                    m.vertices.append(GGVertex(position: wp, normal: smoothN, uv: SIMD2<Float>(s, wp.z), material: .wetBeachSand, ao: 0.96))
                }
                m.indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }
        return (m.vertices, m.indices)
    }

    // MARK: - 3D 海蚀礁石群 + 层叠崎岖海岸岩崖 + 右下前景密集三维海滩鹅卵石群

    public struct RockSpec {
        public let pos: SIMD3<Float>
        public let radii: SIMD3<Float>
        public let yaw: Float
        public let subdivisions: Int
        public let isRoundedCobble: Bool
        public let seed: Int
    }

    public static let rocks: [RockSpec] = {
        var list: [RockSpec] = []
        func add(_ x: Float, _ y: Float, _ z: Float, _ rx: Float, _ ry: Float, _ rz: Float, _ yaw: Float, _ sub: Int, _ cobble: Bool = false, _ seed: Int) {
            list.append(RockSpec(pos: SIMD3<Float>(x, y, z), radii: SIMD3<Float>(rx, ry, rz), yaw: yaw, subdivisions: sub, isRoundedCobble: cobble, seed: seed))
        }

        // 1. 海中核心地标海蚀巨岩（4 级细分 = 2048 面）
        add(-146.0, -1.1, -670.0,  7.6, 6.2, 6.6,  0.42, 4, false, 101) // 中景 King Stack
        add(-130.5, -0.9, -689.0,  4.8, 3.8, 4.3, -0.52, 4, false, 102) // 中景次主岩
        add(-121.8, -0.6, -742.2,  2.7, 2.2, 2.5,  0.38, 4, false, 201) // 近景左大岩
        add(-111.4, -0.5, -743.8,  2.1, 1.8, 1.95,-0.58, 4, false, 202) // 近景中右斜切大青岩
        add(-114.2, -0.65,-749.8,  1.7, 1.05,1.45, 0.72, 4, false, 203)
        add(-116.8, -0.75,-748.2,  1.4, 0.90,1.25,-0.25, 4, false, 223)
        add(-113.0, -0.55,-721.0,  2.7, 2.0, 2.4, -0.62, 4, false, 205)
        add(-108.4, -0.55,-698.0,  3.0, 2.25,2.7,  0.28, 4, false, 210)
        add(-101.5, -0.45,-712.0,  2.4, 1.80,2.2, -0.35, 4, false, 209)

        // 2. 海中散落次级暗礁群
        let seaRocks: [(Float, Float, Float, Float, Float, Float, Float, Int)] = [
            (-121.5, -0.9, -673.0, 3.2, 2.1, 2.9,  0.9, 103),
            (-109.0, -0.8, -677.0, 3.5, 2.3, 3.0, -0.3, 104),
            ( -97.0, -0.7, -675.0, 2.8, 1.7, 2.5,  0.6, 105),
            (-115.5, -0.8, -706.0, 2.5, 1.6, 2.2,  1.1, 106),
            (-128.0, -1.0, -714.0, 2.1, 1.3, 1.9, -0.8, 107),
            (-116.5, -0.6, -735.5, 1.2, 0.75,1.1,  0.15,204),
            (-120.5, -0.7, -725.0, 1.6, 1.05,1.5,  0.50,206),
            (-108.0, -0.4, -736.2, 1.4, 0.88,1.3, -0.25,207),
            (-105.6, -0.3, -728.0, 1.8, 1.35,1.6,  0.80,208),
            (-118.0, -0.7, -696.0, 1.8, 1.20,1.7, -0.70,211),
            ( -94.0, -0.6, -648.0, 3.1, 2.0, 2.8,  0.4, 301),
            ( -85.0, -0.5, -636.0, 2.6, 1.7, 2.4, -0.5, 302),
            (-104.0, -0.8, -638.0, 2.4, 1.5, 2.2,  0.8, 303),
            ( -78.0, -0.5, -618.0, 3.4, 2.2, 3.0, -0.2, 304),
            ( -91.0, -0.7, -612.0, 2.5, 1.5, 2.2,  0.6, 305),
            ( -68.0, -0.5, -598.0, 3.0, 1.9, 2.7, -0.4, 306),
        ]
        for sr in seaRocks {
            add(sr.0, sr.1, sr.2, sr.3, sr.4, sr.5, sr.6, 3, false, sr.7)
        }

        // 3. 右侧远中景南锚碇混凝土挡墙脚下的嶙峋海蚀岩崖（严格限定在 z ∈ [-625, -495]，绝不遮挡右下角近景鹅卵石海滩！）
        for i in 0..<18 {
            let fi = Float(i)
            let z = -622.0 + fi * 7.2
            let sx = shorelineX(atZ: z)
            let northGrow = smoothstep(-622.0, -520.0, z)
            let inland = 5.5 + northGrow * 5.2 + sin(fi * 2.3) * 1.6
            let x = sx + inland
            let baseH = terrainHeight(x: x, z: z)
            let rx: Float = 4.2 + northGrow * 7.8 + 1.8 * MarinHeadlandsBuilder.hash2(fi, 3.1, seed: 500 + i)
            let ry: Float = 2.6 + northGrow * 9.8 + 2.2 * MarinHeadlandsBuilder.hash2(fi, 5.7, seed: 550 + i)
            let rz: Float = 4.8 + northGrow * 7.5
            add(x, baseH + ry * 0.22 - 1.2, z, rx, ry, rz, fi * 0.72, 3, false, 500 + i)
        }

        // 4. 右下近景与水线岸滩密集铺叠的 220 块大中小型海滩岩块与圆润大鹅卵石（对照 Apple 图 3 右下角石滩！）
        for i in 0..<220 {
            let fi = Float(i)
            let rZ = MarinHeadlandsBuilder.hash2(fi, 2.9, seed: 900 + i)
            let rX = MarinHeadlandsBuilder.hash2(fi, 7.3, seed: 1200 + i)
            let rS = MarinHeadlandsBuilder.hash2(fi, 13.7, seed: 1500 + i)

            // 前 65% 密集聚焦在近景视锥右下角 (z ∈ [-755, -700])，后 35% 延伸向中远岸滩 (-700..-580)
            let z: Float = (i < 145)
                ? (-755.5 + rZ * 56.0)
                : (-700.0 + rZ * 115.0)
            let sx = shorelineX(atZ: z)
            // 从浅水缘 (-1.4m) 一直铺满到崖脚 (+8.5m)
            let offset = -1.3 + pow(rX, 0.78) * 9.6
            let x = sx + offset
            let groundY = terrainHeight(x: x, z: z)

            let isCobble = (rS < 0.68)
            let sizeScale: Float = isCobble
                ? (0.16 + pow(rS / 0.68, 1.4) * 0.52)   // 圆润鹅卵石 (16cm ~ 68cm)
                : (0.65 + pow((rS - 0.68) / 0.32, 1.5) * 1.45) // 棱角海岸大岩块 (0.65m ~ 2.1m)

            let rx = sizeScale * (1.08 + 0.26 * sin(fi * 2.1))
            let ry = sizeScale * (isCobble ? 0.56 : 0.72) * (0.9 + 0.22 * cos(fi * 1.7))
            let rz = sizeScale * (0.96 + 0.24 * sin(fi * 2.9))
            let sub = sizeScale > 0.85 ? 3 : 2
            add(x, groundY + ry * 0.32 - 0.12, z, rx, ry, rz, fi * 1.37, sub, isCobble, 2000 + i)
        }

        return list
    }()

    public static func buildRocks() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator(reserveVertices: 150_000, reserveIndices: 340_000)
        for spec in rocks {
            buildSculptedRock(&m, spec: spec)
        }
        return (m.vertices, m.indices)
    }

    private static func buildSculptedRock(_ m: inout MeshAccumulator, spec: RockSpec) {
        var verts: [SIMD3<Float>] = [
            SIMD3<Float>(0, 1, 0), SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 0, 1),
            SIMD3<Float>(-1, 0, 0), SIMD3<Float>(0, 0, -1), SIMD3<Float>(0, -1, 0)
        ]
        var faces: [(Int, Int, Int)] = [
            (0, 2, 1), (0, 3, 2), (0, 4, 3), (0, 1, 4),
            (5, 1, 2), (5, 2, 3), (5, 3, 4), (5, 4, 1)
        ]

        for _ in 0..<spec.subdivisions {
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

        var planes: [(n: SIMD3<Float>, d: Float)] = []
        if !spec.isRoundedCobble {
            for pIdx in 0..<5 {
                let hx = MarinHeadlandsBuilder.hash2(Float(pIdx), 1.1, seed: spec.seed + 17) * 2.0 - 1.0
                let hy = MarinHeadlandsBuilder.hash2(Float(pIdx), 2.3, seed: spec.seed + 31) * 1.4 - 0.25
                let hz = MarinHeadlandsBuilder.hash2(Float(pIdx), 3.7, seed: spec.seed + 47) * 2.0 - 1.0
                let pn = simd_normalize(SIMD3<Float>(hx, hy, hz))
                let pd: Float = 0.68 + 0.24 * MarinHeadlandsBuilder.hash2(Float(pIdx), 5.9, seed: spec.seed + 61)
                planes.append((pn, pd))
            }
        }

        let cosY = cos(spec.yaw), sinY = sin(spec.yaw)
        var displaced: [SIMD3<Float>] = []
        displaced.reserveCapacity(verts.count)

        for dir in verts {
            var r: Float = 1.06
            for pl in planes {
                let dp = simd_dot(dir, pl.n)
                if dp > 0.16 {
                    r = min(r, pl.d / dp)
                }
            }
            let n1 = MarinHeadlandsBuilder.fbm(dir.x * 2.2 + 3.1, dir.y * 2.2 + dir.z * 2.2, seed: 400 + spec.seed)
            let n2 = MarinHeadlandsBuilder.fbm(dir.x * 5.8, dir.z * 5.8 + dir.y * 4.2, seed: 800 + spec.seed)
            if spec.isRoundedCobble {
                // 海水冲刷磨圆的饱满海滩鹅卵石
                r *= (0.88 + 0.22 * n1 + 0.05 * (n2 - 0.5))
            } else {
                let strata = floor(n1 * 6.0) / 6.0 * 0.12
                r *= (0.80 + 0.24 * n1 + strata + 0.11 * (n2 - 0.5))
                if dir.y < 0 { r *= (1.0 + (-dir.y) * 0.28) }
            }

            let lx = dir.x * r * spec.radii.x
            let ly = dir.y * r * spec.radii.y
            let lz = dir.z * r * spec.radii.z
            let wx = lx * cosY - lz * sinY
            let wz = lx * sinY + lz * cosY
            displaced.append(spec.pos + SIMD3<Float>(wx, ly, wz))
        }

        var smoothNorm = Array(repeating: SIMD3<Float>(0, 0, 0), count: displaced.count)
        for f in faces {
            let fn = simd_cross(displaced[f.1] - displaced[f.0], displaced[f.2] - displaced[f.0])
            smoothNorm[f.0] += fn
            smoothNorm[f.1] += fn
            smoothNorm[f.2] += fn
        }

        // 圆润鹅卵石用平滑法线 (0.12)，棱角海蚀岩用自然折面法线 (0.48)
        let flatWeight: Float = spec.isRoundedCobble ? 0.12 : (spec.subdivisions >= 3 ? 0.48 : 0.35)
        // 每块石头给独立随机 UV 偏移且采用大尺度自然岩石比例 (0.085)，彻底消除密集龟裂网格感！
        let uvSeedOffset = SIMD2<Float>(
            MarinHeadlandsBuilder.hash2(Float(spec.seed), 1.7, seed: 91),
            MarinHeadlandsBuilder.hash2(Float(spec.seed), 8.3, seed: 97)
        )

        for f in faces {
            let p0 = displaced[f.0], p1 = displaced[f.1], p2 = displaced[f.2]
            let faceN = simd_normalize(simd_cross(p1 - p0, p2 - p0))
            guard !faceN.x.isNaN else { continue }
            let base = UInt32(m.vertices.count)
            for idx in [f.0, f.1, f.2] {
                let wp = displaced[idx]
                let sN = simd_normalize(smoothNorm[idx] + SIMD3<Float>(0, 1e-4, 0))
                let n = simd_normalize(faceN * flatWeight + sN * (1.0 - flatWeight))
                let uv = SIMD2<Float>((wp.x * 0.75 + wp.z * 0.55) * 0.085, (wp.y * 0.85 + wp.z * 0.25) * 0.085) + uvSeedOffset
                let ao = 0.55 + 0.45 * clamp01(n.y * 0.55 + 0.45)
                m.vertices.append(GGVertex(position: wp, normal: n, uv: uv, material: .coastalRock, ao: ao))
            }
            m.indices.append(contentsOf: [base, base + 1, base + 2])
        }
    }

    // MARK: - 高密度海洋网格

    public static func buildOceanGrid() -> (vertices: [GGOceanVertex], indices: [UInt32]) {
        var zRows: [Float] = []
        var z: Float = -785.0
        while z < 4800.0 {
            zRows.append(z)
            let d = max(0.0, z - (-745.0))
            let step: Float = (z < -610.0) ? (0.55 + d * 0.010) : max(2.2, d * 0.048)
            z += step
        }

        var xCols: [Float] = []
        var x: Float = -112.0
        while x > -3400.0 {
            xCols.append(x)
            let d = abs(x - (-112.0))
            let step: Float = (d < 85.0) ? (0.65 + d * 0.016) : max(3.0, d * 0.065)
            x -= step
        }
        xCols.reverse()
        x = -112.0 + 0.65
        while x < 950.0 {
            xCols.append(x)
            let d = abs(x - (-112.0))
            let step: Float = (d < 95.0) ? (0.65 + d * 0.016) : max(3.0, d * 0.065)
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
                let detail = exp(-distCam / 340.0)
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
