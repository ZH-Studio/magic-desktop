# Sonoma Horizon（第三壁纸/屏保）与 README 升级实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 更新 `README.md` 完整反映多壁纸插件架构，并基于 `Golden Gate v1.1.0` 沉淀的光学五法则与 Apple Silicon TBDR 极速管线，从零实现原片级 3D 动态壁纸与屏保「索诺玛天际 (Sonoma Horizon)」（v1.2.0）。

**Architecture:** 在完全零耦合的 `Sources/SonomaHorizon/` 下构建四层模块（`SonomaHorizonCore` 天文色板与航拍轨迹、`SonomaHorizonGeometry` 五重山丘/三维葡萄藤垄/实例化红杉与秋色谷橡树/木栅栏农舍/半体积流雾与红尾鵟、`SonomaHorizonRenderer` 4x Memoryless MSAA + 2048² 脏标记阴影 + 云影 Gobo + 深度软交界流雾 + Dual-Kawase Bloom + ACES P3 渲染器、`SonomaHorizonPlugin` 时间流速连续积分插件），通过 `WallpaperKit` 单行注册同时接入菜单栏壁纸 `SolarWallpaperApp` 与动态屏保 `SolarSaver`。

**Tech Stack:** Swift 6 (`swift-tools-version:5.10`), Metal (Runtime MSL Library, ASTC 6×6 LDR Mipmaps, Memoryless MSAA, Display P3), Python 3 + NumPy + Pillow + `astcenc` 5.x, Swift `Testing` framework.

---

## 文件结构映射（File Structure）

### 新增文件
- `Scripts/generate_sonoma_textures.py` — 离线烘焙 5 张 `1024×1024` 7 级 mip 无缝 PBR 材质并编码剥头 `.astc` 资源（火山红壤草地反照率/法线、针叶橡叶簇、多尺度云影谷雾分形场、树皮木栅栏纹理）
- `Sources/SonomaHorizon/SonomaHorizonCore/SonomaSnapshot.swift` — 索诺玛山谷（`38.29°N, 122.46°W`）真太阳/恒星时/月相历算、四段自动曝光大气色板、晨昏谷雾曲线、240s 航拍 3D Dolly 相机轨迹与 `SonomaSnapshot`
- `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaVertex.swift` — 通用三维顶点 `SonomaVertex`、树木实例结构 `SonomaTreeInstance`、三维网格辅助构建器与确定性噪声数学库
- `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaTerrainBuilder.swift` — 索诺玛山谷统一解析高度场 `heightAt(x:z:)`、五重山脉/丘陵地形网格（左红土脊、三叠葡萄园山丘、右牧草坡与鞍部农径、右侧深切林谷、远景四重蓝色海岸山脉）
- `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaVineyardBuilder.swift` — 顺应主山丘等高曲率生成的 78 条真三维隆起葡萄藤垄棱带（含深腔 `Cavity AO`）、端头木桩、右下鞍部蜿蜒木栅栏与第二叠丘橡树下酒庄木屋
- `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaForestBuilder.swift` — 海岸红杉/道格拉斯冷杉（6 层下垂针叶伞簇）与加州谷橡树/秋色阔叶树（团簇树冠）原型网格 + `~2,600` 棵按坡向/海拔自然分布的 GPU 实例缓冲生成
- `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaFogAndActorsBuilder.swift` — 右侧林谷 8 层三维曲面平流雾壳网格、昼行盘旋红尾鵟三维滑翔网格与实时天球 2,200 颗 J2000 恒星网格
- `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaTextures.swift` — 5 张 ASTC 6×6 7 级 mip 纹理加载器（兼容 `.app`、`.saver` 与 `swift test`）
- `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders.metal.swift` — 运行时编译 MSL 着色器源码（太阳阴影、大气层积云穹顶与三维银河/Meeus 月相、地形/三维藤垄/农舍 PBR + Cloud Gobo 云隙流光、实例化红杉/橡树次表面透射与风摆、深度软交界半体积峡谷流雾、红尾鵟、Dual-Kawase Bloom 与 ACES P3 色调映射）
- `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaMetalRenderer.swift` — TBDR 零冗余多通道 Metal 渲染编排器（2048² 太阳方向脏标记阴影缓存 + Memoryless MSAA 硬件 `.min` 深度解析）
- `Sources/SonomaHorizon/SonomaHorizonPlugin/SonomaHorizonPlugin.swift` — 实现 `WallpaperPlugin`（`id = "sonoma"`，支持真实时间/黄金斜阳定格/1s=1h/1s=1d 与连续相位积分）
- `Tests/SonomaHorizonTests/SonomaHorizonTests.swift` — 天文色板/谷雾/昼行猛禽测试、几何网格/藤垄/森林实例非退化测试、插件连续积分测试、离屏 GPU 多时段渲染像素探针与帧耗时基准测试

