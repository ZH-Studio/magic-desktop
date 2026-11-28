# 索诺玛草地牧群昼夜归牧与延时分级可见度实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让索诺玛草原 34 只牛羊遵循“日出而牧、日落归圈”生态（`1x` 真实时间在晨昏分批缓步走回密林/走出右下画框，夜间清零停绘；`1秒=10分钟` 随暮色柔和淡隐免快进飞奔；`1秒=1小时/1天` 高速延时档平滑收起牧群），同时保留远谷农舍暖窗灯光。

**Architecture:** 在 `SonomaLivestockInstance` 零扩容打包单实例 `opacity` 权重，在 `SonomaLivestockSimulator` 预计算每只动物的无障碍二次贝塞尔归牧走廊与错峰太阳仰角窗口（`[-2.0°, +4.5°]` 内的 `1.15°` 个体窗口），按昼夜与真太阳东西方位驱动归圈/出栏漫步并在夜间直接短路返回空数组；在 `SonomaSnapshot` 与 `SonomaHorizonPlugin` 接入分级 `livestockVisibility` 与 `livestockWalkCommute` 契约，在 `SonomaMetalRenderer` 与 `SonomaShaders2.metal.swift` 复用 `SHUniforms.starMotion.w` 与 4x MSAA `alphaToCoverage` 实现零额外 Pass 的柔和淡隐及夜间阴影缓存命中恢复。

**Tech Stack:** Swift 5.10 (`TOOLCHAINS=swift`), Swift Testing (`import Testing`), Metal Shading Language (MSL), Apple Silicon TBDR (4x MSAA `alphaToCoverage`).

---

## 文件变动清单

| 文件 | 操作 | 核心职责 |
|---|---|---|
| `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaVertex.swift` | 修改 | `SonomaLivestockInstance.init` 增加默认 `opacity: Float = 1.0` 并兼容编码入 `animAndCoat.w` |
| `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaLivestockSimulator.swift` | 修改 | 预计算个体安全贝塞尔归牧路径与错峰太阳仰角窗口，实现 `1x` 晨昏步行归圈/出栏与夜间清零短路 |
| `Sources/SonomaHorizon/SonomaHorizonCore/SonomaSnapshot.swift` | 修改 | 新增 `livestockVisibility`、`livestockWalkCommute` 与 `isMorning` 判定逻辑 |
| `Sources/SonomaHorizon/SonomaHorizonPlugin/SonomaHorizonPlugin.swift` | 修改 | `motionTargets(forRate:)` 与帧积分状态机新增 `livestockVisibility` / `livestockWalkCommute`（方案 A） |
| `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaMetalRenderer.swift` | 修改 | `livestockPipeline` 开启 `alphaToCoverage`，`starMotion.w` 传递全局可见度，夜间/高倍速跳过模拟与阴影刷新 |
| `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift` | 修改 | 解码物种与单实例 `instOpacity`，结合 `u.starMotion.w` 输出片元 Alpha |
| `Tests/SonomaHorizonTests/SonomaHorizonTests.swift` | 修改 | 增补晨昏错峰归圈/清晨反向出栏、无障碍走廊、夜间清零、多倍率契约及深夜无动物像素残留测试 |

---

### Task 1: 升级 `SonomaLivestockInstance` 与 `SonomaLivestockSimulator` 实现晨昏错峰归圈与夜间清零（TDD）

**Files:**
- Modify: `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaVertex.swift`
- Modify: `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaLivestockSimulator.swift`
- Test: `Tests/SonomaHorizonTests/SonomaHorizonTests.swift`

- [ ] **Step 1: 在 `Tests/SonomaHorizonTests/SonomaHorizonTests.swift` 编写失败单测（白昼全员、晨昏分批无障碍归圈、黄昏与清晨朝向相反、深夜清零）**

