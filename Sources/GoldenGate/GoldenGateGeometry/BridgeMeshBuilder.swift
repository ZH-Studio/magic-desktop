import Foundation
import simd

/// 4K 特写级金门大桥主体 3D 精细建模：
/// - Art Deco 多室翼箱退台塔柱（Cellular Stepped Shafts）+ 双层防撞护舷墩座（Fender Ring & Fluted Pier）
/// - 四道带内弧腋角与竖向凹格的门式横梁（Haunched Art Deco Portal Struts）+ 塔冠鞍罩
/// - 塔下双层巨型 X 交叉钢撑 + 纤细高密度双侧镂空 Warren 加劲桁架 + 底部横向平联交叉网
/// - 连续鲜亮桥面边梁 + 鹅颈悬挑路灯杆 + 双管悬链主缆与双股并列细吊索（带索夹）
public enum BridgeMeshBuilder {

    public static let deckTopY: Float = 67.0
    public static let deckTrussDepth: Float = 7.4
    public static let towerTopY: Float = 227.0
    public static let deckHalfWidth: Float = 13.5
    public static let northTowerZ: Float = 1280.0
    public static let southDeckEndZ: Float = -343.0   // 主悬索边跨止于 Pylon S1，S1 以南由 FortPointMeshBuilder 精密衔接
    public static let northDeckEndZ: Float = 1980.0

