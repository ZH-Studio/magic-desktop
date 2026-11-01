import Testing
import Metal
import SceneMapper
@testable import WallpaperRenderer

/// Task 10：轨道线趟（B）与带点趟（C）。
/// 四趟顺序：背景 → 轨道线 → 带点 → 行星（线在行星之下、带点在行星之下线之上）。
@Test func orbitLinesDrawn() throws {
    let renderer = try #require(MetalRenderer())
    let base = SceneSnapshot.testSnapshot
    let snap = SceneSnapshot(
        bodies: base.bodies,
        orbits: [OrbitLine(kind: .planetOrbit(.earth), planet: .earth,
                           points: [(0, 0), (200, 100), (400, 0)],
                           color: (1, 1, 1, 0.5))],
        // 带点取亚像素坐标：720×450 下 ppu=1，整数逻辑坐标恰好落在像素角上，
        // 1px 级点精灵的可见圆盘（smoothstep 半径 ~0.5·size）碰不到任何像素中心（探针实测全暗）
        asteroidPoints: [BeltPoint(x: -100.4, y: 50.6, size: 1.5, alpha: 0.5)],
        kuiperPoints: [], daysSinceJ2000: 0, maxVisualAngularSpeed: 8)
    let tex = try renderer.renderOffscreen(snapshot: snap, width: 720, height: 450)
    let stats = try renderer.pixelStats(tex)
    #expect(stats.litFraction > 0.02)
    // 轨道线顶点 (200,100) 逻辑坐标 → 像素 (560,325)（720×450 下像素 = 逻辑 + (360,225)）。
    // 1px 线的端点恰在像素角上（top-left 填充规则不覆盖该像素本身）→ 取 3×3 邻域最大值。
    // 该处背景为深空暗区（远离太阳辉光与银河带），探针实测线像素 ≈1.53、暗点 ≈0.18
    let onLine = try max3x3(renderer, tex, 560, 325)
    let dark = try renderer.readPixel(tex, x: 160, y: 380)   // 对角背景暗点
    #expect(onLine > (dark.0 + dark.1 + dark.2) + 0.05)

    // 带点趟差分：同一快照去掉带点再渲染，带点像素邻域应显著变亮
    let snapNoBelt = SceneSnapshot(bodies: snap.bodies, orbits: snap.orbits, asteroidPoints: [],
                                    kuiperPoints: [], daysSinceJ2000: 0, maxVisualAngularSpeed: 8)
    let texNoBelt = try renderer.renderOffscreen(snapshot: snapNoBelt, width: 720, height: 450)
    // 带点中心 (-100.4, 50.6) → 像素 (259, 275)
    let withBelt = try max3x3(renderer, tex, 259, 275)
    let withoutBelt = try max3x3(renderer, texNoBelt, 259, 275)
    #expect(withBelt > withoutBelt + 0.05)
}

/// 3×3 邻域通道和最大值（1px 图元与端点/像素角对齐不确定，取邻域防脆弱）
private func max3x3(_ renderer: MetalRenderer, _ tex: MTLTexture, _ x: Int, _ y: Int) throws -> Double {
    var best = 0.0
    for dy in -1...1 {
        for dx in -1...1 {
            let p = try renderer.readPixel(tex, x: x + dx, y: y + dy)
            best = max(best, p.0 + p.1 + p.2)
        }
    }
    return best
}
