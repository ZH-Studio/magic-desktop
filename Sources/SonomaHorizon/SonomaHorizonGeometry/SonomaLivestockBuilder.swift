import Foundation
import simd

/// 索诺玛草原牧群三维低面数关节原型构建器（牛：体长 ~2.30m / 肩高 ~1.42m；绵羊：体长 ~1.20m / 背高 ~0.82m）
public enum SonomaLivestockBuilder {

    public struct LivestockMesh: Sendable {
        public let vertices: [SonomaLivestockVertex]
        public let indices: [UInt32]
    }

    public static func buildCattlePrototype() -> LivestockMesh {
        var verts: [SonomaLivestockVertex] = []
        var idx: [UInt32] = []

        // 1. 强壮牛躯干（肩峰略隆起、胸腹厚实、腰臀饱满：总躯干 z ∈ [-0.88, +0.76], y ∈ [0.64, 1.42]）
        appendLoftedBody(
            stations: [
                (z: -0.88, centerY: 1.04, rx: 0.16, ry: 0.20, coatMask: 0.00), // 尾臀端
                (z: -0.62, centerY: 1.04, rx: 0.36, ry: 0.35, coatMask: 0.00), // 后胯
                (z: -0.15, centerY: 0.99, rx: 0.42, ry: 0.39, coatMask: 0.00), // 腹中段
                (z:  0.34, centerY: 1.02, rx: 0.39, ry: 0.39, coatMask: 0.00), // 胸肩隆起
                (z:  0.66, centerY: 1.06, rx: 0.28, ry: 0.30, coatMask: 0.00), // 前胸颈根
                (z:  0.76, centerY: 1.12, rx: 0.16, ry: 0.18, coatMask: 0.00), // 颈接口
            ],
            sides: 8, part: 0.0, vertices: &verts, indices: &idx
        )

        // 2. 牛颈、头部、口鼻与双耳短角（part = 3.0，绕肩颈根 (0, 1.04, 0.64) 随 grazeAmount 低头吃草）
        appendLoftedBody(
            stations: [
                (z: 0.44, centerY: 1.04, rx: 0.21, ry: 0.23, coatMask: 0.00), // 胸内锚定根（吃草俯仰不露缝）
                (z: 0.68, centerY: 1.09, rx: 0.17, ry: 0.19, coatMask: 0.00), // 颈基
                (z: 0.94, centerY: 1.18, rx: 0.14, ry: 0.16, coatMask: 0.00), // 颈中
                (z: 1.14, centerY: 1.24, rx: 0.15, ry: 0.16, coatMask: 0.15), // 后脑（带白脸区域标定）
                (z: 1.33, centerY: 1.13, rx: 0.12, ry: 0.13, coatMask: 0.15), // 鼻梁
                (z: 1.44, centerY: 1.04, rx: 0.09, ry: 0.09, coatMask: 0.30), // 深色口鼻端
            ],
            sides: 8, part: 3.0, vertices: &verts, indices: &idx
        )
        // 双耳与短角
        for side in [Float(-1.0), Float(1.0)] {
            appendTaperedLimb(
                from: SIMD3<Float>(0.10 * side, 1.30, 1.10),
                to: SIMD3<Float>(0.25 * side, 1.38, 1.06),
                rBase: 0.045, rTip: 0.015, sides: 5,
                part: 3.0, coatMask: 0.30, vertices: &verts, indices: &idx
            )
            appendTaperedLimb(
                from: SIMD3<Float>(0.12 * side, 1.25, 1.12),
                to: SIMD3<Float>(0.27 * side, 1.23, 1.13),
                rBase: 0.038, rTip: 0.014, sides: 5,
                part: 3.0, coatMask: 0.00, vertices: &verts, indices: &idx
            )
        }

        // 3. 四条粗细收束的牛腿与深色牛蹄（底面严格抵达 y = 0.00；对角配对：左前+右后 part=1，右前+左后 part=2）
        let legs: [(x: Float, zTop: Float, zBot: Float, part: Float)] = [
            (-0.19,  0.42,  0.44, 1.0), // 左前
            ( 0.19, -0.62, -0.64, 1.0), // 右后
            ( 0.19,  0.42,  0.44, 2.0), // 右前
            (-0.19, -0.62, -0.64, 2.0), // 左后
        ]
        for leg in legs {
            appendTaperedLimb(
                from: SIMD3<Float>(leg.x, 0.94, leg.zTop),
                to: SIMD3<Float>(leg.x, 0.10, leg.zBot),
                rBase: 0.095, rTip: 0.055, sides: 6,
                part: leg.part, coatMask: 0.15, vertices: &verts, indices: &idx
            )
            appendTaperedLimb(
                from: SIMD3<Float>(leg.x, 0.10, leg.zBot),
                to: SIMD3<Float>(leg.x, 0.00, leg.zBot + 0.01),
                rBase: 0.055, rTip: 0.058, sides: 6,
                part: leg.part, coatMask: 0.30, vertices: &verts, indices: &idx
            )
        }

        // 4. 下垂摆尾（part = 4.0）
        appendTaperedLimb(
            from: SIMD3<Float>(0.0, 1.10, -0.84),
            to: SIMD3<Float>(0.0, 0.56, -0.92),
            rBase: 0.032, rTip: 0.022, sides: 5,
            part: 4.0, coatMask: 0.30, vertices: &verts, indices: &idx
        )

        return LivestockMesh(vertices: verts, indices: idx)
    }

