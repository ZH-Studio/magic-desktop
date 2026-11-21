import Testing
import Metal
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Foundation
import GoldenGateCore
import GoldenGateGeometry
import GoldenGateRenderer
import GoldenGatePlugin

@Suite("GoldenGate 3D 几何、物理历算与像素探针")
struct GoldenGateRenderTests {

    static func readPixels(_ tex: MTLTexture) -> [UInt8] {
        let w = tex.width, h = tex.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        pixels.withUnsafeMutableBytes { raw in
            tex.getBytes(
                raw.baseAddress!, bytesPerRow: w * 4,
                from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0
            )
        }
        return pixels
    }

    static func regionMeanRGB(_ pixels: [UInt8], width: Int, height: Int, x0: Double, x1: Double, y0: Double, y1: Double) -> SIMD3<Double> {
        let ix0 = max(0, Int(Double(width) * x0))
        let ix1 = min(width - 1, Int(Double(width) * x1))
        let iy0 = max(0, Int(Double(height) * y0))
        let iy1 = min(height - 1, Int(Double(height) * y1))
        var r = 0.0, g = 0.0, b = 0.0
        var count = 0.0
        for y in iy0...iy1 {
            for x in ix0...ix1 {
                let idx = (y * width + x) * 4
                r += Double(pixels[idx]) / 255.0
                g += Double(pixels[idx + 1]) / 255.0
                b += Double(pixels[idx + 2]) / 255.0
                count += 1.0
            }
        }
        guard count > 0 else { return .zero }
        return SIMD3<Double>(r / count, g / count, b / count)
    }

    @Test("黄金日落首帧渲染与区域色彩物理探针（西暖金、东钢蓝、南塔国际橘、近滩碎浪）")
    func goldenHourSceneRegionProbes() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let renderer = try #require(GoldenGateMetalRenderer(device: device))
        let w = 960, h = 540
        let snap = GoldenGateSceneBuilder.makeSnapshot(
            simDate: GoldenGateSceneBuilder.canonicalSunsetDate,
            realElapsed: 2.0,
            aspect: Float(w) / Float(h)
        )
        let tex = try renderer.renderOffscreenPNG(snapshot: snap, width: w, height: h)
        let px = Self.readPixels(tex)

        // 1. 左侧低空琥珀霞光显著暖于且亮于右上方深邃钢蓝天顶
        let skyWest = Self.regionMeanRGB(px, width: w, height: h, x0: 0.04, x1: 0.18, y0: 0.25, y1: 0.42)
        let skyEast = Self.regionMeanRGB(px, width: w, height: h, x0: 0.80, x1: 0.96, y0: 0.03, y1: 0.14)
        #expect(skyWest.x > skyWest.z + 0.25, "西侧日落天空呈强烈暖金色: \(skyWest)")
        #expect(skyEast.z > skyEast.x, "东侧天顶呈深邃冷钢蓝色: \(skyEast)")

        // 2. 南塔区域存在明显的国际橘高红蓝差像素
        var maxOrangeRB = 0.0
        for y in Int(Double(h) * 0.13)...Int(Double(h) * 0.40) {
            for x in Int(Double(w) * 0.73)...Int(Double(w) * 0.79) {
                let idx = (y * w + x) * 4
                let rb = Double(px[idx]) / 255.0 - Double(px[idx + 2]) / 255.0
                if rb > maxOrangeRB { maxOrangeRB = rb }
            }
        }
        #expect(maxOrangeRB > 0.35, "南塔区域检测到鲜明国际橘结构像素: max(R-B)=\(maxOrangeRB)")

