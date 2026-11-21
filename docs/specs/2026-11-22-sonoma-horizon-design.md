# 索诺玛天际（Sonoma Horizon）第三壁纸与 README 升级设计文档

日期：2026-11-22
状态：已基于 macOS 内置 `Sonoma Horizon` 原片完成构图/材质/光影标定，并吸收 `Golden Gate v1.1.0` 五条光学铁律与 TBDR 优化定案
分支：`dev`（已合并 `main@417bd47`）
范围：① 更新 `README.md` 反映多壁纸插件架构与三款动态壁纸/屏保套件 ② 新增第三壁纸「索诺玛天际 (Sonoma Horizon)」（全 3D Metal 程序化建模 + 实例化森林/三维藤垄 + 深度软交界谷雾 + 离线 ASTC PBR 贴图，桌面壁纸与屏保双形态）

---

## 0. 需求定案

| 决策点 | 结论 |
|---|---|
| 参考基准 | macOS 内置 `Sonoma Horizon`——加利福尼亚索诺玛山谷航拍视角：近中景三叠圆润丘陵上整齐延展的葡萄藤垄行、山脊海岸红杉/道格拉斯冷杉与秋色加州谷橡树、右下牧草斜坡与木栅栏农径、右侧深谷蒸腾翻越山脊的乳白流雾、远景层叠蓝色海岸山脉与云隙流光 |
| 视觉路线 | **分层真 3D 地形与三维藤垄 + GPU 实例化林冠 + 深度感知半体积峡谷流雾 + 离线 ASTC 6×6 PBR 贴图**（零 Apple 原片素材引用，100% 原生 Metal 实时三维渲染，对标系统原片实拍质感） |
| 时间语义 | **默认「真实时间（全天日照与谷雾联动）」** + 可选 **「黄金斜阳（经典原片定格）」「1秒 = 1小时」「1秒 = 1天」** |
| 动态生机 | ① 240s 周期低空航拍缓速三维推进（3D Aerial Dolly）② 高空流云投影驱动**云隙阳光斑在葡萄园丘陵上平滑游走** ③ 森林树梢、草坡与葡萄藤随微风相位差轻摆 ④ 右侧山谷乳白海雾随气流升腾翻越林脊 ⑤ 白天乘热气流盘旋的红尾鵟（太阳 `<-4°` 归巢清零）⑥ 中景橡树下酒庄木屋与远谷零星农庄入夜亮起微弱暖光 |
| 模块隔离 | 严格封闭于 `Sources/SonomaHorizon/` 四子模块，与 `SolarSystem`、`GoldenGate` **零交叉依赖**；通过 `WallpaperKit` 单行注册同时接入 `SolarWallpaperApp` 与 `SolarSaver` |
| 硬性红线 | ① 原有太阳系与金门海岸 58 个测试 100% 零回归 ② 24fps 流畅档单帧 GPU `< 6ms`（整机 GPU ~8%–12%），单核 CPU `< 5%` ③ ASTC 6×6 贴图增量 `< 4MB` |

---

## 1. 模块架构与目录隔离

```
Sources/
├── WallpaperKit/                        # 公用基础设施（微调 SaverSharedConfig 默认回退表兼容 sonoma）
├── SolarSystem/                         # 壁纸包 1：太阳系（零改动）
├── GoldenGate/                          # 壁纸包 2：金门海岸（零改动）
├── SonomaHorizon/                       # ★ 壁纸包 3：索诺玛天际（独立闭环，零跨壁纸 import）
│   ├── SonomaHorizonCore/               #   索诺玛天文历算(38.29°N, 122.46°W)、四段曝光色板、谷雾周期、航拍轨迹、Snapshot
│   ├── SonomaHorizonGeometry/           #   五层地形、三维葡萄藤垄、木栅栏农径、红杉/橡树实例化林冠、农舍、流雾壳层、红尾鵟
│   ├── SonomaHorizonRenderer/           #   Memoryless 4x MSAA + 阴影缓存 + 云影Gobo + 深度软交界谷雾 + Bloom + ACES P3 管线
│   │   └── Resources/textures/          #   5 张离线程序化 ASTC 6×6 贴图（~3.2MB）
│   └── SonomaHorizonPlugin/             #   SonomaHorizonPlugin: WallpaperPlugin（含连续相位积分器与延时摄影运动解耦）
├── SolarWallpaperApp/                   # AppDelegate.plugins 追加 SonomaHorizonPlugin()
└── SolarSaver/                          # SolarSaverView.plugins 追加 SonomaHorizonPlugin()
```

