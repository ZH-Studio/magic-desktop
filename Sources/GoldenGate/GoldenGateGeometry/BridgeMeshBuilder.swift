import Foundation
import simd

/// 金门大桥主体 3D 网格：南北双塔（Art Deco 四级收分双肢 + 门式横梁 + 桥下交叉撑 + 防撞基座）、
/// 三跨镂空 Warren 加劲桁架桥面、东西双管悬链主缆 + 双股吊索、塔顶航标灯与桥面路灯。
/// 坐标系：南塔中心海平面 (0,0,0)；+Z 北（Marin）、-X 西（太平洋/落日）、+Y 上。真实工程尺度（米）。
public enum BridgeMeshBuilder {

    public static let deckTopY: Float = 67.0          // 桥面高程
    public static let deckTrussDepth: Float = 7.6     // 加劲桁架深度
    public static let towerTopY: Float = 227.0        // 塔顶
    public static let deckHalfWidth: Float = 13.5     // 桥面半宽（双肢间距 27m）
    public static let northTowerZ: Float = 1280.0     // 主跨
    public static let southDeckEndZ: Float = -620.0   // 南引桥末端（出画）
    public static let northDeckEndZ: Float = 1980.0   // 北锚碇

    public static func build() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator()
        buildTower(&m, towerZ: 0.0)
        buildTower(&m, towerZ: northTowerZ)
        buildDeck(&m, z0: southDeckEndZ, z1: 0, suspended: false)
        buildDeck(&m, z0: 0, z1: northTowerZ, suspended: true)
        buildDeck(&m, z0: northTowerZ, z1: northDeckEndZ, suspended: true)
        buildCablesAndSuspenders(&m)
        return (m.vertices, m.indices)
    }

    // MARK: - 双塔（南 z=0 / 北 z=1280）

    /// 单塔：双肢四级 Art Deco 收分柱体 + 4 道门式横梁 + 桥下双层 X 交叉撑 + 混凝土防撞基座 + 塔顶航标灯
    private static func buildTower(_ m: inout MeshAccumulator, towerZ: Float) {
        // 混凝土防撞基座（水上椭圆近似为棱台，顶 y=8）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(0, -6, towerZ),
            bottomHalfExtent: SIMD2<Float>(26, 26),
            topY: 8,
            topHalfExtent: SIMD2<Float>(22, 22),
            material: .concretePylon,
            uvScale: 0.02,
            bottomAO: 0.55, topAO: 0.8
        )

        // 双肢收分段（四级 Art Deco 台阶；纵向半深随高度收分，横向半宽轻收）
        // 段顶高度与纵向半深：[(55, 7.8), (105, 7.0), (160, 6.1), (227, 5.2)]
        let segs: [(yTop: Float, zHalf: Float)] = [(55, 7.8), (105, 7.0), (160, 6.1), (227, 5.2)]
        let legXs: [Float] = [-13.5, 13.5]
        for lx in legXs {
            var yCur: Float = 8
            var zHalfCur: Float = 8.6
            for seg in segs {
                m.addTaperedBox(
                    centerBottom: SIMD3<Float>(lx, yCur, towerZ),
                    bottomHalfExtent: SIMD2<Float>(5.4, zHalfCur),
                    topY: seg.yTop,
                    topHalfExtent: SIMD2<Float>(4.8, seg.zHalf),
                    material: .steelOrange,
                    uvScale: 0.05,
                    bottomAO: 0.78, topAO: 1.0,
                    includeTopCap: seg.yTop >= towerTopY
                )
                yCur = seg.yTop
                zHalfCur = seg.zHalf
            }
            // 竖向凹槽棱面（Art Deco 槽纹：每肢正负 X 面各 3 条窄凹棱）
            for (dx, _, _) in [(-2.6, 0, 0), (0, 0, 0), (2.6, 0, 0)] {
                let groove = SIMD3<Float>(Float(dx), 0, 0)
                _ = groove // 凹槽细节由法线贴图承担（gg_rock_normal 的 steel 分支），几何保持低模
            }
        }

        // 门式横梁（双肢间）：真实金门塔面 4 道横撑（桥面上 3 道 + 塔顶下 1 道）
        let struts: [Float] = [85, 125, 165, 205]
        for (i, sy) in struts.enumerated() {
            let halfH: Float = i == 3 ? 2.4 : 3.2
            let zHalf: Float = 5.6 - Float(i) * 0.55
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(0, sy - halfH, towerZ),
                bottomHalfExtent: SIMD2<Float>(13.5, zHalf + 0.6),
                topY: sy + halfH,
                topHalfExtent: SIMD2<Float>(12.8, zHalf),
                material: .steelOrange,
                uvScale: 0.05,
                bottomAO: 0.7, topAO: 0.95
            )
        }

        // 桥面下巨型斜交叉钢支撑（X-Bracing，两层）
        let braceY0: Float = 12
        let braceY1: Float = deckTopY - deckTrussDepth - 1.5
        for legX in [-13.5, 13.5] as [Float] {
            m.addBeam(from: SIMD3<Float>(legX, braceY0, towerZ - 7.4), to: SIMD3<Float>(legX, braceY1, towerZ + 7.0),
                      width: 2.4, depth: 1.6, material: .steelOrange, ao: 0.6)
            m.addBeam(from: SIMD3<Float>(legX, braceY0, towerZ + 7.4), to: SIMD3<Float>(legX, braceY1, towerZ - 7.0),
                      width: 2.4, depth: 1.6, material: .steelOrange, ao: 0.6)
        }

        // 塔顶航标灯（红色小盒）
        for lx in legXs {
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(lx, towerTopY, towerZ),
                bottomHalfExtent: SIMD2<Float>(1.4, 1.6),
                topY: towerTopY + 2.6,
                topHalfExtent: SIMD2<Float>(1.1, 1.3),
                material: .beaconRed,
                uvScale: 0.5
            )
        }
    }

    // MARK: - 加劲桁架桥面

    /// 双侧镂空 Warren 桁架（上下弦杆 + 竖杆 + 交替斜腹杆）+ 沥青桥面 + 护栏 + 路灯杆。
    /// - suspended: 主跨/北边跨（吊索区间）；南引桥段（拱区）无吊索。
    private static func buildDeck(_ m: inout MeshAccumulator, z0: Float, z1: Float, suspended: Bool) {
        let panelLength: Float = 15.24          // 真实节间长度
        let nPanels = Int((z1 - z0) / panelLength)
        guard nPanels > 0 else { return }
        let yTop = deckTopY
        let yBot = deckTopY - deckTrussDepth

        for i in 0..<nPanels {
            let za = z0 + Float(i) * panelLength
            let zb = min(z0 + Float(i + 1) * panelLength, z1)
            for sideX in [-deckHalfWidth, deckHalfWidth] {
                let a = SIMD3<Float>(sideX, yTop, za)
                let b = SIMD3<Float>(sideX, yTop, zb)
                let c = SIMD3<Float>(sideX, yBot, zb)
                let d = SIMD3<Float>(sideX, yBot, za)
                // 上/下弦杆
                m.addBeam(from: a, to: b, width: 1.5, depth: 1.9, material: .steelOrange, ao: 0.95)
                m.addBeam(from: d, to: c, width: 1.3, depth: 1.7, material: .steelOrange, ao: 0.62)
                // 竖杆
                m.addBeam(from: d, to: a, width: 1.0, depth: 1.2, material: .steelOrange, ao: 0.75)
                // 斜腹杆（Warren 交替方向）
                let flip = (i % 2 == 0)
                let diagFrom = flip ? a : b
                let diagTo = flip ? c : d
                m.addBeam(from: diagFrom, to: diagTo, width: 0.9, depth: 1.1, material: .steelOrange, ao: 0.68)
            }
            // 节间横向联结系（底部横梁）
            m.addBeam(from: SIMD3<Float>(-deckHalfWidth, yBot, za), to: SIMD3<Float>(deckHalfWidth, yBot, za),
                      width: 1.1, depth: 1.3, material: .steelOrange, ao: 0.55)
        }

        // 沥青桥面板（顶面 + 底面：双面可见的薄板）
        let uvS: Float = 0.05
        let pa = SIMD3<Float>(-deckHalfWidth, yTop, z0)
        let pb = SIMD3<Float>(deckHalfWidth, yTop, z0)
        let pc = SIMD3<Float>(deckHalfWidth, yTop, z1)
        let pd = SIMD3<Float>(-deckHalfWidth, yTop, z1)
        m.addQuad(pd, pc, pb, pa, normal: SIMD3<Float>(0, 1, 0), uvScale: uvS, material: .roadwayDeck,
                  ao0: 1, ao1: 1, ao2: 1, ao3: 1)
        let ya = SIMD3<Float>(-deckHalfWidth, yTop - 0.35, z0)
        let yb = SIMD3<Float>(deckHalfWidth, yTop - 0.35, z0)
        let yc = SIMD3<Float>(deckHalfWidth, yTop - 0.35, z1)
        let yd = SIMD3<Float>(-deckHalfWidth, yTop - 0.35, z1)
        m.addQuad(ya, yb, yc, yd, normal: SIMD3<Float>(0, -1, 0), uvScale: uvS, material: .roadwayDeck,
                  ao0: 0.5, ao1: 0.5, ao2: 0.5, ao3: 0.5)

        // 双侧护栏（细管 + 竖杆，每节间一根）
        for i in 0...nPanels {
            let z = min(z0 + Float(i) * panelLength, z1)
            for sideX in [-deckHalfWidth + 0.4, deckHalfWidth - 0.4] {
                m.addBeam(from: SIMD3<Float>(sideX, yTop, z), to: SIMD3<Float>(sideX, yTop + 1.5, z),
                          width: 0.18, depth: 0.18, material: .steelOrange, ao: 0.9)
            }
        }
        for sideX in [-deckHalfWidth + 0.4, deckHalfWidth - 0.4] {
            m.addTube(from: SIMD3<Float>(sideX, yTop + 1.45, z0), to: SIMD3<Float>(sideX, yTop + 1.45, z1),
                      radius: 0.09, sides: 4, material: .steelOrange, ao: 0.95)
        }

        // 桥面路灯杆（每 3 节间一盏，双排错位）
        if suspended {
            for i in stride(from: 1, to: nPanels, by: 3) {
                let z = z0 + Float(i) * panelLength
                let x: Float = (i % 6 == 1) ? -deckHalfWidth + 1.6 : deckHalfWidth - 1.6
                let base = SIMD3<Float>(x, yTop, z)
                let top = SIMD3<Float>(x, yTop + 9.0, z)
                m.addTube(from: base, to: top, radius: 0.16, sides: 5, material: .steelOrange, ao: 0.9)
                m.addTaperedBox(centerBottom: SIMD3<Float>(x, yTop + 9.0, z),
                                bottomHalfExtent: SIMD2<Float>(0.5, 0.3), topY: yTop + 9.6,
                                topHalfExtent: SIMD2<Float>(0.35, 0.2),
                                material: .bridgeLampWarm, uvScale: 1.0)
            }
        }
    }

    // MARK: - 悬链主缆 + 吊索

    /// 主缆高度（世界 y）随 z 的抛物悬链（三跨），东西双管。
    public static func cableY(atZ z: Float) -> Float {
        if z >= 0 && z <= northTowerZ {
            // 主跨：塔顶 227 → 跨中 77（10m 桥面上方）→ 塔顶 227
            let u = z / northTowerZ
            return 227.0 - 150.0 * 4.0 * u * (1.0 - u)
        }
        if z < 0 {
            // 南边跨：塔顶 227 → 过 S1 顶(90 @ -343) → 过 S2 顶(84 @ -462) → 锚碇 30 @ -580
            let t = min(-z / 580.0, 1.0)
            return 227.0 + (30.0 - 227.0) * (t * t * (3.0 - 2.0 * t))   // smoothstep 形下降
        }
        // 北边跨：塔顶 227 → 北锚碇 45 @ 1980
        let t = min((z - northTowerZ) / (northDeckEndZ - northTowerZ), 1.0)
        return 227.0 + (45.0 - 227.0) * (t * t * (3.0 - 2.0 * t))
    }

    private static func buildCablesAndSuspenders(_ m: inout MeshAccumulator) {
        let cableXs: [Float] = [-11.6, 11.6]   // 双缆位于双肢内侧
        let seg: Float = 10.0

        // 三段主缆管
        let spans: [(z0: Float, z1: Float)] = [
            (-580, 0), (0, northTowerZ), (northTowerZ, northDeckEndZ)
        ]
        for (z0, z1) in spans {
            var z = z0
            while z < z1 {
                let za = z
                let zb = min(z + seg, z1)
                for cx in cableXs {
                    m.addTube(
                        from: SIMD3<Float>(cx, cableY(atZ: za), za),
                        to: SIMD3<Float>(cx, cableY(atZ: zb), zb),
                        radius: 0.46, sides: 6, material: .cableSteel, ao: 1.0
                    )
                }
                z = zb
            }
        }

        // 吊索（每 15.24m 一组双股；南拱区 [-565,-375] 无吊索）
        var z: Float = -565 + 15.24
        while z < northDeckEndZ {
            if z >= -375.0 || z > 0 {
                let cy = cableY(atZ: z)
                let dy = cy - (deckTopY + 1.5)
                if dy > 1.0 {
                    for (cx, dx) in [(-11.6, -10.5), (11.6, 10.5)] as [(Float, Float)] {
                        m.addTube(
                            from: SIMD3<Float>(cx, cy, z),
                            to: SIMD3<Float>(dx, deckTopY + 1.4, z),
                            radius: 0.08, sides: 4, material: .cableSteel, ao: 0.95
                        )
                        m.addTube(
                            from: SIMD3<Float>(cx, cy, z),
                            to: SIMD3<Float>(dx + 2.4, deckTopY + 1.4, z),
                            radius: 0.08, sides: 4, material: .cableSteel, ao: 0.9
                        )
                    }
                }
            }
            z += 15.24
        }
    }
}