    public static func build() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator(reserveVertices: 96_000, reserveIndices: 288_000)
        buildTower(&m, towerZ: 0.0, detailed: true)
        buildTower(&m, towerZ: northTowerZ, detailed: false)
        buildDeckSpan(&m, z0: southDeckEndZ, z1: 0.0, panelStep: 9.5, withLamps: true)
        buildDeckSpan(&m, z0: 0.0, z1: northTowerZ, panelStep: 12.8, withLamps: true)
        buildDeckSpan(&m, z0: northTowerZ, z1: northDeckEndZ, panelStep: 16.0, withLamps: false)
        buildCablesAndSuspenders(&m)
        return (m.vertices, m.indices)
    }

    // MARK: - Art Deco 多室阶梯收分双塔

    private static func buildTower(_ m: inout MeshAccumulator, towerZ: Float, detailed: Bool) {
        // 1. 海面贴水宽阔防撞护舷环（Fender Ring，图 1 南塔脚下水平延伸的低矮灰白防撞平台！）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(0, -3.5, towerZ),
            bottomHalfExtent: SIMD2<Float>(30.0, 44.0),
            topY: 2.3,
            topHalfExtent: SIMD2<Float>(28.5, 42.0),
            material: .concretePylon,
            uvScale: 0.03,
            bottomAO: 0.50, topAO: 0.85
        )
        // 2. 上层米灰混凝土塔座（带竖向凹肋，y = 2.3..11.2m）
        for lx in [-13.5, 13.5] as [Float] {
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(lx, 2.3, towerZ),
                bottomHalfExtent: SIMD2<Float>(7.2, 11.2),
                topY: 11.2,
                topHalfExtent: SIMD2<Float>(6.6, 10.2),
                material: .concretePylon,
                uvScale: 0.04,
                bottomAO: 0.68, topAO: 0.92
            )
        }
        // 连接两塔座的低横台
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(0, 2.3, towerZ),
            bottomHalfExtent: SIMD2<Float>(13.5, 7.6),
            topY: 7.2,
            topHalfExtent: SIMD2<Float>(13.5, 7.2),
            material: .concretePylon,
            uvScale: 0.04,
            bottomAO: 0.62, topAO: 0.85
        )

        // 3. 多室阶梯收分钢塔柱（中央核心箱 + 前后退台翼箱，塑造真实 Art Deco 竖向阴影棱线！）
        let tiers: [(y0: Float, y1: Float, coreX: Float, coreZ: Float, wingX: Float, wingZ: Float)] = [
            ( 11.2,  67.0, 3.6, 5.2, 2.6, 8.8),
            ( 67.0, 108.0, 3.4, 4.8, 2.4, 7.6),
            (108.0, 148.0, 3.2, 4.4, 2.1, 6.5),
            (148.0, 188.0, 3.0, 4.0, 1.8, 5.4),
            (188.0, 227.0, 2.8, 3.6, 1.5, 4.3),
        ]

        for lx in [-13.5, 13.5] as [Float] {
            for t in tiers {
                // 中央贯通核心钢箱
                m.addTaperedBox(
                    centerBottom: SIMD3<Float>(lx, t.y0, towerZ),
                    bottomHalfExtent: SIMD2<Float>(t.coreX, t.coreZ),
                    topY: t.y1,
                    topHalfExtent: SIMD2<Float>(t.coreX * 0.97, t.coreZ * 0.96),
                    material: .steelOrange,
                    uvScale: 0.06,
                    bottomAO: 0.68, topAO: 0.96
                )
                // 南北两侧退台翼箱（比核心箱窄，交界退台凹槽处压深 AO 塑造厚重钢铁折面阴影！）
                m.addTaperedBox(
                    centerBottom: SIMD3<Float>(lx, t.y0, towerZ),
                    bottomHalfExtent: SIMD2<Float>(t.wingX, t.wingZ),
                    topY: t.y1 - 0.6,
                    topHalfExtent: SIMD2<Float>(t.wingX * 0.96, t.wingZ * 0.94),
                    material: .steelOrange,
                    uvScale: 0.06,
                    bottomAO: 0.56, topAO: 0.88
                )
                // 每级退台顶部的重型水平钢压檐法兰（Horizontal Strut Cap Flange）
                m.addTaperedBox(
                    centerBottom: SIMD3<Float>(lx, t.y1 - 0.85, towerZ),
                    bottomHalfExtent: SIMD2<Float>(t.coreX + 0.22, t.wingZ * 0.95),
                    topY: t.y1,
                    topHalfExtent: SIMD2<Float>(t.coreX + 0.16, t.wingZ * 0.93),
                    material: .steelOrange,
                    uvScale: 0.08,
                    bottomAO: 0.52, topAO: 0.98
                )
                if detailed {
                    // 西立面竖向 Art Deco 凸肋条
                    for dz in [-t.coreZ * 0.55, 0.0, t.coreZ * 0.55] {
                        m.addTaperedBox(
                            centerBottom: SIMD3<Float>(lx - t.coreX - 0.18, t.y0, towerZ + dz),
                            bottomHalfExtent: SIMD2<Float>(0.24, 0.42),
                            topY: t.y1,
                            topHalfExtent: SIMD2<Float>(0.22, 0.38),
                            material: .steelOrange,
                            uvScale: 0.08,
                            bottomAO: 0.85, topAO: 1.0,
                            includeTopCap: false
                        )
                    }
                }
            }

            // 塔顶主缆鞍罩（圆拱阶梯顶冠，y = 227..231.5m）
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(lx, towerTopY, towerZ),
                bottomHalfExtent: SIMD2<Float>(2.2, 3.4),
                topY: towerTopY + 3.8,
                topHalfExtent: SIMD2<Float>(1.4, 2.2),
                material: .steelOrange,
                uvScale: 0.08,
                bottomAO: 0.92, topAO: 1.0
            )
            // 塔顶红色航空障碍灯
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(lx, towerTopY + 3.8, towerZ),
                bottomHalfExtent: SIMD2<Float>(0.65, 0.65),
                topY: towerTopY + 5.2,
                topHalfExtent: SIMD2<Float>(0.45, 0.45),
                material: .beaconRed,
                uvScale: 0.5
            )
        }

        // 4. 四道带内凹弧形腋角（Haunched Portal Brackets）与竖格装饰的门式横梁！
        let portals: [(yc: Float, halfH: Float, zHalf: Float, haunch: Float)] = [
            ( 98.0, 4.4, 4.6, 5.8),
            (138.0, 4.1, 4.1, 5.2),
            (178.0, 3.8, 3.6, 4.6),
            (217.5, 4.6, 3.3, 4.4),
        ]
        for p in portals {
            // 主横梁盒
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(0, p.yc - p.halfH, towerZ),
                bottomHalfExtent: SIMD2<Float>(11.2, p.zHalf),
                topY: p.yc + p.halfH,
                topHalfExtent: SIMD2<Float>(11.2, p.zHalf),
                material: .steelOrange,
                uvScale: 0.06,
                bottomAO: 0.78, topAO: 0.98
            )
            // 四角内弧过渡斜腋梁（消除死板直角框，精确还原图 1 塔门四角圆润折角！）
            let innerX: Float = 10.6
            for sx in [-Float(1.0), Float(1.0)] {
                // 下腋角
                m.addBeam(
                    from: SIMD3<Float>(sx * innerX, p.yc - p.halfH - p.haunch, towerZ),
                    to:   SIMD3<Float>(sx * (innerX - p.haunch * 0.82), p.yc - p.halfH + 0.4, towerZ),
                    width: p.zHalf * 1.65, depth: 2.1, material: .steelOrange, ao: 0.75
                )
                // 上腋角（顶层门框下缘有腋角，上缘平齐塔冠）
                if p.yc < 210.0 {
                    m.addBeam(
                        from: SIMD3<Float>(sx * innerX, p.yc + p.halfH + p.haunch * 0.75, towerZ),
                        to:   SIMD3<Float>(sx * (innerX - p.haunch * 0.70), p.yc + p.halfH - 0.4, towerZ),
                        width: p.zHalf * 1.65, depth: 1.9, material: .steelOrange, ao: 0.80
                    )
                }
            }
            // 横梁南/北立面的 Art Deco 竖向凹格压条
            if detailed {
                for gx in stride(from: -8.0 as Float, through: 8.0, by: 3.2) {
                    m.addTaperedBox(
                        centerBottom: SIMD3<Float>(gx, p.yc - p.halfH + 0.5, towerZ - p.zHalf - 0.18),
                        bottomHalfExtent: SIMD2<Float>(0.32, 0.22),
                        topY: p.yc + p.halfH - 0.5,
                        topHalfExtent: SIMD2<Float>(0.32, 0.22),
                        material: .steelOrange,
                        uvScale: 0.1, bottomAO: 0.7, topAO: 0.9, includeTopCap: false
                    )
                }
            }
        }

        // 5. 桥面下双层巨型 X 交叉支撑（连接东西两肢，杆件比例紧致有力）
        let braceLevels: [(Float, Float)] = [(12.0, 35.5), (35.5, deckTopY - deckTrussDepth - 0.5)]
        for (yA, yB) in braceLevels {
            m.addBeam(from: SIMD3<Float>(-11.5, yB, towerZ), to: SIMD3<Float>(11.5, yB, towerZ),
                      width: 1.5, depth: 1.4, material: .steelOrange, ao: 0.78)
            m.addBeam(from: SIMD3<Float>(-11.2, yA, towerZ), to: SIMD3<Float>(11.2, yB, towerZ),
                      width: 1.7, depth: 1.5, material: .steelOrange, ao: 0.82)
            m.addBeam(from: SIMD3<Float>( 11.2, yA, towerZ), to: SIMD3<Float>(-11.2, yB, towerZ),
                      width: 1.7, depth: 1.5, material: .steelOrange, ao: 0.82)
        }
    }

    // MARK: - 精密纤细加劲桁架桥面（告别粗木条，还原工业蕾丝细节）

    public static func buildDeckSpan(
        _ m: inout MeshAccumulator,
        z0: Float,
        z1: Float,
        panelStep: Float,
        withLamps: Bool,
        yOffset0: Float = 0.0,
        yOffset1: Float = 0.0
    ) {
        let length = z1 - z0
        let nPanels = max(1, Int(round(length / panelStep)))
        let dz = length / Float(nPanels)

        for i in 0..<nPanels {
            let t0 = Float(i) / Float(nPanels)
            let t1 = Float(i + 1) / Float(nPanels)
            let za = z0 + Float(i) * dz
            let zb = za + dz
            let yaTop = deckTopY + yOffset0 + (yOffset1 - yOffset0) * t0
            let ybTop = deckTopY + yOffset0 + (yOffset1 - yOffset0) * t1
            let yaBot = yaTop - deckTrussDepth
            let ybBot = ybTop - deckTrussDepth

            for sideX in [-deckHalfWidth, deckHalfWidth] as [Float] {
                // 西侧外立面受天光与海面反光更通透，东侧内弦杆与桥底深藏在桥面板阴影笼中（消除塑料透亮感！）
                let sideCavity: Float = sideX < 0 ? 1.0 : 0.62
                let a = SIMD3<Float>(sideX, yaTop - 0.9, za)
                let b = SIMD3<Float>(sideX, ybTop - 0.9, zb)
                let c = SIMD3<Float>(sideX, ybBot, zb)
                let d = SIMD3<Float>(sideX, yaBot, za)

                // 重工业工字钢弦杆与腹杆 + 桁架节点铆接连接钢板（Gusset Plates）
                m.addBeam(from: a, to: b, width: 0.68, depth: 0.76, material: .steelOrange, ao: 0.82 * sideCavity)
                m.addBeam(from: d, to: c, width: 0.62, depth: 0.68, material: .steelOrange, ao: 0.56 * sideCavity)
                m.addBeam(from: d, to: a, width: 0.46, depth: 0.52, material: .steelOrange, ao: 0.62 * sideCavity)
                if i % 2 == 0 {
                    m.addBeam(from: a, to: c, width: 0.44, depth: 0.48, material: .steelOrange, ao: 0.58 * sideCavity)
                } else {
                    m.addBeam(from: d, to: b, width: 0.44, depth: 0.48, material: .steelOrange, ao: 0.58 * sideCavity)
                }
                // 真实钢桁架上下弦铆接节点板（Gusset Plate，打破细塑料棍感，赋予重型机械铆接体量！）
                if za < 420.0 {
                    m.addTaperedBox(
                        centerBottom: SIMD3<Float>(sideX, yaBot - 0.12, za),
                        bottomHalfExtent: SIMD2<Float>(0.36, 0.78),
                        topY: yaBot + 1.05,
                        topHalfExtent: SIMD2<Float>(0.36, 0.52),
                        material: .steelOrange, uvScale: 0.12,
                        bottomAO: 0.48 * sideCavity, topAO: 0.64 * sideCavity, includeTopCap: false
                    )
                    m.addTaperedBox(
                        centerBottom: SIMD3<Float>(sideX, yaTop - 1.85, za),
                        bottomHalfExtent: SIMD2<Float>(0.36, 0.55),
                        topY: yaTop - 0.65,
                        topHalfExtent: SIMD2<Float>(0.36, 0.82),
                        material: .steelOrange, uvScale: 0.12,
                        bottomAO: 0.58 * sideCavity, topAO: 0.78 * sideCavity, includeTopCap: false
                    )
                }
            }

            // 底部横向联结梁与平面交叉斜撑（深藏桥底阴影内腔，压低 AO 形成真实深邃钢铁腹腔！）
            m.addBeam(
                from: SIMD3<Float>(-deckHalfWidth, yaBot, za),
                to:   SIMD3<Float>( deckHalfWidth, yaBot, za),
                width: 0.48, depth: 0.55, material: .steelOrange, ao: 0.30
            )
            // 桥面板下紧贴的横向重型工字钢横梁（Floorbeams）
            m.addBeam(
                from: SIMD3<Float>(-deckHalfWidth, yaTop - 1.05, za),
                to:   SIMD3<Float>( deckHalfWidth, yaTop - 1.05, za),
                width: 0.52, depth: 0.75, material: .steelOrange, ao: 0.24
            )
            if i % 2 == 0 {
                m.addBeam(
                    from: SIMD3<Float>(-deckHalfWidth, yaBot, za),
                    to:   SIMD3<Float>( deckHalfWidth, ybBot, zb),
                    width: 0.32, depth: 0.32, material: .steelOrange, ao: 0.26
                )
            } else {
                m.addBeam(
                    from: SIMD3<Float>( deckHalfWidth, yaBot, za),
                    to:   SIMD3<Float>(-deckHalfWidth, ybBot, zb),
                    width: 0.32, depth: 0.32, material: .steelOrange, ao: 0.26
                )
            }
        }

        // 连续鲜亮红橙色桥面外侧实心边梁（Side Curb Fascia，图 1 桥面上沿最醒目的亮红边带！）
        let yStart = deckTopY + yOffset0
        let yEnd   = deckTopY + yOffset1
        for sideX in [-deckHalfWidth - 0.25, deckHalfWidth + 0.25] as [Float] {
            let nx: Float = sideX < 0 ? -1.0 : 1.0
            m.addQuad(
                SIMD3<Float>(sideX, yStart - 1.15, z0),
                SIMD3<Float>(sideX, yEnd   - 1.15, z1),
                SIMD3<Float>(sideX, yEnd   + 0.35, z1),
                SIMD3<Float>(sideX, yStart + 0.35, z0),
                normal: SIMD3<Float>(nx, 0, 0),
                uvScale: 0.08,
                material: .steelOrange,
                ao0: 0.95, ao1: 0.95, ao2: 1.0, ao3: 1.0
            )
            // 上方人行道通透护栏顶扶手
            m.addTube(
                from: SIMD3<Float>(sideX, yStart + 1.55, z0),
                to:   SIMD3<Float>(sideX, yEnd   + 1.55, z1),
                radius: 0.11, sides: 4, material: .steelOrange, ao: 0.96
            )
        }

        // 桥面板（顶面与深暗底面阴影盖板）
        m.addQuad(
            SIMD3<Float>(-deckHalfWidth, yStart, z0),
            SIMD3<Float>(-deckHalfWidth, yEnd,   z1),
            SIMD3<Float>( deckHalfWidth, yEnd,   z1),
            SIMD3<Float>( deckHalfWidth, yStart, z0),
            normal: SIMD3<Float>(0, 1, 0), uvScale: 0.05, material: .roadwayDeck
        )
        m.addQuad(
            SIMD3<Float>(-deckHalfWidth, yStart - 0.6, z0),
            SIMD3<Float>( deckHalfWidth, yStart - 0.6, z0),
            SIMD3<Float>( deckHalfWidth, yEnd   - 0.6, z1),
            SIMD3<Float>(-deckHalfWidth, yEnd   - 0.6, z1),
            normal: SIMD3<Float>(0, -1, 0), uvScale: 0.05, material: .roadwayDeck,
            ao0: 0.35, ao1: 0.35, ao2: 0.35, ao3: 0.35
        )

        // 高挑鹅颈悬挑路灯杆（图 1 桥面两侧清晰立起的细长灯杆与向内弯臂！）
        if withLamps {
            let lampSpacing: Float = 42.0
            var lz = z0 + 18.0
            while lz < z1 - 12.0 {
                let lt = (lz - z0) / max(length, 1.0)
                let ly = yStart + (yEnd - yStart) * lt
                for sideX in [-deckHalfWidth + 0.3, deckHalfWidth - 0.3] as [Float] {
                    let inward: Float = sideX < 0 ? 1.8 : -1.8
                    let pBase = SIMD3<Float>(sideX, ly + 0.3, lz)
                    let pKnee = SIMD3<Float>(sideX, ly + 8.8, lz)
                    let pTip  = SIMD3<Float>(sideX + inward, ly + 9.4, lz)
                    m.addTube(from: pBase, to: pKnee, radius: 0.13, sides: 5, material: .steelOrange, ao: 0.92)
                    m.addTube(from: pKnee, to: pTip,  radius: 0.10, sides: 4, material: .steelOrange, ao: 0.95)
                    m.addTaperedBox(
                        centerBottom: pTip - SIMD3<Float>(0, 0.22, 0),
                        bottomHalfExtent: SIMD2<Float>(0.38, 0.24),
                        topY: pTip.y + 0.12,
                        topHalfExtent: SIMD2<Float>(0.30, 0.18),
                        material: .bridgeLampWarm, uvScale: 1.0
                    )
                }
                lz += lampSpacing
            }
        }
    }

    // MARK: - 双管悬链主缆与双股并列细吊索

    public static func cableY(atZ z: Float) -> Float {
        if z >= 0 && z <= northTowerZ {
            let u = z / northTowerZ
            return 228.5 - 157.5 * 4.0 * u * (1.0 - u)
        }
        if z < 0 {
            if z >= -343.0 {
                let u = (-z) / 343.0
                return 79.2 + (228.5 - 79.2) * pow(1.0 - u, 1.72)
            } else {
                let t = min((-z - 343.0) / 145.0, 1.0)
                return 79.2 - 36.0 * t
            }
        }
        let u = min((z - northTowerZ) / (northDeckEndZ - northTowerZ), 1.0)
        return 76.0 + (228.5 - 76.0) * pow(1.0 - u, 1.72)
    }

    private static func buildCablesAndSuspenders(_ m: inout MeshAccumulator) {
        let cableXs: [Float] = [-13.2, 13.2]
        let spans: [(Float, Float, Float)] = [(-475.0, 0.0, 8.0), (0.0, northTowerZ, 12.0), (northTowerZ, northDeckEndZ, 16.0)]
        for (z0, z1, step) in spans {
            var z = z0
            while z < z1 {
                let zb = min(z + step, z1)
                for cx in cableXs {
                    m.addTube(
                        from: SIMD3<Float>(cx, cableY(atZ: z),  z),
                        to:   SIMD3<Float>(cx, cableY(atZ: zb), zb),
                        radius: 0.48, sides: 8, material: .cableSteel, ao: 1.0
                    )
                }
                z = zb
            }
        }

        // 双股细吊索 + 主缆索夹（Cable Bands，每隔 15.24m 一对精致细钢丝绳！）
        let suspenderRanges: [(Float, Float)] = [(-330.0, -12.0), (12.0, northTowerZ - 12.0), (northTowerZ + 14.0, northDeckEndZ - 20.0)]
        for (s0, s1) in suspenderRanges {
            var z = s0
            while z <= s1 {
                let cy = cableY(atZ: z)
                if cy > deckTopY + 1.8 {
                    for cx in cableXs {
                        // 主缆索夹小套筒
                        m.addTaperedBox(
                            centerBottom: SIMD3<Float>(cx, cy - 0.55, z),
                            bottomHalfExtent: SIMD2<Float>(0.58, 0.45),
                            topY: cy + 0.55,
                            topHalfExtent: SIMD2<Float>(0.58, 0.45),
                            material: .steelOrange, uvScale: 0.3
                        )
                        // 前后双股细吊索（半径 0.065m，纤细真实！）
                        for dz in [-0.28, 0.28] as [Float] {
                            m.addTube(
                                from: SIMD3<Float>(cx, cy - 0.3, z + dz),
                                to:   SIMD3<Float>(cx, deckTopY + 0.2, z + dz),
                                radius: 0.065, sides: 4, material: .cableSteel, ao: 0.95
                            )
                        }
                    }
                }
                z += 15.24
            }
        }
    }
}
