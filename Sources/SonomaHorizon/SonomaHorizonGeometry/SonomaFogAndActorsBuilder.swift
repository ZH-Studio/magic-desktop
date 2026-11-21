import Foundation
import simd

/// 右侧峡谷多层半体积平流雾壳、昼行盘旋红尾鵟与 J2000 实时恒星场三维网格构建器
public enum SonomaFogAndActorsBuilder {

    public struct FogMesh: Sendable {
        public let vertices: [SonomaFogVertex]
        public let indices: [UInt32]
    }

    public struct HawksMesh: Sendable {
        public let vertices: [SonomaHawkVertex]
        public let indices: [UInt32]
    }

    public struct StarFieldMesh: Sendable {
        public let vertices: [SonomaStarVertex]
        public let indices: [UInt32]
    }

    // MARK: - 右侧林谷 8 层三维升腾平流雾壳（自远而近排序，配合硬件深度缓冲做林梢软消隐）

    public static func buildValleyFogMesh() -> FogMesh {
        var vertices: [SonomaFogVertex] = []
        var indices: [UInt32] = []

        let layers = 8
        let nx = 28
        let nz = 20

        // 从上/远层到底/近层排布，确保半透明混合层次自然饱满
        for l in 0..<layers {
            let fl = Float(l) / Float(layers - 1) // 0..1
            let baseIndex = UInt32(vertices.count)
            let stride = UInt32(nx + 1)

            for j in 0...nz {
                // 由远 z=2250 向近 z=340 排布（后往前混合）
                let vz = 1.0 - Float(j) / Float(nz)
                let z: Float = 340.0 + vz * 1910.0

                for i in 0...nx {
                    let ux = Float(i) / Float(nx) // 0(左山鞍边缘) -> 1(右侧深谷云海)
                    let spanMinX: Float = -40.0 + vz * 60.0
                    let spanMaxX: Float = 460.0 + vz * 760.0
                    let x = spanMinX + ux * (spanMaxX - spanMinX)

                    // 雾壳顺着索诺玛东侧山谷向右上方翻涌升腾（复刻原片右上角斜向升腾雾带）
                    let climbX = SonomaNoise.smoothstep(0.05, 0.92, ux)
                    let climbZ = SonomaNoise.smoothstep(340.0, 2100.0, z)
                    let billow = SonomaNoise.fbm2D(x * 0.0032 + fl * 1.7, z * 0.0032, octaves: 3, seed: 2101)

                    let valleyFloor = 84.0 + climbZ * 78.0
                    let upslopeLift = pow(climbX, 1.15) * (96.0 + 75.0 * climbZ)
                    let shellOffset = (fl - 0.35) * (34.0 + 26.0 * climbX)
                    let y = valleyFloor + upslopeLift + shellOffset + (billow - 0.5) * 22.0

                    // 四周边界平滑羽化归零，绝不产生矩形网格切边
                    let fadeLeft = SonomaNoise.smoothstep(0.0, 0.24, ux)
                    let fadeNear = SonomaNoise.smoothstep(0.0, 0.22, vz)
                    let fadeFar  = 1.0 - SonomaNoise.smoothstep(0.84, 1.0, vz) * 0.55
                    let edgeFade = fadeLeft * fadeNear * fadeFar

                    let uv = SIMD2<Float>(x * 0.00115 + fl * 0.13, z * 0.00115 - fl * 0.09)
                    vertices.append(SonomaFogVertex(
                        position: SIMD3<Float>(x, y, z),
                        uv: uv,
                        layerWeight: fl,
                        edgeFade: edgeFade
                    ))
                }
            }

            for j in 0..<nz {
                for i in 0..<nx {
                    let r0 = baseIndex + UInt32(j) * stride + UInt32(i)
                    let r1 = r0 + stride
                    indices.append(contentsOf: [r0, r0 + 1, r1 + 1, r0, r1 + 1, r1])
                }
            }
        }

        return FogMesh(vertices: vertices, indices: indices)
    }