### 修改文件
- `README.md` — 全面更新为多壁纸插件架构与三款动态壁纸/屏保（太阳系 + 金门海岸 + 索诺玛天际）完整说明（v1.2.0）
- `Package.swift` — 新增 `SonomaHorizonCore`、`SonomaHorizonGeometry`、`SonomaHorizonRenderer`、`SonomaHorizonPlugin`、`SonomaHorizonTests` 并注入 `SolarWallpaperApp` 与 `SolarSaver`
- `Sources/WallpaperKit/WallpaperPlugin.swift` — `SaverSharedConfig.load` 补充 `sonoma` 缺省时间模式 `"real"` 回退
- `Sources/SolarWallpaperApp/App.swift` — `plugins` 数组注册 `SonomaHorizonPlugin()`
- `Sources/SolarSaver/SolarSaverView.swift` — `plugins` 数组注册 `SonomaHorizonPlugin(resourceBundle: saverBundle)`
- `Scripts/make-app.sh` — 拷入 `SolarWallpaper_SonomaHorizonRenderer.bundle`，版本号升至 `1.2.0` (`CFBundleVersion = 3`)
- `Scripts/make-saver.sh` — 链入 `SonomaHorizon*.build/*.o`，拷入 `Sources/SonomaHorizon/SonomaHorizonRenderer/Resources/textures/*.astc`，版本号升至 `1.2.0`

---

### Task 1: 更新 `README.md` 升级为多壁纸动态壁纸与屏保套件文档

**Files:**
- Modify: `README.md`

- [ ] **Step 1: 重写 `README.md` 涵盖 `WallpaperKit` 架构与太阳系、金门海岸、索诺玛天际三款壁纸/屏保**

更新 `README.md` 内容为清晰、克制的开源说明，包含：套件简介、内置三款原生 Metal 壁纸对比表（太阳系 / 金门海岸 / 索诺玛天际）、环境要求、构建测试命令、桌面看门狗部署与屏保一键启用说明、Apple Silicon Memoryless TBDR 超低功耗实测指标、手工验收清单与 Apache 2.0 / CC BY 4.0 许可声明。

- [ ] **Step 2: 校验文档中无任何内部敏感词或本地临时路径，并提交首阶段文档更新**

Run: `git diff README.md`
Expected: 结构清晰完整，覆盖多壁纸架构与三款壁纸特性。

---

### Task 2: 生成「索诺玛天际」5 张离线程序化 ASTC 6×6 PBR 贴图包

**Files:**
- Create: `Scripts/generate_sonoma_textures.py`
- Create: `Sources/SonomaHorizon/SonomaHorizonRenderer/Resources/textures/*.astc` (35 mip files)

- [ ] **Step 1: 编写 `Scripts/generate_sonoma_textures.py`**

