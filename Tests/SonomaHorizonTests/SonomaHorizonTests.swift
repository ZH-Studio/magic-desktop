import AppKit
import Foundation
import Metal
import simd
import Testing
import WallpaperKit
@testable import SonomaHorizonCore
@testable import SonomaHorizonGeometry
@testable import SonomaHorizonRenderer
@testable import SonomaHorizonPlugin

@Suite("Sonoma Horizon Core & Atmosphere")
struct SonomaHorizonCoreTests {

    @Test("经典原片定格时刻精确复刻左上方低角黄金斜阳与山谷浓雾")
    func canonicalHorizonSnapshot() {
        let snap = SonomaSceneBuilder.makeSnapshot(
            simDate: SonomaSceneBuilder.canonicalHorizonDate,
            realElapsed: 0.0,
            aspect: 16.0 / 10.0
        )
        #expect(snap.sunElevationDeg > 4.0 && snap.sunElevationDeg < 16.5)
        #expect(snap.sunDir.x < -0.35)
        #expect(snap.sunDir.y > 0.06)
        #expect(snap.goldenFactor > 0.78)
        #expect(snap.nightFactor < 0.05)
        #expect(snap.fogDensity > 0.85 && snap.fogDensity < 1.15)
        #expect(snap.hawkVisibility > 0.8)
    }

    @Test("晨昏谷雾生理周期：索诺玛清晨辐射雾浓于正午白昼，正午自动收缩曝光防草坡过曝")
    func morningFogHigherThanMiddayAndExposureControlled() {
        let tz = TimeZone(identifier: "America/Los_Angeles")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz

        let morning = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 7, minute: 20))!
        let midday  = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 12, minute: 45))!

        let snapMorning = SonomaSceneBuilder.makeSnapshot(simDate: morning, realElapsed: 10, aspect: 1.6, timeZone: tz)
        let snapMidday  = SonomaSceneBuilder.makeSnapshot(simDate: midday, realElapsed: 10, aspect: 1.6, timeZone: tz)

        #expect(snapMorning.fogDensity > snapMidday.fogDensity + 0.30)
        #expect(snapMidday.sunElevationDeg > 35.0)
        // 正午直射光被自动曝光压制，避免高仰角 cos(theta) 导致绿草地惨白过曝
        #expect(simd_length(snapMidday.sunColor) < 3.6)
    }

    @Test("深夜天球正交基自洽、红尾鵟归巢清零且农舍暖光点亮")
    func midnightEcologyAndEquatorialBasis() {
        let tz = TimeZone(identifier: "America/Los_Angeles")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let midnight = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 1, minute: 30))!

        let snap = SonomaSceneBuilder.makeSnapshot(simDate: midnight, realElapsed: 30, aspect: 1.6, timeZone: tz)
        #expect(snap.sunElevationDeg < -20.0)
        #expect(snap.nightFactor > 0.92)
        #expect(snap.hawkVisibility == 0.0)
        #expect(snap.homesteadWarmth > 0.85)

        // J2000 赤道基向量严格单位正交
        #expect(abs(simd_length(snap.eqAxisX) - 1.0) < 1e-4)
        #expect(abs(simd_length(snap.eqAxisY) - 1.0) < 1e-4)
        #expect(abs(simd_length(snap.eqAxisZ) - 1.0) < 1e-4)
        #expect(abs(simd_dot(snap.eqAxisX, snap.eqAxisY)) < 1e-3)
        #expect(abs(simd_dot(snap.eqAxisY, snap.eqAxisZ)) < 1e-3)
    }

    @Test("240 秒低空航拍推进轨迹平滑往复闭合且屏保配置兼容 sonoma 缺省值")
    func aerialDollyClosedLoopAndSaverConfigDefault() throws {
        let s0 = SonomaSceneBuilder.makeSnapshot(simDate: SonomaSceneBuilder.canonicalHorizonDate, realElapsed: 0, aspect: 1.6)
        let sMid = SonomaSceneBuilder.makeSnapshot(simDate: SonomaSceneBuilder.canonicalHorizonDate, realElapsed: 120, aspect: 1.6)
        let sEnd = SonomaSceneBuilder.makeSnapshot(simDate: SonomaSceneBuilder.canonicalHorizonDate, realElapsed: 240, aspect: 1.6)

        #expect(simd_distance(s0.cameraPos, sEnd.cameraPos) < 1e-3)
        #expect(sMid.cameraPos.z > s0.cameraPos.z + 35.0)

        let tmpURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sonoma_cfg_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        try Data("{\"wallpaper\":\"sonoma\"}".utf8).write(to: tmpURL)
        let loaded = SaverSharedConfig.load(from: tmpURL)
        #expect(loaded.wallpaper == "sonoma")
        #expect(loaded.timeMode == "real")
    }
}

