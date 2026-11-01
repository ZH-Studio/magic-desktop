import Testing
import Foundation
import Metal
@testable import WallpaperRenderer
@testable import SceneMapper
@testable import EphemerisKit

/// Task 11：完整场景（真实历算快照 → 四趟渲染）区域断言。
/// 坐标与阈值均按探针实测值校准（实测值记于各条注释；阈值取实测裕量的 ~50–70%）。
/// 快照固定日期 2026-10-01（timeIntervalSince1970 1793433600），渲染 720×450。
@Test func fullSceneRegionAssertions() throws {
    let renderer = try #require(MetalRenderer())
    let snap = SceneMapper().snapshot(date: Date(timeIntervalSince1970: 1793433600),
                                      aspect: 720.0 / 450.0)
    let tex = try renderer.renderOffscreen(snapshot: snap, width: 720, height: 450)

    // 1. 地球偏蓝（海洋主导）。盘心单像素恰好跨海岸线（纬度修复后采样北半球陆地，
    //    单点 B−R 会在 ±0.09 间翻转）→ 取盘心 5×5 均值。实测 B−R = +0.143，阈值 0.08（~56%）。
    let earth = snap.bodies.first { $0.kind == .planet(.earth) }!
    let ec = (x: 359 + Int(earth.center.x), y: 224 + Int(earth.center.y))
    var sum = 0.0
    for dy in -2...2 {
        for dx in -2...2 {
            let p = try renderer.readPixel(tex, x: ec.x + dx, y: ec.y + dy)
            sum += p.2 - p.0
        }
    }
    #expect(sum / 25 > 0.08)

    // 2. 太阳核心亮（白黄）。实测 (1.0, 0.965, 0.882)。
    let sun = try renderer.readPixel(tex, x: 359, y: 224)
    #expect(sun.0 > 0.9 && sun.1 > 0.8)

    // 3. 银河带方向亮于对侧暗区。带过画面中心、屏幕角 -32°：带上点 (557,102)；
    //    暗区取角落 (60,60)（注：模板的 (120,380) 实测在带的下左延伸上，不可用）。
    //    实测通道和 0.240 vs 0.063（差 0.177），阈值 +0.09（~51%）。
    let onBand = try renderer.readPixel(tex, x: 557, y: 102)
    let offBand = try renderer.readPixel(tex, x: 60, y: 60)
    #expect((onBand.0 + onBand.1 + onBand.2) > (offBand.0 + offBand.1 + offBand.2) + 0.09)

    // 4. 土星环带亮于背景。盘外 1.7r 水平处实测 (0.224, 0.208, 0.204)（和 0.636）；
    //    暗角落 (5,5) 实测 (0.008, 0.016, 0.039)（和 0.063）——模板的 (700,430) 实测是
    //    一颗亮星（和 0.957），不可作背景参考。差 0.573，阈值 +0.30（~52%）。
    //    环像素取 3×3 邻域最大（1px 级图元与像素角对齐不确定）。
    let saturn = snap.bodies.first { $0.kind == .planet(.saturn) }!
    let ringPx = try max3x3Sum(renderer, tex,
                               x: 359 + Int(saturn.center.x + saturn.radius * 1.7),
                               y: 224 + Int(saturn.center.y))
    let bgPx = try renderer.readPixel(tex, x: 5, y: 5)
    #expect(ringPx > (bgPx.0 + bgPx.1 + bgPx.2) + 0.30)
}

