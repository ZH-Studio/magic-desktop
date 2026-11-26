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

    // MARK: - 右侧林谷与远山脊 360 团三维蓬松体积云雾簇（自远而近排序，径向高斯归零彻底杜绝几何壳边拉丝！）

    public static func buildValleyFogMesh() -> FogMesh {
        struct PuffItem {
            let center: SIMD3<Float>
            let radius: Float
            let sunExposure: Float
        }

        var puffs: [PuffItem] = []
        puffs.reserveCapacity(380)

        // 1. 中远景山谷蒸腾雾带 (z ∈ [560, 1380]：位于右侧深墨绿冷杉山壁后方山坳中升腾，绝不刷白前侧暗绿山坡！)
        for i in 0..<105 {
            let u1 = SonomaNoise.hash2i(Int32(i), 11, seed: 2111)
            let u2 = SonomaNoise.hash2i(Int32(i), 23, seed: 2129)
            let u3 = SonomaNoise.hash2i(Int32(i), 37, seed: 2143)
            let u4 = SonomaNoise.hash2i(Int32(i), 53, seed: 2161)

            let z = 560.0 + pow(u1, 0.88) * 820.0
            let minX: Float = 35.0 + (z - 560.0) * 0.06
            let maxX: Float = 540.0 + (z - 560.0) * 0.34
            let x = minX + u2 * (maxX - minX)

            let groundY = SonomaTerrainBuilder.terrainHeight(x: min(x, 660.0), z: min(z, 1340.0))
            let eastClimb = SonomaNoise.smoothstep(85.0, 560.0, x)
            let baseLift: Float = 12.0 + eastClimb * 34.0 + u3 * (26.0 + eastClimb * 32.0)
            let y = groundY + baseLift

            let radius: Float = 68.0 + u4 * 68.0 + eastClimb * 32.0
            let sunExp = min(1.0, max(0.12, 0.25 + eastClimb * 0.45 + u3 * 0.42))
            puffs.append(PuffItem(center: SIMD3<Float>(x, y, z), radius: radius, sunExposure: sunExp))
        }

        // 2. 远景海岸山脉右翼翻越浓雾海 (z ∈ [1320, 2850], 集中在中右至右上 u∈[0.50..0.98], v∈[0.08..0.34]！)
        for i in 0..<78 {
            let u1 = SonomaNoise.hash2i(Int32(i), 17, seed: 2213)
            let u2 = SonomaNoise.hash2i(Int32(i), 31, seed: 2237)
            let u3 = SonomaNoise.hash2i(Int32(i), 47, seed: 2267)
            let u4 = SonomaNoise.hash2i(Int32(i), 61, seed: 2281)

            let z = 1320.0 + u1 * 1550.0
            let x = 40.0 + pow(u2, 0.68) * 1460.0
            let mtnY = SonomaTerrainBuilder.distantMountainHeight(x: x, z: z)
            let eastBoost = SonomaNoise.smoothstep(180.0, 1080.0, x)

            // 雾团精确缠绕在山腰与林谷间 (v∈[0.12..0.38])，右上顶角 v<0.12 完整露出暗灰蓝层云底！
            let y = mtnY - 58.0 + eastBoost * 24.0 + u3 * (26.0 + eastBoost * 20.0)
            let radius: Float = 84.0 + u4 * 82.0 + eastBoost * 32.0
            let sunExp = min(1.0, max(0.18, 0.35 + eastBoost * 0.36 + u3 * 0.38))
            puffs.append(PuffItem(center: SIMD3<Float>(x, y, z), radius: radius, sunExposure: sunExp))
        }

        // 严格按 Z 从远到近排序，确保多层蓬松云团由后向前自然柔和叠合
        puffs.sort { $0.center.z > $1.center.z }

        var vertices: [SonomaFogVertex] = []
        var indices: [UInt32] = []
        vertices.reserveCapacity(puffs.count * 4)
        indices.reserveCapacity(puffs.count * 6)

        let corners: [SIMD2<Float>] = [[-1, -1], [1, -1], [1, 1], [-1, 1]]
        for p in puffs {
            let base = UInt32(vertices.count)
            for c in corners {
                vertices.append(SonomaFogVertex(
                    position: p.center,
                    uv: c,
                    layerWeight: p.sunExposure,
                    edgeFade: p.radius
                ))
            }
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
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

    // MARK: - J2000 真实亮星星座（69 颗导航星表）+ 2,200 颗银道富集恒星场

    public static func buildStarFieldMesh() -> StarFieldMesh {
        var vertices: [SonomaStarVertex] = []
        var indices: [UInt32] = []
        vertices.reserveCapacity(2_350 * 4)
        indices.reserveCapacity(2_350 * 6)

        func addStar(eqDir: SIMD3<Float>, lum: Float, colorTemp: Float, phase: Float) {
            let dir = simd_normalize(eqDir)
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

        func addStar(raHours: Float, decDeg: Float, lum: Float, colorTemp: Float, phase: Float) {
            let ra = raHours * (15.0 * .pi / 180.0)
            let dec = decDeg * (.pi / 180.0)
            let dir = SIMD3<Float>(cos(dec) * cos(ra), cos(dec) * sin(ra), sin(dec))
            addStar(eqDir: dir, lum: lum, colorTemp: colorTemp, phase: phase)
        }

        // J2000 69 颗全天主要亮星与导航星座（Yale Bright Star Catalog 实测 RA_deg / Dec_deg / Vmag / B-V 色指数）
        let namedBrightStars: [(raDeg: Float, decDeg: Float, vMag: Float, bv: Float)] = [
            // 小熊座（Polaris, Kochab, Pherkad）
            ( 37.95,  89.26,  1.98,  0.60), (222.68,  74.16,  2.08,  1.47), (230.18,  71.83,  3.05,  0.06),
            // 大熊座（北斗七星 Big Dipper：天枢、天璇、天玑、天权、玉衡、开阳、瑶光）
            (165.93,  61.75,  1.79,  1.07), (165.46,  56.38,  2.37, -0.02), (178.46,  53.69,  2.44,  0.00),
            (183.86,  57.03,  3.31,  0.08), (193.51,  55.96,  1.77, -0.02), (200.98,  54.93,  2.27,  0.02),
            (206.89,  49.31,  1.86, -0.19),
            // 仙后座（标志性 W 五星）
            (  2.29,  59.15,  2.27,  0.34), ( 10.13,  56.54,  2.23,  1.17), ( 14.18,  60.72,  2.47, -0.15),
            ( 21.45,  60.24,  2.68,  0.13), ( 28.60,  63.67,  3.37, -0.15),
            // 夏季大三角与天鹅座北十字（Vega, Altair, Deneb, Sadr, Albireo, Delta Cyg, Gienah）
            (279.23,  38.78,  0.03,  0.00), (297.70,   8.87,  0.77,  0.22), (310.36,  45.28,  1.25,  0.09),
            (305.56,  40.26,  2.20,  0.67), (292.68,  27.96,  3.08,  1.13), (296.24,  45.13,  2.87, -0.03),
            (311.55,  33.97,  2.46,  1.03),
            // 飞马座秋季四边形与仙女座星链（Alpheratz, Mirach, Almach, Markab, Scheat, Algenib）
            (  2.10,  29.09,  2.06, -0.11), ( 17.43,  35.62,  2.06,  1.58), ( 30.97,  42.33,  2.26,  1.37),
            (346.19,  15.21,  2.49, -0.04), (345.94,  28.08,  2.42,  1.67), (  3.31,  15.18,  2.83, -0.23),
            // 英仙座与御夫座（Mirfak, Algol, Capella, Menkalinan, Hassaleh）
            ( 51.08,  49.86,  1.79,  0.48), ( 47.04,  40.96,  2.12, -0.05), ( 79.17,  45.99,  0.08,  0.80),
            ( 89.88,  44.95,  1.90,  0.02), ( 74.25,  33.17,  2.69,  1.53),
            // 金牛座与昴星团七姊妹（Aldebaran, Elnath, Alcyone 簇）
            ( 68.98,  16.51,  0.85,  1.54), ( 81.57,  28.61,  1.65, -0.13), ( 56.87,  24.11,  2.87, -0.09),
            ( 57.29,  24.05,  3.63, -0.08), ( 56.22,  24.11,  3.70, -0.11),
            // 猎户座璀璨群星（Betelgeuse, Rigel, Bellatrix, Alnilam, Alnitak, Mintaka, Saiph）
            ( 88.79,   7.41,  0.42,  1.85), ( 78.63,  -8.20,  0.13, -0.03), ( 81.28,   6.35,  1.64, -0.22),
            ( 84.05,  -1.20,  1.70, -0.19), ( 85.19,  -1.94,  1.77, -0.21), ( 83.00,  -0.30,  2.23, -0.20),
            ( 86.94,  -9.67,  2.06, -0.17),
            // 大犬座、小犬座与双子座（Sirius, Adhara, Wezen, Procyon, Castor, Pollux, Alhena）
            (101.29, -16.72, -1.46,  0.00), (104.66, -28.97,  1.50, -0.21), (107.10, -26.39,  1.84,  0.67),
            (114.83,   5.22,  0.34,  0.42), (113.65,  31.89,  1.58,  0.03), (116.33,  28.03,  1.14,  1.00),
            ( 99.43,  16.40,  1.93,  0.00),
            // 狮子座、牧夫座与室女座（Regulus, Denebola, Algieba, Arcturus, Spica, Alphecca）
            (152.09,  11.97,  1.35, -0.11), (177.26,  14.57,  2.14,  0.09), (154.99,  19.84,  2.08,  1.15),
            (213.92,  19.18, -0.05,  1.23), (201.30, -11.16,  0.97, -0.23), (233.67,  26.71,  2.23, -0.02),
            // 天蝎座、人马座与南鱼座（Antares, Dschubba, Shaula, Kaus Australis, Nunki, Fomalhaut）
            (247.35, -26.43,  1.06,  1.83), (240.08, -22.62,  2.32, -0.12), (263.40, -37.10,  1.63, -0.22),
            (276.04, -34.38,  1.85, -0.03), (283.82, -26.30,  2.02, -0.22), (344.41, -29.62,  1.16,  0.09),
            // 白羊、鲸鱼、天龙、武仙与飞马座导航星（Hamal, Diphda, Eltanin, Kornephoros, Enif）
            ( 31.79,  23.46,  2.00,  1.15), ( 10.90, -17.99,  2.02,  1.02), (269.15,  51.49,  2.23,  1.52),
            (247.55,  21.49,  2.77,  0.94), (326.05,   9.88,  2.39,  1.52),
        ]
        for (idx, s) in namedBrightStars.enumerated() {
            let flux = pow(Float(2.512), max(-2.5, min(2.5, 1.5 - s.vMag)))
            let lum = min(2.75, max(0.65, 0.70 + 0.68 * pow(max(flux, 0.05), 0.58)))
            let colorTemp: Float
            if s.bv <= 0.0 {
                colorTemp = 0.5 + min(1.0, max(0.0, -s.bv / 0.25)) * 0.5
            } else {
                colorTemp = 0.5 - min(1.0, max(0.0, s.bv / 1.85)) * 0.5
            }
            addStar(raHours: s.raDeg / 15.0, decDeg: s.decDeg, lum: lum, colorTemp: colorTemp, phase: Float(idx) * 0.7)
        }

        // IAU 银道坐标系（用于 700 颗银道富集星野；其余 1,500 颗均匀全天分布）
        let galZ = SIMD3<Float>(-0.867666, -0.198076,  0.455984)
        let galX = SIMD3<Float>(-0.054876, -0.873437, -0.483835)
        let galY = simd_normalize(simd_cross(galZ, galX))

        // 2,200 颗按银道面富集与视星等幂律分布的背景星野
        for i in 0..<2_200 {
            let u1 = SonomaNoise.hash2i(Int32(i), 1, seed: 8001)
            let u2 = SonomaNoise.hash2i(Int32(i), 2, seed: 8017)
            let u3 = SonomaNoise.hash2i(Int32(i), 3, seed: 8039)
            let u4 = SonomaNoise.hash2i(Int32(i), 4, seed: 8053)

            // 幂律亮度：绝大多数微暗星点缀天幕，少数中亮星勾勒层次
            let lum = 0.14 + 0.95 * pow(u3, 4.2)
            let temp = u4

            if i < 700 {
                // 银道带高斯集中（|sin b| < ~0.25，沿银河带形成丰富星点层）
                let u5 = SonomaNoise.hash2i(Int32(i), 5, seed: 8069)
                let galLon = u1 * 2.0 * .pi
                let z1 = max(1e-4, u2), z2 = u5
                let gauss = sqrt(-2.0 * log(z1)) * cos(2.0 * .pi * z2)
                let sinB = max(-0.98, min(0.98, gauss * 0.12))
                let cosB = sqrt(max(0.0, 1.0 - sinB * sinB))
                let eqDir = simd_normalize(
                    galX * (cosB * cos(galLon)) +
                    galY * (cosB * sin(galLon)) +
                    galZ * sinB
                )
                addStar(eqDir: eqDir, lum: lum, colorTemp: temp, phase: Float(i) * 0.37)
            } else {
                let raHours = u1 * 24.0
                let sinDec = max(-0.999, min(0.999, u2 * 2.0 - 1.0))
                let decDeg = asin(sinDec) * 180.0 / .pi
                addStar(raHours: raHours, decDeg: decDeg, lum: lum, colorTemp: temp, phase: Float(i) * 0.37)
            }
        }

        return StarFieldMesh(vertices: vertices, indices: indices)
    }
}
