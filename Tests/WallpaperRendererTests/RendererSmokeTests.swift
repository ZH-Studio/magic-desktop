import Testing
import Foundation
import SceneMapper
@testable import WallpaperRenderer

@Test func offscreenRenderProducesPixels() throws {
    // 本机为真实 Mac（有 GPU）：MetalRenderer() 返回 nil 应报失败而不是跳过
    let renderer = try #require(MetalRenderer())
    let tex = try renderer.renderOffscreen(snapshot: .testSnapshot, width: 320, height: 200)
    #expect(tex.width == 320 && tex.height == 200)
    let stats = try renderer.pixelStats(tex)
    #expect(stats.litFraction > 0.01)   // 有内容
    #expect(stats.maxBrightness > 0.9)  // 太阳核心接近白
    #expect(stats.meanBrightness < 0.25) // 整体是深空
}