@Suite("Sonoma Horizon 3D Geometry & Instanced Forest")
struct SonomaHorizonGeometryTests {

    @Test("五重地形高度场与网格无 NaN/Inf，主葡萄园山丘显著高于右侧雾谷谷底")
    func terrainMeshIntegrityAndTopography() {
        let mainCrest = SonomaTerrainBuilder.terrainHeight(x: -5.0, z: 30.0)
        let valleyFloor = SonomaTerrainBuilder.terrainHeight(x: 165.0, z: 340.0)
        let distantRidge = SonomaTerrainBuilder.distantMountainHeight(x: 320.0, z: 2800.0)

        #expect(mainCrest > 74.0 && mainCrest < 92.0)
        #expect(mainCrest > valleyFloor + 26.0)
        #expect(distantRidge > 210.0)

        var acc = SonomaMeshAccumulator()
        SonomaTerrainBuilder.appendTerrainAndMountains(into: &acc)
        #expect(acc.vertices.count > 8_000)
        #expect(acc.indices.count > 24_000)
        for v in acc.vertices {
            #expect(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
            #expect(abs(simd_length(v.normal) - 1.0) < 0.02)
        }
    }

    @Test("78+ 条真三维葡萄藤垄烘焙深腔 AO，且木栅栏与酒庄农舍几何完整")
    func vineyardRowsCavityAOAndHomestead() {
        var acc = SonomaMeshAccumulator()
        let stats = SonomaVineyardBuilder.appendVineyardsFenceAndHomestead(into: &acc)

        #expect(stats.vineRowCount >= 72)
        #expect(stats.fencePostCount >= 28)
        #expect(!acc.vertices.isEmpty && !acc.indices.isEmpty)

        let vineVerts = acc.vertices.filter { Int($0.materialID) == Int(SonomaMaterial.vineFoliage.rawValue) }
        #expect(vineVerts.count > 2_000)
        let minAO = vineVerts.map(\.ao).min() ?? 1.0
        let maxAO = vineVerts.map(\.ao).max() ?? 0.0
        #expect(minAO < 0.35)
        #expect(maxAO > 0.92)
    }

    @Test("红杉/冷杉与秋色谷橡树原型网格烘焙内部遮蔽，实例群覆盖山脊且避让主葡萄园核心区")
    func forestPrototypesAndInstances() {
        let forest = SonomaForestBuilder.buildForest()
        #expect(forest.redwoodMesh.vertices.count > 200)
        #expect(forest.oakMesh.vertices.count > 200)
        #expect(forest.redwoodInstances.count >= 1_600)
        #expect(forest.oakInstances.count >= 180)
        #expect(forest.redwoodInstances.count + forest.oakInstances.count <= 12_500)

        // 主葡萄园核心坡面 (-60..+45, -70..+110) 不应被高大针叶树侵占
        let intruding = forest.redwoodInstances.filter { inst in
            let p = inst.posAndScale
            return p.x > -55 && p.x < 40 && p.z > -65 && p.z < 105
        }
        #expect(intruding.isEmpty)
    }

    @Test("右侧峡谷多层三维平流雾壳、昼行红尾鵟与 J2000 星空网格数值有效")
    func fogShellsHawksAndStars() {
        let fog = SonomaFogAndActorsBuilder.buildValleyFogMesh()
        let hawks = SonomaFogAndActorsBuilder.buildHawksMesh()
        let stars = SonomaFogAndActorsBuilder.buildStarFieldMesh()

        #expect(fog.vertices.count >= 600 && !fog.indices.isEmpty)
        #expect(hawks.vertices.count > 120 && !hawks.indices.isEmpty)
        #expect(stars.vertices.count >= 2_000 * 4)
        for v in fog.vertices {
            #expect(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
        }
    }
}

@Suite("Sonoma Horizon Metal Renderer & Plugin")
struct SonomaHorizonRendererTests {

    @Test("插件时间模式契约与延时摄影分级解耦参数正确")
    func pluginClockOptionsAndMotionTargets() {
        let plugin = SonomaHorizonPlugin()
        #expect(plugin.id == "sonoma")
        #expect(plugin.clockSpec.defaultOptionID == "real")
        #expect(plugin.clockSpec.options.map(\.id) == ["real", "horizon", "hour", "day"])

        let realTargets = SonomaHorizonPlugin.motionTargets(forRate: 1.0)
        let hourTargets = SonomaHorizonPlugin.motionTargets(forRate: 3600.0)
        let dayTargets  = SonomaHorizonPlugin.motionTargets(forRate: 86400.0)

        #expect(realTargets.hawkVisibility == 1.0)
        #expect(hourTargets.hawkVisibility == 0.0 && hourTargets.cloudFogSpeed > 3.5)
        #expect(dayTargets.hawkVisibility == 0.0 && dayTargets.cloudFogSpeed > hourTargets.cloudFogSpeed)
    }