在 `SonomaHorizonGeometryTests` 套件的 `livestockSimulatorGrazeWanderAndGrounding` 之后添加测试：
```swift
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

        // 细粒度扫描整个晨昏区间 [-2.0°, +4.5°]：所有在途右下牧场动物全程避开 27 处橡树/裸岩/枯木与木栅栏，且贴地准确
        for step in 0...65 {
            let el = -2.0 + Float(step) * 0.1
            let snap = SonomaLivestockSimulator.simulate(
                windTime: Float(step) * 2.5, sunElevationDeg: el, walkCommute: true, isMorning: false
            )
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
    }
```

- [ ] **Step 2: 运行测试确认编译失败**

Run: `TOOLCHAINS=swift swift test --filter livestockDiurnalShelterCommuteAndNightClear`
Expected: FAIL — `extra arguments at positions #2, #3, #4 in call`

- [ ] **Step 3: 修改 `SonomaVertex.swift` 与 `SonomaLivestockSimulator.swift`**

1. 在 `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaVertex.swift` 更新 `SonomaLivestockInstance` 的注释与 `init`（默认 `opacity: Float = 1.0`，保持 48B 与 `opacity == 1.0` 时牛 `0.0`、羊 `1.0` 语义完全兼容）：
```swift
/// 48 字节对齐硬件实例化牧群动物描述（与 MSL `SHLivestockInstance` 严格同构）
public struct SonomaLivestockInstance: Sendable {
    /// xyz = 实时贴地世界坐标, w = 个体体型缩放
    public var posAndScale: SIMD4<Float>
    /// x = cos(yaw), y = 坡度俯仰倾角(rad), z = sin(yaw), w = 行走步态相位(rad)
    public var dirAndGait: SIMD4<Float>
    /// x = 低头吃草权重(0..1), y = 迈步幅度(0..1), z = 毛色品种变体(0..1), w = 物种与透明度编码((species>=0.5 ? 1 : 0) + (1 - opacity)*0.9)
    public var animAndCoat: SIMD4<Float>

    public init(
        position: SIMD3<Float>,
        scale: Float,
        yaw: Float,
        slopePitch: Float,
        gaitPhase: Float,
        grazeAmount: Float,
        moveSpeedNorm: Float,
        coatVariant: Float,
        speciesFlag: Float,
        opacity: Float = 1.0
    ) {
        let baseSpecies: Float = speciesFlag >= 0.5 ? 1.0 : 0.0
        let clampedOpacity = min(1.0, max(0.0, opacity))
        let packedSpeciesAndFade = baseSpecies + (1.0 - clampedOpacity) * 0.90
        self.posAndScale = SIMD4<Float>(position.x, position.y, position.z, scale)
        self.dirAndGait = SIMD4<Float>(cos(yaw), slopePitch, sin(yaw), gaitPhase)
        self.animAndCoat = SIMD4<Float>(grazeAmount, moveSpeedNorm, coatVariant, packedSpeciesAndFade)
    }
}
```

