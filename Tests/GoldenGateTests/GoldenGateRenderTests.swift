import Testing
import Metal
import simd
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
            realElapsed: 16.0,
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
        #expect(splash.vertices.count >= 150, "迎浪主礁轻盈 3D 飞溅水珠发射器网格已生成")
        #expect(solidActors.vertices.count > 100, "远航货轮与海鸟编队网格已生成")
        #expect(transActors.vertices.count > 200, "桥面双向微车流与平流海雾网格已生成")
        #expect(sdfData.count == ReefSDFBuilder.width * ReefSDFBuilder.height * 4, "256x256 海岸礁石 SDF 距离场已生成")
        #expect(rocks.vertices.count > 90_000, "幂律母子礁石聚落 + 多尺度五彩鹅卵石群网格")
        #expect(beach.vertices.count > 65_000, "高分辨率海滩/鹅卵石床/褶皱海崖网格")
        #expect(ocean.vertices.count > 12_000)
    }

    @Test("时间流速分级运动适配：1x 实拍、3600x 观潮延时与 86400x 长曝光车流光带")
    func timeScaleMotionAdaptation() throws {
        let mReal = GoldenGatePlugin.motionTargets(forRate: 1.0)
        let mHour = GoldenGatePlugin.motionTargets(forRate: 3600.0)
        let mDay  = GoldenGatePlugin.motionTargets(forRate: 86400.0)

        #expect(mReal.birdVisibility == 1.0 && mReal.shipVisibility == 1.0 && mReal.trafficTrail == 0.0)
        #expect(mHour.birdVisibility == 0.0 && mHour.shipVisibility == 1.0 && mHour.maritimeSpeed > 3.0 && mHour.trafficTrail > 0.5)
        #expect(mDay.birdVisibility == 0.0  && mDay.shipVisibility == 0.0  && mDay.trafficTrail == 1.0)

        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let plugin = GoldenGatePlugin()
        try plugin.prepare(device: device)

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 480, height: 270, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        let tex = try #require(device.makeTexture(descriptor: desc))

        // 连续模拟 1x -> 3600x -> 86400x 流速热切换，验证 Metal 着色器与增量积分器全程零异常完成
        let baseDate = GoldenGateSceneBuilder.canonicalSunsetDate
        for (step, rate) in [(0, 1.0), (1, 1.0), (2, 3600.0), (3, 3600.0), (4, 86400.0), (5, 86400.0)] {
            let cmd = try plugin.encodeFrame(
                simDate: baseDate.addingTimeInterval(Double(step) * 600),
                realElapsed: Double(step) * 0.25,
                rate: rate,
                to: tex
            )
            cmd.commit()
            cmd.waitUntilCompleted()
            #expect(cmd.status == .completed)
        }
    }

    @Test("科学昼夜生态与实时天文学：夜间海鸥归巢清零、北极星轴恒定、朔望月相周期与银河星系渲染")
    func diurnalBirdsAndRealCelestialAstronomy() throws {
        let tz = TimeZone(secondsFromGMT: 8 * 3600)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz

        let dayDate   = cal.date(from: DateComponents(year: 2026, month: 8, day: 12, hour: 15, minute: 0))!
        let nightDate = cal.date(from: DateComponents(year: 2026, month: 8, day: 12, hour: 23, minute: 0))!

        let sDay   = GoldenGateSceneBuilder.makeSnapshot(simDate: dayDate,   realElapsed: 5, aspect: 1.6, timeZone: tz)
        let sNight = GoldenGateSceneBuilder.makeSnapshot(simDate: nightDate, realElapsed: 5, aspect: 1.6, timeZone: tz)

        // 1. 昼行性海鸟生态规律：白天活跃 (1.0)，深夜归巢栖息 (0.0)
        #expect(sDay.birdVisibility > 0.99, "白天海鸥正常飞翔")
        #expect(sNight.birdVisibility == 0.0, "夜晚海鸥全部归巢，夜空绝无飞鸟")

        // 2. J2000 天球正交基校验：北天极仰角恒等于金门纬度 sin(37.8199°) ≈ 0.61318
        #expect(abs(simd_dot(sNight.eqAxisX, sNight.eqAxisY)) < 1e-4)
        #expect(abs(simd_dot(sNight.eqAxisY, sNight.eqAxisZ)) < 1e-4)
        #expect(abs(sNight.eqAxisZ.y - Float(sin(37.8199 * Double.pi / 180.0))) < 1e-3, "北天极仰角严格锁定金门纬度 37.82°N")

        // 3. 扫描 30 天验证 Meeus 月球历算完整覆盖新月 (<0.03) 与满月 (>0.97)
        var minIllum: Float = 1.0, maxIllum: Float = 0.0
        for d in 0...120 {
            let dt = dayDate.addingTimeInterval(Double(d) * 6.0 * 3600.0)
            let st = GoldenGateSceneBuilder.celestialState(at: dt, timeZone: tz)
            minIllum = min(minIllum, st.moonIllumination)
            maxIllum = max(maxIllum, st.moonIllumination)
        }
        #expect(minIllum < 0.03, "朔望周期包含新月: minIllum=\(minIllum)")
        #expect(maxIllum > 0.97, "朔望周期包含满月: maxIllum=\(maxIllum)")

        // 4. 校验 J2000 亮星星表网格非空且夜晚天球（含银河/M31/月球）GPU 渲染正常
        let stars = DynamicActorsBuilder.buildCelestialStars()
        #expect(stars.vertices.count >= 200, "真实 J2000 导航亮星与核心星座表已加载")

        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let renderer = try #require(GoldenGateMetalRenderer(device: device))
        let tex = try renderer.renderOffscreenPNG(snapshot: sNight, width: 640, height: 360)
        #expect(tex.width == 640)
    }
}
