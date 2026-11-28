# 无月深夜草地、森林与海岸山体暗视觉清晰度优化实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在完全保留深邃墨蓝夜空与银河反差、白昼/原片定格零回归及满月 `>= +25%` 月相亮度梯度的前提下，通过人眼暗视觉 Purkinje 光谱迁移与星光漫射/斜射重平衡，彻底消除「索诺玛天际」草坡/葡萄园/森林与「金门海岸」马林岬角/海蚀礁石在无月黑夜塌陷为死黑的问题。

**Architecture:** 在着色器层仅对夜间分支（受 `nightFactor` 线性门控，白昼恒为 `0`）引入模拟视杆细胞 `507nm` 响应的银青灰反照率迁移与微弱树冠/山脊星光边缘层次，并在 `SonomaSnapshot` / `GoldenGateSnapshot` 中同步上调无月星光基准（`nightSun`、`nightAmb`）与有月耦合增益（`moonSunBoost`、`moonSkyGlow`），使地面暗部清晰可辨且月夜层次分明。

**Tech Stack:** Swift 5.10 (`TOOLCHAINS=swift`), Swift Testing (`import Testing`), Metal Shading Language (MSL).

---

## 文件变动清单

| 文件 | 操作 | 核心职责 |
|---|---|---|
| `Sources/SonomaHorizon/SonomaHorizonCore/SonomaSnapshot.swift` | 修改 | 上调无月星光基准 `nightSun`/`nightAmb` 并匹配上调有月增益 `moonSunBoost`/`moonSkyGlow` |
| `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders.metal.swift` | 修改 | 新增 `sh_nightScotopicAlbedo` 辅助函数并在地形草坡与葡萄藤篱片元中应用夜间暗视觉光谱迁移与天际微漫射 |
| `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift` | 修改 | 在远近红杉/谷橡树片元中应用夜间暗视觉光谱响应与树梢星光层次 |
| `Tests/SonomaHorizonTests/SonomaHorizonTests.swift` | 修改 | 将无月晴夜葡萄园与森林最低亮度门限从 `0.035` 收紧提升至 `0.088` |
| `Sources/GoldenGate/GoldenGateCore/GoldenGateSnapshot.swift` | 修改 | 上调无月星光基准 `night.sunColor`/`ambientSky` 并同步匹配有月增益 |
| `Sources/GoldenGate/GoldenGateRenderer/GoldenGateShaders.metal.swift` | 修改 | 在马林岬角（`mat==6`）与近景礁石（`mat==8/11`）及沙滩（`mat==7`）应用夜间暗视觉光谱迁移与星光侧补光 |
| `Tests/GoldenGateTests/GoldenGateRenderTests.swift` | 修改 | 将无月晴夜马林岬角与海岸最低亮度门限从 `0.040` 收紧提升至 `0.080` |

---

### Task 1: 升级索诺玛无月深夜草地、葡萄园与红杉林暗视觉清晰度（TDD）

**Files:**
- Modify: `Tests/SonomaHorizonTests/SonomaHorizonTests.swift`
- Modify: `Sources/SonomaHorizon/SonomaHorizonCore/SonomaSnapshot.swift`
- Modify: `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders.metal.swift`
- Modify: `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift`

- [ ] **Step 1: 收紧 `SonomaHorizonTests.swift` 无月晴夜葡萄园与森林清晰度门限制造失败单测**

在 `multiSeasonNightVisibilityLunarAndTemporal` 测试中将：
```swift
        #expect(mlVine > 0.035 && mlForest > 0.035 && mlFog > 0.08,
                "无月晴夜主葡萄园/森林/山谷夜雾均应折衷可见不死黑: vine=\(mlVine), forest=\(mlForest), fog=\(mlFog)")
```
更新为：
```swift
        #expect(mlVine > 0.088 && mlForest > 0.088 && mlFog > 0.12,
                "无月晴夜主葡萄园/森林/山谷夜雾均应清晰可辨轮廓层次、彻底告别死黑: vine=\(mlVine), forest=\(mlForest), fog=\(mlFog)")
```

- [ ] **Step 2: 运行单测验证当前无月深夜过暗导致失败**

Run: `TOOLCHAINS=swift swift test --filter multiSeasonNightVisibilityLunarAndTemporal`
Expected: FAIL — `mlVine ≈ 0.0599, mlForest ≈ 0.0624`（低于 `0.088`）

- [ ] **Step 3: 实现 `SonomaSnapshot` 与 `SonomaShaders` 暗视觉光谱响应及星月光重平衡**

