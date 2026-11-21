import Foundation
import simd

/// 动态生机与气象演员顶点（32 字节对齐）：
/// 统一承载：① 桥面双向微车流光点 ② 贴海振翅滑翔海鸟群 ③ 海峡远航货轮 ④ 太平洋平流海雾（Karl the Fog）。
/// 所有运动完全在 GPU 顶点着色器按 `waveTime` 实时解算，CPU 每帧零开销！
public struct GGActorVertex {
    /// actorKind: 1 = 桥面车流光点, 2 = 振翅海鸟三维翼面, 3 = 海峡远航货轮(静态局部坐标+航行偏移), 4 = 体积感平流薄雾层
    public var localPosAndKind: SIMD4<Float> // xyz = 局部坐标/锚点, w = actorKind
    public var params: SIMD4<Float>          // 各类型自定义运动与外观参数

    public init(localPos: SIMD3<Float>, kind: Float, params: SIMD4<Float>) {
        self.localPosAndKind = SIMD4<Float>(localPos.x, localPos.y, localPos.z, kind)
        self.params = params
    }
}

public enum DynamicActorsBuilder {
    /// 货轮航行参数（与海洋着色器共享航道轨迹以同步绘制船尾 V 形水波尾迹！）
    public static let shipLaneZ: Float = 560.0
    public static let shipSpeed: Float = 5.8
    public static let shipSpanX: Float = 2400.0 // x 从 -1450 航行至 +950 循环

    /// 生成不透明动态演员（远航货轮船体 + 贴海振翅海鸟群）
    public static func buildSolidActors() -> (vertices: [GGActorVertex], indices: [UInt32]) {
        var verts: [GGActorVertex] = []
        var idx: [UInt32] = []

        // 1. 金门海峡主航道远航集装箱货轮（长 168m，宽 24m，真实海事比例）
        func addShipBox(minP: SIMD3<Float>, maxP: SIMD3<Float>, colorID: Float) {
            let corners: [SIMD3<Float>] = [
                SIMD3(minP.x, minP.y, minP.z), SIMD3(maxP.x, minP.y, minP.z),
                SIMD3(maxP.x, maxP.y, minP.z), SIMD3(minP.x, maxP.y, minP.z),
                SIMD3(minP.x, minP.y, maxP.z), SIMD3(maxP.x, minP.y, maxP.z),
                SIMD3(maxP.x, maxP.y, maxP.z), SIMD3(minP.x, maxP.y, maxP.z),
            ]
            let faces: [([Int], SIMD3<Float>)] = [
                ([0, 1, 2, 3], SIMD3( 0,  0, -1)), // 南舷（正对相机！）
                ([5, 4, 7, 6], SIMD3( 0,  0,  1)),
                ([4, 0, 3, 7], SIMD3(-1,  0,  0)), // 船尾
                ([1, 5, 6, 2], SIMD3( 1,  0,  0)), // 船首（向东驶入海湾）
                ([3, 2, 6, 7], SIMD3( 0,  1,  0)),
            ]
            for (f, nrm) in faces {
                let b = UInt32(verts.count)
                for ci in f {
                    verts.append(GGActorVertex(localPos: corners[ci], kind: 3.0, params: SIMD4<Float>(nrm.x, nrm.y, nrm.z, colorID)))
                }
                idx.append(contentsOf: [b, b + 1, b + 2, b, b + 2, b + 3])
            }
        }

        // 暗红水线底壳 + 深藏青干舷船壳 (colorID = 0)
        addShipBox(minP: SIMD3(-84, -1.5, -12), maxP: SIMD3(72, 7.2, 12), colorID: 0.0)
        // 船首破浪前倾甲板楼
        addShipBox(minP: SIMD3(64, 1.5, -10), maxP: SIMD3(84, 9.2, 10), colorID: 0.0)
        // 多组错落集装箱堆（铁锈红/海蓝/暖米色交错，colorID = 1, 2）
        addShipBox(minP: SIMD3(-48, 7.2, -10.5), maxP: SIMD3(-8, 15.6, 10.5), colorID: 1.0)
        addShipBox(minP: SIMD3( -2, 7.2, -10.5), maxP: SIMD3(36, 14.2, 10.5), colorID: 2.0)
        addShipBox(minP: SIMD3( 40, 7.2,  -9.5), maxP: SIMD3(62, 12.8,  9.5), colorID: 1.0)
        // 白色尾楼舰桥上层建筑 (colorID = 3) + 烟囱
        addShipBox(minP: SIMD3(-68, 7.2, -9.5), maxP: SIMD3(-52, 22.5, 9.5), colorID: 3.0)
        addShipBox(minP: SIMD3(-65, 22.5, -3.0), maxP: SIMD3(-59, 27.5, 3.0), colorID: 1.0)
        // 夜间航行桅灯与甲板暖光 (colorID = 4)
        addShipBox(minP: SIMD3(-60, 24.0, -10.2), maxP: SIMD3(-57, 25.5, -9.4), colorID: 4.0)
        addShipBox(minP: SIMD3( 75, 10.0,  -1.5), maxP: SIMD3( 78, 11.5,  1.5), colorID: 4.0)

        // 2. 贴海迎风滑翔海鸟编队（8 只褐鹈鹕/海鸥，每只由流线躯干 + 左右两段铰接拍动鸥翼组成！）
        for bIdx in 0..<8 {
            let fb = Float(bIdx)
            let seed = Float(bIdx) * 0.137 + 0.09
            // params: x = 编队偏移 X, y = 编队高度偏移 Y, z = 编队偏移 Z, w = 翼展坐标 wingX ∈ [-1, 1]（带正负号驱动双段弯曲扇翅！）
            let formX = -fb * 4.2 + sin(fb * 1.9) * 2.4
            let formY = abs(fb - 3.0) * 0.85 + cos(fb * 2.3) * 0.6
            let formZ = -fb * 3.6

            // 将单只海鸟沿翼展 x ∈ [-1.0, 1.0] 细分为 6 段折线带（精确表现海鸥内翼抬升、外翼下压的 M 形空气动力姿态！）
            let segs = 6
            let halfSpan: Float = 1.08
            let base = UInt32(verts.count)
            for s in 0...segs {
                let uSpan = (Float(s) / Float(segs)) * 2.0 - 1.0 // -1 .. +1
                let chord: Float = (1.0 - abs(uSpan) * 0.72) * 0.20 + 0.03
                let sweepBack = abs(uSpan) * 0.22
                let pFront = SIMD3<Float>(uSpan * halfSpan, 0.0,  chord - sweepBack)
                let pBack  = SIMD3<Float>(uSpan * halfSpan, 0.0, -chord - sweepBack)
                let packed = SIMD4<Float>(formX, formY, formZ, uSpan + (seed >= 0 ? 0.0 : 0.0))
                // 用 localPos.y 暂存个体相位种子 seed
                verts.append(GGActorVertex(localPos: SIMD3(pFront.x, seed, pFront.z), kind: 2.0, params: packed))
                verts.append(GGActorVertex(localPos: SIMD3(pBack.x,  seed, pBack.z),  kind: 2.0, params: packed))
            }
            for s in 0..<segs {
                let i0 = base + UInt32(s * 2)
                idx.append(contentsOf: [i0, i0 + 1, i0 + 3, i0, i0 + 3, i0 + 2])
            }
        }

        return (verts, idx)
    }