        // 3. 近景海面与礁石区兼有深色海蚀岩暗部与明亮浪花高光（高动态微对比度）
        var minLum = 1.0, maxLum = 0.0
        for y in Int(Double(h) * 0.60)...Int(Double(h) * 0.94) {
            for x in Int(Double(w) * 0.08)...Int(Double(w) * 0.70) {
                let idx = (y * w + x) * 4
                let lum = (0.299 * Double(px[idx]) + 0.587 * Double(px[idx + 1]) + 0.114 * Double(px[idx + 2])) / 255.0
                minLum = min(minLum, lum)
                maxLum = max(maxLum, lum)
            }
        }
        #expect(minLum < 0.15 && maxLum > 0.65, "近景同时具备深沉海蚀岩与明亮浪花反差: min=\(minLum), max=\(maxLum)")
    }

    @Test("海浪与三维推进运镜在相邻时间点产生真实画面变化")
    func waveAndDollyMotionProbe() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let renderer = try #require(GoldenGateMetalRenderer(device: device))
        let w = 480, h = 270
        let s1 = GoldenGateSceneBuilder.makeSnapshot(simDate: GoldenGateSceneBuilder.canonicalSunsetDate, realElapsed: 0.0, aspect: 16.0 / 9.0)
        let s2 = GoldenGateSceneBuilder.makeSnapshot(simDate: GoldenGateSceneBuilder.canonicalSunsetDate, realElapsed: 25.0, aspect: 16.0 / 9.0)

        let p1 = Self.readPixels(try renderer.renderOffscreenPNG(snapshot: s1, width: w, height: h))
        let p2 = Self.readPixels(try renderer.renderOffscreenPNG(snapshot: s2, width: w, height: h))

        var diffSum = 0.0
        let startIdx = (h / 2) * w * 4
        for i in stride(from: startIdx, to: p1.count, by: 4) {
            diffSum += abs(Double(p1[i]) - Double(p2[i])) / 255.0
        }
        let meanLowerDiff = diffSum / Double((w * h) / 2)
        #expect(meanLowerDiff > 0.015, "下半幅海洋与近景礁石随时间推进显著流动: Δ=\(meanLowerDiff)")
    }

    @Test("全时段太阳历算与夜景模式正常渲染（正午高于地平线、午夜触发夜灯）")
    func solarEphemerisAndNightMode() throws {
        // 旧金山 UTC-8：UTC 20:00 约为当地正午 12:00；UTC 08:00 约为当地午夜 00:00
        let sfNoon = Date(timeIntervalSince1970: 1_774_036_800)     // 2026-03-20 20:00 UTC
        let sfMidnight = Date(timeIntervalSince1970: 1_773_993_600) // 2026-03-20 08:00 UTC

        let noonSnap = GoldenGateSceneBuilder.makeSnapshot(simDate: sfNoon, realElapsed: 5.0, aspect: 1.6)
        let nightSnap = GoldenGateSceneBuilder.makeSnapshot(simDate: sfMidnight, realElapsed: 5.0, aspect: 1.6)

        #expect(noonSnap.sunElevationDeg > 35.0, "春分旧金山正午太阳高度角 > 35°: \(noonSnap.sunElevationDeg)")
        #expect(nightSnap.sunElevationDeg < -20.0, "旧金山午夜太阳在地平线以下: \(nightSnap.sunElevationDeg)")
        #expect(nightSnap.nightFactor > 0.95)

        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let plugin = GoldenGatePlugin()
        try plugin.prepare(device: device)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 320, height: 200, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        let tex = try #require(device.makeTexture(descriptor: desc))
        let cmd = try plugin.encodeFrame(simDate: sfMidnight, realElapsed: 5.0, to: tex)
        cmd.commit()
        cmd.waitUntilCompleted()
        #expect(cmd.status == .completed)
    }

    @Test("几何网格完整性：非空、无 NaN、顶点量级合理")
    func meshIntegrity() {
        let bridge = BridgeMeshBuilder.build()
        let fort = FortPointMeshBuilder.build()
        let hills = MarinHeadlandsBuilder.build()
        let beach = MarshallsBeachBuilder.buildBeach()
        let rocks = MarshallsBeachBuilder.buildRocks()
        let ocean = MarshallsBeachBuilder.buildOceanGrid()

        for (name, mesh) in [("bridge", bridge), ("fort", fort), ("hills", hills),
                             ("beach", beach), ("rocks", rocks)] {
            #expect(!mesh.vertices.isEmpty, "\(name) 顶点非空")
            #expect(mesh.indices.count % 3 == 0, "\(name) 索引为三角形")
            let bad = mesh.vertices.filter { v in
                v.position.x.isNaN || v.position.y.isNaN || v.position.z.isNaN
            }
            #expect(bad.isEmpty, "\(name) 无 NaN 顶点")
        }
        #expect(ocean.vertices.count > 10_000, "高密度海洋网格")
        #expect(bridge.indices.count > 10_000, "桥体网格丰富度")
        #expect(rocks.vertices.count > 40_000, "高细节节理切割礁石群网格丰富度")
    }
}