1. 在 `Sources/SonomaHorizon/SonomaHorizonCore/SonomaSnapshot.swift`：
   - `computeAtmospherePalette` 中保持 `nightZen`、`nightHorW`、`nightHorE` 不变，将：
     ```swift
     let nightSun   = SIMD3<Float>(0.108, 0.142, 0.220)
     let nightAmb   = SIMD3<Float>(0.094, 0.122, 0.188)
     ```
   - `makeSnapshot` 夜间月光耦合块中移除无月 `0.85` 压暗折损并匹配放大有月增益（守住满月 `>= +25%` 梯度）：
     ```swift
     let overheadDamp = 1.0 - 0.72 * smoothstep(0.22, 0.85, sky.moonDir.y)
     let moonSunBoost = SIMD3<Float>(0.72, 0.86, 1.16) * activeMoonLight * overheadDamp
     palette.sunColor = simd_mix(palette.sunColor, palette.sunColor + moonSunBoost, SIMD3<Float>(repeating: nightBlend))
     let moonSkyGlow = SIMD3<Float>(0.013, 0.021, 0.040) * activeMoonLight * nightBlend
     palette.zenithWest  += moonSkyGlow * 0.70
     palette.zenithEast  += moonSkyGlow * 0.70
     palette.horizonWest += moonSkyGlow * 1.10
     palette.horizonEast += moonSkyGlow * 1.02
     palette.hazeWarm    += moonSkyGlow * 0.90
     palette.hazeCool    += moonSkyGlow * 1.05
     palette.ambientSky  += moonSkyGlow * 2.35
     ```
2. 在 `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders.metal.swift`：
   - 新增内联辅助函数（`sh_applyAerialPerspective` 附近）：
     ```metal
     inline float3 sh_nightScotopicAlbedo(float3 albedo, float night, float floorLum, float shiftAmt) {
         if (night <= 0.001) { return albedo; }
         float lum = dot(albedo, float3(0.24, 0.64, 0.12));
         float3 scotopic = float3(0.70, 0.88, 1.14) * max(lum, floorLum);
         return mix(albedo, scotopic, clamp(night * shiftAmt, 0.0, 0.65));
     }
     ```
   - 在 `sh_opaque_fragment` 光照前（`mat != 9u`）应用：`if (mat != 9u) { albedo = sh_nightScotopicAlbedo(albedo, u.timeAndFactors.z, 0.036, 0.48); }`，并为夜间保留微弱天顶冷蓝天际侧补光 `+ float3(0.012, 0.018, 0.032) * hemi * u.timeAndFactors.z`；
   - 在 `sh_vine_fragment` 光照前应用：`albedo = sh_nightScotopicAlbedo(albedo, u.timeAndFactors.z, 0.042, 0.50);`。
3. 在 `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift`：
   - 在 `sh_tree_fragment`（树干 `mat == 12u` 与针阔叶冠层）及 `sh_far_tree_fragment` 中应用 `sh_nightScotopicAlbedo(albedo, u.timeAndFactors.z, 0.038, 0.54)`（树干用 `floorLum = 0.028, shiftAmt = 0.40`），使近景与远山红杉/谷橡树林冠在无月星光下呈现清晰深青银松针轮廓，且与满月夜保持 `>= +25%` 增亮梯度。

- [ ] **Step 4: 运行索诺玛全量测试验证通过**

Run: `TOOLCHAINS=swift swift test --filter SonomaHorizon`
Expected: ALL Sonoma tests PASS（`mlVine > 0.088`、`mlForest > 0.088`、`mlSky < 0.22`、`noonVine > mlVine * 2.0`、`Summer/Spring meanL >= mlLandMean * 1.25`、原片定格与白昼 0 回归、24fps 夜间零闪烁）

- [ ] **Step 5: 提交 Task 1**

```bash
git add Sources/SonomaHorizon/SonomaHorizonCore/SonomaSnapshot.swift Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders.metal.swift Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift Tests/SonomaHorizonTests/SonomaHorizonTests.swift
git commit -m "feat(sonoma): 提升无月深夜草地葡萄园与红杉林暗视觉星光清晰度"
```

---

### Task 2: 升级金门海岸无月深夜马林岬角、礁石与海滩暗视觉清晰度（TDD）

**Files:**
- Modify: `Tests/GoldenGateTests/GoldenGateRenderTests.swift`
- Modify: `Sources/GoldenGate/GoldenGateCore/GoldenGateSnapshot.swift`
- Modify: `Sources/GoldenGate/GoldenGateRenderer/GoldenGateShaders.metal.swift`

- [ ] **Step 1: 收紧 `GoldenGateRenderTests.swift` 无月晴夜海崖与海岸最低亮度门限制造失败单测**

将 `GoldenGateRenderTests.swift` 中无月夜断言：
```swift
        #expect(mlOcean > 0.04 && mlShore > 0.04 && mlHeads > 0.04 && mlSky > 0.07 && mlSky < 0.22,
```
更新为：
```swift
        #expect(mlOcean > 0.065 && mlShore > 0.082 && mlHeads > 0.082 && mlSky > 0.07 && mlSky < 0.22,
```

- [ ] **Step 2: 运行金门测试确认当前无月夜过暗失败**

Run: `TOOLCHAINS=swift swift test --filter GoldenGate`
Expected: FAIL — `mlHeads ≈ 0.0615, mlShore ≈ 0.0756`（低于 `0.082`）

- [ ] **Step 3: 实现 `GoldenGateSnapshot` 与 `GoldenGateShaders` 暗视觉提亮与月光梯度匹配**

