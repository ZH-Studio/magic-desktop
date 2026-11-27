import Foundation
import simd

/// 索诺玛天际三维材质枚举（与 MSL 片元着色器分支一一对应）
public enum SonomaMaterial: UInt32, Sendable {
    case vineyardSoil     = 1  // 葡萄园垄间修剪草带与温润褐土
    case pastureGrass     = 2  // 右前景与第 3 远中丘鲜绿牧草甸
    case redVolcanicLoam  = 3  // 左前景索诺玛暖赭红火山土坡与农庄小径
    case forestFloor      = 4  // 针叶林下深褐松针腐殖质暗底
    case distantRanges    = 5  // 远景四重蓝色海岸山脉（Coast Ranges）
    case vineFoliage      = 6  // 真三维隆起葡萄藤垄叶片棱带（含深腔 AO 与边缘 SSS）
    case woodPostFence    = 7  // 葡萄架端头牵引木桩与鞍部蜿蜒木栅栏
    case homesteadWall    = 8  // 酒庄石木小屋墙体与深色木瓦坡顶
    case homesteadWindow  = 9  // 酒庄小屋与远谷农庄暖黄夜窗
    case redwoodFoliage   = 10 // 海岸红杉 / 道格拉斯冷杉分叉针叶伞簇
    case oakFoliage       = 11 // 加州谷橡树 / 秋色阔叶树蓬松团簇树冠
    case treeTrunk        = 12 // 红杉与谷橡树深褐纵向裂纹树干
    case mossyFieldRock   = 13 // 近景索诺玛风化青苔地衣露头山石（沉土重力基座 + 多折面节理）
    case wildGrassBlade   = 14 // 近景真三维立体多物种野草穗与矮草花簇（野燕麦/鲜翠三叶草/鼠尾草/金罂粟）
}

/// 48 字节对齐通用不透明 3D 顶点（与 MSL `SHVertexIn` 严格同构）
public struct SonomaVertex: Sendable {
    public var position: SIMD3<Float>   // 16B
    public var normal: SIMD3<Float>     // 16B
    public var uv: SIMD2<Float>         // 8B
    public var materialID: Float        // 4B (整数部分=SonomaMaterial，小数部分=色调/局部权重 variant)
    public var ao: Float                // 4B -> 合计 48B