2. 在 `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaLivestockSimulator.swift` 扩展 `AnimalSpec` 与 `simulate`：
   - `AnimalSpec` 新增 `shelterMid: SIMD2<Float>`、`shelterTarget: SIMD2<Float>`、`commuteElLow: Float`、`commuteElSpan: Float`（`commuteElSpan = 1.15`，`commuteElLow` 分布在 `-2.00 .. +3.35`）；
   - 在 `herdSpecs` 静态初始化时通过 `buildSafeShelterCorridor(from: chosenAnchor, stepRadius: stepRadius, isFar: isFar, seedId: idSeq)` 为每只动物预计算无障碍二次贝塞尔归牧走廊 `(shelterMid, shelterTarget)`：
     - 远草甸（`isFar == true`）：`chosenAnchor.x < 0` 归向西侧密林 `(-124 - h*10, z + jitter)`，`chosenAnchor.x >= 0` 归向东侧密林 `(116 + h*10, z + jitter)`；
     - 右下牧场（`isFar == false`）：`chosenAnchor.y < -105` 归向东南坡底林缘/画框外 `(182..196, -158..-136)`，其余归向东侧混交密林 `(172..188, z + jitter)`；并在静态初始化阶段枚举侧向控制点偏移校验贝塞尔曲线 36 个采样点满足 `dist(B(s), obs) >= obs.r + (1 - s)*(1 - s)*stepRadius + 0.25` 及 `x > fencePathX(z) + 5.5 + (1 - s)*(1 - s)*stepRadius`；
   - 更新公开入口签名（带默认参数完全兼容旧调用）：
     ```swift
     public static func simulate(
         windTime: Float,
         sunElevationDeg: Float = 20.0,
         walkCommute: Bool = false,
         isMorning: Bool = false
     ) -> HerdSnapshot
     ```
   - 当 `walkCommute && sunElevationDeg <= -2.0` 时直接返回 `HerdSnapshot(cattle: [], sheep: [])`；
   - 在 `evaluateAnimal` 中：若 `walkCommute` 为真且 `sunElevationDeg <= spec.commuteElLow` 返回 `nil`（已归圈停绘）；若 `sunElevationDeg < spec.commuteElLow + spec.commuteElSpan` 则计算 $w = \text{clamp}((\text{elHigh} - \text{sunElevationDeg}) / \text{span}, 0, 1)$，$s = \text{smootherstep}(0, 1, w)$，沿二次贝塞尔曲线 $B(s)$ 插值当前白昼位置 `dayPosXZ` 至 `shelterTarget`，切线 $T = 2(1-s)(P_{\text{mid}} - P_{\text{day}}) + 2s(P_{\text{target}} - P_{\text{mid}})$，`isMorning` 为真时取 `-T` 朝向草场、为假时取 `+T` 朝向密林，`grazeAmount = 0.0`，`moveSpeedNorm = max(0.25, sin(w * .pi))`，`gaitPhase` 叠加累计归牧行程弧长 `s * approxCurveLen * (cattle ? 3.2 : 4.8)`，并在末段 $w \in [0.82, 1.0]$ 令 `opacity = 1.0 - SonomaNoise.smoothstep(0.82, 1.0, w)`。

- [ ] **Step 4: 运行测试确认通过**

Run: `TOOLCHAINS=swift swift test --filter SonomaHorizonGeometryTests`
Expected: PASS

- [ ] **Step 5: 提交 Task 1**

```bash
git add Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaVertex.swift Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaLivestockSimulator.swift Tests/SonomaHorizonTests/SonomaHorizonTests.swift
git commit -m "feat(sonoma): 实现牧群晨昏错峰无障碍归圈出栏模拟与夜间清零"
```

---

### Task 2: 升级 `SonomaSnapshot`、`SonomaHorizonPlugin` 与 Metal 渲染管线接入分级可见度（TDD）

**Files:**
- Modify: `Sources/SonomaHorizon/SonomaHorizonCore/SonomaSnapshot.swift`
- Modify: `Sources/SonomaHorizon/SonomaHorizonPlugin/SonomaHorizonPlugin.swift`
- Modify: `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaMetalRenderer.swift`
- Modify: `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift`
- Test: `Tests/SonomaHorizonTests/SonomaHorizonTests.swift`

- [ ] **Step 1: 在 `Tests/SonomaHorizonTests/SonomaHorizonTests.swift` 更新并增补倍率契约与夜间无动物渲染测试**

1. 在 `pluginClockOptionsAndMotionTargets` 中补充对 `livestockVisibility` 与 `livestockWalkCommute` 的断言：
   - `realTargets` (`1x`)：`livestockVisibility == 1.0 && livestockWalkCommute == true`
   - `tenMinTargets` (`600x`)：`livestockVisibility == 1.0 && livestockWalkCommute == false`
   - `hourTargets` (`3600x`)：`livestockVisibility == 0.0 && livestockWalkCommute == false`
   - `dayTargets` (`86400x`)：`livestockVisibility == 0.0 && livestockWalkCommute == false`
