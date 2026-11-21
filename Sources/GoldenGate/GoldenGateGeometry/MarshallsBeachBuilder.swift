import Foundation
import simd

/// 原片 4K 实拍级 Marshall's Beach 海岸系统：
/// 1. 幂律多尺度母子礁石聚落（巨型海蚀主礁 + 伴生中礁 + 平顶桌礁 + 刚露尖的半淹没碎暗礁头）
/// 2. 岸滩四级分选乱石与鹅卵石簇（巨石 → 伴生中石 → 圆润多色鹅卵石 → 细砾石床，中间留出金色湿沙舌与潮汐积水洼）
/// 3. 迎浪面 3D 动态水花发射器（波峰撞石瞬间触发凌空飞溅的逆光金色水花幕与碎水珠！）
public enum MarshallsBeachBuilder {

    @inline(__always)
    public static func shorelineX(atZ z: Float) -> Float {
        let base = -106.0 + 0.345 * (z + 748.0)
        // 加入更自然的海岸小海湾弧度（Swash Cusps），使水线形成原片中一弯一弯的沙舌！
        let curve = 3.1 * sin((z + 750.0) * 0.022)
                  + 1.35 * sin((z + 700.0) * 0.068)
                  + 0.55 * sin((z + 730.0) * 0.19)
        return base + curve
    }

    @inline(__always)
    public static func inlandDistance(x: Float, z: Float) -> Float {
        (x - shorelineX(atZ: z)) * 0.94
    }

    public static func terrainHeight(x: Float, z: Float) -> Float {
        let s = inlandDistance(x: x, z: z)
        let baseSlope = s * 0.050
        let seaTrough = -smoothstep(-0.5, 14.0, -s) * 0.46 - smoothstep(32.0, 175.0, -s) * 9.8
        let bermRise  = smoothstep(2.6, 15.5, max(s, 0.0)) * (1.70 + 0.42 * fbm(x * 0.08, z * 0.08, seed: 620))
        let cliffCore = smoothstep(9.8, 28.0, max(s, 0.0)) * smoothstep(-635.0, -520.0, z) * 12.5

        // 沙滩潮沟与低洼积水潭微地形（在大石头周围与滩面形成几厘米深的自然水洼 Tide Pools！）
        let poolDepression = -0.09 * smoothstep(0.52, 0.82, fbm(x * 0.28, z * 0.24, seed: 633)) * smoothstep(-0.5, 1.2, s) * (1.0 - smoothstep(3.2, 5.5, s))
        let microRipple = (fbm(x * 0.22, z * 0.14, seed: 61) - 0.5) * 0.028 * exp(-abs(s) * 0.12)
        return baseSlope + seaTrough + bermRise + cliffCore + poolDepression + microRipple
    }

    // MARK: - 连续高分辨率沙滩/潮汐水洼/鹅卵石底床网格

    public static func buildBeach() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator(reserveVertices: 52_000, reserveIndices: 156_000)
        let cols = 144, rows = 136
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

    // MARK: - 幂律多尺度母子礁石聚落与岸滩四级乱石/鹅卵石系统

    public enum RockShapeStyle {
        case craggyPeak     // 尖峭多折面海蚀岩（如图 1 左前大主礁）
        case cleavedSlab    // 斜劈层理板状大青岩（如图 4 中前带深裂隙的大青岩）
        case flatTable      // 平顶桌状暗礁（如图 1 中右著名的平顶方礁！）
        case roundedCobble  // 海浪磨圆的饱满海滩鹅卵石
    }

    public struct RockSpec {
        public let pos: SIMD3<Float>
        public let radii: SIMD3<Float>
        public let yaw: Float
        public let subdivisions: Int
        public let style: RockShapeStyle
        public let splashScale: Float // > 0 表示该礁石在迎浪面挂载 3D 动态飞溅水花发射器！
        public let seed: Int
    }