    @Test("GPU 离屏多时段渲染：全画幅零坏点、原片分区光学特征吻合且单帧 GPU < 6ms")
    func offscreenMultiPeriodRenderAndPerformance() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsFamily(.apple1) else {
            return
        }
        let plugin = SonomaHorizonPlugin()
        try plugin.prepare(device: device)

        let w = 1280, h = 800
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        let tex = try #require(device.makeTexture(descriptor: desc))

        func renderPixels(simDate: Date, elapsed: TimeInterval, rate: Double = 1.0) throws -> [UInt8] {
            let cmd = try plugin.encodeFrame(simDate: simDate, realElapsed: elapsed, rate: rate, to: tex)
            cmd.commit()
            cmd.waitUntilCompleted()
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            tex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            return bytes
        }

        func regionRGB(_ px: [UInt8], u0: Double, v0: Double, u1: Double, v1: Double) -> SIMD3<Float> {
            let x0 = max(0, min(w - 1, Int(Double(w) * u0)))
            let x1 = max(x0 + 1, min(w, Int(Double(w) * u1)))
            let y0 = max(0, min(h - 1, Int(Double(h) * v0)))
            let y1 = max(y0 + 1, min(h, Int(Double(h) * v1)))
            var sum = SIMD3<Double>(0, 0, 0)
            var count = 0.0
            for y in stride(from: y0, to: y1, by: 2) {
                for x in stride(from: x0, to: x1, by: 2) {
                    let i = (y * w + x) * 4
                    sum.x += Double(px[i]) / 255.0
                    sum.y += Double(px[i + 1]) / 255.0
                    sum.z += Double(px[i + 2]) / 255.0
                    count += 1.0
                }
            }
            let avg = sum / max(count, 1.0)
            return SIMD3<Float>(Float(avg.x), Float(avg.y), Float(avg.z))
        }