    public static func buildSheepPrototype() -> LivestockMesh {
        var verts: [SonomaLivestockVertex] = []
        var idx: [UInt32] = []

        // 1. 圆润蓬松羊绒躯干（z ∈ [-0.46, +0.36], y ∈ [0.34, 0.82]）
        appendLoftedBody(
            stations: [
                (z: -0.46, centerY: 0.56, rx: 0.14, ry: 0.14, coatMask: 0.50),
                (z: -0.30, centerY: 0.57, rx: 0.29, ry: 0.25, coatMask: 0.50),
                (z: -0.04, centerY: 0.56, rx: 0.31, ry: 0.26, coatMask: 0.50),
                (z:  0.22, centerY: 0.57, rx: 0.27, ry: 0.24, coatMask: 0.50),
                (z:  0.36, centerY: 0.60, rx: 0.16, ry: 0.16, coatMask: 0.50),
            ],
            sides: 8, part: 0.0, vertices: &verts, indices: &idx
        )

        // 2. 小巧深色羊头、垂耳（part = 3.0，绕颈根 (0, 0.58, 0.32) 吃草俯仰；总长至 +0.74m -> 总长 ~1.20m）
        appendLoftedBody(
            stations: [
                (z: 0.16, centerY: 0.57, rx: 0.14, ry: 0.15, coatMask: 0.50), // 胸内锚定根（吃草俯仰不露缝）
                (z: 0.34, centerY: 0.61, rx: 0.12, ry: 0.13, coatMask: 0.50), // 毛领颈根
                (z: 0.50, centerY: 0.67, rx: 0.11, ry: 0.11, coatMask: 0.75), // 后颅
                (z: 0.66, centerY: 0.60, rx: 0.08, ry: 0.08, coatMask: 0.75), // 鼻梁
                (z: 0.74, centerY: 0.54, rx: 0.055, ry: 0.055, coatMask: 0.75), // 吻端
            ],
            sides: 7, part: 3.0, vertices: &verts, indices: &idx
        )
        for side in [Float(-1.0), Float(1.0)] {
            appendTaperedLimb(
                from: SIMD3<Float>(0.08 * side, 0.68, 0.52),
                to: SIMD3<Float>(0.18 * side, 0.62, 0.50),
                rBase: 0.032, rTip: 0.015, sides: 5,
                part: 3.0, coatMask: 0.75, vertices: &verts, indices: &idx
            )
        }

        // 3. 四条细短深色羊腿（y = 0.00 严格贴地）
        let legs: [(x: Float, z: Float, part: Float)] = [
            (-0.15,  0.20, 1.0),
            ( 0.15, -0.28, 1.0),
            ( 0.15,  0.20, 2.0),
            (-0.15, -0.28, 2.0),
        ]
        for leg in legs {
            appendTaperedLimb(
                from: SIMD3<Float>(leg.x, 0.50, leg.z),
                to: SIMD3<Float>(leg.x, 0.00, leg.z),
                rBase: 0.052, rTip: 0.034, sides: 6,
                part: leg.part, coatMask: 0.75, vertices: &verts, indices: &idx
            )
        }

        // 4. 短小羊尾（part = 4.0）
        appendTaperedLimb(
            from: SIMD3<Float>(0.0, 0.58, -0.44),
            to: SIMD3<Float>(0.0, 0.42, -0.49),
            rBase: 0.045, rTip: 0.025, sides: 5,
            part: 4.0, coatMask: 0.50, vertices: &verts, indices: &idx
        )

        return LivestockMesh(vertices: verts, indices: idx)
    }

    // MARK: - 通用分体棱柱与锥台几何辅助

