import Testing
import Metal
@testable import WallpaperRenderer
@testable import SceneMapper

/// 视觉打磨第 2 轮验收：ASTC 6×6 + 锐化 mip 链。
/// 路线 2（回退 1536×768）时：宽高断言改 1536/768。

@Test func planetArrayFormatAndMemory() throws {
    let renderer = try #require(MetalRenderer())
    let tex = renderer.planetArray
    #expect(tex.pixelFormat == .astc_6x6_ldr)
    #expect(tex.arrayLength == 10)
    #expect(tex.mipmapLevelCount == 8)
    #expect(tex.width == 2048 && tex.height == 1024)
    #expect(tex.allocatedSize < 20_000_000)   // 实测改前 rgba8 全链 111,902,720B(≈107MB)；
    // 改后实测 15,728,640B（15MiB 整：本机 Metal 每层 1.19MiB 数据 padding 到 1.5MiB；
    // 裸块数据 12,506,240B）。阈值留 27% 裕量跨 GPU padding 差异，仍距 rgba8 回退 5 倍以上。
}

/// 大红斑可见性（本优化的核心目标）。木星 r=17（真实壁纸尺度逻辑半径）置画布中心，
/// 自转对准红斑经度（u=0.3721 / v=0.6143，实测于 2k_jupiter.jpg 像素 762,629），
/// 断言红斑 3×3 红通道均值高于同纬度两侧色带（±0.35r）均值 ≥ 阈值（实测锁定，见注释）。
@Test func jupiterGRSVisibility() throws {
    let renderer = try #require(MetalRenderer())
    let r = 17.0
    let grsU = 0.3721, grsV = 0.6143
    let snap = SceneSnapshot(bodies: [
        RenderBody(center: (-260, 0), radius: 13, texIndex: -1, kind: .sun,
                   atmosphere: false, clouds: false, ring: false, retrograde: false,
                   color: (1, 0.85, 0.45)),
        RenderBody(center: (0, 0), radius: r, texIndex: 5, kind: .planet(.jupiter),
                   atmosphere: false, clouds: false, ring: false, retrograde: false,
                   rotation: 2 * .pi * (grsU - 0.5),   // 盘心 lon 对准红斑子午线
                   color: (0, 0, 0)),
    ], orbits: [], asteroidPoints: [], kuiperPoints: [], maxVisualAngularSpeed: 8)
    // 1440×900（ppu=2）：木星盘 68 物理像素、采样 LOD ~4——对齐真实显示器的采样级
    let tex = try renderer.renderOffscreen(snapshot: snap, width: 1440, height: 900)
    let cx = 719, cy = 449                                  // 画布中心 (719.5, 449.5) 取整
    let grsY = cy + Int(2.0 * r * sin(.pi * (grsV - 0.5))) // v 经 asin 映射：dy=r·sin(π(v−0.5))，ppu=2
    let bandDx = Int(2.0 * 0.35 * r)
    func meanRed(x: Int, y: Int) throws -> Double {
        var s = 0.0
        for dy in -1...1 {
            for dx in -1...1 {
                s += try renderer.readPixel(tex, x: x + dx, y: y + dy).0
            }
        }
        return s / 9
    }
    let grs = try meanRed(x: cx, y: grsY)
    let band = try (meanRed(x: cx - bandDx, y: grsY)
                    + meanRed(x: cx + bandDx, y: grsY)) / 2
    print("GRS Δ=\(grs - band)（grs \(grs) band \(band)）frame=\(try renderer.pixelStats(tex))")
    #expect(grs - band > 0.07)
    // 实测：rgba8+box 基线 Δ=0.110 → ASTC+锐化 Δ=0.115；阈值取改后 ~61%。
    // 探针采样级 LOD≈4（mip3/4 混合）：box 链在该级尚未把红斑抹平（更深 LOD 才坍塌），
    // 锐化增益 +0.005 为边际改善——本断言验收「红斑壁纸尺度可辨」，非新旧管线差分器。
}