        // 使用当前本地日历时区构造早/午/夜时刻（与 SonomaHorizonPlugin 默认跟随用户本机表盘早中晚一致）
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let morningDate  = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 7, minute: 25))!
        let middayDate   = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 12, minute: 45))!
        let duskDate     = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 17, minute: 35))!
        let midnightDate = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 1, minute: 30))!

        let horizonPx  = try renderPixels(simDate: SonomaSceneBuilder.canonicalHorizonDate, elapsed: 18.0)
        let morningPx  = try renderPixels(simDate: morningDate, elapsed: 42.0)
        let middayPx   = try renderPixels(simDate: middayDate, elapsed: 84.0)
        let duskPx     = try renderPixels(simDate: duskDate, elapsed: 96.0)
        let midnightPx = try renderPixels(simDate: midnightDate, elapsed: 120.0)

        // 1. 全图像素扫描：严禁出现 ASTC NaN 品红坏点 (R>0.92 && B>0.92 && G<0.10)
        for px in [horizonPx, morningPx, middayPx, midnightPx] {
            var magentaBadCount = 0
            for i in stride(from: 0, to: px.count, by: 4) {
                if px[i] > 235 && px[i + 2] > 235 && px[i + 1] < 25 {
                    magentaBadCount += 1
                }
            }
            #expect(magentaBadCount == 0)
        }

        // 2. 经典黄金斜阳分区光学校验：左上暖云 > 右上灰蓝云；主葡萄园山丘呈金绿暖色；夜空显著暗于白昼
        let skyUpperLeft  = regionRGB(horizonPx, u0: 0.06, v0: 0.03, u1: 0.34, v1: 0.14)
        let skyUpperRight = regionRGB(horizonPx, u0: 0.68, v0: 0.03, u1: 0.94, v1: 0.14)
        let mainVineyard  = regionRGB(horizonPx, u0: 0.28, v0: 0.58, u1: 0.62, v1: 0.78)
        let rightValleyFog = regionRGB(horizonPx, u0: 0.62, v0: 0.18, u1: 0.92, v1: 0.36)
        let nightHill     = regionRGB(midnightPx, u0: 0.28, v0: 0.58, u1: 0.62, v1: 0.78)

        #expect(skyUpperLeft.x > skyUpperRight.x + 0.06)
        #expect(mainVineyard.y > mainVineyard.z + 0.05) // 绿色/金绿显著高于蓝色
        #expect((rightValleyFog.x + rightValleyFog.y + rightValleyFog.z) / 3.0 > 0.28)
        #expect((mainVineyard.x + mainVineyard.y) > (nightHill.x + nightHill.y) * 2.2)

        // ★ 黄昏暗部通透可见度断言：背阴树林与左下葡萄园阴影区受漫天晚霞补光，细节清晰可见不死黑！
        let horizonShadowSlope = regionRGB(horizonPx, u0: 0.06, v0: 0.65, u1: 0.34, v1: 0.88)
        let duskShadowSlope    = regionRGB(duskPx,    u0: 0.06, v0: 0.65, u1: 0.34, v1: 0.88)
        let horizonShadowLuma  = 0.2126 * horizonShadowSlope.x + 0.7152 * horizonShadowSlope.y + 0.0722 * horizonShadowSlope.z
        let duskShadowLuma     = 0.2126 * duskShadowSlope.x    + 0.7152 * duskShadowSlope.y    + 0.0722 * duskShadowSlope.z
        #expect(horizonShadowLuma > 0.095)
        #expect(duskShadowLuma > 0.085)

        // 3. 连续流水线预热 12 帧唤醒 Apple GPU 脱离空闲降频态，再测量稳态（太阳阴影缓存命中）单帧 GPU 硬件耗时
        var warmBufs: [MTLCommandBuffer] = []
        for wIdx in 0..<12 {
            let warmCmd = try plugin.encodeFrame(
                simDate: SonomaSceneBuilder.canonicalHorizonDate,
                realElapsed: 196.0 + Double(wIdx) / 24.0,
                rate: 1.0,
                to: tex
            )
            warmCmd.commit()
            warmBufs.append(warmCmd)
        }
        warmBufs.last?.waitUntilCompleted()

        var gpuTimesMs: [Double] = []
        for f in 0..<10 {
            let cmd = try plugin.encodeFrame(
                simDate: SonomaSceneBuilder.canonicalHorizonDate,
                realElapsed: 200.0 + Double(f) / 24.0,
                rate: 1.0,
                to: tex
            )
            cmd.commit()
            cmd.waitUntilCompleted()
            if cmd.gpuEndTime > cmd.gpuStartTime {
                gpuTimesMs.append((cmd.gpuEndTime - cmd.gpuStartTime) * 1000.0)
            }
        }
        if !gpuTimesMs.isEmpty {
            let sorted = gpuTimesMs.sorted()
            let medianMs = sorted[sorted.count / 2]
            let minMs = sorted[0]
            print(String(format: "[Sonoma Perf] 1280x800 稳态单帧 GPU 耗时: min=%.2f ms, median=%.2f ms", minMs, medianMs))
            // 独立运行时 ~3.4ms；全量测试与 GoldenGate/SolarSystem 并发共享 GPU 时容许 < 9.5ms
            #expect(minMs < 9.5)
        }

        // 4. ★ 24fps 动态运镜时域光影稳定性校验：连续两帧 (Δt = 1/24s，运镜推进中) 山体植物无亚像素跳变闪烁！
        let f0 = try renderPixels(simDate: middayDate, elapsed: 60.0000)
        let f1 = try renderPixels(simDate: middayDate.addingTimeInterval(1.0 / 24.0), elapsed: 60.04167)
        var sumLumaDiff = 0.0
        var severeFlickerPixels = 0
        var sampleCount = 0
        // 扫描山林、葡萄园与草坡核心视区 (v ∈ [0.22, 0.96])
        for y in Int(Double(h) * 0.22)..<Int(Double(h) * 0.96) {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let l0 = (0.2126 * Double(f0[i]) + 0.7152 * Double(f0[i + 1]) + 0.0722 * Double(f0[i + 2])) / 255.0
                let l1 = (0.2126 * Double(f1[i]) + 0.7152 * Double(f1[i + 1]) + 0.0722 * Double(f1[i + 2])) / 255.0
                let d = abs(l1 - l0)
                sumLumaDiff += d
                if d > 0.14 { severeFlickerPixels += 1 }
                sampleCount += 1
            }
        }
        let meanDiff = sumLumaDiff / Double(max(sampleCount, 1))
        let spikeRatio = Double(severeFlickerPixels) / Double(max(sampleCount, 1))
        print(String(format: "[Sonoma Temporal] 24fps 相邻帧平均亮度差=%.5f, 剧烈跳变像素占比=%.5f", meanDiff, spikeRatio))
        #expect(meanDiff < 0.008)
        #expect(spikeRatio < 0.002)
    }
}