2. 在 `livestockEndToEndRenderAndMotion` 中补充夜间归牧验证：固定同一深夜时刻（`2026-08-27 04:20 PST`，`sunElevationDeg < -10°`）渲染 `windTime = 0.0` 与 `windTime = 18.0`（固定 `cloudFogTimeOverride: 0.0`），断言右下牧场区域因牛羊已全部归圈停绘而保持 **0 运动像素变化**（`nightChangedPixels == 0`），且远谷农舍暖窗依然正常存在。

- [ ] **Step 2: 运行测试确认失败**

Run: `TOOLCHAINS=swift swift test --filter SonomaHorizonRendererTests`
Expected: FAIL — `value of tuple type ... has no member 'livestockVisibility'`

- [ ] **Step 3: 实现 `SonomaSnapshot`、`SonomaHorizonPlugin`、`SonomaMetalRenderer` 与 `SonomaShaders2.metal.swift` 改动**

1. `SonomaSnapshot.swift`：
   - 新增属性 `public let livestockVisibility: Float`（默认 `1.0`）、`public let livestockWalkCommute: Bool`（默认 `true`）与计算属性 `public var isMorningSun: Bool { sceneTrueSunDir.x > 0.0 }`；
   - 在 `SonomaSceneBuilder.makeSnapshot` 参数末尾增加 `livestockVisibility: Float = 1.0, livestockWalkCommute: Bool = true`：
     - 若 `isCanonical`：`effectiveLivestockVis = 1.0`，`effectiveWalkCommute = false`；
     - 若 `livestockWalkCommute` 为真（`1x` 真实时间）：当 `sunElDeg <= -2.0` 时 `effectiveLivestockVis = 0.0`，否则为 `livestockVisibility`（由个体抵达归牧终点自然清零）；
     - 若 `livestockWalkCommute` 为假（`600x / 3600x / 86400x`）：`diurnalLivestock = smoothstep(-2.0, 3.5, sunElDeg)`，`effectiveLivestockVis = livestockVisibility * diurnalLivestock`。
2. `SonomaHorizonPlugin.swift`：
   - `motionTargets(forRate:)` 返回元组新增 `livestockVisibility: Float` 与 `livestockWalkCommute: Bool`：
     - `rate >= 40_000` (`day`)：`livestockVisibility: 0.0, livestockWalkCommute: false`
     - `rate >= 2_000` (`hour`)：`livestockVisibility: 0.0, livestockWalkCommute: false`
     - `rate >= 100` (`tenMin`)：`livestockVisibility: 1.0, livestockWalkCommute: false`
     - `else` (`real` / `horizon`)：`livestockVisibility: 1.0, livestockWalkCommute: true`
   - 新增 `private var smoothedLivestockVis: Float = 1.0`，与 `smoothedHawkVis` 同步做 `1.0 - exp(-rawDt * 3.2)` 指数平滑并传入 `makeSnapshot`。
3. `SonomaShaders2.metal.swift`：
   - `SHLivestockVaryings` 新增 `float instOpacity;`；
   - `sh_deformLivestock` 与 `sh_livestock_vertex` 中解码：`float species = (inst.animAndCoat.w >= 0.95) ? 1.0 : 0.0; float instOpacity = clamp(1.0 - (inst.animAndCoat.w - species) / 0.90, 0.0, 1.0);`；
   - `sh_livestock_fragment` 输出 `float finalAlpha = clamp(in.instOpacity * u.starMotion.w, 0.0, 1.0); return float4(max(lit, 0.0), finalAlpha);`。