### 插件契约与持久化

- `id`: `"sonoma"`
- `displayName`: `"索诺玛天际 (Sonoma Horizon)"`
- `headerTitle`: `"索诺玛天际动态壁纸"`
- `defaultPerformanceMode`: `.smooth`（24fps 流畅展现云影游走与峡谷流雾；省电档 `saverFrameInterval = 4.0s`）
- `clockSpec`:
  1. `"real"` — `"真实时间（日照与谷雾联动）"`（`.scaled(rate: 1)`，默认项）
  2. `"horizon"` — `"黄金斜阳（经典原片定格）"`（`.pinned(SonomaSceneBuilder.canonicalHorizonDate)`）
  3. `"hour"` — `"1秒 = 1小时（快进云海/日夜）"`（`.scaled(rate: 3600)`，`autoPromoteSmooth: true`）
  4. `"day"` — `"1秒 = 1天"`（`.scaled(rate: 86400)`，`autoPromoteSmooth: true`）
- `SaverSharedConfig.load`: 当 `wallpaper == "sonoma"` 且未显式指定 `timeMode` 时回退 `"real"`。

---

## 2. 原片级 3D 场景构图与防塑料光学规范

严格对照系统 `Sonoma Horizon` 原片构图比例，建立以主葡萄园鞍部为基准的三维世界坐标系（`+X` 向右/南偏东，`-X` 向左/北偏西迎斜阳方向，`+Y` 向上，`+Z` 向远景海岸山脉纵深，单位：米）：

### 2.1 航拍相机轨迹（3D Aerial Dolly）
- 相机位于 `z ≈ -310m -> -245m`、`y ≈ 118m -> 114m`、`x ≈ -18m -> -6m`，俯仰角约 `-6.5°`，垂直 FOV `30°`（中长焦航拍压缩感，贴合原片层叠山峦比例），以 `240s` 余弦平滑往复推进。
- 前景冷杉林梢（距相机 `60m~140m`）、主葡萄园山丘（`180m~480m`）、中远草丘（`550m~950m`）与远景四重海岸山脉（`1400m~6800m`）形成自然连续的三维透视视差。

### 2.2 五重地形、火山红壤与木栅栏农径（`SonomaTerrainBuilder.swift`）
1. **左前景红土针叶脊（`x ∈ [-240, -55], z ∈ [-220, -40]`）**：陡峭侧坡显露索诺玛标志性暖赭红火山壤（Red Volcanic Loam），承载高大海岸红杉林群。
2. **主视觉三叠圆润葡萄园丘陵（`z ∈ [-70, +760]`）**：
   - **第一主丘（前中景核心）**：宽缓饱满的圆拱形山脊横亘画面中下部，坡面细腻平滑；
   - **第二叠丘（中景偏上）**：承接第一主丘后方微微隆起，顶端生长标志性的蓬松谷橡树群与低矮酒庄木屋；
   - **第三翠绿草丘（远中景中央）**：位于森林环抱之中，开阔修剪草甸在云隙光下呈现通透鲜绿，点缀散生树。
3. **右前景牧草斜坡与鞍部木栅栏小径（`x ∈ [+35, +260], z ∈ [-210, +120]`）**：
   - 主葡萄园右缘与右侧草坡交界鞍部，铺设蜿蜒的浅黄砾石农径与立体木桩横栏（`Fence Mesh`），精准复刻原片右下方斜向延伸的分界引导线；
   - 右下斜坡覆盖带微风起伏与逆光绒毛光泽的黄绿牧草，坡顶矗立原片标志性的**暖橙金秋色大橡树**。
