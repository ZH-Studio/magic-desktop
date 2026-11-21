import Foundation
import simd

/// 4K 特写级 Fort Point 跨区与南引桥精密 3D 建模（对照 Apple 4K 原片右半幅）：
/// - Pylon S1 (-343m) & Pylon S2 (-462m)：Art Deco 三阶梯锯齿冠竖槽灰白暖光混凝土巨塔
/// - Fort Point 钢拱：四片并排双弦格构抛物线拱肋 + 内部立体横向交叉网笼 + 超密竖排立柱阵列
/// - 拱下 Fort Point 三层红砖历史堡垒（带水平腰线、三排内凹暗窗与贴水长海堤）
/// - 南引桥区（-462..-625m）：纤细引桥桁架 + 3 组高大镂空红色钢结构双柱排架（Steel Bents）+ 台阶顶面混凝土大锚碇挡墙
public enum FortPointMeshBuilder {

    static let pylonS1Z: Float = -343.0
    static let pylonS2Z: Float = -462.0
    static let archSouthZ: Float = -451.0
    static let archNorthZ: Float = -354.0
    static let archCrownY: Float = 56.8
    static let archBaseY: Float = 7.5

    public static func build() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator(reserveVertices: 64_000, reserveIndices: 192_000)
        buildPylon(&m, z: pylonS1Z, topY: 79.5)
        buildPylon(&m, z: pylonS2Z, topY: 82.0)
        // 拱跨桥面与南引桥纤细加劲桁架（复用 BridgeMeshBuilder 统一精密尺度！）
        BridgeMeshBuilder.buildDeckSpan(&m, z0: pylonS2Z, z1: pylonS1Z, panelStep: 8.2, withLamps: true)
        BridgeMeshBuilder.buildDeckSpan(&m, z0: -625.0, z1: pylonS2Z, panelStep: 9.0, withLamps: true, yOffset0: 1.5, yOffset1: 0.0)
        buildSpatialArchCage(&m)
        buildFortAndSeawall(&m)
        buildSouthSteelBentsAndAnchorage(&m)
        return (m.vertices, m.indices)
    }

    // MARK: - Art Deco 三阶梯锯齿尖冠混凝土塔墩（Pylon S1 & S2）

    private static func buildPylon(_ m: inout MeshAccumulator, z: Float, topY: Float) {
        for px in [-13.4, 13.4] as [Float] {
            // 底部基座
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(px, -4.0, z),
                bottomHalfExtent: SIMD2<Float>(4.8, 7.6),
                topY: 5.5,
                topHalfExtent: SIMD2<Float>(4.4, 7.0),
                material: .concretePylon,
                uvScale: 0.035, bottomAO: 0.58, topAO: 0.80
            )
            // 主塔身（宽扁矩形柱，西立面平整受光 + 三道竖向深凹槽棱）
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(px, 5.5, z),
                bottomHalfExtent: SIMD2<Float>(3.9, 6.2),
                topY: topY - 8.5,
                topHalfExtent: SIMD2<Float>(3.6, 5.5),
                material: .concretePylon,
                uvScale: 0.04, bottomAO: 0.78, topAO: 0.96
            )
            // 西立面四条竖向 Art Deco 凸棱柱（之间形成三条竖向深阴影凹槽，对照图 1 Pylon 侧影！）
            for dz in [-3.9, -1.3, 1.3, 3.9] as [Float] {
                m.addTaperedBox(
                    centerBottom: SIMD3<Float>(px - 3.75, 6.0, z + dz),
                    bottomHalfExtent: SIMD2<Float>(0.42, 0.62),
                    topY: topY - 6.0,
                    topHalfExtent: SIMD2<Float>(0.36, 0.52),
                    material: .concretePylon,
                    uvScale: 0.05, bottomAO: 0.82, topAO: 0.98
                )
            }
            // 标志性 Art Deco 三级锯齿退台塔冠（对照图 1 Pylon 顶端分叉阶梯造型！）
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(px, topY - 8.5, z),
                bottomHalfExtent: SIMD2<Float>(3.2, 4.6),
                topY: topY - 3.8,
                topHalfExtent: SIMD2<Float>(2.9, 4.1),
                material: .concretePylon,
                uvScale: 0.05, bottomAO: 0.90, topAO: 1.0
            )
            // 左右双肩阶梯与中央高耸尖冠
            for sideZ in [-2.2, 2.2] as [Float] {
                m.addTaperedBox(
                    centerBottom: SIMD3<Float>(px, topY - 3.8, z + sideZ),
                    bottomHalfExtent: SIMD2<Float>(2.4, 1.2),
                    topY: topY - 1.4,
                    topHalfExtent: SIMD2<Float>(2.1, 1.0),
                    material: .concretePylon, uvScale: 0.06, bottomAO: 0.94, topAO: 1.0
                )
            }
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(px, topY - 3.8, z),
                bottomHalfExtent: SIMD2<Float>(2.6, 1.4),
                topY: topY,
                topHalfExtent: SIMD2<Float>(2.2, 1.1),
                material: .concretePylon, uvScale: 0.06, bottomAO: 0.95, topAO: 1.0
            )
        }

        // 桥面下方连接东西混凝土柱的横梁
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(0, 56.5, z),
            bottomHalfExtent: SIMD2<Float>(13.0, 3.8),
            topY: 61.5,
            topHalfExtent: SIMD2<Float>(13.0, 3.6),
            material: .concretePylon,
            uvScale: 0.04, bottomAO: 0.72, topAO: 0.90
        )
    }

    // MARK: - Fort Point 四肋立体空间钢拱笼 + 超密竖排立柱阵列

    static func archY(atZ z: Float) -> Float {
        let t = max(0, min(1, (z - archSouthZ) / (archNorthZ - archSouthZ)))
        return archBaseY + (archCrownY - archBaseY) * 4.0 * t * (1.0 - t)
    }

    private static func buildSpatialArchCage(_ m: inout MeshAccumulator) {
        // 真实金门钢拱：东西两侧各有一对内外拱肋（共 4 片拱肋：x = -13.4, -9.6, +9.6, +13.4），
        // 透过西侧拱门能清晰看到内部纵横交错的立体空间桁架笼（图 1 拱洞内最震撼的机械美感来源！）
        let ribXs: [Float] = [-13.4, -9.4, 9.4, 13.4]
        let chordHalfH: Float = 1.65
        let nSegs = 28
        let zSpan = archNorthZ - archSouthZ

        for (rIdx, rx) in ribXs.enumerated() {
            let isWestOuter = (rIdx == 0)
            // 西外肋直面太平洋天光，拱腹内侧三道钢肋层层递进压深内腔遮蔽 AO，塑造深邃厚重的三维钢铁拱笼！
            let aoScale: Float = isWestOuter ? 0.92 : (rIdx == 1 ? 0.46 : (rIdx == 2 ? 0.38 : 0.52))
            var prevTop: SIMD3<Float>?
            var prevBot: SIMD3<Float>?

            for i in 0...nSegs {
                let z = archSouthZ + zSpan * Float(i) / Float(nSegs)
                let ym = archY(atZ: z)
                let topN = SIMD3<Float>(rx, ym + chordHalfH, z)
                let botN = SIMD3<Float>(rx, ym - chordHalfH, z)

                if let pt = prevTop, let pb = prevBot {
                    m.addBeam(from: pt, to: topN, width: 0.68, depth: 0.78, material: .steelOrange, ao: aoScale)
                    m.addBeam(from: pb, to: botN, width: 0.65, depth: 0.74, material: .steelOrange, ao: aoScale * 0.88)
                    m.addBeam(from: botN, to: topN, width: 0.42, depth: 0.46, material: .steelOrange, ao: aoScale * 0.85)
                    if i % 2 == 0 {
                        m.addBeam(from: pb, to: topN, width: 0.38, depth: 0.42, material: .steelOrange, ao: aoScale * 0.82)
                    } else {
                        m.addBeam(from: pt, to: botN, width: 0.38, depth: 0.42, material: .steelOrange, ao: aoScale * 0.82)
                    }
                }
                prevTop = topN
                prevBot = botN
            }
        }

        // 拱上超密竖排支撑细立柱（Spandrel Columns：每隔 5.4m 一对细立柱从拱背直插桥面桁架底，完美还原图 1 拱肩竖条格栅！）
        let yDeckBot = BridgeMeshBuilder.deckTopY - BridgeMeshBuilder.deckTrussDepth
        var zc = archSouthZ + 4.5
        var colIdx = 0
        while zc <= archNorthZ - 4.5 {
            let yArchTop = archY(atZ: zc) + chordHalfH
            if yDeckBot - yArchTop > 0.8 {
                for rx in [-13.4, 13.4] as [Float] {
                    m.addBeam(
                        from: SIMD3<Float>(rx, yArchTop, zc),
                        to:   SIMD3<Float>(rx, yDeckBot, zc),
                        width: 0.44, depth: 0.48, material: .steelOrange, ao: 0.88
                    )
                }
                // 高柱中段水平系杆
                if yDeckBot - yArchTop > 18.0 {
                    let yMid = 0.5 * (yArchTop + yDeckBot)
                    m.addBeam(
                        from: SIMD3<Float>(-13.4, yMid, zc - 2.7),
                        to:   SIMD3<Float>(-13.4, yMid, min(zc + 2.7, archNorthZ - 4.5)),
                        width: 0.32, depth: 0.35, material: .steelOrange, ao: 0.80
                    )
                }
            }
            // 拱洞内部横向空间支撑网架（连接东西拱肋，形成图 1 拱门内清晰可见的水平+X交叉红钢架！）
            if colIdx % 2 == 0 && yArchTop > 19.5 {
                m.addBeam(
                    from: SIMD3<Float>(-13.2, yArchTop - 1.2, zc),
                    to:   SIMD3<Float>( 13.2, yArchTop - 1.2, zc),
                    width: 0.38, depth: 0.40, material: .steelOrange, ao: 0.58
                )
                let zNext = min(zc + 10.8, archNorthZ - 4.5)
                let yNext = archY(atZ: zNext) + chordHalfH - 1.2
                if yNext > 19.5 {
                    m.addBeam(
                        from: SIMD3<Float>(-13.0, yArchTop - 1.2, zc),
                        to:   SIMD3<Float>( 13.0, yNext, zNext),
                        width: 0.30, depth: 0.30, material: .steelOrange, ao: 0.52
                    )
                    m.addBeam(
                        from: SIMD3<Float>( 13.0, yArchTop - 1.2, zc),
                        to:   SIMD3<Float>(-13.0, yNext, zNext),
                        width: 0.30, depth: 0.30, material: .steelOrange, ao: 0.52
                    )
                }
            }
            zc += 5.4
            colIdx += 1
        }
    }

    // MARK: - Fort Point 红砖堡垒与贴水海堤

    private static func buildFortAndSeawall(_ m: inout MeshAccumulator) {
        // 贴水混凝土长海堤（图 1 拱门与堡垒下方水平延伸至海面的灰褐石砌海堤）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(2.0, -2.5, -408.0),
            bottomHalfExtent: SIMD2<Float>(18.5, 68.0),
            topY: 3.1,
            topHalfExtent: SIMD2<Float>(17.8, 66.0),
            material: .concretePylon,
            uvScale: 0.05, bottomAO: 0.62, topAO: 0.90
        )

        // 红砖主堡体（坐落在拱跨南半侧下方，顶高 18.8m，带石质檐线与三层暗窗）
        let zCenter: Float = -428.0
        let halfX: Float = 10.8
        let halfZ: Float = 20.5
        let topY: Float = 18.8

        m.addTaperedBox(
            centerBottom: SIMD3<Float>(4.2, 3.1, zCenter),
            bottomHalfExtent: SIMD2<Float>(halfX, halfZ),
            topY: topY,
            topHalfExtent: SIMD2<Float>(halfX - 0.2, halfZ - 0.3),
            material: .brickFort,
            uvScale: 0.6, bottomAO: 0.68, topAO: 0.95
        )
        // 堡顶浅灰花岗岩压檐线（图 1 红砖堡顶一圈清晰的浅色窄边！）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(4.2, topY, zCenter),
            bottomHalfExtent: SIMD2<Float>(halfX + 0.35, halfZ + 0.35),
            topY: topY + 0.75,
            topHalfExtent: SIMD2<Float>(halfX + 0.35, halfZ + 0.35),
            material: .concretePylon,
            uvScale: 0.1, bottomAO: 0.90, topAO: 1.0
        )

        for level in 0..<3 {
            let y = 5.2 + Float(level) * 4.2
            var z = zCenter - halfZ + 4.2
            while z <= zCenter + halfZ - 4.2 {
                m.addTaperedBox(
                    centerBottom: SIMD3<Float>(4.2 - halfX - 0.15, y, z),
                    bottomHalfExtent: SIMD2<Float>(0.22, 0.95),
                    topY: y + 2.2,
                    topHalfExtent: SIMD2<Float>(0.22, 0.95),
                    material: .roadwayDeck,
                    uvScale: 0.5, bottomAO: 0.18, topAO: 0.22, includeTopCap: false
                )
                z += 5.4
            }
        }
    }

    // MARK: - 南引桥高耸钢排架（Steel Bents）与台阶顶面混凝土锚碇挡墙

    private static func buildSouthSteelBentsAndAnchorage(_ m: inout MeshAccumulator) {
        // 1. Pylon S2 以南（z = -492, -525, -558）三组镂空红色钢结构双柱排架（图 1 右上角混凝土墙上方露出的精密红钢架！）
        let bentZs: [Float] = [-492.0, -526.0, -562.0]
        let yDeckBot = BridgeMeshBuilder.deckTopY - BridgeMeshBuilder.deckTrussDepth
        for bz in bentZs {
            for bx in [-12.2, 12.2] as [Float] {
                m.addBeam(
                    from: SIMD3<Float>(bx, 18.0, bz),
                    to:   SIMD3<Float>(bx, yDeckBot, bz),
                    width: 1.15, depth: 1.25, material: .steelOrange, ao: 0.88
                )
            }
            // 三层横向联结与 X 斜交叉撑
            let levels: [(Float, Float)] = [(24.0, 36.0), (36.0, 48.0), (48.0, yDeckBot)]
            for (ya, yb) in levels {
                m.addBeam(from: SIMD3<Float>(-12.2, yb, bz), to: SIMD3<Float>(12.2, yb, bz),
                          width: 0.65, depth: 0.70, material: .steelOrange, ao: 0.78)
                m.addBeam(from: SIMD3<Float>(-12.0, ya, bz), to: SIMD3<Float>(12.0, yb, bz),
                          width: 0.52, depth: 0.55, material: .steelOrange, ao: 0.75)
                m.addBeam(from: SIMD3<Float>( 12.0, ya, bz), to: SIMD3<Float>(-12.0, yb, bz),
                          width: 0.52, depth: 0.55, material: .steelOrange, ao: 0.75)
            }
            // 纵向排架间斜撑（西侧面可见的 X 钢架！）
            m.addBeam(from: SIMD3<Float>(-12.2, 34.0, bz - 15.0), to: SIMD3<Float>(-12.2, yDeckBot, bz),
                      width: 0.48, depth: 0.50, material: .steelOrange, ao: 0.84)
            m.addBeam(from: SIMD3<Float>(-12.2, yDeckBot, bz - 15.0), to: SIMD3<Float>(-12.2, 34.0, bz),
                      width: 0.48, depth: 0.50, material: .steelOrange, ao: 0.84)
        }

        // 2. 南侧大型混凝土锚碇挡墙（带 Art Deco 竖向扶壁柱、内凹壁龛与挑檐压顶，消除光秃大盒子积木感！）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(3.5, 0.0, -490.0),
            bottomHalfExtent: SIMD2<Float>(17.2, 22.5),
            topY: 29.5,
            topHalfExtent: SIMD2<Float>(16.8, 22.0),
            material: .concretePylon,
            uvScale: 0.032, bottomAO: 0.68, topAO: 0.92
        )
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(3.3, 29.5, -490.0),
            bottomHalfExtent: SIMD2<Float>(17.3, 22.6),
            topY: 30.8,
            topHalfExtent: SIMD2<Float>(17.3, 22.6),
            material: .concretePylon,
            uvScale: 0.05, bottomAO: 0.85, topAO: 0.98
        )
        for pz in stride(from: -506.0 as Float, through: -474.0, by: 10.5) {
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(-13.6, 1.0, pz),
                bottomHalfExtent: SIMD2<Float>(0.65, 1.6),
                topY: 29.3,
                topHalfExtent: SIMD2<Float>(0.52, 1.35),
                material: .concretePylon,
                uvScale: 0.045, bottomAO: 0.74, topAO: 0.96
            )
        }

        // 南段主锚碇巨墙（z = -512..-610，西立面排布 7 道厚重 Art Deco 扶壁柱塑造强烈竖向阴影韵律！）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(3.5, 0.0, -561.0),
            bottomHalfExtent: SIMD2<Float>(17.4, 49.5),
            topY: 36.5,
            topHalfExtent: SIMD2<Float>(16.9, 49.0),
            material: .concretePylon,
            uvScale: 0.030, bottomAO: 0.66, topAO: 0.92
        )
        for pz in stride(from: -603.0 as Float, through: -519.0, by: 14.0) {
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(-13.8, 0.0, pz),
                bottomHalfExtent: SIMD2<Float>(0.85, 2.2),
                topY: 36.4,
                topHalfExtent: SIMD2<Float>(0.68, 1.85),
                material: .concretePylon,
                uvScale: 0.045, bottomAO: 0.72, topAO: 0.98
            )
        }
        // 墙顶双阶梯外挑压顶帽梁与内凹阴影线（Coping Ledge & Frieze）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(3.2, 35.4, -561.0),
            bottomHalfExtent: SIMD2<Float>(17.5, 49.4),
            topY: 36.5,
            topHalfExtent: SIMD2<Float>(17.6, 49.5),
            material: .concretePylon,
            uvScale: 0.05, bottomAO: 0.55, topAO: 0.85
        )
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(3.0, 36.5, -561.0),
            bottomHalfExtent: SIMD2<Float>(18.0, 49.7),
            topY: 38.0,
            topHalfExtent: SIMD2<Float>(18.0, 49.7),
            material: .concretePylon,
            uvScale: 0.05, bottomAO: 0.90, topAO: 1.0
        )
    }
}