4. `SonomaMetalRenderer.swift`：
   - `livestockPipeline` 开启 `alphaToCoverage: true`；
   - `buildUniforms` 中 `starMotion` 第 4 分量填入 `snapshot.livestockVisibility`；
   - `encode(snapshot:to:)`：当 `snapshot.livestockVisibility <= 0.005` 时跳过 `SonomaLivestockSimulator.simulate` 与 `memcpy`（`activeCattleCount = 0, activeSheepCount = 0`）；否则调用 `SonomaLivestockSimulator.simulate(windTime: snapshot.windTime, sunElevationDeg: snapshot.sunElevationDeg, walkCommute: snapshot.livestockWalkCommute, isMorning: snapshot.isMorningSun)`；
   - 新增 `private var cachedShadowHadLivestock = false`：令 `castLivestockShadows = snapshot.livestockVisibility >= 0.25 && (activeCattleCount + activeSheepCount) > 0`，Pass 0 触发条件更新为 `simd_distance(curSunDir, cachedShadowSunDir) > 0.0012 || (castLivestockShadows != cachedShadowHadLivestock) || (castLivestockShadows && abs(snapshot.windTime - cachedShadowWindTime) >= 0.20)`，且仅当 `castLivestockShadows` 为真时在 Pass 0 绘制牛羊阴影，仅当 `snapshot.livestockVisibility > 0.005 && (activeCattleCount + activeSheepCount) > 0` 时在 Pass 1F 绘制牛羊。

- [ ] **Step 4: 运行全量测试验证通过**

Run: `TOOLCHAINS=swift swift test`
Expected: ALL 79 TESTS PASS，GPU `< 5.5ms`，24fps 昼夜零闪烁

- [ ] **Step 5: 提交 Task 2**

```bash
git add Sources/SonomaHorizon/SonomaHorizonCore/SonomaSnapshot.swift Sources/SonomaHorizon/SonomaHorizonPlugin/SonomaHorizonPlugin.swift Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaMetalRenderer.swift Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift Tests/SonomaHorizonTests/SonomaHorizonTests.swift
git commit -m "feat(sonoma): 接入牧群昼夜归圈渲染、600x暮色柔和淡隐与高倍速收牧契约"
```

---

### Task 3: 视觉对比巡检与 Release 重新编包部署实测

**Files:**
- 无新增源码改动（若审片发现细节可微调）；更新部署 `/Applications/SolarWallpaper.app` 与 `~/Library/Screen Savers/SolarSaver.saver`

- [ ] **Step 1: 导出白昼、黄昏归圈途中、深夜无动物（保留 3 处农舍灯）对比 JPEG 至 `/tmp` 并 `Read` 审片**

临时导出 3 张 `<=1040px` JPEG：
1. 白昼草坡与远草甸全景（确认 34 只牛羊正常放牧）
2. 黄昏 `+0.8°` 归圈途中特写/全景（确认部分牛羊正朝东侧密林与右下坡底缓步行进，无穿模）
3. 深夜远草甸与右下牧场全景（确认远草甸再无暗色牛点残留、3 处远谷农舍暖窗正常点亮）
确认后立即删除临时测试文件与 `/tmp` 临时图，确保工作树干净。

- [ ] **Step 2: 清缓存重新打包部署 Release 版 `SolarWallpaper.app` 与 `SolarSaver.saver` 并重启看门狗**

```bash
rm -rf .build/arm64-apple-macosx/release/SolarWallpaper_SonomaHorizonRenderer.bundle .build/release/SolarWallpaper_SonomaHorizonRenderer.bundle
TOOLCHAINS=swift bash Scripts/make-app.sh && TOOLCHAINS=swift bash Scripts/make-saver.sh
rm -rf /Applications/SolarWallpaper.app && cp -R dist/SolarWallpaper.app /Applications/SolarWallpaper.app
launchctl kickstart -k gui/$(id -u)/com.zhstudio.solarwallpaper.watchdog
pgrep -fl SolarWallpaper
```
Expected: 单一 `/Applications/SolarWallpaper.app` 实例正常运行，全量单测全绿。
