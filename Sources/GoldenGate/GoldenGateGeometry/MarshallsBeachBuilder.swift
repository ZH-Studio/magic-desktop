import Foundation
import simd

/// Marshall's Beach 近景海岸：湿润镜面沙滩 + 右侧礁石崖坡 + 34 块多尺度真 3D 海蚀礁石
/// + 自适应世界空间海洋网格（近相机 3m 间距 → 地平线 200m 间距）。
public enum MarshallsBeachBuilder {

    // MARK: - 岸线与地形高度

    /// 水线（近似直线）：z = 1.85x - 538（x ∈ [-118, -8]）；北东侧为干滩→崖坡，南西侧入海。
    @inline(__always)
    static func shorelineZ(atX x: Float) -> Float { 1.85 * x - 538.0 + bend(x) }

    @inline(__always)
    private static func bend(_ x: Float) -> Float { -0.0022 * (x + 60.0) * (x + 60.0) * 0.4 }

    /// 岸距（米）：> 0 干滩侧（北东），< 0 海侧（南西）
    static func shoreDistance(x: Float, z: Float) -> Float {
        (z - shorelineZ(atX: x)) / 2.10
    }

    /// 海滩 + 崖坡复合地形高度
    public static func terrainHeight(x: Float, z: Float) -> Float {
        let s = shoreDistance(x: x, z: z)
        // 潮间带斜坡：干滩 +2.2m → 海面下 -1.8m（约 35m 宽的湿沙滩镜面带）
        var y: Float
        if s >= 0 {
            y = min(s * 0.055, 2.4)
        } else {
            y = max(s * 0.05, -2.2)
        }
        // 右侧崖坡（x > -60 后滩后抬升为礁石岬坡，向 Fort Point 方向升到 ~22m）
        let bluffT = smoothstep(-70.0, 30.0, x + 0.06 * (z + 620.0))
        y += bluffT * (18.0 + 8.0 * fbm(x * 0.01, z * 0.01, seed: 515)) * smoothstep(18.0, 70.0, s)
        // 滩面细波纹（沙脊痕迹）+ 大尺度滩面起伏
        y += (fbm(x * 0.05, z * 0.16, seed: 61) - 0.5) * 0.28 * (1.0 - abs(y) * 0.2)
        y += (fbm(x * 0.008, z * 0.012, seed: 62) - 0.5) * 1.1
        return y
    }

    // MARK: - 海滩 + 崖坡网格

