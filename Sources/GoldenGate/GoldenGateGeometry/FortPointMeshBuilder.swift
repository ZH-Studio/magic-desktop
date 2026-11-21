import Foundation
import simd

/// 画面右侧核心近景：Fort Point 跨区（z ∈ [-600, -320]）——
/// Pylon S1 / S2 两座 Art Deco 灰白混凝土巨型塔墩、双肋抛物线镂空钢桁架拱（拱上立柱）、
/// 拱下 Fort Point 历史红砖堡垒（三层内凹拱窗阵列）、南侧大型混凝土锚碇挡墙 + 爬升引桥桁架。
public enum FortPointMeshBuilder {

    static let pylonS1Z: Float = -343.0
    static let pylonS2Z: Float = -462.0
    /// 钢拱精确跨在 Pylon S1 (-352m) 与 Pylon S2 (-452m) 两座混凝土塔墩之间！
    static let archSouthZ: Float = -452.0
    static let archNorthZ: Float = -352.0
    static let archCrownY: Float = 56.5
    static let archBaseY: Float = 8.0

    public static func build() -> (vertices: [GGVertex], indices: [UInt32]) {
        var m = MeshAccumulator(reserveVertices: 32_768, reserveIndices: 98_304)
        buildPylon(&m, z: pylonS1Z, topY: 79.0, halfX: 11.0)
        buildPylon(&m, z: pylonS2Z, topY: 81.0, halfX: 12.5)
        buildArch(&m)
        buildFort(&m)
        buildSouthRetainingWall(&m)
        return (m.vertices, m.indices)
    }

    // MARK: - Art Deco 混凝土塔墩（Pylon S1 / S2）