    private static func appendLoftedBody(
        stations: [(z: Float, centerY: Float, rx: Float, ry: Float, coatMask: Float)],
        sides: Int,
        part: Float,
        vertices: inout [SonomaLivestockVertex],
        indices: inout [UInt32]
    ) {
        guard stations.count >= 2 else { return }
        let ringBase = UInt32(vertices.count)
        let stride = UInt32(sides + 1)

        for (si, st) in stations.enumerated() {
            let vCoord = Float(si) / Float(stations.count - 1)
            for s in 0...sides {
                let uCoord = Float(s) / Float(sides)
                let ang = uCoord * 2.0 * .pi
                let ca = cos(ang), sa = sin(ang)
                let pos = SIMD3<Float>(ca * st.rx, st.centerY + sa * st.ry, st.z)
                let zTilt: Float = (si == 0) ? -0.45 : ((si == stations.count - 1) ? 0.45 : 0.0)
                let nrm = simd_normalize(SIMD3<Float>(ca / max(st.rx, 0.05), sa / max(st.ry, 0.05), zTilt))
                vertices.append(SonomaLivestockVertex(
                    position: pos,
                    normal: nrm,
                    uv: SIMD2<Float>(1.0 - abs(uCoord * 2.0 - 1.0), vCoord * 2.0),
                    part: part,
                    coatMask: st.coatMask
                ))
            }
        }
        for r in 0..<(stations.count - 1) {
            for s in 0..<sides {
                let i0 = ringBase + UInt32(r) * stride + UInt32(s)
                let i1 = i0 + 1
                let i2 = i0 + stride
                let i3 = i2 + 1
                indices.append(contentsOf: [i0, i2, i3, i0, i3, i1])
            }
        }

        // 与侧面统一为外部视角 CCW 绕序（左手法向摄像机下 dot(cross, outwardNormal) < 0）
        let backCapIdx = UInt32(vertices.count)
        let stBack = stations.first!
        vertices.append(SonomaLivestockVertex(
            position: SIMD3<Float>(0, stBack.centerY, stBack.z - 0.02),
            normal: SIMD3<Float>(0, 0, -1),
            uv: SIMD2<Float>(0.5, 0.0),
            part: part,
            coatMask: stBack.coatMask
        ))
        for s in 0..<sides {
            let i0 = ringBase + UInt32(s)
            let i1 = i0 + 1
            indices.append(contentsOf: [backCapIdx, i0, i1])
        }

        let frontCapIdx = UInt32(vertices.count)
        let stFront = stations.last!
        let frontRow = ringBase + UInt32(stations.count - 1) * stride
        vertices.append(SonomaLivestockVertex(
            position: SIMD3<Float>(0, stFront.centerY, stFront.z + 0.02),
            normal: SIMD3<Float>(0, 0, 1),
            uv: SIMD2<Float>(0.5, 1.0),
            part: part,
            coatMask: stFront.coatMask
        ))
        for s in 0..<sides {
            let i0 = frontRow + UInt32(s)
            let i1 = i0 + 1
            indices.append(contentsOf: [frontCapIdx, i1, i0])
        }
    }

    private static func appendTaperedLimb(
        from a: SIMD3<Float>,
        to b: SIMD3<Float>,
        rBase: Float,
        rTip: Float,
        sides: Int,
        part: Float,
        coatMask: Float,
        vertices: inout [SonomaLivestockVertex],
        indices: inout [UInt32]
    ) {
        let axis = b - a
        let len = simd_length(axis)
        guard len > 1e-4 else { return }
        let dir = axis / len
        let ref = abs(dir.y) < 0.92 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let t1 = simd_normalize(simd_cross(ref, dir))
        let t2 = simd_cross(dir, t1)

        let base = UInt32(vertices.count)
        for i in 0...sides {
            let u = Float(i) / Float(sides)
            let ang = u * 2.0 * .pi
            let radial = t1 * cos(ang) + t2 * sin(ang)
            let slopeNormal = simd_normalize(radial + dir * ((rBase - rTip) / len))
            vertices.append(SonomaLivestockVertex(
                position: a + radial * rBase,
                normal: slopeNormal,
                uv: SIMD2<Float>(u, 0.0),
                part: part,
                coatMask: coatMask
            ))
            vertices.append(SonomaLivestockVertex(
                position: b + radial * rTip,
                normal: slopeNormal,
                uv: SIMD2<Float>(u, 1.0),
                part: part,
                coatMask: coatMask
            ))
        }
        for i in 0..<sides {
            let i0 = base + UInt32(i * 2)
            indices.append(contentsOf: [i0, i0 + 1, i0 + 3, i0, i0 + 3, i0 + 2])
        }
    }
}