    public static let rocks: [RockSpec] = {
        var list: [RockSpec] = []
        func add(
            _ x: Float, _ y: Float, _ z: Float,
            _ rx: Float, _ ry: Float, _ rz: Float,
            _ yaw: Float, _ sub: Int,
            _ style: RockShapeStyle = .craggyPeak,
            splash: Float = 0.0,
            _ seed: Int
        ) {
            list.append(RockSpec(pos: SIMD3<Float>(x, y, z), radii: SIMD3<Float>(rx, ry, rz), yaw: yaw, subdivisions: sub, style: style, splashScale: splash, seed: seed))
        }

        // 辅助：围绕母礁自动生成 3~5 块有大有小的伴生子礁与半淹没碎暗礁头（形成真实地质母子礁群！）
        func addClusterWithSatellites(
            cx: Float, cy: Float, cz: Float,
            rx: Float, ry: Float, rz: Float,
            yaw: Float, style: RockShapeStyle,
            satCount: Int, splash: Float, baseSeed: Int
        ) {
            add(cx, cy, cz, rx, ry, rz, yaw, 4, style, splash: splash, baseSeed)
            for k in 0..<satCount {
                let fk = Float(k)
                let ang = fk * (2.0 * .pi / Float(max(satCount, 1))) + MarinHeadlandsBuilder.hash2(fk, 1.3, seed: baseSeed + k) * 0.9
                let dist = (rx + rz) * (0.48 + 0.45 * MarinHeadlandsBuilder.hash2(fk, 2.7, seed: baseSeed + 20 + k))
                let sx = cx + cos(ang) * dist
                let sz = cz + sin(ang) * dist
                // 幂律缩小：既有 35% 尺寸的伴生中石，也有 14% 刚露尖的小暗礁！
                let scale = 0.14 + 0.28 * pow(MarinHeadlandsBuilder.hash2(fk, 5.1, seed: baseSeed + 40 + k), 1.5)
                let srx = max(0.32, rx * scale * 1.15)
                let sry = max(0.22, ry * scale * 0.78)
                let srz = max(0.30, rz * scale)
                let sub = srx > 0.9 ? 3 : 2
                let satSplash: Float = (srx > 0.8 && sx < shorelineX(atZ: sz) - 1.5) ? (splash * 0.65) : 0.0
                add(sx, -0.35 - sry * 0.25, sz, srx, sry, srz, ang * 1.3, sub, k % 3 == 0 ? .flatTable : .craggyPeak, splash: satSplash, baseSeed + 100 + k)
            }
        }

        // 1. 海中核心母子礁石聚落（严格对应 4K 原片图 1~图 5 的大小对比与空间分布！）
        // (a) 中景第一巨无霸 King Stack 聚落
        addClusterWithSatellites(cx: -146.0, cy: -1.1, cz: -670.0, rx: 7.8, ry: 6.4, rz: 6.8, yaw: 0.42, style: .craggyPeak, satCount: 5, splash: 2.2, baseSeed: 101)
        // (b) 中景右侧伴生主礁聚落
        addClusterWithSatellites(cx: -130.5, cy: -0.9, cz: -689.0, rx: 4.7, ry: 3.8, rz: 4.2, yaw: -0.52, style: .cleavedSlab, satCount: 4, splash: 1.7, baseSeed: 120)
        // (c) 近景左侧大礁石 + 左下迎浪激浪暗礁簇（4K 图 2 / 图 5 中炸起漫天金色水花的核心礁石组！！）
        addClusterWithSatellites(cx: -122.0, cy: -0.55, cz: -741.8, rx: 2.75, ry: 2.25, rz: 2.50, yaw: 0.35, style: .craggyPeak, satCount: 4, splash: 1.95, baseSeed: 201)
        // 图 5 紧贴在左大礁石前下方、被大浪正面拍击激起 2 米高金色水幕的那块迎浪低矮横礁！
        add(-117.2, -0.42, -746.8,  1.65, 0.92, 1.15,  0.48, 4, .cleavedSlab, splash: 2.35, 231)
        add(-114.6, -0.55, -749.9,  1.85, 1.05, 1.45,  0.72, 4, .cleavedSlab, splash: 1.50, 232)
        // (d) 近景中右斜劈青灰绿主石聚落（4K 图 4 主角：大斜劈青岩 + 脚下小伴生石！）
        addClusterWithSatellites(cx: -110.8, cy: -0.45, cz: -743.5, rx: 2.15, ry: 1.95, rz: 1.90, yaw: -0.62, style: .cleavedSlab, satCount: 4, splash: 1.65, baseSeed: 250)
        // (e) 中近景著名的平顶方桌礁（4K 图 1 / 图 4 上方那块水平切顶的方台礁！）+ 周围碎暗礁
        add(-115.2, -0.45, -722.0,  2.35, 1.15, 2.05, -0.18, 4, .flatTable, splash: 1.45, 271)
        addClusterWithSatellites(cx: -108.2, cy: -0.50, cz: -702.0, rx: 2.95, ry: 2.20, rz: 2.60, yaw: 0.28, style: .craggyPeak, satCount: 5, splash: 1.75, baseSeed: 280)
        addClusterWithSatellites(cx: -101.2, cy: -0.40, cz: -714.0, rx: 2.10, ry: 1.65, rz: 1.95, yaw: -0.35, style: .cleavedSlab, satCount: 3, splash: 1.40, baseSeed: 295)

        // 2. 海面星罗棋布的 38 块中小海礁与半淹没暗礁尖（打破单一尺寸，营造真实浅海暗礁群！）
        for i in 0..<38 {
            let fi = Float(i)
            let r1 = MarinHeadlandsBuilder.hash2(fi, 3.3, seed: 310 + i)
            let r2 = MarinHeadlandsBuilder.hash2(fi, 8.7, seed: 350 + i)
            let r3 = MarinHeadlandsBuilder.hash2(fi, 14.1, seed: 390 + i)
            let z = -746.0 + pow(r1, 0.85) * 155.0
            let sx = shorelineX(atZ: z)
            let seaOffset = -3.0 - pow(r2, 1.25) * 44.0
            let x = sx + seaOffset
            // 尺寸跨越 0.30m 小露头暗礁 到 3.4m 中大礁石！
            let scale = 0.28 + pow(r3, 2.1) * 3.10
            let isTable = (i % 5 == 0)
            let ry = scale * (isTable ? 0.48 : 0.68)
            let yBase: Float = -0.32 - ry * 0.35
            let sp: Float = (scale > 0.95 && z < -630.0) ? min(1.6, scale * 0.65) : 0.0
            add(x, yBase, z, scale * 1.12, ry, scale * 0.95, fi * 1.7, scale > 1.2 ? 3 : 2, isTable ? .flatTable : .craggyPeak, splash: sp, 400 + i)
        }

        // 3. 右侧远中景南锚碇挡墙脚下的嶙峋海蚀岩崖（z ∈ [-622, -495]）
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
            add(x, baseH + ry * 0.22 - 1.2, z, rx, ry, rz, fi * 0.72, 3, .craggyPeak, splash: 0.0, 500 + i)
        }