/// Task 11 校正 A：土星环近侧遮挡。环拆两段后近侧环（屏幕下半，物理在行星前方）
/// 画在球盘之上 → 有环/无环差分非零；远侧环被盘遮挡 → 差分为零（纯盘色）。
/// 修复前近侧差分 = 0（环被盘无条件替换，`|| front` 为死代码）。
@Test func saturnNearSideRingOcclusion() throws {
    let renderer = try #require(MetalRenderer())
    let r = 40.0
    // 太阳与土星同 y（左侧）→ 光照上下对称，隔离纬度/环段信号
    func saturn(ring: Bool) -> SceneSnapshot {
        SceneSnapshot(bodies: [
            RenderBody(center: (-200, 0), radius: 13, texIndex: -1, kind: .sun,
                       atmosphere: false, clouds: false, ring: false, retrograde: false,
                       color: (1, 0.85, 0.45)),
            RenderBody(center: (0, 0), radius: r, texIndex: 6, kind: .planet(.saturn),
                       atmosphere: false, clouds: false, ring: ring, retrograde: false,
                       color: (0, 0, 0)),
        ], orbits: [], asteroidPoints: [], kuiperPoints: [],
           daysSinceJ2000: 0, maxVisualAngularSpeed: 8)
    }
    let withRing = try renderer.renderOffscreen(snapshot: saturn(ring: true), width: 720, height: 450)
    let noRing = try renderer.renderOffscreen(snapshot: saturn(ring: false), width: 720, height: 450)

    // 盘内环带：近侧 (0, +0.35r) 差分实测 -0.094（环压上盘，变暗），阈值 |Δ| > 0.05（~53%）
    let nearWith = try max3x3Sum(renderer, withRing, x: 359, y: 224 + Int(0.35 * r))
    let nearWithout = try max3x3Sum(renderer, noRing, x: 359, y: 224 + Int(0.35 * r))
    #expect((nearWith - nearWithout).magnitude > 0.05)
    // 远侧 (0, -0.35r) 差分实测 0（盘替换环 → 环被行星遮挡，物理正确）
    let farWith = try max3x3Sum(renderer, withRing, x: 359, y: 224 - Int(0.35 * r))
    let farWithout = try max3x3Sum(renderer, noRing, x: 359, y: 224 - Int(0.35 * r))
    #expect((farWith - farWithout).magnitude < 0.01)
}

/// Task 11 校正 B：贴图纬度方向。等距柱状图 v=0（上行）= 北极，盘顶（n.y<0）
/// 须采样北半球。地球贴图 u=0.5 列 v≈0.30（北中纬，陆地，亮）vs v≈0.70（南中纬，
/// 深海，暗）：盘顶像素 R 通道须显著大于盘底。修复前公式 asin(-n.y)/π+0.5 上下颠倒。
@Test func textureLatitudeNotFlipped() throws {
    let renderer = try #require(MetalRenderer())
    let r = 40.0
    let snap = SceneSnapshot(bodies: [
        RenderBody(center: (-200, 0), radius: 13, texIndex: -1, kind: .sun,
                   atmosphere: false, clouds: false, ring: false, retrograde: false,
                   color: (1, 0.85, 0.45)),
        RenderBody(center: (0, 0), radius: r, texIndex: 2, kind: .planet(.earth),
                   atmosphere: false, clouds: false, ring: false, retrograde: false,
                   color: (0, 0, 0)),
    ], orbits: [], asteroidPoints: [], kuiperPoints: [],
       daysSinceJ2000: 0, maxVisualAngularSpeed: 8)
    let tex = try renderer.renderOffscreen(snapshot: snap, width: 720, height: 450)
    // (0, ∓0.6r) → n.y = ∓0.6 → lat = 0.5 ∓ 0.195：盘顶采贴图北半球（陆地亮），
    // 盘底采南半球（深海暗）。实测 R：顶 0.161 / 底 0.055（差 0.106），阈值 0.06（~57%）。
    let top = try renderer.readPixel(tex, x: 359, y: 224 - Int(0.6 * r))
    let bottom = try renderer.readPixel(tex, x: 359, y: 224 + Int(0.6 * r))
    #expect(top.0 > bottom.0 + 0.06)
}

/// 3×3 邻域通道和最大值（1px 级图元与像素角对齐不确定，取邻域防脆弱）
private func max3x3Sum(_ renderer: MetalRenderer, _ tex: MTLTexture, x: Int, y: Int) throws -> Double {
    var best = 0.0
    for dy in -1...1 {
        for dx in -1...1 {
            let p = try renderer.readPixel(tex, x: x + dx, y: y + dy)
            best = max(best, p.0 + p.1 + p.2)
        }
    }
    return best
}