    /// 生成半透明发光/大气动态演员（① 桥面双向流动微车流灯光 ② 穿桥平流海雾 Karl the Fog）
    public static func buildTranslucentActors() -> (vertices: [GGActorVertex], indices: [UInt32]) {
        var verts: [GGActorVertex] = []
        var idx: [UInt32] = []

        // 1. 金门大桥双向微车流光点（56 辆车在 z ∈ [-580, +1880] 桥面上平稳行驶）
        for c in 0..<56 {
            let fc = Float(c)
            let isNorthbound = (c % 2 == 0)
            let laneX: Float = isNorthbound ? 5.2 : -5.2
            let initPhase = MarinHeadlandsBuilder.hash2(fc, 3.7, seed: 4100 + c)
            let speedVar  = 0.88 + 0.26 * MarinHeadlandsBuilder.hash2(fc, 8.1, seed: 4200 + c)
            let dirSign: Float = isNorthbound ? 1.0 : -1.0 // +1 红色尾灯远离相机，-1 暖白前大灯驶向相机

            let b = UInt32(verts.count)
            let corners: [SIMD2<Float>] = [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(1, 1), SIMD2(-1, 1)]
            for uv in corners {
                verts.append(GGActorVertex(
                    localPos: SIMD3<Float>(laneX, BridgeMeshBuilder.deckTopY + 1.85, initPhase),
                    kind: 1.0,
                    params: SIMD4<Float>(uv.x, uv.y, dirSign * speedVar, fc * 0.17)
                ))
            }
            idx.append(contentsOf: [b, b + 1, b + 2, b, b + 2, b + 3])
        }

        // 2. “Karl the Fog” 太平洋低空平流薄雾层（12 片宽幅曲面薄雾带从西侧海面缓缓穿流金门桥下与北塔山脚！）
        for fIdx in 0..<12 {
            let ff = Float(fIdx)
            let zDepth: Float = 380.0 + ff * 195.0
            let centerX: Float = -650.0 + sin(ff * 1.7) * 380.0
            let halfW: Float = 820.0 + (ff * 35.0)
            let baseH: Float = 2.0 + (ff * 1.2)
            let topH: Float  = 36.0 + 18.0 * sin(ff * 2.1 + 1.0)
            let seed = ff * 0.23 + 0.11

            let segs = 8
            let b = UInt32(verts.count)
            for s in 0...segs {
                let u = Float(s) / Float(segs)
                let x = centerX - halfW + 2.0 * halfW * u
                let zCurve = zDepth + sin(u * .pi) * 65.0
                verts.append(GGActorVertex(localPos: SIMD3(x, baseH, zCurve), kind: 4.0, params: SIMD4(u, 0.0, seed, ff)))
                verts.append(GGActorVertex(localPos: SIMD3(x, topH,  zCurve), kind: 4.0, params: SIMD4(u, 1.0, seed, ff)))
            }
            for s in 0..<segs {
                let i0 = b + UInt32(s * 2)
                idx.append(contentsOf: [i0, i0 + 1, i0 + 3, i0, i0 + 3, i0 + 2])
            }
        }

        return (verts, idx)
    }
}
