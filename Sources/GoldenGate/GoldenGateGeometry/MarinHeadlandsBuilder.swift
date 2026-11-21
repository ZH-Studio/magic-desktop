import Foundation
import simd

/// Marin Headlands 多层 3D 山脊地形网格（z ∈ [2100, 5200]）：
/// 左侧第一大圆润双峰主岭（沐浴琥珀金逆光霞雾）、中部马鞍坳口、中右崎岖第二山岭、
/// 东侧向北塔脚下延伸的入海岬角、以及桥面/拱桥下方远岸湾区低山轮廓。
public enum MarinHeadlandsBuilder {

    /// 顶点网格：x ∈ [-4000, 900]，z ∈ [2100, 5200]，48×40 采样。
    /// 高度 = 山脊轮廓函数（屏幕投影校准）+ fbm 侵蚀细节。
    public static func build() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator(reserveVertices: 8_192, reserveIndices: 24_576)
        let cols = 48
        let rows = 40
        let x0: Float = -4000, x1: Float = 900
        let z0: Float = 2100, z1: Float = 5200

        var heights: [[Float]] = []
        heights.reserveCapacity(rows + 1)
        for r in 0...rows {
            let z = z0 + (z1 - z0) * Float(r) / Float(rows)
            var row: [Float] = []
            row.reserveCapacity(cols + 1)
            for c in 0...cols {
                let x = x0 + (x1 - x0) * Float(c) / Float(cols)
                row.append(terrainHeight(x: x, z: z))
            }
            heights.append(row)
        }

        // 拼四边形（法线由中心差分计算；UV 按 0.005/m 采样岩石贴图控制远山颗粒感）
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
                let dx = (x1 - x0) / Float(cols)
                let dz = (z1 - z0) / Float(rows)
                // 中心差分法线（r 行取上下行差）
                let hR0 = heights[max(r - 1, 0)][c]
                let hR1 = heights[min(r + 1, rows)][c]
                let hC0 = heights[r][max(c - 1, 0)]
                let hC1 = heights[r][min(c + 1, cols)]
                let n = simd_normalize(SIMD3<Float>(-(hC1 - hC0) / (2 * dx), 1, -(hR1 - hR0) / (2 * dz)))

