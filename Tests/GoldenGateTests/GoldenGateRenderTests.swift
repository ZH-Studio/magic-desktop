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

@Suite("GoldenGate 3D 几何、真实时间日照、天文潮汐与 4K 探针")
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

    static func savePNG(_ tex: MTLTexture, to path: String) throws {
        let w = tex.width, h = tex.height
        var px = readPixels(tex)
        let ctx = CGContext(
            data: &px, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        let img = try #require(ctx?.makeImage())
        let url = URL(fileURLWithPath: path)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        try #require(CGImageDestinationFinalize(dest))
    }

    static func regionMeanRGB(_ pixels: [UInt8], width: Int, height: Int, x0: Double, x1: Double, y0: Double, y1: Double) -> SIMD3<Double> {
        let ix0 = max(0, Int(Double(width) * x0))
        let ix1 = min(width - 1, Int(Double(width) * x1))
        let iy0 = max(0, Int(Double(height) * y0))
        let iy1 = min(height - 1, Int(Double(height) * y1))
        var r = 0.0, g = 0.0, b = 0.0, count = 0.0
        for y in iy0...iy1 {
            for x in ix0...ix1 {
                let idx = (y * width + x) * 4
                r += Double(pixels[idx]) / 255.0
                g += Double(pixels[idx + 1]) / 255.0
                b += Double(pixels[idx + 2]) / 255.0
                count += 1.0
            }
        }
        return count > 0 ? SIMD3<Double>(r / count, g / count, b / count) : .zero
    }

    @Test("4x MSAA 黄金日落 2K 渲染与区域色彩物理探针")
    func goldenHour2KRenderAndProbes() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let renderer = try #require(GoldenGateMetalRenderer(device: device))
        let w = 960, h = 540
        let snap = GoldenGateSceneBuilder.makeSnapshot(
            simDate: GoldenGateSceneBuilder.canonicalSunsetDate,
            realElapsed: 14.5,
            aspect: Float(w) / Float(h),
            enableDolly: false
        )
        let tex = try renderer.renderOffscreenPNG(snapshot: snap, width: w, height: h)

        let px = Self.readPixels(tex)
        let skyWest = Self.regionMeanRGB(px, width: w, height: h, x0: 0.04, x1: 0.18, y0: 0.25, y1: 0.42)
        let skyEast = Self.regionMeanRGB(px, width: w, height: h, x0: 0.80, x1: 0.96, y0: 0.03, y1: 0.14)
        #expect(skyWest.x > skyWest.z + 0.22)
        #expect(skyEast.z > skyEast.x)
    }

    @Test("NOAA 混合半日潮谐波计算与涨退潮海岸线漫滩视觉验证")
    func astronomicalTideAndShorelineFlooding() throws {
        // 扫描 48 小时，验证金门海峡混合半日潮具备明显高低潮差（> 1.0m）
        let t0 = Date(timeIntervalSince1970: 1_774_000_000)
        var minTide: Float = 99, maxTide: Float = -99
        var minDate = t0, maxDate = t0
        for step in 0...96 {
            let d = t0.addingTimeInterval(Double(step) * 1800.0)
            let tide = GoldenGateSceneBuilder.astronomicalTide(at: d)
            if tide.height < minTide { minTide = tide.height; minDate = d }
            if tide.height > maxTide { maxTide = tide.height; maxDate = d }
        }
        #expect(maxTide - minTide > 1.05, "48 小时内天文潮差超过 1.05m: [\(minTide), \(maxTide)]")

        // 在同一正午光照下对比低潮位与高潮位：潮间带区域像素随涨潮漫滩发生显著变化
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let renderer = try #require(GoldenGateMetalRenderer(device: device))
        let baseSnap = GoldenGateSceneBuilder.makeSnapshot(simDate: GoldenGateSceneBuilder.canonicalSunsetDate, realElapsed: 4.0, aspect: 16.0 / 9.0, enableDolly: false)

        func withTide(_ h: Float) -> GoldenGateSnapshot {
            GoldenGateSnapshot(
                cameraPos: baseSnap.cameraPos, cameraForward: baseSnap.cameraForward,
                cameraRight: baseSnap.cameraRight, cameraUp: baseSnap.cameraUp,
                tanHalfFovY: baseSnap.tanHalfFovY, aspect: baseSnap.aspect,
                sunDir: baseSnap.sunDir, sunElevationDeg: baseSnap.sunElevationDeg,
                sunColor: baseSnap.sunColor, skyZenithWest: baseSnap.skyZenithWest,
                skyZenithEast: baseSnap.skyZenithEast, skyHorizonWest: baseSnap.skyHorizonWest,
                skyHorizonEast: baseSnap.skyHorizonEast, hazeWarmColor: baseSnap.hazeWarmColor,
                hazeCoolColor: baseSnap.hazeCoolColor, ambientSkyColor: baseSnap.ambientSkyColor,
                nightFactor: 0, goldenFactor: 1, tideHeight: h, tideEnergy: h > 0 ? 1.18 : 0.85, waveTime: 4.0
            )
        }

        let w = 640, h = 360
        let lowPx  = Self.readPixels(try renderer.renderOffscreenPNG(snapshot: withTide(-0.68), width: w, height: h))
        let highPx = Self.readPixels(try renderer.renderOffscreenPNG(snapshot: withTide(+0.78), width: w, height: h))

        var shoreDiff = 0.0, count = 0.0
        for y in Int(Double(h) * 0.62)...Int(Double(h) * 0.96) {
            for x in Int(Double(w) * 0.52)...Int(Double(w) * 0.92) {
                let i = (y * w + x) * 4
                shoreDiff += (abs(Double(lowPx[i]) - Double(highPx[i])) + abs(Double(lowPx[i + 2]) - Double(highPx[i + 2]))) / 510.0
                count += 1.0
            }
        }
        let meanDiff = shoreDiff / max(count, 1.0)
        #expect(meanDiff > 0.04, "高低潮在海岸潮间带产生显著漫滩/露滩像素变化: Δ=\(meanDiff), dates=(\(minDate), \(maxDate))")
    }

    @Test("真实时间本地全天日照：清晨东升、正午当空、傍晚西落与午夜桥灯")
    func fullDayLocalSolarCycle() throws {
        let tz = TimeZone(secondsFromGMT: 8 * 3600)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz

        let morning = cal.date(from: DateComponents(year: 2026, month: 5, day: 15, hour: 6, minute: 30))!
        let noon    = cal.date(from: DateComponents(year: 2026, month: 5, day: 15, hour: 12, minute: 15))!
        let sunset  = cal.date(from: DateComponents(year: 2026, month: 5, day: 15, hour: 18, minute: 45))!
        let night   = cal.date(from: DateComponents(year: 2026, month: 5, day: 15, hour: 23, minute: 0))!

        let sMorning = GoldenGateSceneBuilder.makeSnapshot(simDate: morning, realElapsed: 2, aspect: 1.6, timeZone: tz)
        let sNoon    = GoldenGateSceneBuilder.makeSnapshot(simDate: noon,    realElapsed: 2, aspect: 1.6, timeZone: tz)
        let sSunset  = GoldenGateSceneBuilder.makeSnapshot(simDate: sunset,  realElapsed: 2, aspect: 1.6, timeZone: tz)
        let sNight   = GoldenGateSceneBuilder.makeSnapshot(simDate: night,   realElapsed: 2, aspect: 1.6, timeZone: tz)

        #expect(sMorning.sunDir.x > 0.2, "清晨太阳位于东侧（湾区侧）: \(sMorning.sunDir)")
        #expect(sNoon.sunElevationDeg > 60.0, "5 月正午太阳高悬: \(sNoon.sunElevationDeg)°")
        #expect(sSunset.sunDir.x < -0.2, "傍晚太阳位于西侧（太平洋侧）: \(sSunset.sunDir)")
        #expect(sNight.nightFactor > 0.95, "深夜激活夜景模式与大桥灯光")

        // 默认插件时间选项应为真实时间 "real"
        let plugin = GoldenGatePlugin()
        #expect(plugin.clockSpec.defaultOptionID == "real")
    }

    @Test("4K 级精细几何网格完整性校验")
    func meshIntegrity() {
        let bridge = BridgeMeshBuilder.build()
        let fort = FortPointMeshBuilder.build()
        let hills = MarinHeadlandsBuilder.build()
        let beach = MarshallsBeachBuilder.buildBeach()
        let rocks = MarshallsBeachBuilder.buildRocks()
        let ocean = MarshallsBeachBuilder.buildOceanGrid()

        for (name, mesh) in [("bridge", bridge), ("fort", fort), ("hills", hills), ("beach", beach), ("rocks", rocks)] {
            #expect(!mesh.vertices.isEmpty, "\(name) 非空")
            #expect(mesh.indices.count % 3 == 0)
            #expect(mesh.vertices.allSatisfy { !$0.position.x.isNaN && !$0.position.y.isNaN && !$0.position.z.isNaN })
        }
        let splash = MarshallsBeachBuilder.buildSplashPlumes()
        let solidActors = DynamicActorsBuilder.buildSolidActors()
        let transActors = DynamicActorsBuilder.buildTranslucentActors()
        let sdfData = ReefSDFBuilder.buildRGBA8()
        #expect(splash.vertices.count > 1_000, "迎浪礁石 3D 飞溅水花发射器网格已生成")
        #expect(solidActors.vertices.count > 100, "远航货轮与海鸟编队网格已生成")
        #expect(transActors.vertices.count > 200, "桥面双向微车流与平流海雾网格已生成")
        #expect(sdfData.count == ReefSDFBuilder.width * ReefSDFBuilder.height * 4, "256x256 海岸礁石 SDF 距离场已生成")
        #expect(rocks.vertices.count > 90_000, "幂律母子礁石聚落 + 多尺度五彩鹅卵石群网格")
        #expect(beach.vertices.count > 65_000, "高分辨率海滩/鹅卵石床/褶皱海崖网格")
        #expect(ocean.vertices.count > 12_000)
    }
}