        // 4. 岸滩与右下角前景：14 块棱角海岸大主石 + 围绕它们簇拥的 340 颗大中小圆润五彩鹅卵石（对照 4K 图 6 右下角真实分选层次！）
        var shoreAnchors: [SIMD2<Float>] = []
        for i in 0..<14 {
            let fi = Float(i)
            let z = -753.0 + fi * 9.5 + sin(fi * 2.7) * 2.5
            let sx = shorelineX(atZ: z)
            let offset = -0.6 + MarinHeadlandsBuilder.hash2(fi, 4.4, seed: 610 + i) * 6.8
            let x = sx + offset
            shoreAnchors.append(SIMD2<Float>(x, z))
            let gy = terrainHeight(x: x, z: z)
            let sz: Float = 0.85 + pow(MarinHeadlandsBuilder.hash2(fi, 9.2, seed: 630 + i), 1.3) * 1.35
            let sp: Float = (offset < 1.2 && z < -680.0) ? 1.15 : 0.0
            add(x, gy + sz * 0.22 - 0.15, z, sz * 1.15, sz * 0.76, sz * 0.98, fi * 1.1, 3, i % 2 == 0 ? .cleavedSlab : .craggyPeak, splash: sp, 650 + i)
        }

        for i in 0..<340 {
            let fi = Float(i)
            let rZ = MarinHeadlandsBuilder.hash2(fi, 2.9, seed: 900 + i)
            let rX = MarinHeadlandsBuilder.hash2(fi, 7.3, seed: 1200 + i)
            let rS = MarinHeadlandsBuilder.hash2(fi, 13.7, seed: 1500 + i)

            var x: Float
            var z: Float
            if i < 150, !shoreAnchors.isEmpty {
                // 簇拥在岸边大岩块根部周围的伴生鹅卵石簇（中间自然留出干净的金色湿沙舌！）
                let anchor = shoreAnchors[i % shoreAnchors.count]
                let ang = rX * 2.0 * .pi
                let rad = 0.75 + pow(rZ, 0.9) * 3.2
                x = anchor.x + cos(ang) * rad
                z = anchor.y + sin(ang) * rad
            } else {
                // 从浅水浪花缘 (-0.9m) 到岸后滩脊 (+8.2m) 斑块状错落铺开多尺度五彩鹅卵石，消灭岸边光秃空带！
                z = (i < 275) ? (-756.5 + rZ * 58.0) : (-698.5 + rZ * 110.0)
                let sx = shorelineX(atZ: z)
                let clusterBias = sin(z * 0.35) * 0.6
                x = sx - 0.85 + pow(rX, 0.92) * 8.8 + clusterBias
            }

            let groundY = terrainHeight(x: x, z: z)
            // 强烈幂律尺度分布：大量 10cm~24cm 精致小卵石 + 适量 28cm~58cm 中型圆卵石！
            // 小卵石（<26cm）屏幕占比仅数像素，采用 1 级细分消除亚像素微三角光栅浪费，中型卵石保留 2 级圆润轮廓
            let sizeScale: Float = 0.09 + pow(rS, 2.2) * 0.52
            let rx = sizeScale * (1.12 + 0.25 * sin(fi * 2.1))
            let ry = sizeScale * 0.54 * (0.88 + 0.24 * cos(fi * 1.7))
            let rz = sizeScale * (0.94 + 0.24 * sin(fi * 2.9))
            let cobSub = sizeScale > 0.26 ? 2 : 1
            add(x, groundY + ry * 0.36 - 0.04, z, rx, ry, rz, fi * 1.53, cobSub, .roundedCobble, splash: 0.0, 2000 + i)
        }