    public init(
        position: SIMD3<Float>,
        normal: SIMD3<Float>,
        uv: SIMD2<Float>,
        material: SonomaMaterial,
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

/// 48 字节对齐硬件实例化树木描述（与 MSL `SHTreeInstance` 严格同构）
public struct SonomaTreeInstance: Sendable {
    /// xyz = 树根世界坐标, w = 整体高度缩放（米）
    public var posAndScale: SIMD4<Float>
    /// x = 绕 Y 偏航角(rad), y = 水平胖瘦比, z = 秋叶/翠绿个体色相种子(0..1), w = 树冠受光微调
    public var rotAndTint: SIMD4<Float>
    /// x = 微风相位偏移, y = 风摆柔韧度, z = 坡地根部环境遮蔽, w = 保留
    public var windAndOcc: SIMD4<Float>

    public init(
        position: SIMD3<Float>,
        heightScale: Float,
        yaw: Float,
        widthRatio: Float,
        autumnTint: Float,
        lumaBias: Float = 1.0,
        windPhase: Float,
        windFlex: Float,
        groundOcclusion: Float = 1.0
    ) {
        self.posAndScale = SIMD4<Float>(position.x, position.y, position.z, heightScale)
        self.rotAndTint = SIMD4<Float>(yaw, widthRatio, autumnTint, lumaBias)
        self.windAndOcc = SIMD4<Float>(windPhase, windFlex, groundOcclusion, 0.0)
    }
}

/// 32 字节对齐半体积峡谷流雾壳顶点
public struct SonomaFogVertex: Sendable {
    public var position: SIMD3<Float>   // 16B
    public var uv: SIMD2<Float>         // 8B
    public var layerWeight: Float       // 4B (0 = 底层浓雾腹，1 = 顶层轻薄翻脊雾丝)
    public var edgeFade: Float          // 4B (边界平滑消隐权重)

    public init(position: SIMD3<Float>, uv: SIMD2<Float>, layerWeight: Float, edgeFade: Float) {
        self.position = position
        self.uv = uv
        self.layerWeight = layerWeight
        self.edgeFade = edgeFade
    }
}

/// 48 字节对齐昼行盘旋红尾鵟顶点
public struct SonomaHawkVertex: Sendable {
    public var localPos: SIMD3<Float>    // 16B 猛禽局部坐标（米）
    public var localNormal: SIMD3<Float> // 16B
    /// x = 轨道中心 X, y = 轨道基准海拔 Y, z = 轨道中心 Z, w = 盘旋半径
    public var orbitCenterAndRadius: SIMD4<Float> // 16B -> 48B? 再加翼拍参数放 normal.w? 不，用 64B 更清晰！
    /// x = 角速度(rad/s), y = 初始相位, z = 翼展符号与外侧距离(|z|=0..1 用于拍翼形变), w = 羽毛明暗色调
    public var flightParams: SIMD4<Float> // 合计 64B

    public init(
        localPos: SIMD3<Float>,
        localNormal: SIMD3<Float>,
        orbitCenterAndRadius: SIMD4<Float>,
        flightParams: SIMD4<Float>
    ) {
        self.localPos = localPos
        self.localNormal = localNormal
        self.orbitCenterAndRadius = orbitCenterAndRadius
        self.flightParams = flightParams
    }
}

/// 32 字节对齐 J2000 恒星四边形广告牌顶点
public struct SonomaStarVertex: Sendable {
    /// xyz = J2000 赤道单位方向向量, w = 视星等亮度权重
    public var eqDirAndLum: SIMD4<Float>
    /// xy = 广告牌局部角点(-1..+1), z = 恒星色温(0=红巨星, 0.5=黄白, 1=蓝白), w = 闪烁相位
    public var quadAndColor: SIMD4<Float>

    public init(eqDirAndLum: SIMD4<Float>, quadAndColor: SIMD4<Float>) {
        self.eqDirAndLum = eqDirAndLum
        self.quadAndColor = quadAndColor
    }
}

/// 48 字节对齐牧群动物 3D 顶点（与 MSL `SHLivestockIn` 严格同构；+Z 为前方，+Y 为上，y=0 为四蹄底面）
public struct SonomaLivestockVertex: Sendable {
    public var position: SIMD3<Float>   // 16B
    public var normal: SIMD3<Float>     // 16B
    /// x,y = 体表花斑坐标; z = 关节部位(0躯干, 1左前右后腿, 2右前左后腿, 3颈头耳角, 4尾); w = 毛色分区(0牛主色, 0.15牛白斑, 0.30角蹄鼻, 0.50羊绒体, 0.75羊深头蹄)
    public var uvAndPart: SIMD4<Float>  // 16B -> 合计 48B

    public init(position: SIMD3<Float>, normal: SIMD3<Float>, uv: SIMD2<Float>, part: Float, coatMask: Float) {
        self.position = position
        self.normal = normal
        self.uvAndPart = SIMD4<Float>(uv.x, uv.y, part, coatMask)
    }
}

/// 48 字节对齐硬件实例化牧群动物描述（与 MSL `SHLivestockInstance` 严格同构）
public struct SonomaLivestockInstance: Sendable {
    /// xyz = 实时贴地世界坐标, w = 个体体型缩放
    public var posAndScale: SIMD4<Float>
    /// x = cos(yaw), y = 坡度俯仰倾角(rad), z = sin(yaw), w = 行走步态相位(rad)
    public var dirAndGait: SIMD4<Float>
    /// x = 低头吃草权重(0..1), y = 迈步幅度(0..1), z = 毛色品种变体(0..1), w = 物种与透明度编码((species>=0.5 ? 1 : 0) + (1 - opacity)*0.9)
    public var animAndCoat: SIMD4<Float>

    public init(
        position: SIMD3<Float>,
        scale: Float,
        yaw: Float,
        slopePitch: Float,
        gaitPhase: Float,
        grazeAmount: Float,
        moveSpeedNorm: Float,
        coatVariant: Float,
        speciesFlag: Float,
        opacity: Float = 1.0
    ) {
        let baseSpecies: Float = speciesFlag >= 0.5 ? 1.0 : 0.0
        let clampedOpacity = min(1.0, max(0.0, opacity))
        let packedSpeciesAndFade = baseSpecies + (1.0 - clampedOpacity) * 0.90
        self.posAndScale = SIMD4<Float>(position.x, position.y, position.z, scale)
        self.dirAndGait = SIMD4<Float>(cos(yaw), slopePitch, sin(yaw), gaitPhase)
        self.animAndCoat = SIMD4<Float>(grazeAmount, moveSpeedNorm, coatVariant, packedSpeciesAndFade)
    }
}

/// 三角网格构建累加器
public struct SonomaMeshAccumulator: Sendable {
    public var vertices: [SonomaVertex] = []
    public var indices: [UInt32] = []

    public init(reserveVertices: Int = 32_768, reserveIndices: Int = 98_304) {
        vertices.reserveCapacity(reserveVertices)
        indices.reserveCapacity(reserveIndices)
    }

    @inline(__always)
    public mutating func addQuad(
        _ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>,
        normal: SIMD3<Float>? = nil,
        uvScale: Float = 0.12,
        material: SonomaMaterial,
        variant: Float = 0.0,
        ao0: Float = 1, ao1: Float = 1, ao2: Float = 1, ao3: Float = 1
    ) {
        let rawCross = simd_cross(p1 - p0, p3 - p0)
        let lenSq = simd_length_squared(rawCross)
        let n = normal ?? (lenSq > 1e-10 ? rawCross * (1.0 / sqrt(lenSq)) : SIMD3<Float>(0, 1, 0))
        let uLen = simd_length(p1 - p0) * uvScale
        let vLen = simd_length(p3 - p0) * uvScale
        let base = UInt32(vertices.count)
        vertices.append(SonomaVertex(position: p0, normal: n, uv: SIMD2<Float>(0, 0), material: material, variant: variant, ao: ao0))
        vertices.append(SonomaVertex(position: p1, normal: n, uv: SIMD2<Float>(uLen, 0), material: material, variant: variant, ao: ao1))
        vertices.append(SonomaVertex(position: p2, normal: n, uv: SIMD2<Float>(uLen, vLen), material: material, variant: variant, ao: ao2))
        vertices.append(SonomaVertex(position: p3, normal: n, uv: SIMD2<Float>(0, vLen), material: material, variant: variant, ao: ao3))
        indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
    }

    public mutating func addBox(
        center: SIMD3<Float>,
        size: SIMD3<Float>,
        yaw: Float = 0,
        material: SonomaMaterial,
        variant: Float = 0.0,
        bottomAO: Float = 0.42,
        topAO: Float = 1.0
    ) {
        let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
        let c = cos(yaw), s = sin(yaw)
        func xf(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> {
            center + SIMD3<Float>(x * c + z * s, y, -x * s + z * c)
        }
        let b0 = xf(-hx, -hy, -hz), b1 = xf(hx, -hy, -hz), b2 = xf(hx, -hy, hz), b3 = xf(-hx, -hy, hz)
        let t0 = xf(-hx,  hy, -hz), t1 = xf(hx,  hy, -hz), t2 = xf(hx,  hy, hz), t3 = xf(-hx,  hy, hz)

        addQuad(b0, b1, t1, t0, material: material, variant: variant, ao0: bottomAO, ao1: bottomAO, ao2: topAO, ao3: topAO)
        addQuad(b1, b2, t2, t1, material: material, variant: variant, ao0: bottomAO, ao1: bottomAO, ao2: topAO, ao3: topAO)
        addQuad(b2, b3, t3, t2, material: material, variant: variant, ao0: bottomAO, ao1: bottomAO, ao2: topAO, ao3: topAO)
        addQuad(b3, b0, t0, t3, material: material, variant: variant, ao0: bottomAO, ao1: bottomAO, ao2: topAO, ao3: topAO)
        addQuad(t3, t2, t1, t0, material: material, variant: variant, ao0: topAO, ao1: topAO, ao2: topAO, ao3: topAO)
    }
}

/// 零浮点溢出告警的确定性整数哈希与平滑分形噪声
public enum SonomaNoise {
    @inline(__always)
    public static func hash2i(_ ix: Int32, _ iy: Int32, seed: UInt32) -> Float {
        var h = UInt32(bitPattern: ix) &* 0x9E37_79B1
        h ^= UInt32(bitPattern: iy) &* 0x85EB_CA77
        h ^= seed &* 0xC2B2_AE3D
        h ^= h >> 16
        h &*= 0x7FEB_352D
        h ^= h >> 15
        h &*= 0x846C_A68B
        h ^= h >> 16
        return Float(h & 0x00FF_FFFF) / Float(0x0100_0000)
    }

    @inline(__always)
    public static func valueNoise2D(_ x: Float, _ y: Float, seed: UInt32) -> Float {
        let fx = floor(x), fy = floor(y)
        let ix = Int32(fx), iy = Int32(fy)
        let tx = x - fx, ty = y - fy
        let ux = tx * tx * (3.0 - 2.0 * tx)
        let uy = ty * ty * (3.0 - 2.0 * ty)

        let v00 = hash2i(ix,     iy,     seed: seed)
        let v10 = hash2i(ix + 1, iy,     seed: seed)
        let v01 = hash2i(ix,     iy + 1, seed: seed)
        let v11 = hash2i(ix + 1, iy + 1, seed: seed)
        let a = v00 + (v10 - v00) * ux
        let b = v01 + (v11 - v01) * ux
        return a + (b - a) * uy
    }

    public static func fbm2D(_ x: Float, _ y: Float, octaves: Int = 4, seed: UInt32 = 101, ridged: Bool = false) -> Float {
        var sum: Float = 0.0
        var amp: Float = 0.5
        var norm: Float = 0.0
        var px = x, py = y
        for i in 0..<octaves {
            var n = valueNoise2D(px, py, seed: seed &+ UInt32(i * 131))
            if ridged {
                n = 1.0 - abs(n * 2.0 - 1.0)
                n *= n
            }
            sum += n * amp
            norm += amp
            amp *= 0.5
            px = px * 2.03 + 13.7
            py = py * 2.03 - 9.1
        }
        return sum / max(norm, 1e-6)
    }

    @inline(__always)
    public static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    @inline(__always)
    public static func gaussian2D(
        _ x: Float, _ z: Float,
        cx: Float, cz: Float,
        rx: Float, rz: Float,
        angle: Float = 0.0
    ) -> Float {
        let dx = x - cx, dz = z - cz
        let c = cos(angle), s = sin(angle)
        let ux = (dx * c + dz * s) / rx
        let uz = (-dx * s + dz * c) / rz
        let r2 = ux * ux + uz * uz
        return r2 > 14.0 ? 0.0 : exp(-r2)
    }
}
