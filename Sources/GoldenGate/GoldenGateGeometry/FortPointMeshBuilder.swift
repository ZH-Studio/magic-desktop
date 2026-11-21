import Foundation
import simd

/// 画面右侧核心近景：Fort Point 跨区（z ∈ [-600, -320]）——
/// Pylon S1 / S2 两座 Art Deco 灰白混凝土巨型塔墩、双肋抛物线镂空钢桁架拱（拱上立柱）、
/// 拱下 Fort Point 历史红砖堡垒（三层内凹拱窗阵列）、南侧大型混凝土锚碇挡墙 + 爬升引桥桁架。
public enum FortPointMeshBuilder {

    /// Pylon S1（第一座混凝土塔墩，z=-343，顶 79m）
    static let pylonS1Z: Float = -343.0
    /// Pylon S2（第二座混凝土塔墩，更高更近，z=-462，顶 81m）
    static let pylonS2Z: Float = -462.0
    /// 钢拱两拱脚（z）
    static let archSouthZ: Float = -540.0
    static let archNorthZ: Float = -372.0
    /// 拱肋弦杆曲线（抛物线：拱顶贴近桥面下缘，拱脚入海基座）
    static let archCrownY: Float = 58.0
    static let archBaseY: Float = 2.0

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

    /// 塔墩：宽厚的竖向凹槽混凝土巨构（三级收分 + 塔顶帽沿 + 入海基座）
    private static func buildPylon(_ m: inout MeshAccumulator, z: Float, topY: Float, halfX: Float) {
        // 入海基座（顶 y=6）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(0, -8, z),
            bottomHalfExtent: SIMD2<Float>(halfX + 6, 12.0),
            topY: 6,
            topHalfExtent: SIMD2<Float>(halfX + 2, 9.5),
            material: .concretePylon,
            uvScale: 0.02, bottomAO: 0.5, topAO: 0.72
        )
        // 塔身三级收分（竖向凹槽由贴图 + 侧面棱柱细分体现）
        let segs: [(yTop: Float, hx: Float, hz: Float)] = [
            (topY * 0.38 + 6, halfX, 8.6),
            (topY * 0.75, halfX - 1.2, 7.2),
            (topY, halfX - 2.2, 5.6),
        ]
        var yCur: Float = 6
        for seg in segs {
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(0, yCur, z),
                bottomHalfExtent: SIMD2<Float>(halfX, seg.hz),
                topY: seg.yTop,
                topHalfExtent: SIMD2<Float>(seg.hx, seg.hz * 0.88),
                material: .concretePylon,
                uvScale: 0.03,
                bottomAO: 0.74, topAO: 0.96
            )
            yCur = seg.yTop
        }
        // 塔顶帽沿（Art Deco 檐口）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(0, topY, z),
            bottomHalfExtent: SIMD2<Float>(halfX - 2.0, 5.6),
            topY: topY + 2.2,
            topHalfExtent: SIMD2<Float>(halfX - 1.4, 5.0),
            material: .concretePylon,
            uvScale: 0.04, bottomAO: 1.0, topAO: 1.0
        )
        // 三条竖向凹槽棱带（几何级：窄棱柱贴塔身西/南立面）
        for dx in [-halfX * 0.45, 0, halfX * 0.45] {
            m.addTaperedBox(
                centerBottom: SIMD3<Float>(Float(dx), 6, z - segs[0].hz - 0.15),
                bottomHalfExtent: SIMD2<Float>(1.3, 0.5),
                topY: topY,
                topHalfExtent: SIMD2<Float>(1.0, 0.42),
                material: .concretePylon,
                uvScale: 0.04, bottomAO: 0.85, topAO: 0.98
            )
        }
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

    /// 拱下红砖堡垒：位于金门大桥正下方的 1861 年经典三层砖石要塞。
    /// 位置：x ∈ [-26, 26]，z ∈ [-520, -395]，基座 y=0 顶 y=29（正好在拱肋下方）。
    private static func buildFort(_ m: inout MeshAccumulator) {
        let zCenter: Float = -458.0
        let halfX: Float = 26.0
        let halfZ: Float = 62.0
        let topY: Float = 29.0

        // 主体墙体（西立面正对相机受落日逆光剪影）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(0, 0, zCenter),
            bottomHalfExtent: SIMD2<Float>(halfX, halfZ),
            topY: topY,
            topHalfExtent: SIMD2<Float>(halfX - 1.5, halfZ - 2.5),
            material: .brickFort,
            uvScale: 0.9,          // 大 UV：贴图按砖纹细节采样
            bottomAO: 0.55, topAO: 0.9
        )
        // 三层内凹拱窗暗影阵列（西立面 + 南立面，几何窄条深凹）
        for level in 0..<3 {
            let y = 6.5 + Float(level) * 8.2
            var x = -halfX + 4.5
            while x < halfX - 3 {
                m.addTaperedBox(
                    centerBottom: SIMD3<Float>(x, y, zCenter - halfZ + 0.4),
                    bottomHalfExtent: SIMD2<Float>(1.6, 1.1),
                    topY: y + 5.0,
                    topHalfExtent: SIMD2<Float>(1.6, 1.1),
                    material: .brickFort,
                    uvScale: 0.5, bottomAO: 0.25, topAO: 0.3,   // 深暗内凹
                    includeTopCap: false
                )
                x += 6.5
            }
        }
        // 垛口檐口
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(0, topY, zCenter),
            bottomHalfExtent: SIMD2<Float>(halfX + 1.2, halfZ + 1.0),
            topY: topY + 2.4,
            topHalfExtent: SIMD2<Float>(halfX - 0.5, halfZ - 1.2),
            material: .brickFort, uvScale: 0.8, bottomAO: 1.0, topAO: 1.0
        )
        // 堡垒基座护坡（湿岩暗色）
        m.addTaperedBox(
            centerBottom: SIMD3<Float>(0, -2, zCenter),
            bottomHalfExtent: SIMD2<Float>(halfX + 10, halfZ + 10),
            topY: 2,
            topHalfExtent: SIMD2<Float>(halfX + 3, halfZ + 3),
            material: .coastalRock, uvScale: 0.02, bottomAO: 0.4, topAO: 0.7
        )
    }

    // MARK: - 南侧混凝土锚碇挡墙与爬升引桥

    /// Pylon S2 以南：大型暖米色混凝土锚碇挡墙（斜面向上延伸出画右）+ 其上方继续爬升的南引桥钢桁架。
    private static func buildSouthRetainingWall(_ m: inout MeshAccumulator) {
        // 挡墙：沿山坡斜面从海面爬升至 y=58 出画（z -560 → -640，x 从 -5 到出画右 +40）
        let wallSegments: [(z0: Float, z1: Float, y0: Float, y1: Float)] = [
            (-560, -600, 4, 32),
            (-600, -640, 32, 58),
        ]
        for seg in wallSegments {
            let nSteps = 6
            for i in 0..<nSteps {
                let t0 = Float(i) / Float(nSteps)
                let t1 = Float(i + 1) / Float(nSteps)
                let za = seg.z0 + (seg.z1 - seg.z0) * t0
                let zb = seg.z0 + (seg.z1 - seg.z0) * t1
                let ya = seg.y0 + (seg.y1 - seg.y0) * t0
                let yb = seg.y0 + (seg.y1 - seg.y0) * t1
                // 每级挡墙为斜向梯形四边形（用两个三角直接拼四边形）
                m.addQuad(
                    SIMD3<Float>(-6, ya, za),
                    SIMD3<Float>(46, ya, za),
                    SIMD3<Float>(46, yb, zb),
                    SIMD3<Float>(-6, yb, zb),
                    normal: SIMD3<Float>(0, 0, -1),
                    uvScale: 0.03,
                    material: .concretePylon,
                    ao0: 0.8, ao1: 0.75, ao2: 0.78, ao3: 0.82
                )
            }
        }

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
