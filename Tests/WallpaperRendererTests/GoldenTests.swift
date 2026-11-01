import Testing
import Foundation
import CoreGraphics
import ImageIO
@testable import WallpaperRenderer
@testable import SceneMapper

/// Task 15：golden 基线——整帧渲染与固化的基线 PNG 逐像素比对。
/// 固定日期 2026-10-31（timeIntervalSince1970 1793433600）、720×450、1x 采样。
/// 场景对该日期是纯函数（带点 SeededGenerator 定种子、星野 hash21 确定性哈希），
/// 同 GPU 逐位复现；阈值只兜跨 GPU/驱动的浮点差异。
let goldenDate = Date(timeIntervalSince1970: 1793433600)  // 2026-10-31（固定）

@Test func goldenImageMatches() throws {
    let renderer = try #require(MetalRenderer())
    let snap = SceneMapper().snapshot(date: goldenDate, aspect: 720.0 / 450.0)
    let tex = try renderer.renderOffscreen(snapshot: snap, width: 720, height: 450)

    // 一次性基线写入：WRITE_GOLDEN_BASELINE=1 TOOLCHAINS=swift swift test --filter GoldenTests
    if ProcessInfo.processInfo.environment["WRITE_GOLDEN_BASELINE"] == "1" {
        let url = URL(fileURLWithPath: "Tests/WallpaperRendererTests/Fixtures/golden-720x450.png")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try renderer.savePNG(tex, to: url)
        print("基线已写入 \(url.path)")
        return
    }

    guard let baseline = try loadBaselinePNG() else {
        Issue.record("缺基线 PNG——先 WRITE_GOLDEN_BASELINE=1 swift test --filter GoldenTests 生成")
        return
    }
    let result = try renderer.readAllPixels(tex)
    #expect(result.count == baseline.count)
    var sumDiff = 0.0
    var bigDiff = 0
    for i in stride(from: 0, to: result.count, by: 4) {
        // 比全三通道（逐通道取最大差）：只比 R 会漏掉纯色相/饱和度漂移
        let d = abs(Double(result[i]) - Double(baseline[i]))
        let d2 = abs(Double(result[i + 1]) - Double(baseline[i + 1]))
        let d3 = abs(Double(result[i + 2]) - Double(baseline[i + 2]))
        let m = max(d, d2, d3)
        sumDiff += m
        if m > 38 { bigDiff += 1 }
    }
    let n = Double(result.count / 4)
    #expect(sumDiff / n < 12)           // 平均绝对差 < 12/255
    #expect(Double(bigDiff) / n < 0.03) // 大偏差像素占比 < 3%（容忍 GPU 差异）
}

/// 基线 PNG → RGBA8 字节（sRGB + premultipliedLast，与写盘/savezPNG 布局互逆）。
/// `.process` 可能保目录也可能拍平——先试 Fixtures 子目录再试 bundle 根。
func loadBaselinePNG() throws -> [UInt8]? {
    let url = Bundle.module.url(forResource: "golden-720x450", withExtension: "png", subdirectory: "Fixtures")
        ?? Bundle.module.url(forResource: "golden-720x450", withExtension: "png")
    guard let url,
          let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    let w = img.width, h = img.height
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    guard let data = ctx.data else { return nil }
    return [UInt8](UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
}