4. **右侧深邃冷杉幽谷（`x ∈ [+110, +680], z ∈ [+80, +1350]`）**：深切林谷作为乳白海雾升腾汇聚的天然地形容器。
5. **远景四重蓝色海岸山脉（`z ∈ [+1400, +6800]`）**：多层分形山脊线左低右高绵延至天际，叠加物理瑞利大气散射与谷底薄雾，自然融入低空层云。

### 2.3 真三维葡萄藤垄（`VineyardMeshBuilder.swift`）
- **拒绝平面贴图假条纹**：沿第一主丘与第二叠丘的真实三维曲面高度与梯度，顺应原片微弧辐射走向生成 **78 条连续三维立体藤垄棱带**（垄距 `2.6m`、垄高 `1.15m`、梯形圆顶截面）及端头木质牵引桩。
- **物理防塑料铁律**：
  - 几何生成阶段在垄沟根部直接烘焙深腔遮蔽 `Cavity AO = 0.26`，垄顶 `AO = 1.0`；
  - 片元着色器采用严格 `max(dot(N, L), 0)` 配合**叶片边缘次表面透射（Foliage Back-Scattering SSS）**：低角斜阳从左上方掠过时，每条藤垄向阳上缘泛起温暖金绿丝绒光泽，背阴沟槽沉入深邃橄榄褐，复刻原片细腻立体的“灯芯绒”光影韵律。

### 2.4 三大树种立体实例化林冠与酒庄木屋（`ForestAndHomesteadBuilder.swift`）
采用单 DrawCall 硬件实例化（`MTLBuffer` Instance Transform + 树种/色调种子/风相），总实例约 `2,600` 棵：
1. **海岸红杉与道格拉斯冷杉（Redwood / Douglas Fir）**：
   - 摒弃单一圆锥体！每棵树模型由深褐树干 + **6 层参差下垂的分叉针叶伞簇**构成，内部枝桠写入深腔 `AO = 0.20`；
   - 左前景与中左山脊树尖受斜阳直射呈暖翠金色，林冠下半部与右侧深谷密林处于幽深墨绿/靛蓝背阴区，层次分明。
2. **加州谷橡树与秋色阔叶树（Valley Oak & Autumn Broadleaf）**：
   - 由 **7~9 颗非对称团簇叶片球**组合成蓬松饱满的花椰菜状自然树冠（复刻原片主丘顶端大橡树群与右坡独立橙红秋树）；
   - 按实例种子混合橄榄绿、琥珀黄、铁锈橙红三阶秋叶色相。
3. **林荫酒庄木屋（Vineyard Homestead）**：
   - 坐落于第二叠丘橡树群旁，深色坡屋顶与暖石木墙白天低调融入树影；太阳高度 `< 1°` 后点亮柔和 `2400K` 暖黄窗光，远谷暗部同步浮现十余粒微弱村落灯火。

### 2.5 深度软交界半体积峡谷流雾与昼行红尾鵟（`FogAndActorsBuilder.swift`）
1. **右侧峡谷流雾（Valley Advection Fog）**：
   - 在右侧林谷（`x > 60m, z ∈ [120m, 1450m]`）构建 **8 层随山谷走向弯曲的三维起伏雾壳网格**；
   - 片元读取 Pass 1 硬件深度缓冲 `rawDepth` 计算视线穿过的真实地形/树梢高度差 `softFade = saturate(depthDelta / 18.0)`，实现**雾气缠绕冷杉树腰、仅露深绿树尖、零硬切交界线**的实拍云海效果；
   - 采样双层不同风速平流的 `sonoma_cloud_fog_fbm` 三维分形密度，迎光上缘叠加米氏前向散射暖金/银白光边，背阴雾腹呈清冷蓝灰。
2. **昼行红尾鵟（Red-tailed Hawks）**：
   - 解剖级展翅上反角三维滑翔猛禽模型（3~5 只），白天沿山谷上升热气流做大半径盘旋滑翔偶拍翼；太阳高度降至 `-4°` 时可见度平滑归零（夜间绝无飞鸟），快进模式下平滑淡出避免高频乱闪。

---

## 3. 全天候自然光学、云影游走与自洽星空