    // MARK: - 昼行红尾鵟（Red-tailed Hawks：上反角宽翼 + 砖红扇尾，乘山谷热气流盘旋滑翔）

    public static func buildHawksMesh() -> HawksMesh {
        var vertices: [SonomaHawkVertex] = []
        var indices: [UInt32] = []

        let orbits: [(center: SIMD3<Float>, radius: Float, omega: Float, phase: Float, scale: Float)] = [
            (SIMD3<Float>( 68.0, 142.0,  210.0), 46.0,  0.075, 0.4, 1.25),
            (SIMD3<Float>(-54.0, 152.0,  340.0), 58.0, -0.062, 2.3, 1.35),
            (SIMD3<Float>(128.0, 160.0,  460.0), 64.0,  0.055, 4.1, 1.45),
            (SIMD3<Float>( 12.0, 168.0,  590.0), 72.0, -0.048, 5.2, 1.50),
        ]

        for orb in orbits {
            appendSingleHawk(
                orbitCenter: orb.center,
                radius: orb.radius,
                omega: orb.omega,
                phase: orb.phase,
                scale: orb.scale,
                vertices: &vertices,
                indices: &indices
            )
        }

        return HawksMesh(vertices: vertices, indices: indices)
    }

    private static func appendSingleHawk(
        orbitCenter: SIMD3<Float>,
        radius: Float,
        omega: Float,
        phase: Float,
        scale: Float,
        vertices: inout [SonomaHawkVertex],
        indices: inout [UInt32]
    ) {
        let orbitVec = SIMD4<Float>(orbitCenter.x, orbitCenter.y, orbitCenter.z, radius)

        func addTri(
            _ p0: SIMD3<Float>, _ w0: Float, _ t0: Float,
            _ p1: SIMD3<Float>, _ w1: Float, _ t1: Float,
            _ p2: SIMD3<Float>, _ w2: Float, _ t2: Float
        ) {
            let s0 = p0 * scale, s1 = p1 * scale, s2 = p2 * scale
            let crossV = simd_cross(s1 - s0, s2 - s0)
            let n = simd_length_squared(crossV) > 1e-10 ? simd_normalize(crossV) : SIMD3<Float>(0, 1, 0)
            let base = UInt32(vertices.count)
            // 双面绘制（背腹均可见）
            vertices.append(SonomaHawkVertex(localPos: s0, localNormal: n, orbitCenterAndRadius: orbitVec, flightParams: SIMD4<Float>(omega, phase, w0, t0)))
            vertices.append(SonomaHawkVertex(localPos: s1, localNormal: n, orbitCenterAndRadius: orbitVec, flightParams: SIMD4<Float>(omega, phase, w1, t1)))
            vertices.append(SonomaHawkVertex(localPos: s2, localNormal: n, orbitCenterAndRadius: orbitVec, flightParams: SIMD4<Float>(omega, phase, w2, t2)))
            indices.append(contentsOf: [base, base + 1, base + 2])

            let baseBack = UInt32(vertices.count)
            vertices.append(SonomaHawkVertex(localPos: s0, localNormal: -n, orbitCenterAndRadius: orbitVec, flightParams: SIMD4<Float>(omega, phase, w0, t0 * 1.15)))
            vertices.append(SonomaHawkVertex(localPos: s2, localNormal: -n, orbitCenterAndRadius: orbitVec, flightParams: SIMD4<Float>(omega, phase, w2, t2 * 1.15)))
            vertices.append(SonomaHawkVertex(localPos: s1, localNormal: -n, orbitCenterAndRadius: orbitVec, flightParams: SIMD4<Float>(omega, phase, w1, t1 * 1.15)))
            indices.append(contentsOf: [baseBack, baseBack + 1, baseBack + 2])
        }

        // 局部坐标：+Z 机头飞行方向，+Y 背部向上，±X 左右翼展（翼展约 1.36m）
        let beak      = SIMD3<Float>(0.0,  0.01,  0.34)
        let shoulderL = SIMD3<Float>(-0.07, 0.03,  0.14)
        let shoulderR = SIMD3<Float>( 0.07, 0.03,  0.14)
        let hipL      = SIMD3<Float>(-0.05, 0.01, -0.18)
        let hipR      = SIMD3<Float>( 0.05, 0.01, -0.18)
        let belly     = SIMD3<Float>( 0.0, -0.05, -0.02)

        // 躯干立体棱锥
        addTri(beak, 0, 0.35, shoulderR, 0.05, 0.32, shoulderL, -0.05, 0.32)
        addTri(shoulderL, -0.05, 0.30, shoulderR, 0.05, 0.30, hipR, 0.04, 0.35)
        addTri(shoulderL, -0.05, 0.30, hipR, 0.04, 0.35, hipL, -0.04, 0.35)
        addTri(beak, 0, 0.55, belly, 0, 0.65, shoulderR, 0.05, 0.50)
        addTri(beak, 0, 0.55, shoulderL, -0.05, 0.50, belly, 0, 0.65)

        // 标志性砖红色宽阔扇形尾羽 (tone > 0.8 触发红尾着色)
        let tailL = SIMD3<Float>(-0.16, 0.02, -0.44)
        let tailC = SIMD3<Float>( 0.00, 0.025, -0.48)
        let tailR = SIMD3<Float>( 0.16, 0.02, -0.44)
        addTri(hipL, -0.04, 0.85, hipR, 0.04, 0.85, tailC, 0.0, 0.96)
        addTri(hipL, -0.04, 0.85, tailC, 0.0, 0.96, tailL, -0.12, 0.94)
        addTri(hipR,  0.04, 0.85, tailR, 0.12, 0.94, tailC, 0.0, 0.96)

        // 左右两段式上反角宽滑翔翼（内翼 + 外翼初级飞羽微上翘）
        for sgn: Float in [-1.0, 1.0] {
            let shF = SIMD3<Float>(0.06 * sgn, 0.03,  0.15)
            let shB = SIMD3<Float>(0.05 * sgn, 0.02, -0.12)
            let wristF = SIMD3<Float>(0.36 * sgn, 0.07,  0.11)
            let wristB = SIMD3<Float>(0.34 * sgn, 0.05, -0.14)
            let tipF   = SIMD3<Float>(0.68 * sgn, 0.13,  0.02)
            let tipM   = SIMD3<Float>(0.72 * sgn, 0.14, -0.06)
            let tipB   = SIMD3<Float>(0.60 * sgn, 0.10, -0.15)

            if sgn > 0 {
                addTri(shF, 0.08, 0.28, wristF, 0.48, 0.34, wristB, 0.45, 0.42)
                addTri(shF, 0.08, 0.28, wristB, 0.45, 0.42, shB, 0.08, 0.38)
                addTri(wristF, 0.48, 0.34, tipF, 0.95, 0.22, tipM, 1.00, 0.20)
                addTri(wristF, 0.48, 0.34, tipM, 1.00, 0.20, tipB, 0.88, 0.26)
                addTri(wristF, 0.48, 0.34, tipB, 0.88, 0.26, wristB, 0.45, 0.42)
            } else {
                addTri(shF, -0.08, 0.28, wristB, -0.45, 0.42, wristF, -0.48, 0.34)
                addTri(shF, -0.08, 0.28, shB, -0.08, 0.38, wristB, -0.45, 0.42)
                addTri(wristF, -0.48, 0.34, tipM, -1.00, 0.20, tipF, -0.95, 0.22)
                addTri(wristF, -0.48, 0.34, tipB, -0.88, 0.26, tipM, -1.00, 0.20)
                addTri(wristF, -0.48, 0.34, wristB, -0.45, 0.42, tipB, -0.88, 0.26)
            }
        }
    }

