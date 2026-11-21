import Foundation
import simd

/// 场景材质 ID（与 Metal 片元着色器 `GGMaterial` 一一对应）
public enum GGMaterial: UInt32 {
    case steelOrange    = 1   // 金门国际橘风化钢结构（塔柱、桁架、拱肋）
    case concretePylon  = 2   // Art Deco 灰白暖光风化混凝土（Pylon S1/S2、防撞基座、南侧大挡墙）
    case roadwayDeck    = 3   // 桥面深灰路面与护栏阴影
    case cableSteel     = 4   // 主缆与吊索（圆管高光包裹）
    case brickFort      = 5   // Fort Point 历史红砖堡垒墙体
    case distantHills   = 6   // Marin Headlands 与湾区远景山体
    case wetBeachSand   = 7   // Marshall's Beach 退潮湿润镜面沙滩与海底沙床
    case coastalRock    = 8   // Franciscan 海岸海蚀礁石与岸边卵石（采样岩石 PBR 反照率 + 法线 + AO）
    case beaconRed      = 9   // 塔顶红色航空障碍灯
    case bridgeLampWarm = 10  // 桥面暖白钠灯与主缆夜灯
    case cobbleBed      = 11  // Marshall's Beach 密集多色海滩鹅卵石床（采样 gg_cobble_albedo + gg_cobble_normal）
}

/// 48 字节对齐的 3D 场景顶点（与 MSL `GGVertexIn` 内存布局完全一致）
public struct GGVertex {
    public var position: SIMD3<Float>   // 16B (SIMD3 stride=16)
    public var normal: SIMD3<Float>     // 16B
    public var uv: SIMD2<Float>         // 8B
    public var materialID: Float        // 4B
    public var ao: Float                // 4B -> total 48B

    public init(
        position: SIMD3<Float>,
        normal: SIMD3<Float>,
        uv: SIMD2<Float>,
        material: GGMaterial,
        variant: Float = 0.0,
        ao: Float = 1.0
    ) {
        self.position = position
        self.normal = normal
        self.uv = uv
        self.materialID = Float(material.rawValue) + min(max(variant, 0.0), 0.98)
        self.ao = ao
    }
}

/// 3D 礁石迎浪飞溅水花（Splash Plume & Backlit Droplets）顶点（32 字节对齐）
public struct GGSplashVertex {
    public var anchorAndScale: SIMD4<Float> // xyz = 礁石迎浪面基点世界坐标, w = 水花高度尺度
    public var uvAndParams: SIMD4<Float>    // xy = 扇面局部坐标(u ∈ [-1,1], v ∈ [0,1]), z = 喷射偏角, w = 随机种子

    public init(anchor: SIMD3<Float>, scale: Float, u: Float, v: Float, azimuth: Float, seed: Float) {
        self.anchorAndScale = SIMD4<Float>(anchor.x, anchor.y, anchor.z, scale)
        self.uvAndParams = SIMD4<Float>(u, v, azimuth, seed)
    }
}

/// 3D 海洋网格顶点（16 字节对齐：XZ 世界平面坐标 + 岸滩距离/网格密度权重）
public struct GGOceanVertex {
    public var worldXZ: SIMD2<Float>
    public var detailWeight: Float
    public var pad: Float = 0

    public init(x: Float, z: Float, detailWeight: Float) {
        self.worldXZ = SIMD2<Float>(x, z)
        self.detailWeight = detailWeight
    }
}

/// 三角网格累加器：提供盒体、任意两点间三维梁柱、管状线段等基础图元构建能力
public struct MeshAccumulator {
    public var vertices: [GGVertex] = []
    public var indices: [UInt32] = []

    public init(reserveVertices: Int = 65_536, reserveIndices: Int = 196_608) {
        vertices.reserveCapacity(reserveVertices)
        indices.reserveCapacity(reserveIndices)
    }

    @inline(__always)
    public mutating func addQuad(
        _ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>,
        normal: SIMD3<Float>? = nil,
        uvScale: Float = 0.08,
        material: GGMaterial,
        ao0: Float = 1, ao1: Float = 1, ao2: Float = 1, ao3: Float = 1
    ) {
        let n = normal ?? simd_normalize(simd_cross(p1 - p0, p3 - p0))
        guard !n.x.isNaN else { return }
        let uLen = simd_length(p1 - p0) * uvScale
        let vLen = simd_length(p3 - p0) * uvScale
        let base = UInt32(vertices.count)
        vertices.append(GGVertex(position: p0, normal: n, uv: SIMD2<Float>(0, 0), material: material, ao: ao0))
        vertices.append(GGVertex(position: p1, normal: n, uv: SIMD2<Float>(uLen, 0), material: material, ao: ao1))
        vertices.append(GGVertex(position: p2, normal: n, uv: SIMD2<Float>(uLen, vLen), material: material, ao: ao2))
        vertices.append(GGVertex(position: p3, normal: n, uv: SIMD2<Float>(0, vLen), material: material, ao: ao3))
        indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
    }