    public static func buildBeach() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator(reserveVertices: 16_384, reserveIndices: 49_152)
        let cols = 84, rows = 56
        let x0: Float = -185, x1: Float = 55
        let z0: Float = -805, z1: Float = -515
        var heights: [[Float]] = []
        for r in 0...rows {
            let z = z0 + (z1 - z0) * Float(r) / Float(rows)
            var row: [Float] = []
            for c in 0...cols {
                let x = x0 + (x1 - x0) * Float(c) / Float(cols)
                row.append(terrainHeight(x: x, z: z))
            }
            heights.append(row)
        }
        for r in 0..<rows {
            for c in 0..<cols {
                let z = z0 + (z1 - z0) * Float(r) / Float(rows)
                let zN = z0 + (z1 - z0) * Float(r + 1) / Float(rows)
                let x = x0 + (x1 - x0) * Float(c) / Float(cols)
                let xN = x0 + (x1 - x0) * Float(c + 1) / Float(cols)
                let h00 = heights[r][c]
                let h10 = heights[r][c + 1]
                let h01 = heights[r + 1][c]
                let h11 = heights[r + 1][c + 1]
                let hR0 = heights[max(r - 1, 0)][c]
                let hR1 = heights[min(r + 1, rows)][c]
                let hC0 = heights[r][max(c - 1, 0)]
                let hC1 = heights[r][min(c + 1, cols)]
                let dx = (x1 - x0) / Float(cols)
                let dz = (z1 - z0) / Float(rows)
                let n = simd_normalize(SIMD3<Float>(-(hC1 - hC0) / (2 * dx), 1, -(hR1 - hR0) / (2 * dz)))

                // 材质选择：干滩/湿滩（沙滩）vs 崖坡（礁石）
                let hMid = (h00 + h11) * 0.5
                let sMid = shoreDistance(x: (x + xN) * 0.5, z: (z + zN) * 0.5)
                let isRock = hMid > 5.0 || sMid > 55.0
                let material: GGMaterial = isRock ? .coastalRock : .wetBeachSand
                // 湿滩 AO：近水线更暗（shader 里另有湿反射；此处给几何级微 AO）
                let ao = isRock ? (0.6 + 0.4 * clamp01(hMid / 22.0)) : (0.82 + 0.18 * clamp01(sMid / 20.0))
                let uvS: Float = isRock ? 0.02 : 0.05
                m.addQuad(
                    SIMD3<Float>(x, h01, zN), SIMD3<Float>(xN, h11, zN),
                    SIMD3<Float>(xN, h10, z), SIMD3<Float>(x, h00, z),
                    normal: n, uvScale: uvS, material: material,
                    ao0: ao, ao1: ao, ao2: ao, ao3: ao
                )
            }
        }
        return (m.vertices, m.indices)
    }

    // MARK: - 海蚀礁石群

    /// 岩石描述：位置（x, yBase, z）、三轴半径、随机种子
    public struct RockSpec {
        let pos: SIMD3<Float>
        let radii: SIMD3<Float>
        let seed: Int
    }

    /// 手工校准的礁石布点（对标原片 t=2s：左缘远礁、中景主礁群、近景巨石、右侧滩石与 Fort 侧礁列）
    public static let rocks: [RockSpec] = {
        var list: [RockSpec] = []
        func add(_ x: Float, _ y: Float, _ z: Float, _ rx: Float, _ ry: Float, _ rz: Float, _ seed: Int) {
            list.append(RockSpec(pos: SIMD3<Float>(x, y, z), radii: SIMD3<Float>(rx, ry, rz), seed: seed))
        }
        // 中景主礁群（画面中左，产生最大 3D 视差）
        add(-148, -1.0, -648, 11, 8, 9, 11)
        add(-131, -1.5, -668, 7, 5.5, 6, 12)
        add(-160, -2.0, -672, 9, 6, 8, 13)
        add(-118, -2.0, -640, 5, 4, 4.5, 14)
        add(-172, -2.5, -636, 6, 4.5, 5, 15)
        add(-152, -2.0, -616, 4.5, 3.5, 4, 16)
        // 近景巨石（相机推进路径两侧，底 1/3 入水）
        add(-108, -1.8, -712, 5.5, 4.2, 5, 21)
        add(-96, -2.0, -726, 4, 3, 3.5, 22)
        add(-122, -2.2, -738, 6.5, 5, 6, 23)
        add(-88, -2.5, -745, 3.5, 2.8, 3, 24)
        add(-112, -2.0, -760, 7, 5.5, 6.5, 25)
        add(-76, -2.5, -752, 4.5, 3.4, 4, 26)
        // 右侧滩头卵石群（湿滩与崖坡交界）
        add(-64, -0.5, -690, 3.2, 2.4, 2.8, 31)
        add(-52, 0.0, -668, 4.5, 3.2, 3.8, 32)
        add(-42, 0.5, -648, 5.5, 3.8, 4.5, 33)
        add(-58, 0.2, -630, 3, 2.2, 2.5, 34)
        add(-34, 1.0, -672, 2.6, 2.0, 2.2, 35)
        add(-28, 1.2, -690, 3.8, 2.8, 3.2, 36)
        add(-70, 0.0, -712, 5, 3.6, 4.2, 37)
        add(-58, 0.5, -730, 3.4, 2.6, 3.0, 38)
        // Fort Point 侧礁列（桥墩下方水域）
        add(-48, -2.0, -588, 6, 4.5, 5, 41)
        add(-30, -2.5, -570, 4, 3, 3.5, 42)
        add(-66, -2.2, -600, 7.5, 5.5, 6.5, 43)
        add(-18, -2.8, -552, 3.2, 2.4, 2.8, 44)
        add(-84, -2.5, -612, 5, 4, 4.5, 45)
        // 左缘远礁（海峡主跨西侧，原片左缘暗礁）
        add(-386, -3.0, 390, 16, 11, 14, 51)
        add(-352, -4.0, 300, 10, 7, 8, 52)
        add(-420, -5.0, 480, 12, 8, 10, 53)
        // 北塔侧零星礁（画面右侧中远景）
        add(-150, -3.0, 420, 7, 5, 6, 55)
        add(-120, -3.5, 520, 5, 3.5, 4, 56)
        // 湾内东侧远礁（拱桥下方水域透出）
        add(120, -4.0, -180, 9, 6, 7, 58)
        add(160, -5.0, -60, 7, 5, 6, 59)
        return list
    }()

    public static func buildRocks() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator(reserveVertices: 32_768, reserveIndices: 98_304)
        for spec in rocks {
            buildRock(&m, spec: spec)
        }
        return (m.vertices, m.indices)
    }

    /// 单块礁石：八面体细分两级 → 顶点径向位移（节理折面 + fbm 破碎）→ 各向异性缩放。
    private static func buildRock(_ m: inout MeshAccumulator, spec: RockSpec) {
        // 八面体初始 6 顶点
        var verts: [SIMD3<Float>] = [
            SIMD3<Float>(0, 1, 0), SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 0, 1),
            SIMD3<Float>(-1, 0, 0), SIMD3<Float>(0, 0, -1), SIMD3<Float>(0, -1, 0)
        ]
        var faces: [(Int, Int, Int)] = [
            (0, 2, 1), (0, 3, 2), (0, 4, 3), (0, 1, 4),
            (5, 1, 2), (5, 2, 3), (5, 3, 4), (5, 4, 1)
        ]
        // 两级细分（8 → 32 → 128 面）
        for _ in 0..<2 {
            var newFaces: [(Int, Int, Int)] = []
            var midpointCache: [String: Int] = [:]
            func mid(_ a: Int, _ b: Int) -> Int {
                let key = a < b ? "\(a)-\(b)" : "\(b)-\(a)"
                if let idx = midpointCache[key] { return idx }
                let p = simd_normalize(verts[a] + verts[b])
                verts.append(p)
                let idx = verts.count - 1
                midpointCache[key] = idx
                return idx
            }
            for f in faces {
                let ab = mid(f.0, f.1), bc = mid(f.1, f.2), ca = mid(f.2, f.0)
                newFaces.append((f.0, ab, ca))
                newFaces.append((ab, f.1, bc))
                newFaces.append((ca, bc, f.2))
                newFaces.append((ab, bc, ca))
            }
            faces = newFaces
        }

        // 径向位移（节理折面感：低频量化 + fbm 破碎 + 定向拉伸）
        var displaced: [SIMD3<Float>] = []
        displaced.reserveCapacity(verts.count)
        for dir in verts {
            let n1 = MarinHeadlandsBuilder.fbm(dir.x * 2.6 + 7.3, dir.y * 2.6 + dir.z * 2.6, seed: 400 + spec.seed)
            let n2 = MarinHeadlandsBuilder.fbm(dir.x * 7.0, dir.z * 7.0, seed: 800 + spec.seed)
            // 低频量化产生棱角折面（海蚀岩的节理断裂感）
            let facet = floor(n1 * 5.0) / 5.0
            let r = 1.0 + (facet - 0.5) * 0.55 + (n2 - 0.5) * 0.22
            let p = SIMD3<Float>(dir.x * r * spec.radii.x, dir.y * r * spec.radii.y, dir.z * r * spec.radii.z)
            displaced.append(p)
        }

        // 输出三角（法线按面计算后累加平滑）
        var normalSum: [SIMD3<Float>] = Array(repeating: SIMD3<Float>(0, 0, 0), count: displaced.count)
        var faceNormals: [SIMD3<Float>] = []
        faceNormals.reserveCapacity(faces.count)
        for f in faces {
            let a = displaced[f.0], b = displaced[f.1], c = displaced[f.2]
            let n = simd_cross(b - a, c - a)
            faceNormals.append(n)
            normalSum[f.0] += n
            normalSum[f.1] += n
            normalSum[f.2] += n
        }
        let base = UInt32(m.vertices.count)
        // 顶点去重：细分八面体的原顶点/边中点各出现于多个面 —— 用位置哈希合并
        var dedup: [String: UInt32] = [:]
        var indexMap: [UInt32] = []
        indexMap.reserveCapacity(displaced.count)
        for (i, p) in displaced.enumerated() {
            let key = "\(p.x.debugDescription)|\(p.y.debugDescription)|\(p.z.debugDescription)"
            if let existing = dedup[key] {
                indexMap.append(existing)
            } else {
                let n = simd_normalize(normalSum[i] + SIMD3<Float>(0, 0.05, 0))
                let wp = spec.pos + p
                let uv = SIMD2<Float>(
                    atan2(p.z, p.x) / (2 * .pi) * 3.0,
                    p.y / max(spec.radii.y, 0.5) * 1.5 + 0.5
                )
                m.vertices.append(GGVertex(
                    position: wp,
                    normal: n,
                    uv: uv,
                    material: .coastalRock,
                    ao: 0.62 + 0.38 * clamp01(n.y)
                ))
                let idx = UInt32(m.vertices.count - 1)
                dedup[key] = idx
                indexMap.append(idx)
            }
        }
        for f in faces {
            m.indices.append(contentsOf: [indexMap[f.0], indexMap[f.1], indexMap[f.2]])
        }
        _ = base
    }

    // MARK: - 自适应海洋网格

    /// 世界空间自适应网格：z 向几何递增间距（-820 → 5500），x 向从中心 -100 向两侧几何递增。
    /// 返回 (vertices, indices)；detailWeight = 1（近）→ 0（远，高频波纹退化为平滑）。
    public static func buildOceanGrid() -> (vertices: [GGOceanVertex], indices: [UInt32]) {
        var verts: [GGOceanVertex] = []
        var idx: [UInt32] = []

        // z 行：从 -820 到 5500，初始 2.5m、公比 1.115
        var zRows: [Float] = [-820]
        while let last = zRows.last, last < 5500 {
            zRows.append(last + max(2.5, abs(last - (-700)) * 0.115))
        }
        // x 列：从 -3000 到 1100，中心 -100 附近密集
        var xCols: [Float] = []
        var x: Float = -100
        xCols.append(x)
        while x > -3000 {
            x -= max(2.5, abs(x + 100) * 0.13)
            xCols.append(x)
        }
        xCols.reverse()
        x = -100
        while x < 1100 {
            x += max(2.5, abs(x + 100) * 0.13)
            xCols.append(x)
        }

        let rowCount = zRows.count
        let colCount = xCols.count
        for r in 0..<rowCount {
            let z = zRows[r]
            for c in 0..<colCount {
                let xx = xCols[c]
                let distCam = sqrt((xx + 100) * (xx + 100) + (z + 740) * (z + 740))
                let detail = exp(-distCam / 900.0)   // 900m 内满细节，远处平滑
                verts.append(GGOceanVertex(x: xx, z: z, detailWeight: detail))
            }
        }
        for r in 0..<(rowCount - 1) {
            for c in 0..<(colCount - 1) {
                let i0 = UInt32(r * colCount + c)
                let i1 = UInt32(r * colCount + c + 1)
                let i2 = UInt32((r + 1) * colCount + c + 1)
                let i3 = UInt32((r + 1) * colCount + c)
                idx.append(contentsOf: [i0, i1, i2, i0, i2, i3])
            }
        }
        return (verts, idx)
    }

    // MARK: - 工具（复用 MarinHeadlands 的噪声实现）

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