实现周期性无缝 Perlin/FBM/Voronoi 程序化烘焙并调用 `~/.local/bin/astcenc -cl ... 6x6 -medium` 输出剥除 16 字节头的 7 级 mip `.astc` 文件：
1. `sh_soil_grass_albedo` (`1024²`): R/G/B 索诺玛暖赭红火山壤与细腻修剪草甸自然斑驳纹理 + A 粗糙度
2. `sh_soil_grass_normal` (`1024²`): R/G/B 土壤颗粒与草丛微法线 + A 微孔遮蔽 AO
3. `sh_foliage_clusters` (`1024²`): R 红杉分叉松针簇掩码 + G 橡树团簇叶片高度 + B 秋叶色相微扰 + A 叶片边缘透光率
4. `sh_cloud_fog_fbm` (`1024²`): R 大尺度云隙 Gobo 掩码 + G 中频平流谷雾团 + B 高频丝缕细节 + A 高空层积云覆盖度
5. `sh_bark_wood` (`1024²` 或统一 `1024²` 7 mips 以复用同一加载器): R/G/B 风化橡木栅栏/红杉树皮/农舍石木纹理 + A 粗糙度

- [ ] **Step 2: 运行贴图烘焙脚本并校验生成体积与字节对齐**

Run: `python3 Scripts/generate_sonoma_textures.py && du -sh Sources/SonomaHorizon/SonomaHorizonRenderer/Resources/textures`
Expected: 生成 `5 × 7 = 35` 个 `.astc` 文件，总大小约 `3.0 MB`（`< 4MB` 红线）。

---

### Task 3: 建立 `SonomaHorizonCore`（天文历算、四段大气色板、谷雾周期与航拍轨迹）及单元测试

**Files:**
- Modify: `Package.swift`
- Modify: `Sources/WallpaperKit/WallpaperPlugin.swift`
- Create: `Sources/SonomaHorizon/SonomaHorizonCore/SonomaSnapshot.swift`
- Create: `Tests/SonomaHorizonTests/SonomaHorizonTests.swift`

- [ ] **Step 1: 在 `Package.swift` 先注册 `SonomaHorizonCore` 与 `SonomaHorizonTests` 并先写核心天文/色板失败测试**

测试覆盖：
1. `canonicalHorizonDate` 定格快照的太阳高度角处于黄金斜阳区间（`4° ~ 13°`）、太阳位于画面左上方（`sunDir.x < -0.35, sunDir.y > 0.06`）、`goldenFactor > 0.75`、`fogDensity` 接近 `1.0`；
2. 索诺玛当地时间清晨 `06:45` 的谷雾浓度高于正午 `13:00`（辐射雾晨浓午散规律）；
3. 索诺玛子夜 `01:00` 时 `nightFactor > 0.9`、`hawkVisibility == 0`（夜间猛禽归巢）、`homesteadWarmth > 0.8`（农舍暖窗亮起）、`eqAxisX/Y/Z` 两两正交且为单位向量；
4. 240s 航拍推进轨迹周期闭合无跳变（`t=0` 与 `t=240` 相机坐标完全一致，`t=120` 平滑前推）。

- [ ] **Step 2: 实现 `SonomaSnapshot.swift` 并更新 `SaverSharedConfig.load`**

精确实现索诺玛（`38.2919°N, 122.4580°W`）真太阳赤纬/时角、本地恒星时正交赤道基、Meeus 月球位置与照明度、四段自动曝光色板（晨曦/白昼防过曝/黄金斜阳/星夜）以及 240s 余弦往复航拍相机。

- [ ] **Step 3: 运行 `swift test --filter SonomaHorizonTests` 验证全绿**

Run: `TOOLCHAINS=swift swift test --filter SonomaHorizonTests`
Expected: PASS.

---

### Task 4: 实现 `SonomaHorizonGeometry`（五重地形、78 条真三维葡萄藤垄、栅栏农舍、2600 棵实例化森林、峡谷流雾壳与红尾鵟）

**Files:**
- Modify: `Package.swift`
- Create: `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaVertex.swift`
- Create: `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaTerrainBuilder.swift`
- Create: `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaVineyardBuilder.swift`
- Create: `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaForestBuilder.swift`
- Create: `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaFogAndActorsBuilder.swift`
- Modify: `Tests/SonomaHorizonTests/SonomaHorizonTests.swift`