    /// 添加轴对齐或底顶可不等宽的棱台盒（用于收分桥塔、混凝土墩、横梁等）
    public mutating func addTaperedBox(
        centerBottom: SIMD3<Float>,
        bottomHalfExtent b: SIMD2<Float>,
        topY: Float,
        topHalfExtent t: SIMD2<Float>,
        material: GGMaterial,
        uvScale: Float = 0.06,
        bottomAO: Float = 0.72,
        topAO: Float = 1.0,
        includeTopCap: Bool = true
    ) {
        let y0 = centerBottom.y
        let cx = centerBottom.x
        let cz = centerBottom.z

        let b00 = SIMD3<Float>(cx - b.x, y0, cz - b.y) // SW
        let b10 = SIMD3<Float>(cx + b.x, y0, cz - b.y) // SE
        let b11 = SIMD3<Float>(cx + b.x, y0, cz + b.y) // NE
        let b01 = SIMD3<Float>(cx - b.x, y0, cz + b.y) // NW

        let t00 = SIMD3<Float>(cx - t.x, topY, cz - t.y)
        let t10 = SIMD3<Float>(cx + t.x, topY, cz - t.y)
        let t11 = SIMD3<Float>(cx + t.x, topY, cz + t.y)
        let t01 = SIMD3<Float>(cx - t.x, topY, cz + t.y)

        // 严格保证四个侧面外法线全部朝外（p1-p0 × p3-p0 指向盒体外侧）！
        // 西侧面 (-X，法线 (-1,0,0) 正对太平洋落日！)
        addQuad(b00, b01, t01, t00, normal: SIMD3<Float>(-1, 0, 0), uvScale: uvScale, material: material, ao0: bottomAO, ao1: bottomAO, ao2: topAO, ao3: topAO)
        // 南侧面 (-Z，法线 (0,0,-1) 正对海滩相机！)
        addQuad(b10, b00, t00, t10, normal: SIMD3<Float>(0, 0, -1), uvScale: uvScale, material: material, ao0: bottomAO, ao1: bottomAO, ao2: topAO, ao3: topAO)
        // 东侧面 (+X，法线 (+1,0,0) 背光面)
        addQuad(b11, b10, t10, t11, normal: SIMD3<Float>(1, 0, 0), uvScale: uvScale, material: material, ao0: bottomAO, ao1: bottomAO, ao2: topAO, ao3: topAO)
        // 北侧面 (+Z，法线 (0,0,+1))
        addQuad(b01, b11, t11, t01, normal: SIMD3<Float>(0, 0, 1), uvScale: uvScale, material: material, ao0: bottomAO, ao1: bottomAO, ao2: topAO, ao3: topAO)

        if includeTopCap {
            addQuad(t00, t10, t11, t01, normal: SIMD3<Float>(0, 1, 0), uvScale: uvScale, material: material, ao0: topAO, ao1: topAO, ao2: topAO, ao3: topAO)
        }
    }

    /// 添加连接任意三维两点 `a` → `b` 的矩形截面钢梁（桁架弦杆、斜腹杆、交叉撑核心构建器）
    public mutating func addBeam(
        from a: SIMD3<Float>,
        to b: SIMD3<Float>,
        width: Float,
        depth: Float,
        material: GGMaterial,
        ao: Float = 0.92
    ) {
        let dir = b - a
        let len = simd_length(dir)
        guard len > 1e-3 else { return }
        let f = dir / len
        let refUp = abs(f.y) > 0.92 ? SIMD3<Float>(0, 0, 1) : SIMD3<Float>(0, 1, 0)
        let r = simd_normalize(simd_cross(refUp, f)) * (width * 0.5)
        let u = simd_normalize(simd_cross(f, r)) * (depth * 0.5)

        let a0 = a - r - u, a1 = a + r - u, a2 = a + r + u, a3 = a - r + u
        let b0 = b - r - u, b1 = b + r - u, b2 = b + r + u, b3 = b - r + u

        addQuad(a0, b0, b3, a3, material: material, ao0: ao, ao1: ao, ao2: ao, ao3: ao)
        addQuad(a1, a0, b0, b1, material: material, ao0: ao, ao1: ao, ao2: ao, ao3: ao)
        addQuad(a2, a1, b1, b2, material: material, ao0: ao, ao1: ao, ao2: ao, ao3: ao)
        addQuad(a3, b3, b2, a2, material: material, ao0: ao, ao1: ao, ao2: ao, ao3: ao)
    }

    /// 添加连接 `a` → `b` 的平滑法线六棱圆管（用于悬链主缆、吊索与路灯杆）
    public mutating func addTube(
        from a: SIMD3<Float>,
        to b: SIMD3<Float>,
        radius: Float,
        sides: Int = 6,
        material: GGMaterial,
        ao: Float = 1.0
    ) {
        let dir = b - a
        let len = simd_length(dir)
        guard len > 1e-3 else { return }
        let f = dir / len
        let refUp = abs(f.y) > 0.92 ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 1, 0)
        let e1 = simd_normalize(simd_cross(refUp, f))
        let e2 = simd_normalize(simd_cross(f, e1))

        let base = UInt32(vertices.count)
        for ring in 0...1 {
            let center = (ring == 0) ? a : b
            let vCoord = Float(ring) * len * 0.25
            for s in 0...sides {
                let ang = Float(s) / Float(sides) * 2.0 * .pi
                let n = cos(ang) * e1 + sin(ang) * e2
                let p = center + n * radius
                vertices.append(GGVertex(
                    position: p,
                    normal: n,
                    uv: SIMD2<Float>(Float(s) / Float(sides), vCoord),
                    material: material,
                    ao: ao
                ))
            }
        }
        let stride = UInt32(sides + 1)
        for s in 0..<UInt32(sides) {
            let i0 = base + s
            let i1 = base + s + 1
            let i2 = base + stride + s + 1
            let i3 = base + stride + s
            indices.append(contentsOf: [i0, i1, i2, i0, i2, i3])
        }
    }
}