        // 5. 湿沙滩潮间带（sx - 0.8m .. sx + 2.8m）散落半埋在湿沙里的 160 颗扁平海滩碎砾石与中小湿卵石
        for i in 0..<160 {
            let fi = Float(i)
            let rZ = MarinHeadlandsBuilder.hash2(fi, 5.1, seed: 3100 + i)
            let rX = MarinHeadlandsBuilder.hash2(fi, 9.7, seed: 3300 + i)
            let rS = MarinHeadlandsBuilder.hash2(fi, 15.3, seed: 3500 + i)
            let z: Float = -756.0 + pow(rZ, 0.82) * 92.0
            let sx = shorelineX(atZ: z)
            let cuspCluster = sin(z * 0.42 + rX * 1.5)
            if cuspCluster > -0.35 {
                let x = sx - 0.65 + rX * 3.35
                let groundY = terrainHeight(x: x, z: z)
                let sz: Float = 0.07 + pow(rS, 2.4) * 0.38
                add(x, groundY + sz * 0.16 - 0.02, z, sz * 1.18, sz * 0.42, sz * 0.95, fi * 2.1, sz > 0.25 ? 2 : 1, .roundedCobble, splash: 0.0, 3800 + i)
            }
        }

        return list
    }()

    public static func buildRocks() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator(reserveVertices: 190_000, reserveIndices: 420_000)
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
        switch spec.style {
        case .roundedCobble:
            break
        case .flatTable:
            // 平顶桌礁：顶部近水平削平，四周陡立劈面
            planes.append((simd_normalize(SIMD3<Float>(0.06, 1.0, -0.04)), 0.56))
            for pIdx in 0..<4 {
                let ang = Float(pIdx) * 1.57 + MarinHeadlandsBuilder.hash2(Float(pIdx), 2.1, seed: spec.seed) * 0.5
                planes.append((simd_normalize(SIMD3<Float>(cos(ang), 0.18, sin(ang))), 0.78))
            }
        case .cleavedSlab, .craggyPeak:
            let count = (spec.style == .cleavedSlab) ? 6 : 5
            for pIdx in 0..<count {
                let hx = MarinHeadlandsBuilder.hash2(Float(pIdx), 1.1, seed: spec.seed + 17) * 2.0 - 1.0
                let hy = MarinHeadlandsBuilder.hash2(Float(pIdx), 2.3, seed: spec.seed + 31) * 1.4 - 0.20
                let hz = MarinHeadlandsBuilder.hash2(Float(pIdx), 3.7, seed: spec.seed + 47) * 2.0 - 1.0
                let pn = simd_normalize(SIMD3<Float>(hx, hy, hz))
                let pd: Float = 0.66 + 0.24 * MarinHeadlandsBuilder.hash2(Float(pIdx), 5.9, seed: spec.seed + 61)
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
                if dp > 0.15 {
                    r = min(r, pl.d / dp)
                }
            }
            let n1 = MarinHeadlandsBuilder.fbm(dir.x * 2.1 + 3.1, dir.y * 2.1 + dir.z * 2.1, seed: 400 + spec.seed)
            let n2 = MarinHeadlandsBuilder.fbm(dir.x * 5.6, dir.z * 5.6 + dir.y * 4.2, seed: 800 + spec.seed)

            let lx: Float
            let ly: Float
            let lz: Float
            if spec.style == .roundedCobble {
                // 鹅卵石：下半部饱满平贴进湿沙砾床，不再底面悬空成小球
                r *= (0.90 + 0.18 * n1 + 0.04 * (n2 - 0.5))
                let flatBottomY = dir.y < 0 ? (dir.y * 0.62) : dir.y
                let baseSpread: Float = dir.y < 0 ? (1.0 + (-dir.y) * 0.22) : 1.0
                lx = dir.x * r * spec.radii.x * baseSpread
                ly = flatBottomY * r * spec.radii.y
                lz = dir.z * r * spec.radii.z * baseSpread
            } else {
                // 海岸巨礁与断层岩：
                // 1) 地质倾斜沉积/变质节理台阶（Stepped Bedding Terraces），赋予沉重硬朗的大体块折面；
                // 2) 关键实重感改造：消除球体下半截向中心收尖导致的“空心气球浮水感”！
                //    下半截水平半径强制保持并向外扩张为宽厚沉海基座裙脚（Basal Gravity Plinth），深深扎入海底基岩！
                let beddingCoord = dir.y * 3.4 + dir.x * 1.15 - dir.z * 0.65 + n1 * 0.85
                let terrace = (floor(beddingCoord) + smoothstep(0.55, 0.92, beddingCoord - floor(beddingCoord)) - beddingCoord) * 0.085
                r *= (0.84 + 0.22 * n1 + terrace + 0.11 * (n2 - 0.5))

                let horizLen = sqrt(max(dir.x * dir.x + dir.z * dir.z, 1e-5))
                let ux = dir.x / horizLen
                let uz = dir.z / horizLen

                if dir.y < 0.12 {
                    // 从腰线往下陡峭扎入海床深处（避免贴水面处摊出水平缓坡台子产生掠射反光，同时消除底部收尖浮水感！）
                    let rootT = clamp01((0.12 - dir.y) / 1.12)
                    let blendW = smoothstep(0.0, 0.70, rootT)
                    let skirtHoriz = horizLen + ((1.03 + 0.14 * rootT) - horizLen) * blendW
                    lx = ux * skirtHoriz * r * spec.radii.x
                    lz = uz * skirtHoriz * r * spec.radii.z
                    ly = (dir.y - rootT * 0.75) * r * spec.radii.y
                } else {
                    lx = dir.x * r * spec.radii.x
                    ly = dir.y * r * spec.radii.y
                    lz = dir.z * r * spec.radii.z
                }
            }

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

        let flatWeight: Float
        switch spec.style {
        case .roundedCobble: flatWeight = 0.10
        case .cleavedSlab:   flatWeight = 0.72
        case .flatTable:     flatWeight = 0.68
        case .craggyPeak:    flatWeight = spec.subdivisions >= 3 ? 0.62 : 0.48
        }

        let uvSeedOffset = SIMD2<Float>(
            MarinHeadlandsBuilder.hash2(Float(spec.seed), 1.7, seed: 91),
            MarinHeadlandsBuilder.hash2(Float(spec.seed), 8.3, seed: 97)
        )
        // 每块石头独立的岩性色相变体 [0.02 .. 0.96]（驱动青绿蛇纹石/深炭玄武岩/暖赭砂岩/白石英脉个体差异！）
        let rockVariant = 0.02 + 0.94 * MarinHeadlandsBuilder.hash2(Float(spec.seed), 4.9, seed: 131)

        for f in faces {
            let p0 = displaced[f.0], p1 = displaced[f.1], p2 = displaced[f.2]
            let faceN = simd_normalize(simd_cross(p1 - p0, p2 - p0))
            guard !faceN.x.isNaN else { continue }
            let base = UInt32(m.vertices.count)
            for idx in [f.0, f.1, f.2] {
                let wp = displaced[idx]
                let sN = simd_normalize(smoothNorm[idx] + SIMD3<Float>(0, 1e-4, 0))
                let n = simd_normalize(faceN * flatWeight + sN * (1.0 - flatWeight))
                let uv = SIMD2<Float>((wp.x * 0.75 + wp.z * 0.55) * 0.08, (wp.y * 0.85 + wp.z * 0.25) * 0.08) + uvSeedOffset
                // 压实岩体下部与朝下折面的重力环境光遮蔽（Basal Grounding AO），赋予百吨巨岩稳沉压地的实重感！
                let relH = clamp01((wp.y - spec.pos.y) / max(spec.radii.y * 1.35, 0.15) * 0.5 + 0.45)
                let ao = (0.34 + 0.66 * clamp01(n.y * 0.52 + 0.48)) * (0.52 + 0.48 * relH)
                m.vertices.append(GGVertex(position: wp, normal: n, uv: uv, material: .coastalRock, variant: rockVariant, ao: ao))
            }
            m.indices.append(contentsOf: [base, base + 1, base + 2])
        }
    }

    // MARK: - 迎浪礁石 3D 飞溅水花与逆光水珠发射器网格（Splash Plumes & Backlit Droplets）

    /// 为所有 `splashScale > 0` 的海中迎浪礁石生成多层扇形抛射水幕与水珠簇网格。
    /// 在顶点着色器中与涌浪相位严格同步：每当一道大浪波峰拍上礁石迎浪面（西偏南侧），水幕与百颗逆光水珠腾空炸开再抛物线回落！
    public static func buildSplashPlumes() -> (vertices: [GGSplashVertex], indices: [UInt32]) {
        var verts: [GGSplashVertex] = []
        var idx: [UInt32] = []

        // 主涌浪来向为 (-0.90, -0.43) -> 礁石迎浪撞击面位于礁石中心的西偏南边缘！
        let incomingWaveNormal = simd_normalize(SIMD2<Float>(-0.90, -0.43))

        for (rIdx, spec) in rocks.enumerated() where spec.splashScale >= 1.65 {
            // 仅在近中景主迎浪大礁挂载 3 片错开角度的轻盈抛射飞沫水珠扇（杜绝 9 层重叠糊成实心白膏药块！）
            let plumeCount = 3
            for p in 0..<plumeCount {
                let fp = Float(p)
                let arcFrac = (fp / Float(plumeCount - 1)) * 2.0 - 1.0 // -1 .. +1 环绕迎浪面弧段
                let azAngle = atan2(incomingWaveNormal.y, incomingWaveNormal.x) + arcFrac * 0.72
                let edgeDir = SIMD2<Float>(cos(azAngle), sin(azAngle))

                let anchorXZ = SIMD2<Float>(spec.pos.x, spec.pos.z) + edgeDir * SIMD2<Float>(spec.radii.x * 0.82, spec.radii.z * 0.82)
                let anchor = SIMD3<Float>(anchorXZ.x, 0.0, anchorXZ.y)

                let seed = MarinHeadlandsBuilder.hash2(Float(rIdx * 13 + p), 6.1, seed: 900 + rIdx)
                let localScale = spec.splashScale * (1.0 - abs(arcFrac) * 0.28) * (0.82 + 0.36 * seed)

                // 每片水花羽流在竖向细分 4 节以呈现真实的重力抛物线弯曲弧度！
                let vSteps = 4
                let base = UInt32(verts.count)
                for iv in 0...vSteps {
                    let v = Float(iv) / Float(vSteps)
                    verts.append(GGSplashVertex(anchor: anchor, scale: localScale, u: -1.0, v: v, azimuth: azAngle, seed: seed))
                    verts.append(GGSplashVertex(anchor: anchor, scale: localScale, u:  1.0, v: v, azimuth: azAngle, seed: seed))
                }
                for iv in 0..<vSteps {
                    let r0 = base + UInt32(iv * 2)
                    let r1 = r0 + 1
                    let r2 = r0 + 3
                    let r3 = r0 + 2
                    idx.append(contentsOf: [r0, r1, r2, r0, r2, r3])
                }
            }
        }
        return (verts, idx)
    }

    // MARK: - 高密度自适应 3D 海洋网格

    public static func buildOceanGrid() -> (vertices: [GGOceanVertex], indices: [UInt32]) {
        var zRows: [Float] = []
        var z: Float = -785.0
        while z < 4800.0 {
            zRows.append(z)
            let d = max(0.0, z - (-745.0))
            let step: Float = (z < -610.0) ? (0.68 + d * 0.015) : max(2.8, d * 0.062)
            z += step
        }

        var xCols: [Float] = []
        var x: Float = -112.0
        while x > -3400.0 {
            xCols.append(x)
            let d = abs(x - (-112.0))
            let step: Float = (d < 85.0) ? (0.78 + d * 0.022) : max(3.8, d * 0.082)
            x -= step
        }
        xCols.reverse()
        x = -112.0 + 0.78
        while x < 950.0 {
            xCols.append(x)
            let d = abs(x - (-112.0))
            let step: Float = (d < 95.0) ? (0.78 + d * 0.022) : max(3.8, d * 0.082)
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