### 3.1 四段自动曝光色板与晨昏谷雾联动（`SonomaAtmosphere.swift`）
- 基于索诺玛真实经纬度（`38.29°N, 122.46°W`，`America/Los_Angeles` 时区）解算精确太阳高度角、方位角、本地恒星时与月相：
  1. **晨曦（`-6° ~ +10°`）**：山谷辐射冷却使右侧谷雾达到全天最浓（`fogDensity = 1.25`），柔和粉金晨光唤醒丘陵；
  2. **白昼（`+10° ~ +75°`）**：模拟相机自动收缩光圈抑制草坡与藤垄过曝，谷雾退散为山间轻纱（`fogDensity = 0.45`），蓝天流云与游走云影明快清透；
  3. **黄金斜阳（`+12° -> +2°`，`canonicalHorizonDate` 定格基准）**：左上方低空层积云裂隙透出醇厚琥珀金斜阳，西侧暖天光漫反射补亮背阴坡面（防死黑），右侧峡谷乳白海雾翻越冷杉山脊（`fogDensity = 1.0`），100% 复刻系统原片氛围；
  4. **静谧星夜（`< -4°`）**：本地恒星时驱动真实 J2000 星座、三维无奇点采样银河系、M31 与 Meeus 3D 球面月相（正面法线严格校准为 `-moonDir * mz`），清冷月光为雾海与藤垄披上银蓝微光，农庄暖窗静谧点缀。

### 3.2 高空云带与地面游走云隙光斑（Cloud Gobo Projection）
- 天空穹顶上半部渲染原片同款**低空层积云带（Stratocumulus Deck）**：左上云层明亮暖白、向右下渐变为厚重灰蓝云底；
- 世界空间 `(x, z)` 沿太阳光线方向投射至云层高度平面采样双频平流云密度 `cloudTransmittance ∈ [0.22, 1.0]`，直接调制地形、藤垄与森林的直射阳光——**大片柔和云影与灿烂金绿光斑在连绵葡萄园上缓慢呼吸游走**。

---

## 4. 离线 ASTC 材质与 Apple Silicon TBDR 极速渲染管线

### 4.1 离线程序化贴图生成（`Scripts/generate_sonoma_textures.py`）
使用 `astcenc -cl ... 6x6 -thorough` 生成 5 张含完整锐化 mip 链的 `.astc` 资源（渲染采样器统一设置 `lodMaxClamp = 4.0` 彻底免疫小 mip 非块对齐 NaN 品红坏点）：
1. `sonoma_soil_grass_albedo.astc`（1024²）：索诺玛红褐火山壤、细腻牧草与农径砂石混合反照率；
2. `sonoma_soil_grass_normal.astc`（1024²）：土壤颗粒、草丛微凹凸与藤叶微法线；
3. `sonoma_foliage_clusters.astc`（1024²）：红杉针叶簇、橡树叶片团簇细节与粗糙度/透光掩码；
4. `sonoma_cloud_fog_fbm.astc`（1024²）：无缝四通道多尺度 Perlin-Worley 云雾分形场（R=大尺度云影 Gobo，G=中频流雾团，B=高频丝缕边缘，A=高空层积云厚度）；
5. `sonoma_bark_wood.astc`（512²）：树干树皮、木栅栏、藤架木桩与农舍石木纹理。

### 4.2 四通道 TBDR 零冗余 GPU 管线（`SonomaMetalRenderer.swift`）
1. **Pass 0 — 太阳阴影贴图（`2048×2048 .depth32Float`，太阳方向脏标记缓存）**：
   - 覆盖核心丘陵、藤垄与森林主网格；当太阳方向夹角变化 `< 0.0015 rad`（定格模式或真实时间相邻数秒）时直接复用缓存，每帧阴影重绘开销为 **0ms**。
2. **Pass 1 — 主场景不透明 3D 通道（4x `.memoryless` MSAA -> 1x `.rgba16Float` HDR + 1x `.depth32Float` `.min` Resolve）**：
   - 依次绘制：瑞利+米氏大气与三维星空月相 + 高空层积云穹顶 → 五层山脉/丘陵/农径地形 → 78 条三维葡萄藤垄与栅栏农舍 → 硬件实例化红杉/冷杉与秋色谷橡树林 → 昼行红尾鵟；
   - MSAA 颜色与深度全部驻留 Apple Silicon 片上 Tile Memory，零主存带宽回写。