- [ ] **Step 1: 在 `SonomaHorizonTests.swift` 添加几何与实例化结构测试**

验证：
1. 地形网格顶点数与索引数有效，所有顶点位置与法线无 `NaN/Inf` 且法线归一化；主葡萄园山丘（`x=0, z=120`）海拔显著高于右侧雾谷谷底（`x=280, z=420`）；
2. 三维葡萄藤垄网格生成 `>= 70` 垄，垄沟底部顶点 `AO < 0.40` 且垄顶 `AO > 0.90`（确保防塑料深腔遮蔽烘焙到位）；
3. 森林实例列表总数在 `2,000 ~ 3,500` 之间，包含红杉/冷杉与秋色谷橡树两类树种，且主葡萄园藤垄核心区不被大树误穿插；
4. 峡谷流雾壳网格、红尾鵟网格与 2,200 颗 J2000 星空网格均非空且数值有限。

- [ ] **Step 2: 实现全部 `SonomaHorizonGeometry` 构建器**

严格对照 `Sonoma Horizon.heic` 航拍构图比例实现：
- `SonomaTerrainBuilder`：统一连续可微高度函数 `terrainHeight(x:z:)`，精确塑出左前景红土针叶脊、中央三叠圆润山丘（前主葡萄园丘、中叠橡树丘、远中景翠绿草甸丘）、右下牧草斜坡与鞍部农径、右侧深切幽谷、远景四层海岸山脉；
- `SonomaVineyardBuilder`：沿第一主丘与第二叠丘按顺应坡面的微弧等高曲线挤压出 78 条立体梯形圆顶葡萄藤垄（含垄沟 `AO=0.26`）+ 端头木桩 + 右下鞍部蜿蜒木桩横栏 + 第二叠丘橡树下石木酒庄小屋；
- `SonomaForestBuilder`：6 层下垂分叉针叶伞簇红杉原型 + 8 球团簇谷橡树原型（内部枝干与叶心预烘焙深腔 `AO=0.20~0.35`），在左脊、中左山腰、右侧深谷、主丘顶端与右下斜坡（含标志性独立橙金秋色大橡树）生成约 `2,600` 个实例；
- `SonomaFogAndActorsBuilder`：右侧峡谷 8 层随谷地爬升翻越山脊的三维雾壳网格、4 只解剖级上反角滑翔红尾鵟网格、J2000 亮星星座网格。

- [ ] **Step 3: 运行几何单元测试验证全绿**

Run: `TOOLCHAINS=swift swift test --filter SonomaHorizonTests`
Expected: PASS.

---

### Task 5: 实现 `SonomaHorizonRenderer` 与 `SonomaHorizonPlugin`（TBDR 极速渲染器 + 视觉校准探针）

**Files:**
- Modify: `Package.swift`
- Create: `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaTextures.swift`
- Create: `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders.metal.swift`
- Create: `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaMetalRenderer.swift`
- Create: `Sources/SonomaHorizon/SonomaHorizonPlugin/SonomaHorizonPlugin.swift`
- Modify: `Tests/SonomaHorizonTests/SonomaHorizonTests.swift`

- [ ] **Step 1: 添加渲染器与插件测试（含黄金斜阳/白昼/星夜三态像素探针、零坏点扫描与 `< 6ms` GPU 耗时断言）**

验证：
1. `SonomaHorizonPlugin` 时间模式列表、连续相位积分零跳变与 `motionTargets(forRate:)` 快进解耦；
2. GPU 离屏渲染 `1280×800` 下 `黄金斜阳`、`正午白昼`、`子夜星河` 三帧全像素无 NaN/品红异常，黄金斜阳帧满足：左上方暖白金云光亮于右上方蓝灰云层、中央葡萄园山丘呈金绿/橄榄暖色调、右侧山谷流雾呈高亮度低饱和乳白雾气、远山带瑞利蓝雾层次；子夜帧整体幽暗但带星空月色与微光；
3. 预热后连续编码 10 帧的平均 `GPUEndTime - GPUStartTime` 小于 `6.0 ms`。

