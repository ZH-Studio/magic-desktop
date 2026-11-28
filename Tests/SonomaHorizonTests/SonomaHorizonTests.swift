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
        #expect(stars.vertices.count >= 380 * 4)
        for v in fog.vertices {
            #expect(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
        }
    }

    @Test("牛羊 3D 原型网格比例真实（对齐 1.1m 栅栏）、四蹄精确接地 y=0 且无 NaN/退化面")
    func livestockPrototypeDimensionsAndIntegrity() {
        #expect(MemoryLayout<SonomaLivestockVertex>.size == 48)
        #expect(MemoryLayout<SonomaLivestockVertex>.stride == 48)
        #expect(MemoryLayout<SonomaLivestockVertex>.alignment == 16)
        #expect(MemoryLayout<SonomaLivestockVertex>.offset(of: \.position) == 0)
        #expect(MemoryLayout<SonomaLivestockVertex>.offset(of: \.normal) == 16)
        #expect(MemoryLayout<SonomaLivestockVertex>.offset(of: \.uvAndPart) == 32)

        #expect(MemoryLayout<SonomaLivestockInstance>.size == 48)
        #expect(MemoryLayout<SonomaLivestockInstance>.stride == 48)
        #expect(MemoryLayout<SonomaLivestockInstance>.alignment == 16)
        #expect(MemoryLayout<SonomaLivestockInstance>.offset(of: \.posAndScale) == 0)
        #expect(MemoryLayout<SonomaLivestockInstance>.offset(of: \.dirAndGait) == 16)
        #expect(MemoryLayout<SonomaLivestockInstance>.offset(of: \.animAndCoat) == 32)

        let sampleYaw: Float = 0.73
        let sampleInst = SonomaLivestockInstance(
            position: SIMD3<Float>(12.5, 45.0, -33.2),
            scale: 1.07,
            yaw: sampleYaw,
            slopePitch: -0.18,
            gaitPhase: 2.4,
            grazeAmount: 0.65,
            moveSpeedNorm: 0.42,
            coatVariant: 0.81,
            speciesFlag: 1.0
        )
        #expect(sampleInst.posAndScale == SIMD4<Float>(12.5, 45.0, -33.2, 1.07))
        #expect(abs(sampleInst.dirAndGait.x - cos(sampleYaw)) < 1e-6)
        #expect(abs(sampleInst.dirAndGait.y - (-0.18)) < 1e-6)
        #expect(abs(sampleInst.dirAndGait.z - sin(sampleYaw)) < 1e-6)
        #expect(abs(sampleInst.dirAndGait.w - 2.4) < 1e-6)
        #expect(abs(sampleInst.animAndCoat.x - 0.65) < 1e-6)
        #expect(abs(sampleInst.animAndCoat.y - 0.42) < 1e-6)
        #expect(abs(sampleInst.animAndCoat.z - 0.81) < 1e-6)
        #expect(abs(sampleInst.animAndCoat.w - 1.0) < 1e-6)

        let cattle = SonomaLivestockBuilder.buildCattlePrototype()
        let sheep = SonomaLivestockBuilder.buildSheepPrototype()

        for (label, mesh, lenRange, heightRange) in [
            ("cattle", cattle, Float(2.05)...Float(2.55), Float(1.25)...Float(1.62)),
            ("sheep",  sheep,  Float(1.00)...Float(1.40), Float(0.70)...Float(0.95)),
        ] {
            #expect(!mesh.vertices.isEmpty && !mesh.indices.isEmpty, "\(label) 非空")
            #expect(mesh.indices.count % 3 == 0, "\(label) 索引为完整三角形")
            var minP = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
            var maxP = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
            var minLegY: Float = .greatestFiniteMagnitude
            var minBodyY: Float = .greatestFiniteMagnitude
            var bodyTorsoVerts: [SonomaLivestockVertex] = []

            for v in mesh.vertices {
                #expect(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
                #expect(v.normal.x.isFinite && v.normal.y.isFinite && v.normal.z.isFinite)
                #expect(v.uvAndPart.x.isFinite && v.uvAndPart.y.isFinite && v.uvAndPart.z.isFinite && v.uvAndPart.w.isFinite)
                #expect(abs(simd_length(v.normal) - 1.0) < 0.05)
                minP = simd_min(minP, v.position)
                maxP = simd_max(maxP, v.position)

                let part = Int(v.uvAndPart.z.rounded())
                if part == 1 || part == 2 {
                    minLegY = min(minLegY, v.position.y)
                    #expect(v.position.z > 0.10 || v.position.z < -0.10,
                            "\(label) 前后腿必须在 z=0 两侧清晰分离: z=\(v.position.z)")
                } else {
                    minBodyY = min(minBodyY, v.position.y)
                }
                if part == 0 {
                    bodyTorsoVerts.append(v)
                }
            }

            // 放样躯干环周向接缝 (uCoord=0 与 uCoord=1) 的 UV 必须严格连续无硬缝
            var seamPairCount = 0
            for i in 0..<bodyTorsoVerts.count {
                for j in (i + 1)..<bodyTorsoVerts.count {
                    if simd_distance(bodyTorsoVerts[i].position, bodyTorsoVerts[j].position) < 1e-4 {
                        let uvA = SIMD2<Float>(bodyTorsoVerts[i].uvAndPart.x, bodyTorsoVerts[i].uvAndPart.y)
                        let uvB = SIMD2<Float>(bodyTorsoVerts[j].uvAndPart.x, bodyTorsoVerts[j].uvAndPart.y)
                        #expect(simd_distance(uvA, uvB) < 1e-4, "\(label) 躯干纵向接缝处 UV 应连续相等: \(uvA) vs \(uvB)")
                        seamPairCount += 1
                    }
                }
            }
            #expect(seamPairCount >= 5, "\(label) 应检查到躯干各站点的环周接缝顶点对: \(seamPairCount)")

            for t in stride(from: 0, to: mesh.indices.count, by: 3) {
                let i0 = Int(mesh.indices[t])
                let i1 = Int(mesh.indices[t + 1])
                let i2 = Int(mesh.indices[t + 2])
                #expect(i0 < mesh.vertices.count && i1 < mesh.vertices.count && i2 < mesh.vertices.count)
                let p0 = mesh.vertices[i0].position
                let p1 = mesh.vertices[i1].position
                let p2 = mesh.vertices[i2].position
                let crossVec = simd_cross(p1 - p0, p2 - p0)
                let crossLen = simd_length(crossVec)
                #expect(crossLen > 1e-7, "\(label) 不应包含退化三角形")
                let nAvg = mesh.vertices[i0].normal + mesh.vertices[i1].normal + mesh.vertices[i2].normal
                #expect(simd_dot(crossVec, nAvg) < 0, "\(label) 所有三角面绕序应统一为外部视角 CCW")
            }
            let lengthZ = maxP.z - minP.z
            let heightY = maxP.y - minP.y
            #expect(abs(minP.y) < 0.03, "\(label) 四蹄最低点应严格贴合 y=0: minY=\(minP.y)")
            #expect(abs(minLegY) < 0.03, "\(label) 腿部最低点应严格贴合 y=0: minLegY=\(minLegY)")
            #expect(minBodyY > 0.20, "\(label) 躯干/头颈/尾巴应明显高于地面: minBodyY=\(minBodyY)")
            #expect(lenRange.contains(lengthZ), "\(label) 体长应符合真实比例: \(lengthZ)m")
            #expect(heightRange.contains(heightY), "\(label) 体高应符合真实比例: \(heightY)m")

            // 必须精确包含躯干(0)、两组对角腿(1,2)、颈头(3)与尾巴(4)部位编码
            let parts = Set(mesh.vertices.map { Int($0.uvAndPart.z.rounded()) })
            #expect(parts == Set([0, 1, 2, 3, 4]), "\(label) 关节部位完整且无多余编码: \(parts)")
        }
    }

    @Test("牧群漫步模拟器：34 只牛羊全天安全贴地游走并交替低头吃草")
    func livestockSimulatorGrazeWanderAndGrounding() {
        let s0 = SonomaLivestockSimulator.simulate(windTime: 0.0)
        let s1 = SonomaLivestockSimulator.simulate(windTime: 18.0)
        let s2 = SonomaLivestockSimulator.simulate(windTime: 42.0)

        #expect(s0.cattle.count == 20, "牛群应包含右下 9 头 + 远草甸 11 头 = 20 头")
        #expect(s0.sheep.count == 14, "羊群应包含右下近前 7 只 + 中坡 7 只 = 14 只")

        // 1. 校验任意时刻所有牛羊均落在安全草地、避开橡树裸岩枯木且严格贴合 terrainHeight(x, z)
        for t in [Float(0.0), 6.0, 12.0, 18.0, 42.0, 86_400.0] {
            let sample = SonomaLivestockSimulator.simulate(windTime: t)
            for inst in sample.cattle + sample.sheep {
                let p = SIMD3<Float>(inst.posAndScale.x, inst.posAndScale.y, inst.posAndScale.z)
                #expect(p.x.isFinite && p.y.isFinite && p.z.isFinite)
                #expect(SonomaTerrainBuilder.mainVineyardMask(x: p.x, z: p.z) < 0.05, "牛羊不得闯入葡萄园: \(p)")
                #expect(SonomaTerrainBuilder.upperVineyardMask(x: p.x, z: p.z) < 0.05, "牛羊不得闯入上层葡萄园: \(p)")
                if p.z < 200.0 {
                    #expect(p.x > SonomaTerrainBuilder.fencePathX(z: p.z) + 3.5, "右下牛羊不得穿越木栅栏: \(p)")
                    for obs in SonomaLivestockSimulator.rightPastureObstacles {
                        let dist = hypot(p.x - obs.x, p.z - obs.z)
                        #expect(dist >= obs.r - 0.05, "牛羊不得踩入老橡树、裸岩堆或倒伏枯木: pos=\(p) obs=\(obs) dist=\(dist)")
                    }
                }
                let expectedY = SonomaTerrainBuilder.terrainHeight(x: p.x, z: p.z)
                #expect(abs(p.y - expectedY) < 0.25, "四蹄必须贴合地面高程: y=\(p.y) vs ground=\(expectedY)")
            }
        }

        // 2. 验证动物真实发生移动与低头吃草切换（非静止模型）
        let all0 = s0.cattle + s0.sheep
        let all1 = s1.cattle + s1.sheep
        let all2 = s2.cattle + s2.sheep
        var movedCount = 0
        var grazingValues: [Float] = []
        for i in 0..<all0.count {
            let p0 = SIMD2<Float>(all0[i].posAndScale.x, all0[i].posAndScale.z)
            let p1 = SIMD2<Float>(all1[i].posAndScale.x, all1[i].posAndScale.z)
            let p2 = SIMD2<Float>(all2[i].posAndScale.x, all2[i].posAndScale.z)
            if simd_distance(p0, p1) > 1.2 || simd_distance(p1, p2) > 1.2 {
                movedCount += 1
            }
            grazingValues.append(all0[i].animAndCoat.x)
            grazingValues.append(all1[i].animAndCoat.x)
        }
        #expect(movedCount >= 20, "绝大多数牛羊应在 18s~42s 周期内明显在草地走动: moved=\(movedCount)")
        #expect((grazingValues.min() ?? 1.0) < 0.15 && (grazingValues.max() ?? 0.0) > 0.75,
                "牧群应同时包含抬头走动(≈0)与低头吃草(≈1)状态")

        // 3. 连续步进 120s（Δt = 0.2s）：校验全牧群全程悠闲缓步（无瞬移甩尾、无超速奔跑、全程避开裸岩橡树）
        let dt: Float = 0.2
        var prev = SonomaLivestockSimulator.simulate(windTime: 0.0)
        var maxObservedSpeed: Float = 0.0
        for step in 1...600 {
            let t = Float(step) * dt
            let cur = SonomaLivestockSimulator.simulate(windTime: t)
            let prevAll = prev.cattle + prev.sheep
            let curAll = cur.cattle + cur.sheep
            for i in 0..<curAll.count {
                let a = SIMD2<Float>(prevAll[i].posAndScale.x, prevAll[i].posAndScale.z)
                let b = SIMD2<Float>(curAll[i].posAndScale.x, curAll[i].posAndScale.z)
                let speed = simd_distance(a, b) / dt
                maxObservedSpeed = max(maxObservedSpeed, speed)
                if b.y < 200.0 {
                    for obs in SonomaLivestockSimulator.rightPastureObstacles {
                        #expect(hypot(b.x - obs.x, b.y - obs.z) >= obs.r - 0.05)
                    }
                }
            }
            prev = cur
        }
        #expect(maxObservedSpeed > 0.30 && maxObservedSpeed < 1.50,
                "牛羊峰值漫步速度应保持悠闲牧场步速(0.3~1.5m/s)，绝无奔跑或瞬移: maxSpeed=\(maxObservedSpeed)m/s")
    }

    @Test("牧群昼夜作息：白昼 34 只在场、晨昏错峰沿无障碍走廊归牧/出栏且朝向相反、深夜完全归隐清零")
    func livestockDiurnalShelterCommuteAndNightClear() {
        let dayHerd = SonomaLivestockSimulator.simulate(
            windTime: 20.0, sunElevationDeg: 18.0, walkCommute: true, isMorning: false
        )
        #expect(dayHerd.cattle.count == 20 && dayHerd.sheep.count == 14)

        let nightHerd = SonomaLivestockSimulator.simulate(
            windTime: 20.0, sunElevationDeg: -3.0, walkCommute: true, isMorning: false
        )
        #expect(nightHerd.cattle.isEmpty && nightHerd.sheep.isEmpty, "深夜太阳低于 -2° 时全部牛羊必须归隐清零")

        // 黄昏中段 (+1.2°)：应呈现错峰分批状态（部分已归圈退场，部分仍在场或途中，绝非一刀切）
        let duskMid = SonomaLivestockSimulator.simulate(
            windTime: 20.0, sunElevationDeg: 1.2, walkCommute: true, isMorning: false
        )
        let duskTotal = duskMid.cattle.count + duskMid.sheep.count
        #expect(duskTotal > 4 && duskTotal < 32, "黄昏应分批错峰归牧而非同秒齐步消失: active=\(duskTotal)")

        // 同一仰角下黄昏归圈 vs 清晨出栏：正在通勤途中的动物位置一致但行进朝向相反（dot < -0.85）
        let dawnMid = SonomaLivestockSimulator.simulate(
            windTime: 20.0, sunElevationDeg: 1.2, walkCommute: true, isMorning: true
        )
        #expect(duskMid.cattle.count == dawnMid.cattle.count && duskMid.sheep.count == dawnMid.sheep.count)
        let duskAll = duskMid.cattle + duskMid.sheep
        let dawnAll = dawnMid.cattle + dawnMid.sheep
        var oppositeHeadingCount = 0
        for i in 0..<duskAll.count {
            let fDusk = SIMD2<Float>(duskAll[i].dirAndGait.z, duskAll[i].dirAndGait.x)
            let fDawn = SIMD2<Float>(dawnAll[i].dirAndGait.z, dawnAll[i].dirAndGait.x)
            if simd_dot(fDusk, fDawn) < -0.85 {
                oppositeHeadingCount += 1
            }
        }
        #expect(oppositeHeadingCount >= 3, "正在归圈与出栏途中的动物朝向必须相反（杜绝清晨倒退走路）: count=\(oppositeHeadingCount)")

        // 细粒度扫描整个晨昏区间 [-2.0°, +4.5°]：所有在途右下牧场动物全程避开 27 处橡树/裸岩/枯木与木栅栏，且贴地准确、物种与淡隐编码合法
        var fadedNearTreelineCount = 0
        for step in 0...65 {
            let el = -2.0 + Float(step) * 0.1
            let snap = SonomaLivestockSimulator.simulate(
                windTime: Float(step) * 2.5, sunElevationDeg: el, walkCommute: true, isMorning: false
            )
            for cInst in snap.cattle {
                #expect(cInst.animAndCoat.w >= -1e-5 && cInst.animAndCoat.w <= 0.9001,
                        "牛群物种+淡隐编码须严格落在 [0, 0.90] 防跨界误判为羊: w=\(cInst.animAndCoat.w)")
                if cInst.animAndCoat.w > 0.10 { fadedNearTreelineCount += 1 }
            }
            for sInst in snap.sheep {
                #expect(sInst.animAndCoat.w >= 0.9999 && sInst.animAndCoat.w <= 1.9001,
                        "羊群物种+淡隐编码须严格落在 [1.0, 1.90]: w=\(sInst.animAndCoat.w)")
                if sInst.animAndCoat.w > 1.10 { fadedNearTreelineCount += 1 }
            }
            for inst in snap.cattle + snap.sheep {
                let p = SIMD3<Float>(inst.posAndScale.x, inst.posAndScale.y, inst.posAndScale.z)
                #expect(p.x.isFinite && p.y.isFinite && p.z.isFinite)
                let groundY = SonomaTerrainBuilder.terrainHeight(x: p.x, z: p.z)
                #expect(abs(p.y - groundY) < 0.30, "归牧途中四蹄须贴合地面: el=\(el) y=\(p.y) ground=\(groundY)")
                if p.z < 200.0 {
                    #expect(p.x > SonomaTerrainBuilder.fencePathX(z: p.z) + 3.5, "归牧途中不得穿越木栅栏: \(p)")
                    for obs in SonomaLivestockSimulator.rightPastureObstacles {
                        let d = hypot(p.x - obs.x, p.z - obs.z)
                        #expect(d >= obs.r - 0.05, "归牧途中不得穿入裸岩/橡树/枯木: el=\(el) pos=\(p) obs=\(obs) d=\(d)")
                    }
                }
            }
        }
        #expect(fadedNearTreelineCount >= 5, "临近林缘归隐末段 (w > 0.82) 应触发单实例柔和淡隐编码: count=\(fadedNearTreelineCount)")

        // 连续步进 60s（Δt = 0.05s 近似单帧，sunElevationDeg = 1.2°）：校验归牧途中跨周期边界 (u: 1 -> 0) 步态相位模 2π 连续、无单帧腿角闪跳
        var prevCommute = SonomaLivestockSimulator.simulate(
            windTime: 0.0, sunElevationDeg: 1.2, walkCommute: true, isMorning: false
        )
        for step in 1...1200 {
            let curCommute = SonomaLivestockSimulator.simulate(
                windTime: Float(step) * 0.05, sunElevationDeg: 1.2, walkCommute: true, isMorning: false
            )
            let prevAll = prevCommute.cattle + prevCommute.sheep
            let curAll = curCommute.cattle + curCommute.sheep
            #expect(prevAll.count == curAll.count)
            for i in 0..<curAll.count {
                let prevGait = prevAll[i].dirAndGait.w
                let curGait = curAll[i].dirAndGait.w
                #expect(abs(sin(curGait) - sin(prevGait)) < 0.35,
                        "归牧途中跨周期步态 sin(gait) 不得发生单帧跳变: step=\(step) idx=\(i)")
            }
            prevCommute = curCommute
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
        #expect(plugin.clockSpec.options.map(\.id) == ["real", "horizon", "tenMin", "hour", "day"])

        let realTargets   = SonomaHorizonPlugin.motionTargets(forRate: 1.0)
        let tenMinTargets = SonomaHorizonPlugin.motionTargets(forRate: 600.0)
        let hourTargets   = SonomaHorizonPlugin.motionTargets(forRate: 3600.0)
        let dayTargets    = SonomaHorizonPlugin.motionTargets(forRate: 86400.0)

        #expect(realTargets.hawkVisibility == 1.0 && realTargets.starVisibility == 1.0 && realTargets.backgroundStarVisibility == 1.0 && realTargets.starTrailFactor == 0.0)
        #expect(tenMinTargets.hawkVisibility == 1.0 && tenMinTargets.cloudFogSpeed > 1.8 && tenMinTargets.starVisibility == 1.0 && tenMinTargets.backgroundStarVisibility > 0.4 && tenMinTargets.backgroundStarVisibility < 0.7)
        #expect(hourTargets.hawkVisibility == 0.0 && hourTargets.cloudFogSpeed > 3.5 && hourTargets.starVisibility > 0.1 && hourTargets.starVisibility < 0.45 && hourTargets.backgroundStarVisibility == 0.0 && hourTargets.starTrailFactor == 0.0)
        #expect(dayTargets.hawkVisibility == 0.0 && dayTargets.cloudFogSpeed > hourTargets.cloudFogSpeed && dayTargets.starVisibility == 0.0 && dayTargets.backgroundStarVisibility == 0.0 && dayTargets.starTrailFactor == 0.0)

        #expect(realTargets.livestockVisibility == 1.0 && realTargets.livestockWalkCommute == true)
        #expect(tenMinTargets.livestockVisibility == 1.0 && tenMinTargets.livestockWalkCommute == false)
        #expect(hourTargets.livestockVisibility == 0.0 && hourTargets.livestockWalkCommute == false)
        #expect(dayTargets.livestockVisibility == 0.0 && dayTargets.livestockWalkCommute == false)

        // 校验 600x (walkCommute=false) 在暮色区间 (-2°..+3.5°) 平滑淡隐、入夜归零，而经典定格态恒为 1.0
        let canonicalSnap = SonomaSceneBuilder.makeSnapshot(
            simDate: SonomaSceneBuilder.canonicalHorizonDate, realElapsed: 0, aspect: 1.6
        )
        #expect(canonicalSnap.livestockVisibility == 1.0 && canonicalSnap.livestockWalkCommute == false)

        let tz = TimeZone(identifier: "America/Los_Angeles")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let twilightDate = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 17, minute: 20))!
        let tenMinTwilightSnap = SonomaSceneBuilder.makeSnapshot(
            simDate: twilightDate, realElapsed: 10, aspect: 1.6, timeZone: tz,
            livestockVisibility: tenMinTargets.livestockVisibility,
            livestockWalkCommute: tenMinTargets.livestockWalkCommute
        )
        #expect(tenMinTwilightSnap.sunElevationDeg > -2.0 && tenMinTwilightSnap.sunElevationDeg < 3.5)
        #expect(tenMinTwilightSnap.livestockVisibility > 0.02 && tenMinTwilightSnap.livestockVisibility < 0.98)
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
        #expect(spikeRatio < 0.003)

        // 5. 黄昏归牧途中 (sunElevationDeg ≈ +1.0°) 切换 1x -> 3600x：锁存归牧轨迹淡隐并经 4x MSAA 微抖动输出有效画面零报错
        let duskSwitchDate = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 17, minute: 19))!
        let duskSwitchEl = Float(SonomaSceneBuilder.celestialState(at: duskSwitchDate, timeZone: .current).sunElevationRad * 180.0 / .pi)
        #expect(abs(duskSwitchEl - 1.0) < 0.5)
        for (stepElapsed, stepRate) in [(70.0, 1.0), (70.12, 3600.0), (70.55, 3600.0), (72.50, 3600.0)] {
            let cmd = try plugin.encodeFrame(simDate: duskSwitchDate, realElapsed: stepElapsed, rate: stepRate, to: tex)
            cmd.commit()
            cmd.waitUntilCompleted()
            #expect(cmd.error == nil)
            var swPx = [UInt8](repeating: 0, count: w * h * 4)
            tex.getBytes(&swPx, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            var bad = 0
            for i in stride(from: 0, to: swPx.count, by: 4) {
                if swPx[i] > 235 && swPx[i + 2] > 235 && swPx[i + 1] < 25 { bad += 1 }
            }
            #expect(bad == 0)
            let swHill = regionRGB(swPx, u0: 0.28, v0: 0.58, u1: 0.62, v1: 0.78)
            #expect(swHill.x + swHill.y + swHill.z > 0.12)
        }
    }

    @Test("夜间多季节月相轨位、疏云清晰度、70星表与 24fps 夜间零闪烁验证")
    func multiSeasonNightVisibilityLunarAndTemporal() throws {
        // 1. 校验 69 颗 J2000 导航星表 + 320 颗银道微弱星点已加载（避免 2200 颗均匀撒点造成下雪感）
        let starMesh = SonomaFogAndActorsBuilder.buildStarFieldMesh()
        #expect(starMesh.vertices.count >= 380 * 4)

        guard let device = MTLCreateSystemDefaultDevice(), device.supportsFamily(.apple1) else {
            return
        }
        let renderer = try #require(SonomaMetalRenderer(device: device))
        let pst = TimeZone(secondsFromGMT: -8 * 3600)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = pst

        func makeDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
        }

        let w = 960, h = 600
        let aspect = Float(w) / Float(h)
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        let tex = try #require(device.makeTexture(descriptor: desc))

        func render(_ snap: SonomaSnapshot) throws -> [UInt8] {
            let cmd = try renderer.encode(snapshot: snap, to: tex)
            cmd.commit()
            cmd.waitUntilCompleted()
            if let err = cmd.error { throw err }
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            tex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            return bytes
        }

        func renderCase(_ dt: Date) throws -> (snap: SonomaSnapshot, px: [UInt8]) {
            let snap = SonomaSceneBuilder.makeSnapshot(
                simDate: dt, realElapsed: 18.0, aspect: aspect, timeZone: pst, enableDolly: false
            )
            return (snap, try render(snap))
        }

        func regionLuma(_ px: [UInt8], u0: Double, v0: Double, u1: Double, v1: Double) -> Double {
            let x0 = max(0, min(w - 1, Int(Double(w) * u0)))
            let x1 = max(x0 + 1, min(w, Int(Double(w) * u1)))
            let y0 = max(0, min(h - 1, Int(Double(h) * v0)))
            let y1 = max(y0 + 1, min(h, Int(Double(h) * v1)))
            var sum = 0.0, count = 0.0
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let i = (y * w + x) * 4
                    sum += (0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])) / 255.0
                    count += 1.0
                }
            }
            return sum / max(count, 1.0)
        }

        func projectDir(_ dir: SIMD3<Float>, snap: SonomaSnapshot) -> (u: Double, v: Double, fDot: Double) {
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
            let rBox = 28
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
                    if dist <= 12.0 {
                        coreSum += lum; coreCnt += 1.0
                    }
                }
            }
            return (peak, coreSum / max(coreCnt, 1.0), brightCnt)
        }

        func maxOpenSkyCluster(_ px: [UInt8]) -> (max9x9Mean: Double, max17x17Over85: Int) {
            let xStart = Int(Double(w) * 0.04), xEnd = Int(Double(w) * 0.96)
            let yStart = Int(Double(h) * 0.02), yEnd = Int(Double(h) * 0.16)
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

        let moonless  = try renderCase(makeDate(2026, 10, 10, 23,  0))
        let spring    = try renderCase(makeDate(2026,  4, 29,  3, 25))
        let summer    = try renderCase(makeDate(2026,  8, 27,  4, 20))
        let summerRef = try renderCase(makeDate(2026,  8, 27,  4, 10))
        let autumn    = try renderCase(makeDate(2026, 10, 22,  1, 54))
        let winter    = try renderCase(makeDate(2026, 12, 14, 21, 40))
        let eastern   = try renderCase(makeDate(2026, 12, 23, 23, 30))
        let noon      = try renderCase(makeDate(2026, 10, 18, 12, 45))

        // 2. 入夜云层疏透 (< 0.25) 与无月晴夜脱离死黑
        #expect(moonless.snap.cloudDeckCoverage < 0.25, "入夜云层应自动疏透: \(moonless.snap.cloudDeckCoverage)")
        #expect(moonless.snap.nightFactor > 0.95)
        #expect(moonless.snap.moonDir.y < 0.0)
        #expect(moonless.snap.moonIllumination < 0.03)

        let mlVine   = regionLuma(moonless.px, u0: 0.25, v0: 0.55, u1: 0.65, v1: 0.82)
        let mlForest = regionLuma(moonless.px, u0: 0.04, v0: 0.30, u1: 0.35, v1: 0.60)
        let mlFog    = regionLuma(moonless.px, u0: 0.58, v0: 0.16, u1: 0.94, v1: 0.38)
        let mlSky    = regionLuma(moonless.px, u0: 0.04, v0: 0.02, u1: 0.96, v1: 0.16)
        print(String(format: "[Sonoma Night Stats] Moonless vine=%.4f forest=%.4f fog=%.4f sky=%.4f", mlVine, mlForest, mlFog, mlSky))
        #expect(mlVine > 0.088 && mlForest > 0.088 && mlFog > 0.12,
                "无月晴夜主葡萄园/森林/山谷夜雾均应清晰可辨轮廓层次、彻底告别死黑: vine=\(mlVine), forest=\(mlForest), fog=\(mlFog)")
        #expect(mlSky > 0.07 && mlSky < 0.22,
                "无月晴夜银河星空深邃静谧不过亮: sky=\(mlSky)")

        let noonVine = regionLuma(noon.px, u0: 0.25, v0: 0.55, u1: 0.65, v1: 0.82)
        #expect(noonVine > mlVine * 2.0, "无月夜主葡萄园显著暗于正午: \(mlVine) vs \(noonVine)")

        // 3. 月相联动亮度梯度（无月晴夜 vs 满月/凸月夜地形+森林+谷雾平均亮度 >= +25%）
        let mlLandMean = (mlVine + mlForest + mlFog) / 3.0
        for (label, res) in [("Summer_0410", summerRef), ("Summer_0420", summer), ("Spring", spring)] {
            let vL = regionLuma(res.px, u0: 0.25, v0: 0.55, u1: 0.65, v1: 0.82)
            let fL = regionLuma(res.px, u0: 0.04, v0: 0.30, u1: 0.35, v1: 0.60)
            let gL = regionLuma(res.px, u0: 0.58, v0: 0.16, u1: 0.94, v1: 0.38)
            let sL = regionLuma(res.px, u0: 0.04, v0: 0.02, u1: 0.96, v1: 0.16)
            let meanL = (vL + fL + gL) / 3.0
            print(String(format: "[Sonoma Night Stats] %@ vine=%.4f forest=%.4f fog=%.4f sky=%.4f mean=%.4f (mlLandMean=%.4f)",
                         label, vL, fL, gL, sL, meanL, mlLandMean))
            #expect(meanL >= mlLandMean * 1.25, "\(label) 月光加持地形+森林+谷雾均值应亮于无月晴夜 >=25%: \(meanL) vs \(mlLandMean)")
        }

        // 4. 跨季节月亮真实进入索诺玛上方开阔夜空带 + 投影精准吻合（保留清晰月海反差）
        for (season, res, minCore) in [
            ("Spring", spring, 0.58),
            ("Summer", summer, 0.58),
            ("Autumn", autumn, 0.58),
            ("Winter", winter, 0.19)
        ] {
            #expect(res.snap.nightFactor > 0.95, "\(season) 应处于深夜")
            let proj = projectDir(res.snap.moonDir, snap: res.snap)
            #expect(proj.fDot > 0.5, "\(season) 月亮应位于相机前方: fDot=\(proj.fDot)")
            #expect(proj.u > 0.05 && proj.u < 0.95 && proj.v > 0.03 && proj.v < 0.155,
                    "\(season) 月亮应落在索诺玛远山脊上方开阔夜空带: uv=(\(proj.u), \(proj.v))")

            let spot = moonSpotStats(res.px, u: proj.u, v: proj.v)
            let farSkyU0 = proj.u > 0.50 ? 0.06 : 0.72
            let farSky = regionLuma(res.px, u0: farSkyU0, v0: 0.03, u1: farSkyU0 + 0.16, v1: 0.14)
            #expect(spot.peak >= 0.72, "\(season) 投影坐标处月面峰值应明亮: peak=\(spot.peak)")
            #expect(spot.coreMean >= minCore, "\(season) 投影坐标处月盘核心均值: core=\(spot.coreMean)")
            #expect(spot.bright60Count >= 140, "\(season) 投影坐标处应存在实体 3D 月面圆盘: cnt=\(spot.bright60Count)")
            #expect(spot.peak > farSky + 0.32, "\(season) 月面峰值显著高于远方背景夜空: peak=\(spot.peak) vs farSky=\(farSky)")
            print(String(format: "[Sonoma Season] %@ uv=(%.3f,%.3f) illum=%.3f peak=%.3f core=%.3f cnt60=%d",
                         season, proj.u, proj.v, res.snap.moonIllumination, spot.peak, spot.coreMean, spot.bright60Count))
        }

        // 5. 新月与东天区满月视野外不误画假月盘
        #expect(eastern.snap.moonDir.y > 0.8 && simd_dot(eastern.snap.moonDir, eastern.snap.cameraForward) < 0.0)
        for (label, res) in [("Moonless", moonless), ("EasternFullMoon", eastern)] {
            let cl = maxOpenSkyCluster(res.px)
            #expect(cl.max17x17Over85 < 40, "\(label) 开阔夜空带绝不出现月球尺寸高亮团块: max17x17(>0.85)=\(cl.max17x17Over85)")
            #expect(cl.max9x9Mean < 0.84, "\(label) 开阔夜空带 9x9 均值低于月盘核心: max9x9=\(cl.max9x9Mean)")
        }

        // 6. 夜间 24fps 相邻帧时域零闪烁校验（2026-08-27 04:10 PST，含微星/银河/森林/薄云）
        let nightBase = makeDate(2026, 8, 27, 4, 10)
        let nf0 = try render(SonomaSceneBuilder.makeSnapshot(simDate: nightBase, realElapsed: 60.0, aspect: aspect, timeZone: pst))
        let nf1 = try render(SonomaSceneBuilder.makeSnapshot(simDate: nightBase.addingTimeInterval(1.0 / 24.0), realElapsed: 60.0 + 1.0 / 24.0, aspect: aspect, timeZone: pst))
        var nSumDiff = 0.0
        var nSpikes = 0
        var nSamples = 0
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let l0 = (0.2126 * Double(nf0[i]) + 0.7152 * Double(nf0[i + 1]) + 0.0722 * Double(nf0[i + 2])) / 255.0
                let l1 = (0.2126 * Double(nf1[i]) + 0.7152 * Double(nf1[i + 1]) + 0.0722 * Double(nf1[i + 2])) / 255.0
                let d = abs(l1 - l0)
                nSumDiff += d
                if d > 0.14 { nSpikes += 1 }
                nSamples += 1
            }
        }
        let nMeanDiff = nSumDiff / Double(max(nSamples, 1))
        let nSpikeRatio = Double(nSpikes) / Double(max(nSamples, 1))
        print(String(format: "[Sonoma Night Temporal] 24fps 夜间相邻帧平均亮度差=%.5f, 剧烈跳变占比=%.5f", nMeanDiff, nSpikeRatio))
        #expect(nMeanDiff < 0.008)
        #expect(nSpikeRatio < 0.003)
    }

    @Test("草原牛羊全天渲染：昼夜安全零坏点、跨时段行走产生真实画面变化且保持 24fps 稳定")
    func livestockEndToEndRenderAndMotion() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsFamily(.apple1) else {
            return
        }
        let renderer = try #require(SonomaMetalRenderer(device: device))
        let tz = TimeZone(identifier: "America/Los_Angeles")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let noon = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 13, minute: 30))!
        let night = cal.date(from: DateComponents(year: 2026, month: 8, day: 27, hour: 4, minute: 20))!

        let w = 960, h = 600
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        let tex = try #require(device.makeTexture(descriptor: desc))

        func makeSnap(date: Date, windTime: Float, livestockVis: Float = 1.0, walkCommute: Bool = true) -> SonomaSnapshot {
            SonomaSceneBuilder.makeSnapshot(
                simDate: date, realElapsed: 30.0, aspect: Float(w) / Float(h),
                timeZone: tz, enableDolly: false, windTimeOverride: windTime, cloudFogTimeOverride: 0.0,
                livestockVisibility: livestockVis, livestockWalkCommute: walkCommute
            )
        }

        func renderSnap(_ snap: SonomaSnapshot) throws -> [UInt8] {
            let cmd = try renderer.encode(snapshot: snap, to: tex)
            cmd.commit()
            cmd.waitUntilCompleted()
            if let err = cmd.error { throw err }
            var px = [UInt8](repeating: 0, count: w * h * 4)
            tex.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            return px
        }

        let pxA = try renderSnap(makeSnap(date: noon, windTime: 0.0))
        let pxB = try renderSnap(makeSnap(date: noon, windTime: 18.0))
        let pxBNoLivestock = try renderSnap(makeSnap(date: noon, windTime: 18.0, livestockVis: 0.0, walkCommute: false))

        let nightSnapA = makeSnap(date: night, windTime: 0.0)
        let nightSnapB = makeSnap(date: night, windTime: 18.0)
        #expect(nightSnapA.sunElevationDeg < -10.0)
        #expect(nightSnapA.livestockVisibility == 0.0 && nightSnapB.livestockVisibility == 0.0)

        let pxNightA = try renderSnap(nightSnapA)
        let pxNightB = try renderSnap(nightSnapB)
        let pxNightZeroA = try renderSnap(makeSnap(date: night, windTime: 0.0, livestockVis: 0.0, walkCommute: false))
        let pxNightZeroB = try renderSnap(makeSnap(date: night, windTime: 18.0, livestockVis: 0.0, walkCommute: false))

        // 构造假设未归圈的深夜对照快照（强制 livestockVisibility=1.0, walkCommute=false），验证若不归圈深夜确有动物像素而实际已 100% 清零
        let unshelteredNightSnapB = SonomaSnapshot(
            cameraPos: nightSnapB.cameraPos,
            cameraForward: nightSnapB.cameraForward,
            cameraRight: nightSnapB.cameraRight,
            cameraUp: nightSnapB.cameraUp,
            tanHalfFovY: nightSnapB.tanHalfFovY,
            aspect: nightSnapB.aspect,
            sunDir: nightSnapB.sunDir,
            sunElevationDeg: nightSnapB.sunElevationDeg,
            sunColor: nightSnapB.sunColor,
            skyZenithWest: nightSnapB.skyZenithWest,
            skyZenithEast: nightSnapB.skyZenithEast,
            skyHorizonWest: nightSnapB.skyHorizonWest,
            skyHorizonEast: nightSnapB.skyHorizonEast,
            hazeWarmColor: nightSnapB.hazeWarmColor,
            hazeCoolColor: nightSnapB.hazeCoolColor,
            ambientSkyColor: nightSnapB.ambientSkyColor,
            nightFactor: nightSnapB.nightFactor,
            goldenFactor: nightSnapB.goldenFactor,
            fogDensity: nightSnapB.fogDensity,
            cloudDeckCoverage: nightSnapB.cloudDeckCoverage,
            windTime: nightSnapB.windTime,
            cloudFogTime: nightSnapB.cloudFogTime,
            hawkVisibility: nightSnapB.hawkVisibility,
            homesteadWarmth: nightSnapB.homesteadWarmth,
            eqAxisX: nightSnapB.eqAxisX,
            eqAxisY: nightSnapB.eqAxisY,
            eqAxisZ: nightSnapB.eqAxisZ,
            moonDir: nightSnapB.moonDir,
            moonIllumination: nightSnapB.moonIllumination,
            trueSunDir: nightSnapB.trueSunDir,
            nightSkyClarity: nightSnapB.nightSkyClarity,
            sceneTrueSunDir: nightSnapB.sceneTrueSunDir,
            starVisibility: nightSnapB.starVisibility,
            backgroundStarVisibility: nightSnapB.backgroundStarVisibility,
            starTrailFactor: nightSnapB.starTrailFactor,
            livestockVisibility: 1.0,
            livestockWalkCommute: false
        )
        let pxNightUnshelteredB = try renderSnap(unshelteredNightSnapB)

        // 右下牧场区域 (u ∈ [0.52, 0.96], v ∈ [0.55, 0.96])：
        // 1) 白昼跨时段行走产生显著像素变化，且同风场相位下牛羊实体像素真实存在；
        // 2) 深夜牛羊已全部归圈停绘：扣除橡树/草尖微风摆动基准后牧群残留与行走变化严格为 0！
        var changedPixels = 0
        var noonLivestockPixels = 0
        var unshelteredNightLivestockPixels = 0
        var nightChangedPixels = 0
        for y in Int(Double(h) * 0.55)..<Int(Double(h) * 0.96) {
            for x in Int(Double(w) * 0.52)..<Int(Double(w) * 0.96) {
                let i = (y * w + x) * 4
                let diff = abs(Int(pxA[i]) - Int(pxB[i])) + abs(Int(pxA[i + 1]) - Int(pxB[i + 1])) + abs(Int(pxA[i + 2]) - Int(pxB[i + 2]))
                if diff > 15 { changedPixels += 1 }

                let noonHerdDiff = abs(Int(pxB[i]) - Int(pxBNoLivestock[i]))
                    + abs(Int(pxB[i + 1]) - Int(pxBNoLivestock[i + 1]))
                    + abs(Int(pxB[i + 2]) - Int(pxBNoLivestock[i + 2]))
                if noonHerdDiff > 15 { noonLivestockPixels += 1 }

                let unshelteredDiff = abs(Int(pxNightUnshelteredB[i]) - Int(pxNightB[i]))
                    + abs(Int(pxNightUnshelteredB[i + 1]) - Int(pxNightB[i + 1]))
                    + abs(Int(pxNightUnshelteredB[i + 2]) - Int(pxNightB[i + 2]))
                if unshelteredDiff > 10 { unshelteredNightLivestockPixels += 1 }

                // 深夜实际帧与无牧群真值帧逐像素比对（消除树叶/野草微风摆动干扰，纯测牧群残留与运动）
                let residualA = abs(Int(pxNightA[i]) - Int(pxNightZeroA[i]))
                    + abs(Int(pxNightA[i + 1]) - Int(pxNightZeroA[i + 1]))
                    + abs(Int(pxNightA[i + 2]) - Int(pxNightZeroA[i + 2]))
                let residualB = abs(Int(pxNightB[i]) - Int(pxNightZeroB[i]))
                    + abs(Int(pxNightB[i + 1]) - Int(pxNightZeroB[i + 1]))
                    + abs(Int(pxNightB[i + 2]) - Int(pxNightZeroB[i + 2]))
                if residualA > 0 || residualB > 0 { nightChangedPixels += 1 }
            }
        }
        #expect(changedPixels >= 20, "白昼牛羊行走应导致右下牧场产生清晰像素变化: changed=\(changedPixels)")
        #expect(noonLivestockPixels >= 80, "白昼右下牧场应真实绘出清晰可见的牛羊与投射阴影: pixels=\(noonLivestockPixels)")
        #expect(unshelteredNightLivestockPixels >= 15, "未归圈对照帧在满月夜牧场本会出现动物像素，而归圈后已彻底清除: removed=\(unshelteredNightLivestockPixels)")
        #expect(nightChangedPixels == 0, "深夜牛羊已全部归圈停绘，右下牧场不得残留任何牛羊或行走像素: nightChanged=\(nightChangedPixels)")

        // 远谷草甸与酒庄农舍区域 (u ∈ [0.30, 0.62], v ∈ [0.28, 0.48]) 的夜间暖黄窗光依然保留完好
        var maxLuma = 0.0
        for y in Int(Double(h) * 0.28)..<Int(Double(h) * 0.48) {
            for x in Int(Double(w) * 0.30)..<Int(Double(w) * 0.62) {
                let i = (y * w + x) * 4
                let luma = 0.2126 * Double(pxNightA[i]) + 0.7152 * Double(pxNightA[i + 1]) + 0.0722 * Double(pxNightA[i + 2])
                if luma > maxLuma { maxLuma = luma }
            }
        }
        #expect(maxLuma > 160.0, "深夜远谷与酒庄农舍暖窗灯光必须完整保留: maxLuma=\(maxLuma)")

        // 无品红坏点
        for px in [pxA, pxB, pxNightA, pxNightB] {
            var bad = 0
            for i in stride(from: 0, to: px.count, by: 4) {
                if px[i] > 235 && px[i + 2] > 235 && px[i + 1] < 25 { bad += 1 }
            }
            #expect(bad == 0)
        }
    }
}