1. 在 `Sources/GoldenGate/GoldenGateCore/GoldenGateSnapshot.swift`：
   - 保持 `night.zenithWest/East` 与 `horizonWest/East` 不变，将 `night.sunColor` 提至 `SIMD3<Float>(0.096, 0.126, 0.205)`、`night.ambientSky` 提至 `SIMD3<Float>(0.078, 0.104, 0.168)`；
   - 在 `makeSnapshot` 夜间月光耦合块中移除无月 `0.85` 压暗折损并匹配上调有月增益（确保 `summerAvg >= mlLowAvg * 1.25`、`easternAvg >= mlHighAvg * 1.25`、`summerHeads >= mlHeads * 1.25`）：
     ```swift
     let overheadDamp = 1.0 - 0.65 * smoothstep(0.25, 0.85, sky.moonDir.y)
     let moonSunBoost = SIMD3<Float>(0.76, 0.90, 1.22) * activeMoonLight * overheadDamp
     palette.sunColor = simd_mix(palette.sunColor, palette.sunColor + moonSunBoost, SIMD3<Float>(repeating: nightBlend))
     let moonSkyGlow = SIMD3<Float>(0.014, 0.022, 0.042) * activeMoonLight * nightBlend
     palette.zenithWest  += moonSkyGlow * 0.70
     palette.zenithEast  += moonSkyGlow * 0.70
     palette.horizonWest += moonSkyGlow * 1.12
     palette.horizonEast += moonSkyGlow * 1.02
     palette.hazeWarm    += moonSkyGlow * 0.90
     palette.hazeCool    += moonSkyGlow * 1.05
     palette.ambientSky  += moonSkyGlow * 2.45
     ```
2. 在 `Sources/GoldenGate/GoldenGateRenderer/GoldenGateShaders.metal.swift`：
   - 在 `gg_opaque_fragment` 中对马林岬角（`mat == 6`）、海滩（`mat == 7`）与海蚀礁石/鹅卵石（`mat == 8 || mat == 11`）在夜间（`u.timeNightGolden.y`）施加温和 Purkinje 银青光谱响应（`floorLum = 0.038, shiftAmt = 0.42`，且在 `mat == 7` 沙滩分支解除 `u.sunColor * ndl * (1.0 - night * 0.85)` 的过度削弱为 `(1.0 - night * 0.35)`），并将 `nightCliffLift` 温和调至 `(mat == 6) ? 0.24 : ((mat == 8 || mat == 11) ? 0.15 : 0.06)`。

- [ ] **Step 4: 运行全量单测验证 79/79 全部通过**

Run: `TOOLCHAINS=swift swift test`
Expected: ALL 79 TESTS PASS（含金门与索诺玛全部白昼/黄金日落/潮汐/跨季节月相亮度梯度/24fps 时域测试）

- [ ] **Step 5: 提交 Task 2**

```bash
git add Sources/GoldenGate/GoldenGateCore/GoldenGateSnapshot.swift Sources/GoldenGate/GoldenGateRenderer/GoldenGateShaders.metal.swift Tests/GoldenGateTests/GoldenGateRenderTests.swift
git commit -m "feat(goldengate): 提升无月深夜马林海崖与近景礁石暗视觉星光清晰度"
```

---

### Task 3: 双壁纸无月/有月夜景审片与 Release 重新编包部署

**Files:**
- 临时渲染审片图后清理；更新部署 `/Applications/SolarWallpaper.app` 与 `~/Library/Screen Savers/SolarSaver.saver`

- [ ] **Step 1: 导出索诺玛与金门「无月黑夜 vs 满月夜」4 张 `<=1040px` JPEG 至 `/tmp` 并 `Read` 目视审片**

确认：
1. 索诺玛无月深夜：主葡萄园垄沟、右下草坡、左右红杉/谷橡树林冠清晰呈现清冷银青松林轮廓，天幕深邃墨黑、银河通透；
2. 索诺玛满月深夜：银白月光进一步照亮山脊与峡谷夜雾，明暗梯度自然；
3. 金门无月深夜：马林岬角层峦沟壑、近景礁石与细沙滩清晰可辨，大桥暖橙航标灯醒目，星空深邃；
4. 金门满月深夜：海崖与太平洋碎钻月光路通透明亮。
审片通过后删除临时导出代码与 `/tmp` 临时图。

- [ ] **Step 2: 清缓存重新编译部署 Release 版 `SolarWallpaper.app` 与 `SolarSaver.saver` 并重启看门狗**

```bash
rm -rf .build/arm64-apple-macosx/release/SolarWallpaper_SonomaHorizonRenderer.bundle .build/release/SolarWallpaper_SonomaHorizonRenderer.bundle
rm -rf .build/arm64-apple-macosx/release/SolarWallpaper_GoldenGateRenderer.bundle .build/release/SolarWallpaper_GoldenGateRenderer.bundle
TOOLCHAINS=swift bash Scripts/make-app.sh && TOOLCHAINS=swift bash Scripts/make-saver.sh
rm -rf /Applications/SolarWallpaper.app && cp -R dist/SolarWallpaper.app /Applications/SolarWallpaper.app
launchctl kickstart -k gui/$(id -u)/com.zhstudio.solarwallpaper.watchdog
pgrep -fl SolarWallpaper
```