- [ ] **Step 2: 实现 `SonomaTextures.swift`、`SonomaShaders.metal.swift`、`SonomaMetalRenderer.swift` 与 `SonomaHorizonPlugin.swift`**

关键防坑实现：
- `MTLSamplerDescriptor` 强制 `lodMaxClamp = 4.0`；
- MSAA 颜色与深度纹理均采用 `.memoryless`，Pass 1 直接硬件 `.multisampleResolve` 输出 1x `hdrColor` 与 1x `hdrDepth`（`.min`），Pass 2 半体积峡谷流雾直接采样 `hdrDepth` 计算真实林梢淹没软过渡；
- Pass 0 `2048²` 太阳阴影贴图带 `cachedShadowSunDir` 脏标记缓存；
- 着色器内严格遵循物理 `max(dot(N, L), 0)` + 叶片边缘次表面透射 SSS + Cloud Gobo 云隙流光游走 + ACES Display P3 色调映射。

- [ ] **Step 3: 运行测试并用离屏小尺寸巡检图对照 `Sonoma Horizon.heic` 原片做像素级构图与色调精调**

Run: `TOOLCHAINS=swift swift test --filter SonomaHorizonTests`
Expected: PASS，且生成的 `<900px` 缩略对比图与系统 `Sonoma Horizon` 原片的丘陵弧线、藤垄明暗韵律、针叶/秋橡树色相、右下栅栏草坡、右侧升腾谷雾与左上暖云高度神似。

---

### Task 6: 接入双宿主（`SolarWallpaperApp` + `SolarSaver`）、全量回归测试与真机部署验收

**Files:**
- Modify: `Package.swift`
- Modify: `Sources/SolarWallpaperApp/App.swift`
- Modify: `Sources/SolarSaver/SolarSaverView.swift`
- Modify: `Scripts/make-app.sh`
- Modify: `Scripts/make-saver.sh`
- Modify: `README.md` (填入最终实测单测总数与 Sonoma 精确 GPU 毫秒数)

- [ ] **Step 1: 在 `App.swift`、`SolarSaverView.swift`、`make-app.sh`、`make-saver.sh` 接入 `SonomaHorizonPlugin`**

将三款壁纸按 `[SolarSystemPlugin, GoldenGatePlugin, SonomaHorizonPlugin]` 注册到桌面与屏保双宿主，更新打包脚本拷贝 `SolarWallpaper_SonomaHorizonRenderer.bundle` 与 `.astc` 贴图，版本号升至 `v1.2.0`。

- [ ] **Step 2: 执行全仓库单元测试与 Release 打包**

Run: `TOOLCHAINS=swift swift package clean && TOOLCHAINS=swift swift test && ./Scripts/make-app.sh && ./Scripts/make-saver.sh`
Expected: 太阳系 + 金门海岸 + 索诺玛天际全量单测 100% 通过，成功生成 `dist/SolarWallpaper.app` 与 `~/Library/Screen Savers/SolarSaver.saver`。

- [ ] **Step 3: 部署到 `/Applications/SolarWallpaper.app` 并通过 `launchctl kickstart -k` 重启看门狗实机验证**

Run:
```bash
rm -rf /Applications/SolarWallpaper.app && cp -R dist/SolarWallpaper.app /Applications/SolarWallpaper.app
defaults write com.zhstudio.solarwallpaper wallpaper -string "sonoma"
launchctl kickstart -k gui/$(id -u)/com.zhstudio.solarwallpaper.watchdog
```
验证单实例运行、CPU/GPU 占用清凉、桌面与屏保热切换正常，最后在 `dev` 分支提交全部干净代码。