                let p00 = SIMD3<Float>(x, h00, z)
                let p10 = SIMD3<Float>(xN, h10, z)
                let p11 = SIMD3<Float>(xN, h11, zN)
                let p01 = SIMD3<Float>(x, h01, zN)
                // 远山 AO：谷底暗、脊亮（近似）
                let ao = 0.55 + 0.45 * clamp01((h00 + h11) * 0.5 / 300.0)
                let uvS: Float = 0.002
                m.addQuad(p01, p11, p10, p00, normal: n, uvScale: uvS, material: .distantHills,
                          ao0: ao, ao1: ao, ao2: ao, ao3: ao)
            }
        }
        return (m.vertices, m.indices)
    }

    /// 地形高度（米）：屏幕投影校准的宏观山脊 + 周期 fbm 侵蚀细节。
    /// 校准锚点（16:9 画面）：左大峰顶 (u≈0.19, yf≈0.40) → 世界 (-2100, 245, 3050)；
    /// 鞍口 (u≈0.375, yf≈0.46)；中右山岭 (u≈0.49, yf≈0.41) → (-950, 235, 3200)；
    /// 北塔脚下岬角沉入海面。
    public static func terrainHeight(x: Float, z: Float) -> Float {
        // 精确复刻 Apple 原片 Marin Headlands 的有机高斯连绵山峰轮廓（彻底消除平顶台地感与中间断口）：
        // 相机在 (-107, 4.2, -760)，yaw=-12°，z≈3100m 处屏幕 x ∈ [0..0.69] 对应世界 x ∈ [-3150 .. +120]
        func gauss(_ center: Float, _ sigma: Float, _ peak: Float) -> Float {
            let d = (x - center) / sigma
            return peak * exp(-0.5 * d * d)
        }

        // 精确校准 Apple 原片左侧双主峰、中间深马鞍谷与右侧次双峰起伏轮廓
        var profile: Float = 0
        profile += gauss(-3300.0, 480.0,  95.0)
        profile += gauss(-2380.0, 390.0, 340.0) // 左侧第一高峰（圆润威严）
        profile += gauss(-1820.0, 220.0, 215.0) // 左峰东侧肩峰
        profile += gauss(-1420.0, 210.0, 110.0) // 中部明显下凹的马鞍山口！
        profile += gauss( -940.0, 290.0, 310.0) // 中右崎岖主峰
        profile += gauss( -410.0, 210.0, 195.0) // 右侧次峰（Battery Spencer 高地）
        profile += gauss(  -40.0, 190.0,  85.0) // 向北塔脚下延伸的海岬

        // 前后多层景深脊线调制（产生真实的前山暗、后山亮霞雾层次）
        let frontLayer = exp(-pow((z - 2750.0) / 550.0, 2))
        let backLayer  = exp(-pow((z - 3750.0) / 750.0, 2))
        let zEnvelope  = max(frontLayer * 0.88, backLayer * 1.04) * smoothstep(2050.0, 2350.0, z) * (1.0 - smoothstep(4500.0, 5180.0, z))

        var h = profile * zEnvelope

        // 自然山脊侵蚀与山坡横向冲沟（赋予山体在斜射夕阳下的立体阴阳坡面！）
        let ridgeNoise = fbm(x * 0.0014, z * 0.0014, seed: 31, octaves: 4)
        let gullyNoise = abs(fbm(x * 0.0042, z * 0.0026, seed: 77, octaves: 4) - 0.5) * 2.0
        h *= (0.86 + 0.28 * ridgeNoise)
        h -= (1.0 - gullyNoise) * 34.0 * clamp01(h / 140.0)

        // 东侧入海海峡（金门海峡主航道 x > 140 处降入海面以下，北塔立于东岸浅滩）
        h *= (1.0 - smoothstep(110.0, 290.0, x))
        return max(h, -8.0)
    }

    // MARK: - 远岸低山（桥拱/桥面下方透过可见的湾区岸线）

    public static func buildFarShore() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator(reserveVertices: 2_048, reserveIndices: 6_144)
        let cols = 24, rows = 10
        let x0: Float = 250, x1: Float = 1400
        let z0: Float = 1400, z1: Float = 3200
        for r in 0..<rows {
            for c in 0..<cols {
                let z = z0 + (z1 - z0) * Float(r) / Float(rows)
                let zN = z0 + (z1 - z0) * Float(r + 1) / Float(rows)
                let x = x0 + (x1 - x0) * Float(c) / Float(cols)
                let xN = x0 + (x1 - x0) * Float(c + 1) / Float(cols)
                let h00 = farShoreHeight(x, z)
                let h10 = farShoreHeight(xN, z)
                let h11 = farShoreHeight(xN, zN)
                let h01 = farShoreHeight(x, zN)
                let n = SIMD3<Float>(0, 1, 0)
                let ao: Float = 0.7
                m.addQuad(
                    SIMD3<Float>(x, h01, zN), SIMD3<Float>(xN, h11, zN),
                    SIMD3<Float>(xN, h10, z), SIMD3<Float>(x, h00, z),
                    normal: n, uvScale: 0.002, material: .distantHills,
                    ao0: ao, ao1: ao, ao2: ao, ao3: ao
                )
            }
        }
        return (m.vertices, m.indices)
    }

    private static func farShoreHeight(_ x: Float, _ z: Float) -> Float {
        let base = 70.0 * smoothstep(300.0, 700.0, x) * (1.0 - smoothstep(2400.0, 3200.0, z))
        let detail = (fbm(x * 0.004, z * 0.004, seed: 91) - 0.5) * 35.0
        return max(base + detail * clamp01(base / 40.0), -4.0)
    }

    // MARK: - 数学工具（确定性哈希噪声，与离线贴图同思想）

    @inline(__always)
    static func hash2(_ x: Float, _ y: Float, seed: Int) -> Float {
        let h = Float(seed &* 374761393) + x * 668265263 + y * 2246822519
        var r = sin(h) * 43758.5453
        r = r - floor(r)
        return r
    }

    /// 平滑值噪声
    static func valueNoise(_ x: Float, _ y: Float, seed: Int) -> Float {
        let xi = floor(x), yi = floor(y)
        let xf = x - xi, yf = y - yi
        let u = xf * xf * (3 - 2 * xf)
        let v = yf * yf * (3 - 2 * yf)
        let a = hash2(xi, yi, seed: seed)
        let b = hash2(xi + 1, yi, seed: seed)
        let c = hash2(xi, yi + 1, seed: seed)
        let d = hash2(xi + 1, yi + 1, seed: seed)
        return mix(a, b, u) * (1 - v) + mix(c, d, u) * v
    }

    static func fbm(_ x: Float, _ y: Float, seed: Int, octaves: Int = 4) -> Float {
        var sum: Float = 0
        var amp: Float = 0.5
        var norm: Float = 0
        var fx = x, fy = y
        for _ in 0..<octaves {
            sum += valueNoise(fx, fy, seed: seed) * amp
            norm += amp
            amp *= 0.5
            fx *= 2.03
            fy *= 1.97
        }
        return sum / norm
    }

    @inline(__always)
    static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = max(0, min(1, (x - e0) / (e1 - e0)))
        return t * t * (3 - 2 * t)
    }

    @inline(__always)
    static func clamp01(_ x: Float) -> Float { max(0, min(1, x)) }

    @inline(__always)
    static func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

    /// 平顶山脊轮廓（中心 ± width/2 内为 height，边缘 smoothstep 落到 0）
    @inline(__always)
    static func ridgeProfile(_ x: Float, center: Float, width: Float, height: Float) -> Float {
        let d = abs(x - center) / (width * 0.5)
        return height * (1.0 - smoothstep(0.55, 1.0, d))
    }
}