    /// 塔墩：东西两侧独立矗立的 Art Deco 竖向凹槽混凝土双塔柱 + 桥面下横梁（中间通透，绝不挡住钢拱与天空！）
    private static func buildPylon(_ m: inout MeshAccumulator, z: Float, topY: Float, halfX: Float) {
        let pillarXs: [Float] = [-13.2, 13.2]
        for px in pillarXs {
            // 入海基座
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(px, -6, z),
                bottomHalfExtent: SIMD2<Float>(5.2, 7.2),
                topY: 5,
                topHalfExtent: SIMD2<Float>(4.6, 6.4),
                material: .concretePylon,
                uvScale: 0.03, bottomAO: 0.55, topAO: 0.78
            )
            // Art Deco 三级阶梯混凝土主塔柱
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(px, 5, z),
                bottomHalfExtent: SIMD2<Float>(4.3, 5.8),
                topY: topY - 6.0,
                topHalfExtent: SIMD2<Float>(3.8, 5.0),
                material: .concretePylon,
                uvScale: 0.035, bottomAO: 0.78, topAO: 0.96
            )
            // 塔冠阶梯收分尖顶（原片里高出桥面的标志性双阶梯混凝土柱头！）
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(px, topY - 6.0, z),
                bottomHalfExtent: SIMD2<Float>(3.3, 4.2),
                topY: topY,
                topHalfExtent: SIMD2<Float>(2.8, 3.6),
                material: .concretePylon,
                uvScale: 0.04, bottomAO: 0.90, topAO: 1.0
            )
            // 西立面两条竖向 Art Deco 凸肋
            for dz in [-1.8, 1.8] as [Float] {
                m.addTaperedBox(
                    centerBottom: SIMD3<Float>(px - 4.1, 6, z + dz),
                    bottomHalfExtent: SIMD2<Float>(0.45, 0.85),
                    topY: topY - 3.0,
                    topHalfExtent: SIMD2<Float>(0.38, 0.70),
                    material: .concretePylon,
                    uvScale: 0.04, bottomAO: 0.85, topAO: 1.0
                )
            }
        }
        // 桥面高度处的混凝土横系梁（连接东西两柱）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(0, 56.0, z),
            bottomHalfExtent: SIMD2<Float>(13.2, 4.2),
            topY: 63.5,
            topHalfExtent: SIMD2<Float>(13.0, 4.0),
            material: .concretePylon,
            uvScale: 0.035, bottomAO: 0.75, topAO: 0.94
        )
    }

    // MARK: - Fort Point 抛物线双肋镂空钢桁架拱

    /// 拱肋弦杆 y（z）：抛物线，拱顶 58m 贴桥面下缘，拱脚 2m 入海。
    static func archY(atZ z: Float) -> Float {
        let t = (z - archSouthZ) / (archNorthZ - archSouthZ)
        let tc = clamp01(t)
        return archBaseY + (archCrownY - archBaseY) * 4.0 * tc * (1.0 - tc)
    }

    private static func clamp01(_ x: Float) -> Float { max(0, min(1, x)) }

    /// 双拱肋（东西两侧 x=±12.6）+ 上下双弦 + 径向竖腹杆 + 交叉斜腹杆 + 拱上立柱。
    private static func buildArch(_ m: inout MeshAccumulator) {
        let ribXs: [Float] = [-12.6, 12.6]
        let chordOffset: Float = 2.2       // 上下弦竖向偏移（拱厚）
        let nPanels = 24
        let zSpan = archNorthZ - archSouthZ

        for rx in ribXs {
            var prevTop: SIMD3<Float>?
            var prevBot: SIMD3<Float>?
            for i in 0...nPanels {
                let z = archSouthZ + zSpan * Float(i) / Float(nPanels)
                let yMid = archY(atZ: z)
                // 上下弦节点
                let topN = SIMD3<Float>(rx, yMid + chordOffset, z)
                let botN = SIMD3<Float>(rx, yMid - chordOffset, z)
                if let pt = prevTop, let pb = prevBot {
                    // 上下弦杆
                    m.addBeam(from: pt, to: topN, width: 1.1, depth: 1.3, material: .steelOrange, ao: 0.92)
                    m.addBeam(from: pb, to: botN, width: 1.0, depth: 1.2, material: .steelOrange, ao: 0.7)
                    // 竖腹杆
                    m.addBeam(from: botN, to: topN, width: 0.8, depth: 0.9, material: .steelOrange, ao: 0.75)
                    // 交替斜腹杆（Warren）
                    if i % 2 == 0 {
                        m.addBeam(from: pb, to: topN, width: 0.7, depth: 0.8, material: .steelOrange, ao: 0.68)
                    } else {
                        m.addBeam(from: pt, to: botN, width: 0.7, depth: 0.8, material: .steelOrange, ao: 0.68)
                    }
                }
                prevTop = topN
                prevBot = botN
            }
            // 拱脚混凝土支座
            let zSouth = SIMD3<Float>(rx, 0, archSouthZ)
            m.addTaperedBox(
                centerBottom: zSouth - SIMD3<Float>(0, 2, 0),
                bottomHalfExtent: SIMD2<Float>(3.4, 6.5),
                topY: archY(atZ: archSouthZ) + 1,
                topHalfExtent: SIMD2<Float>(2.4, 4.8),
                material: .concretePylon, uvScale: 0.03, bottomAO: 0.6, topAO: 0.85
            )
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(rx, -2, archNorthZ),
                bottomHalfExtent: SIMD2<Float>(3.4, 6.5),
                topY: archY(atZ: archNorthZ) + 1,
                topHalfExtent: SIMD2<Float>(2.4, 4.8),
                material: .concretePylon, uvScale: 0.03, bottomAO: 0.6, topAO: 0.85
            )
        }

        // 拱上立柱（拱顶 → 桥面下弦，跨中区密集、两侧渐高）
        let columnStep: Float = 22.0
        var zc = archSouthZ + columnStep
        while zc < archNorthZ - columnStep * 0.5 {
            let yArch = archY(atZ: zc) + chordOffset
            let yDeck = BridgeMeshBuilder.deckTopY - BridgeMeshBuilder.deckTrussDepth - 0.5
            if yDeck - yArch > 1.2 {
                for rx in [-12.6, 12.6] as [Float] {
                    m.addBeam(from: SIMD3<Float>(rx, yArch, zc), to: SIMD3<Float>(rx, yDeck, zc),
                              width: 1.0, depth: 1.0, material: .steelOrange, ao: 0.8)
                }
            }
            zc += columnStep
        }

        // 拱顶横向联结（拱肋间横撑）
        zc = archSouthZ + zSpan * 0.25
        while zc < archNorthZ {
            let y = archY(atZ: zc) + chordOffset * 0.5
            m.addBeam(from: SIMD3<Float>(-12.6, y, zc), to: SIMD3<Float>(12.6, y, zc),
                      width: 0.9, depth: 1.0, material: .steelOrange, ao: 0.7)
            zc += zSpan * 0.14
        }
    }

    // MARK: - Fort Point 红砖堡垒

    /// 拱下红砖堡垒：精确坐落于 Pylon S1 与 S2 钢拱正下方的三层红砖历史要塞（顶高 18m，内收不越出西侧海岸线）。
    private static func buildFort(_ m: inout MeshAccumulator) {
        let zCenter: Float = -418.0
        let halfX: Float = 11.5
        let halfZ: Float = 24.0
        let topY: Float = 18.0

        // 堡垒底部长条形灰白混凝土海堤（Seawall，原片拱门下方贴水延伸的亮暖灰海堤）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(4.0, -2.0, -412.0),
            bottomHalfExtent: SIMD2<Float>(19.0, 58.0),
            topY: 3.4,
            topHalfExtent: SIMD2<Float>(18.0, 56.0),
            material: .concretePylon,
            uvScale: 0.04,
            bottomAO: 0.65, topAO: 0.92
        )

        // 红砖主堡体（略偏东 +4m，使西侧拱肋跨在海堤与堡垒外侧，与原片透视一致）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(5.0, 3.2, zCenter),
            bottomHalfExtent: SIMD2<Float>(halfX, halfZ),
            topY: topY,
            topHalfExtent: SIMD2<Float>(halfX - 0.4, halfZ - 0.6),
            material: .brickFort,
            uvScale: 0.55,
            bottomAO: 0.65, topAO: 0.95
        )

        // 西立面三排内凹暗窗阴影阵列
        for level in 0..<3 {
            let y = 5.4 + Float(level) * 3.8
            var z = zCenter - halfZ + 4.5
            while z < zCenter + halfZ - 3.5 {
                m.addTaperedBox(
                    centerBottom: SIMD3<Float>(5.0 - halfX - 0.15, y, z),
                    bottomHalfExtent: SIMD2<Float>(0.25, 1.1),
                    topY: y + 2.3,
                    topHalfExtent: SIMD2<Float>(0.25, 1.1),
                    material: .roadwayDeck,
                    uvScale: 0.5, bottomAO: 0.2, topAO: 0.25,
                    includeTopCap: false
                )
                z += 5.2
            }
        }
    }

    // MARK: - 南侧混凝土锚碇挡墙与爬升引桥

    /// Pylon S2 (-462m) 以南：西立面正对太平洋落日的大型 Art Deco 混凝土锚碇挡墙（原片最右侧醒目的暖米金色高墙！）
    private static func buildSouthRetainingWall(_ m: inout MeshAccumulator) {
        // 主混凝土锚碇墙体（z 从 -468 延伸至 -590，西侧面 x = -12.8 法线朝 -X 直受落日暖金照亮！）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(6.0, 0.0, -528.0),
            bottomHalfExtent: SIMD2<Float>(18.8, 62.0),
            topY: 42.0,
            topHalfExtent: SIMD2<Float>(18.2, 60.0),
            material: .concretePylon,
            uvScale: 0.028,
            bottomAO: 0.78, topAO: 0.98
        )
        // 锚碇上部阶梯收分混凝土胸墙（y=42..53）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(6.5, 42.0, -532.0),
            bottomHalfExtent: SIMD2<Float>(17.2, 56.0),
            topY: 53.0,
            topHalfExtent: SIMD2<Float>(16.8, 55.0),
            material: .concretePylon,
            uvScale: 0.032,
            bottomAO: 0.88, topAO: 1.0
        )

        // 南引桥爬升钢桁架（贴挡墙上方向右上出画，简化的双侧斜桁架）
        let approachY0: Float = BridgeMeshBuilder.deckTopY - 4.0
        let segments: [(z: Float, y: Float)] = [
            (-565, approachY0), (-590, approachY0 + 3.5), (-615, approachY0 + 7.5), (-645, approachY0 + 13.0)
        ]
        for i in 0..<(segments.count - 1) {
            let a = segments[i]
            let b = segments[i + 1]
            for sideX in [-BridgeMeshBuilder.deckHalfWidth, BridgeMeshBuilder.deckHalfWidth] {
                m.addBeam(
                    from: SIMD3<Float>(sideX, a.y, a.z),
                    to: SIMD3<Float>(sideX, b.y, b.z),
                    width: 1.4, depth: 1.8, material: .steelOrange, ao: 0.85
                )
                m.addBeam(
                    from: SIMD3<Float>(sideX, a.y - 6.0, a.z),
                    to: SIMD3<Float>(sideX, b.y - 6.0, b.z),
                    width: 1.2, depth: 1.6, material: .steelOrange, ao: 0.6
                )
                m.addBeam(
                    from: SIMD3<Float>(sideX, a.y, a.z),
                    to: SIMD3<Float>(sideX, b.y - 6.0, b.z),
                    width: 0.9, depth: 1.0, material: .steelOrange, ao: 0.65
                )
            }
            // 桥面薄板
            m.addQuad(
                SIMD3<Float>(-BridgeMeshBuilder.deckHalfWidth, a.y + 0.2, a.z),
                SIMD3<Float>(BridgeMeshBuilder.deckHalfWidth, a.y + 0.2, a.z),
                SIMD3<Float>(BridgeMeshBuilder.deckHalfWidth, b.y + 0.2, b.z),
                SIMD3<Float>(-BridgeMeshBuilder.deckHalfWidth, b.y + 0.2, b.z),
                normal: SIMD3<Float>(0, 1, 0),
                uvScale: 0.05, material: .roadwayDeck,
                ao0: 1, ao1: 1, ao2: 1, ao3: 1
            )
        }
    }
}
