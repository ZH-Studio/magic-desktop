import Testing
import Metal
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Foundation
import GoldenGateCore
import GoldenGateGeometry
import GoldenGateRenderer

@Suite("GoldenGate 渲染链路")
struct GoldenGateRenderTests {

    /// 渲染一帧并落 PNG（M4 视觉校准入口：/tmp/gg_metal_<tag>.png）
    static func renderAndSavePNG(
        renderer: GoldenGateMetalRenderer,
        simDate: Date,
        realElapsed: TimeInterval,
        width: Int, height: Int,
        tag: String
    ) throws -> URL {
        let aspect = Float(width) / Float(height)
        let snap = GoldenGateSceneBuilder.makeSnapshot(
            simDate: simDate, realElapsed: realElapsed, aspect: aspect)
        let tex = try renderer.renderOffscreenPNG(snapshot: snap, width: width, height: height)

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
            tex.getBytes(
                raw.baseAddress!, bytesPerRow: width * 4,
                from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        let ctx = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let img = try #require(ctx?.makeImage())
        let url = URL(fileURLWithPath: "/tmp/gg_metal_\(tag).png")
        let dest = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        try #require(CGImageDestinationFinalize(dest))
        return url
    }

    @Test("着色器库编译 + 黄金日落首帧离屏渲染 + PNG 落盘")
    func goldenHourFirstFrame() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            Issue.record("无 Metal 设备")
            return
        }
        guard let renderer = GoldenGateMetalRenderer(device: device) else {
            let reason = GoldenGateMetalRenderer.lastInitError?.localizedDescription ?? "未知"
            Issue.record("渲染器初始化失败: \(reason)")
            return
        }
        let url = try Self.renderAndSavePNG(
            renderer: renderer,
            simDate: GoldenGateSceneBuilder.canonicalSunsetDate,
            realElapsed: 2.0,
            width: 1280, height: 720,
            tag: "v1_t002")
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(FileManager.default.fileSize(atPath: url.path) > 50_000)   // 非黑帧粗检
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
        #expect(ocean.vertices.count > 1000, "海洋网格密度")
        #expect(bridge.indices.count > 10_000, "桥体网格丰富度")
        #expect(rocks.vertices.count > 1_500, "礁石群网格丰富度（低模+法线贴图方案）")
    }
}

extension FileManager {
    func fileSize(atPath path: String) -> Int {
        (try? attributesOfItem(atPath: path)[.size] as? Int) ?? 0
    }
}
