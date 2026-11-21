import Foundation
import simd

/// 预计算近中景海岸与全量海蚀礁石的二维水动力学有向距离场（256×256 RGBA8）：
/// - R: 到最近礁石边缘的距离 `clamp((d + 4.0) / 20.0, 0, 1)`（0.20 对应礁石边界 d=0）
/// - G, B: 远离礁石的水平单位梯度方向 `(gx, gz) * 0.5 + 0.5`（驱动海浪分流绕石折射！）
/// - A: 主涌浪方向下的背浪区波影衰减因子 `waveShadow ∈ [0.28, 1.0]`（礁石后方波浪平缓并拖出两侧涡旋尾迹！）
public enum ReefSDFBuilder {
    public static let width = 256
    public static let height = 256
    public static let minX: Float = -185.0
    public static let maxX: Float = 10.0
    public static let minZ: Float = -775.0
    public static let maxZ: Float = -555.0

    public static func buildRGBA8() -> [UInt8] {
        // 筛选出所有位于海面及水线附近、对海浪产生显著水动力绕流与遮蔽的礁石（半径 > 0.45m 且位于海侧/潮间带）
        struct Obstacle {
            let cx: Float
            let cz: Float
            let rx: Float
            let rz: Float
            let cosY: Float
            let sinY: Float
            let meanR: Float
        }

        var obstacles: [Obstacle] = []
        for r in MarshallsBeachBuilder.rocks {
            guard r.radii.x >= 0.45,
                  r.pos.z >= minZ - 15.0, r.pos.z <= maxZ + 15.0,
                  r.pos.x <= MarshallsBeachBuilder.shorelineX(atZ: r.pos.z) + 2.2,
                  r.pos.y + r.radii.y > -0.35 else { continue }
            obstacles.append(Obstacle(
                cx: r.pos.x, cz: r.pos.z,
                rx: max(r.radii.x * 0.92, 0.4),
                rz: max(r.radii.z * 0.92, 0.4),
                cosY: cos(r.yaw), sinY: sin(r.yaw),
                meanR: 0.5 * (r.radii.x + r.radii.z)
            ))
        }

        let waveDir = simd_normalize(SIMD2<Float>(0.90, 0.43))
        let wavePerp = SIMD2<Float>(-waveDir.y, waveDir.x)

        var distField = [Float](repeating: 20.0, count: width * height)
        var shadowField = [Float](repeating: 1.0, count: width * height)

        for iy in 0..<height {
            let v = (Float(iy) + 0.5) / Float(height)
            let wz = minZ + (maxZ - minZ) * v
            for ix in 0..<width {
                let u = (Float(ix) + 0.5) / Float(width)
                let wx = minX + (maxX - minX) * u

                var minDist: Float = 20.0
                var shadow: Float = 1.0

                for obs in obstacles {
                    let dx = wx - obs.cx
                    let dz = wz - obs.cz
                    // 快速包围盒剪枝
                    if abs(dx) > obs.meanR + 18.0 || abs(dz) > obs.meanR + 18.0 { continue }

                    // 旋转到礁石局部椭圆近似有向距离
                    let lx =  dx * obs.cosY + dz * obs.sinY
                    let lz = -dx * obs.sinY + dz * obs.cosY
                    let qx = lx / obs.rx
                    let qz = lz / obs.rz
                    let qLen = sqrt(qx * qx + qz * qz)
                    let ellipDist = (qLen - 1.0) * obs.meanR
                    if ellipDist < minDist {
                        minDist = ellipDist
                    }

                    // 计算礁石下游背浪尾迹遮蔽（Lee-side Wave Shadow）：
                    // 关键：上游起点必须经 smoothstep 从 0 平滑渐升，严禁阶跃跳变在礁石前方海面切出 90° 垂直假水墙与死白块！
                    if obs.meanR > 0.85 {
                        let along = dx * waveDir.x + dz * waveDir.y
                        if along > 0.0 && along < obs.meanR * 6.0 {
                            let cross = abs(dx * wavePerp.x + dz * wavePerp.y)
                            let wakeHalfW = obs.meanR * (1.05 + 0.24 * along / obs.meanR)
                            if cross < wakeHalfW {
                                let crossFade = 1.0 - cross / wakeHalfW
                                let tUp = min(max(along / (obs.meanR * 1.35), 0.0), 1.0)
                                let upstreamRamp = tUp * tUp * (3.0 - 2.0 * tUp)
                                let alongFade = (1.0 - along / (obs.meanR * 6.0)) * upstreamRamp
                                let atten = 1.0 - 0.62 * crossFade * crossFade * alongFade
                                shadow = min(shadow, atten)
                            }
                        }
                    }
                }

                let idx = iy * width + ix
                distField[idx] = minDist
                shadowField[idx] = max(0.28, shadow)
            }
        }

        // 中心差分计算平滑单位梯度向量 (gx, gz) 打包进 RGBA8
        let stepX = (maxX - minX) / Float(width)
        let stepZ = (maxZ - minZ) / Float(height)
        var rgba = [UInt8](repeating: 0, count: width * height * 4)

        for iy in 0..<height {
            let y0 = max(0, iy - 1), y1 = min(height - 1, iy + 1)
            for ix in 0..<width {
                let x0 = max(0, ix - 1), x1 = min(width - 1, ix + 1)
                let idx = iy * width + ix
                let d = distField[idx]

                let gxRaw = (distField[iy * width + x1] - distField[iy * width + x0]) / (Float(max(1, x1 - x0)) * stepX)
                let gzRaw = (distField[y1 * width + ix] - distField[y0 * width + ix]) / (Float(max(1, y1 - y0)) * stepZ)
                let gLen = sqrt(gxRaw * gxRaw + gzRaw * gzRaw)
                let gx: Float = gLen > 1e-4 ? (gxRaw / gLen) : 0.0
                let gz: Float = gLen > 1e-4 ? (gzRaw / gLen) : 0.0

                let rNorm = min(max((d + 4.0) / 20.0, 0.0), 1.0)
                let gNorm = min(max(gx * 0.5 + 0.5, 0.0), 1.0)
                let bNorm = min(max(gz * 0.5 + 0.5, 0.0), 1.0)
                let aNorm = min(max(shadowField[idx], 0.0), 1.0)

                let o = idx * 4
                rgba[o]     = UInt8(rNorm * 255.0 + 0.5)
                rgba[o + 1] = UInt8(gNorm * 255.0 + 0.5)
                rgba[o + 2] = UInt8(bNorm * 255.0 + 0.5)
                rgba[o + 3] = UInt8(aNorm * 255.0 + 0.5)
            }
        }
        return rgba
    }
}
