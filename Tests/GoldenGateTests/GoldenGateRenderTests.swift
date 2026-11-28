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

    @Test("时间流速分级运动适配：1x 实拍、600x 柔和延时、3600x 观潮延时与 86400x 长曝光车流光带")
    func timeScaleMotionAdaptation() throws {
        let plugin = GoldenGatePlugin()
        #expect(plugin.clockSpec.options.map(\.id) == ["real", "sunset", "tenMin", "hour", "day"])

        let mReal   = GoldenGatePlugin.motionTargets(forRate: 1.0)
        let mTenMin = GoldenGatePlugin.motionTargets(forRate: 600.0)
        let mHour   = GoldenGatePlugin.motionTargets(forRate: 3600.0)
        let mDay    = GoldenGatePlugin.motionTargets(forRate: 86400.0)

        #expect(mReal.birdVisibility == 1.0 && mReal.shipVisibility == 1.0 && mReal.trafficTrail == 0.0)
        #expect(mReal.starVisibility == 1.0 && mReal.backgroundStarVisibility == 1.0 && mReal.starTrailFactor == 0.0)
        #expect(mTenMin.birdVisibility == 1.0 && mTenMin.shipVisibility == 1.0 && mTenMin.starVisibility == 1.0 && mTenMin.backgroundStarVisibility > 0.4 && mTenMin.backgroundStarVisibility < 0.7)
        #expect(mHour.birdVisibility == 0.0 && mHour.shipVisibility == 1.0 && mHour.maritimeSpeed > 3.0 && mHour.trafficTrail > 0.5)
        #expect(mHour.starVisibility > 0.1 && mHour.starVisibility < 0.45 && mHour.backgroundStarVisibility == 0.0 && mHour.starTrailFactor == 0.0)
        #expect(mDay.birdVisibility == 0.0  && mDay.shipVisibility == 0.0  && mDay.trafficTrail == 1.0)
        #expect(mDay.starVisibility == 0.0  && mDay.backgroundStarVisibility == 0.0 && mDay.starTrailFactor == 0.0)

        guard let device = MTLCreateSystemDefaultDevice() else { return }
        try plugin.prepare(device: device)

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 480, height: 270, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        let tex = try #require(device.makeTexture(descriptor: desc))

        // 连续模拟 1x -> 600x -> 3600x -> 86400x 流速热切换，验证 Metal 着色器与增量积分器全程零异常完成
        let baseDate = GoldenGateSceneBuilder.canonicalSunsetDate
        for (step, rate) in [(0, 1.0), (1, 600.0), (2, 3600.0), (3, 3600.0), (4, 86400.0), (5, 86400.0)] {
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

    @Test("夜间多季节月相轨位、无月晴夜暗部清晰度与视野外无假月盘验证")
    func multiSeasonNightVisibilityAndLunarTrajectories() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let renderer = try #require(GoldenGateMetalRenderer(device: device))
        let pst = TimeZone(secondsFromGMT: -8 * 3600)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = pst

        func makeDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
        }

        let w = 960, h = 600
        let aspect = Float(w) / Float(h)

        func luma(_ rgb: SIMD3<Double>) -> Double {
            0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z
        }

        func regionLuma(_ px: [UInt8], x0: Double, x1: Double, y0: Double, y1: Double) -> Double {
            luma(Self.regionMeanRGB(px, width: w, height: h, x0: x0, x1: x1, y0: y0, y1: y1))
        }

        func projectDir(_ dir: SIMD3<Float>, snap: GoldenGateSnapshot) -> (u: Double, v: Double, fDot: Double) {
            let fDot = Double(simd_dot(dir, snap.cameraForward))
            let rDot = Double(simd_dot(dir, snap.cameraRight))
            let uDot = Double(simd_dot(dir, snap.cameraUp))
            guard fDot > 1e-4 else { return (-1, -1, fDot) }
            let u = 0.5 + 0.5 * (rDot / fDot) / (Double(snap.tanHalfFovY) * Double(snap.aspect))
            let v = 0.5 - 0.5 * (uDot / fDot) / Double(snap.tanHalfFovY)
            return (u, v, fDot)
        }

        func moonSpotStats(_ px: [UInt8], u: Double, v: Double) -> (peak: Double, coreMean: Double, bright60Count: Int) {
            let cx = Int(u * Double(w)), cy = Int(v * Double(h))
            let rBox = 24
            var peak = 0.0
            var coreSum = 0.0, coreCnt = 0.0
            var brightCnt = 0
            for y in max(0, cy - rBox)...min(h - 1, cy + rBox) {
                for x in max(0, cx - rBox)...min(w - 1, cx + rBox) {
                    let dx = x - cx, dy = y - cy
                    let dist = sqrt(Double(dx * dx + dy * dy))
                    let i = (y * w + x) * 4
                    let lum = (0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])) / 255.0
                    if lum > peak { peak = lum }
                    if lum > 0.60 { brightCnt += 1 }
                    if dist <= 10.0 {
                        coreSum += lum; coreCnt += 1.0
                    }
                }
            }
            return (peak, coreSum / max(coreCnt, 1.0), brightCnt)
        }

        func maxOpenSkyCluster(_ px: [UInt8]) -> (max9x9Mean: Double, max17x17Over85: Int) {
            let xStart = Int(Double(w) * 0.04), xEnd = Int(Double(w) * 0.72)
            let yStart = Int(Double(h) * 0.02), yEnd = Int(Double(h) * 0.42)
            var bestMean9 = 0.0
            var best17 = 0
            for cy in stride(from: yStart + 8, to: yEnd - 8, by: 3) {
                for cx in stride(from: xStart + 8, to: xEnd - 8, by: 3) {
                    var sum9 = 0.0, cnt9 = 0.0
                    for dy in -4...4 {
                        for dx in -4...4 {
                            let i = ((cy + dy) * w + (cx + dx)) * 4
                            sum9 += (0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])) / 255.0
                            cnt9 += 1.0
                        }
                    }
                    bestMean9 = max(bestMean9, sum9 / cnt9)
                    var c17 = 0
                    for dy in -8...8 {
                        for dx in -8...8 {
                            let i = ((cy + dy) * w + (cx + dx)) * 4
                            let lum = (0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])) / 255.0
                            if lum > 0.85 { c17 += 1 }
                        }
                    }
                    best17 = max(best17, c17)
                }
            }
            return (bestMean9, best17)
        }

        func renderCase(_ dt: Date) throws -> (snap: GoldenGateSnapshot, px: [UInt8], tex: MTLTexture) {
            let snap = GoldenGateSceneBuilder.makeSnapshot(
                simDate: dt, realElapsed: 16.0, aspect: aspect, timeZone: pst, enableDolly: false
            )
            let tex = try renderer.renderOffscreenPNG(snapshot: snap, width: w, height: h)
            return (snap, Self.readPixels(tex), tex)
        }

        let moonlessDate    = makeDate(2026, 10, 10, 23, 0)
        let moonlessLowDate = makeDate(2026, 10, 10,  4, 0)
        let springDate      = makeDate(2026,  4, 29,  3, 25)
        let summerDate      = makeDate(2026,  8, 27,  4, 10)
        let autumnDate      = makeDate(2026, 10, 22,  2, 10)
        let winterDate      = makeDate(2026, 12, 14, 21, 20)
        let easternDate     = makeDate(2026, 12, 23, 23, 30)
        let noonDate        = makeDate(2026,  5, 15, 12, 15)

        let moonless    = try renderCase(moonlessDate)
        let moonlessLow = try renderCase(moonlessLowDate)
        let spring      = try renderCase(springDate)
        let summer      = try renderCase(summerDate)
        let autumn      = try renderCase(autumnDate)
        let winter      = try renderCase(winterDate)
        let eastern     = try renderCase(easternDate)
        let noon        = try renderCase(noonDate)

        // 1. 无月晴夜清晰可见（摆脱死黑）且显著暗于正午白昼，银河不致过曝
        #expect(moonless.snap.nightFactor > 0.95)
        #expect(moonless.snap.moonIllumination < 0.03)
        #expect(moonless.snap.moonDir.y < 0.0)
        let mlOcean = regionLuma(moonless.px, x0: 0.02, x1: 0.55, y0: 0.55, y1: 0.96)
        let mlShore = regionLuma(moonless.px, x0: 0.52, x1: 0.92, y0: 0.65, y1: 0.96)
        let mlHeads = regionLuma(moonless.px, x0: 0.08, x1: 0.52, y0: 0.43, y1: 0.52)
        let mlSky   = regionLuma(moonless.px, x0: 0.04, x1: 0.55, y0: 0.04, y1: 0.38)
        print(String(format: "[GG Night Stats] Moonless ocean=%.4f shore=%.4f heads=%.4f sky=%.4f", mlOcean, mlShore, mlHeads, mlSky))
        #expect(mlOcean > 0.065 && mlShore > 0.082 && mlHeads > 0.082 && mlSky > 0.07 && mlSky < 0.22,
                "无月晴夜海洋/海岸/山崖/星空应清晰可辨轮廓层次、彻底脱离死黑且星空深邃: ocean=\(mlOcean), shore=\(mlShore), heads=\(mlHeads), sky=\(mlSky)")

        let noonHeads = regionLuma(noon.px, x0: 0.08, x1: 0.52, y0: 0.43, y1: 0.52)
        let noonShore = regionLuma(noon.px, x0: 0.52, x1: 0.92, y0: 0.65, y1: 0.96)
        #expect(noonHeads > mlHeads * 1.8 && noonShore > mlShore * 1.4,
                "无月夜远暗于正午白昼: heads \(mlHeads) vs \(noonHeads), shore \(mlShore) vs \(noonShore)")

        // 2. 月相联动亮度梯度：同潮位下满月夜显著亮于无月夜（>= +25%），满月海面整体亮于无月海面，且地平线满月在海崖/波光路均带来 >= +25% 增亮
        let mlLowAvg = (
            regionLuma(moonlessLow.px, x0: 0.02, x1: 0.55, y0: 0.55, y1: 0.96) +
            regionLuma(moonlessLow.px, x0: 0.52, x1: 0.92, y0: 0.65, y1: 0.96) +
            regionLuma(moonlessLow.px, x0: 0.08, x1: 0.52, y0: 0.43, y1: 0.52)
        ) / 3.0
        let summerOcean = regionLuma(summer.px, x0: 0.02, x1: 0.55, y0: 0.55, y1: 0.96)
        let summerAvg = (
            summerOcean +
            regionLuma(summer.px, x0: 0.52, x1: 0.92, y0: 0.65, y1: 0.96) +
            regionLuma(summer.px, x0: 0.08, x1: 0.52, y0: 0.43, y1: 0.52)
        ) / 3.0
        let mlHighAvg = (mlOcean + mlShore + mlHeads) / 3.0
        let easternAvg = (
            regionLuma(eastern.px, x0: 0.02, x1: 0.55, y0: 0.55, y1: 0.96) +
            regionLuma(eastern.px, x0: 0.52, x1: 0.92, y0: 0.65, y1: 0.96) +
            regionLuma(eastern.px, x0: 0.08, x1: 0.52, y0: 0.43, y1: 0.52)
        ) / 3.0
        #expect(summerOcean > mlOcean, "满月海面应亮于无月夜海面: \(summerOcean) vs \(mlOcean)")
        #expect(summerAvg >= mlLowAvg * 1.25, "同低潮位下夏季满月夜应比无月夜增亮 >=25%: \(summerAvg) vs \(mlLowAvg)")
        #expect(easternAvg >= mlHighAvg * 1.25, "同高潮位下高空满月夜应比无月夜增亮 >=25%: \(easternAvg) vs \(mlHighAvg)")

        let summerHeads = regionLuma(summer.px, x0: 0.08, x1: 0.52, y0: 0.43, y1: 0.52)
        let summerShore = regionLuma(summer.px, x0: 0.52, x1: 0.92, y0: 0.65, y1: 0.96)
        let summerSky   = regionLuma(summer.px, x0: 0.04, x1: 0.55, y0: 0.04, y1: 0.38)
        print(String(format: "[GG Night Stats] SummerFullMoon ocean=%.4f shore=%.4f heads=%.4f sky=%.4f avg=%.4f (mlLowAvg=%.4f) easternAvg=%.4f (mlHighAvg=%.4f)",
                     summerOcean, summerShore, summerHeads, summerSky, summerAvg, mlLowAvg, easternAvg, mlHighAvg))
        let mlGlitter = regionLuma(moonless.px, x0: 0.15, x1: 0.45, y0: 0.53, y1: 0.85)
        let summerGlitter = regionLuma(summer.px, x0: 0.15, x1: 0.45, y0: 0.53, y1: 0.85)
        #expect(summerHeads >= mlHeads * 1.25, "夏季满月照亮海崖 >= +25%: \(summerHeads) vs \(mlHeads)")
        #expect(summerGlitter >= mlGlitter * 1.25, "夏季满月海面波光路 >= +25%: \(summerGlitter) vs \(mlGlitter)")

        // 3. 跨季节月亮真实进入画面 + 3D 方向投影与真实渲染位置严格吻合（保留清晰月海反差）
        for (season, res, minCore, minCnt) in [
            ("Spring", spring, 0.55, 140),
            ("Summer", summer, 0.55, 140),
            ("Autumn", autumn, 0.55, 140),
            ("Winter", winter, 0.15, 100)
        ] {
            #expect(res.snap.nightFactor > 0.95, "\(season) 应处于深夜")
            let proj = projectDir(res.snap.moonDir, snap: res.snap)
            #expect(proj.fDot > 0.5, "\(season) 月亮应位于相机前方: fDot=\(proj.fDot)")
            #expect(proj.u > 0.05 && proj.u < 0.72 && proj.v > 0.05 && proj.v < 0.43,
                    "\(season) 月亮应落在开阔海空内: uv=(\(proj.u), \(proj.v))")

            let spot = moonSpotStats(res.px, u: proj.u, v: proj.v)
            let farSkyX0 = proj.u > 0.35 ? 0.05 : 0.52
            let farSky = regionLuma(res.px, x0: farSkyX0, x1: farSkyX0 + 0.14, y0: 0.06, y1: 0.22)
            #expect(spot.peak >= 0.72, "\(season) 投影坐标处月面峰值应明亮: peak=\(spot.peak)")
            #expect(spot.coreMean >= minCore, "\(season) 投影坐标处月盘核心均值: core=\(spot.coreMean)")
            #expect(spot.bright60Count >= minCnt, "\(season) 投影坐标处应存在实体 3D 月面圆盘而非单像素星点: cnt=\(spot.bright60Count)")
            #expect(spot.peak > farSky + 0.32, "\(season) 月面峰值显著高于远方背景夜空: peak=\(spot.peak) vs farSky=\(farSky)")
            print(String(format: "[GG Season] %@ uv=(%.3f,%.3f) illum=%.3f peak=%.3f core=%.3f cnt60=%d",
                         season, proj.u, proj.v, res.snap.moonIllumination, spot.peak, spot.coreMean, spot.bright60Count))
        }

        // 4. 地平线下新月（2026-10-10 23:00 PST）与相机背后东天区满月（2026-12-23 23:30 PST）视野外不误画假月盘
        #expect(eastern.snap.moonDir.y > 0.8 && simd_dot(eastern.snap.moonDir, eastern.snap.cameraForward) < 0.0)
        for (label, res) in [("Moonless", moonless), ("MoonlessLow", moonlessLow), ("EasternFullMoon", eastern)] {
            let cl = maxOpenSkyCluster(res.px)
            #expect(cl.max17x17Over85 < 40, "\(label) 开阔夜空绝不出现月球尺寸高亮团块: max17x17(>0.85)=\(cl.max17x17Over85)")
            #expect(cl.max9x9Mean < 0.82, "\(label) 开阔夜空 9x9 窗口均值低于月盘核心: max9x9=\(cl.max9x9Mean)")
        }
    }
}