    // MARK: - J2000 真实亮星星座 + 2,200 颗银道富集恒星场

    public static func buildStarFieldMesh() -> StarFieldMesh {
        var vertices: [SonomaStarVertex] = []
        var indices: [UInt32] = []
        vertices.reserveCapacity(2_300 * 4)
        indices.reserveCapacity(2_300 * 6)

        func addStar(raHours: Float, decDeg: Float, lum: Float, colorTemp: Float, phase: Float) {
            let ra = raHours * (15.0 * .pi / 180.0)
            let dec = decDeg * (.pi / 180.0)
            let dir = SIMD3<Float>(cos(dec) * cos(ra), cos(dec) * sin(ra), sin(dec))
            let eq = SIMD4<Float>(dir.x, dir.y, dir.z, lum)
            let base = UInt32(vertices.count)
            let corners: [SIMD2<Float>] = [[-1, -1], [1, -1], [1, 1], [-1, 1]]
            for c in corners {
                vertices.append(SonomaStarVertex(
                    eqDirAndLum: eq,
                    quadAndColor: SIMD4<Float>(c.x, c.y, colorTemp, phase)
                ))
            }
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }

        // 北半球标志性一等亮星（天狼、织女、大角、五车二、参宿四、参宿七、毕宿五、牛郎、天津四、北极星等）
        let namedBrightStars: [(Float, Float, Float, Float)] = [
            ( 6.752, -16.72, 2.40, 0.92), // Sirius
            (18.615,  38.78, 1.85, 0.90), // Vega
            (14.261,  19.18, 1.82, 0.22), // Arcturus
            ( 5.278,  46.00, 1.78, 0.55), // Capella
            ( 5.242,  -8.20, 1.75, 0.95), // Rigel
            ( 7.655,   5.22, 1.65, 0.68), // Procyon
            ( 5.919,   7.41, 1.62, 0.12), // Betelgeuse
            (19.846,   8.87, 1.55, 0.78), // Altair
            ( 4.599,  16.51, 1.50, 0.18), // Aldebaran
            (20.690,  45.28, 1.48, 0.88), // Deneb
            ( 2.530,  89.26, 1.15, 0.60), // Polaris
            (11.062,  61.75, 1.25, 0.52), // Dubhe
            (13.792,  49.31, 1.28, 0.86), // Alkaid
            ( 0.675,  56.54, 1.20, 0.35), // Schedar (Cassiopeia)
            ( 3.791,  24.11, 1.18, 0.92), // Alcyone (Pleiades)
        ]
        for (idx, s) in namedBrightStars.enumerated() {
            addStar(raHours: s.0, decDeg: s.1, lum: s.2, colorTemp: s.3, phase: Float(idx) * 0.7)
        }

        // 2,200 颗按银道面富集与视星等幂律分布的背景星野
        for i in 0..<2_200 {
            let u1 = SonomaNoise.hash2i(Int32(i), 1, seed: 8001)
            let u2 = SonomaNoise.hash2i(Int32(i), 2, seed: 8017)
            let u3 = SonomaNoise.hash2i(Int32(i), 3, seed: 8039)
            let u4 = SonomaNoise.hash2i(Int32(i), 4, seed: 8053)

            let raHours = u1 * 24.0
            let sinDec = max(-0.999, min(0.999, u2 * 2.0 - 1.0))
            let decDeg = asin(sinDec) * 180.0 / .pi

            // 幂律亮度：绝大多数微暗星点缀天幕，少数中亮星勾勒层次
            let lum = 0.14 + 0.95 * pow(u3, 4.2)
            let temp = u4
            addStar(raHours: raHours, decDeg: decDeg, lum: lum, colorTemp: temp, phase: Float(i) * 0.37)
        }

        return StarFieldMesh(vertices: vertices, indices: indices)
    }
}