3. **Pass 2 — 深度感知半体积峡谷流雾通道（Alpha Blend on `.rgba16Float` HDR，只读 Pass 1 1x Depth）**：
   - 渲染右侧山谷多层三维流雾壳与山间晨霭，利用真实深度差做软消隐与前向散射镶边。
4. **Pass 3 & 4 — 3 级 Dual-Kawase HDR Bloom + ACES Filmic 色调映射输出（Display P3，长边 1920p 超采样标定）**：
   - 云隙亮部、逆光金树梢与晨雾暖边自然泛起柔和电影光晕，最终写入壁纸 `.rgba8Unorm` drawable（`framebufferOnly = true`）或屏保三缓冲 `IOSurface`。
   - 桌面渲染器内置在途 `MTLCommandBuffer` 背压保护，确保 `WindowServer` 拖动窗口丝滑零抢占。

---

## 5. `README.md` 升级设计

重写项目根 `README.md`，准确、精炼呈现当前套件全貌：
1. **项目定位更新**：从单一太阳系壁纸升级为 **Solar Wallpaper — macOS 原生 Metal 多壁纸动态壁纸与屏保套件**，介绍零耦合 `WallpaperKit` 插件架构。
2. **内置三款实时壁纸/屏保特性表**：
   - **太阳系（Solar System）**：JPL/Standish 行星历算 + Meeus 月球 + 80 张 ASTC 星体贴图，按真实宇宙时间运行；
   - **金门海岸（Golden Gate）**：Marshall's Beach 4K 实拍级 3D 复刻，1937 重工业钢桥/Fort Point、太平洋交叉涌浪与随波海沫、真实时间日照 + NOAA 四分潮 + 实时星河月相联动；
   - **索诺玛天际（Sonoma Horizon）**：索诺玛葡萄园丘陵航拍 3D 复刻，三维葡萄藤垄、实例化红杉与秋色谷橡树、游走云隙光斑、深度软交界峡谷流雾与全天日照/星夜实时联动。
3. **性能实测与技术亮点**：补充 Apple Silicon `.memoryless` TBDR 优化（24fps GPU 仅 ~8%–12%、省电档趋零）、屏保 `IOSurface` 零拷贝通道与毫秒级无黑闪热切换。
4. **构建、测试、看门狗部署与屏保安装说明**：更新最新测试数量、命令及手工验收清单，保持 Apache 2.0 与贴图归属说明清晰完整。

---

## 6. 测试与实机验证方案

1. **单元测试套件（`Tests/SonomaHorizonTests/`）**：
   - `SonomaAtmosphereTests`：验证索诺玛经纬度日出/正午/黄金斜阳/子夜太阳高度角、本地恒星时自洽性、晨昏谷雾浓度曲线与昼行红尾鵟夜间归零（`altitude < -4°` 时 `hawkVisibility == 0`）；
   - `SonomaGeometryTests`：验证地形网格、78 条三维葡萄藤垄法线/AO 范围、2,600+ 棵红杉/橡树实例矩阵合法性（无 NaN/Inf）与流雾网格包围盒；
   - `SonomaPluginTests`：验证时间模式切换、连续相位积分零跳变与延时摄影倍率解耦参数；
   - `SonomaRendererTests`：GPU 离屏渲染 `黄金斜阳`、`正午白昼`、`子夜星河` 三帧，执行全图像素无 NaN/Inf/品红坏点断言、天空/葡萄园暖绿受光区/右侧乳白谷雾区域色度亮度物理探针断言。
2. **全量回归与真机验收**：
   - `TOOLCHAINS=swift swift test` 全绿（原 58 项 + 新增 Sonoma 测试全部通过）；
   - GPU `GPUEndTime - GPUStartTime` 实测单帧耗时 `< 6ms`；
   - 部署至 `/Applications/SolarWallpaper.app`（`launchctl kickstart -k` 重启看门狗）与 `~/Library/Screen Savers/SolarSaver.saver`，实机切换三款壁纸与时间模式验证。
