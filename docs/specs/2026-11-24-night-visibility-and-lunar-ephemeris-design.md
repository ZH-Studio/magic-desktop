# 夜间视觉增强与跨季节真实月相轨位设计文档

日期：2026-11-24
分支：`dev`
范围：覆盖「金门海岸 (Golden Gate)」与「索诺玛天际 (Sonoma Horizon)」两套写实动态壁纸/屏保；「太阳系 (Solar System)」不受影响

---

## 0. 需求定案

| 决策点 | 结论 |
|---|---|
| 夜间亮度风格 | **月相联动物理梯度**：无月/月在地平线以下时保持通透可见的青蓝星夜（山脊、葡萄藤、海崖礁石与涌浪清晰可辨，银河与星空最璀璨）；月亮升入地平线以上时，随 `moonIllumination` 与月亮仰角平滑提亮夜空与地景月光照明，呈现清冷皎洁的月夜风景 |
| 天球方位标定 | **白昼与天球方位独立解耦**：保持两场景白昼 `sunDir` 与原片定格构图 100% 不变；将天球赤道基向量（星座/银河/M31/M45/`moonDir`/`moonLitSunDir`）全天候独立标定至偏西/西南观星取景方向，使春/夏/秋/冬不同季节与日期的真实 Meeus 月亮轨位在画面左/中/右不同高度自然穿过，地平线以下或视野之外自然不显示 |
| 索诺玛云层与月面尺度 | **夜间层积云大幅疏透 + 写实中长焦月面**：索诺玛白昼保留原样层积云，入夜平滑疏散为半透月光薄云丝缕；两场景统一使用高质量 3D 月面着色（`~0.0175 rad` 角半径，潮汐锁定月海 + Lommel-Seeliger 光照 + 地球反照 + 实体遮星） |
| 天文代码复用 | **方案 1**：在 `WallpaperKit` 中提炼共享 `SkyEphemeris`，供 `GoldenGateCore` 与 `SonomaHorizonCore` 共同依赖，消除重复历算与逻辑分叉 |
| 红线与验证 | ① 白昼、黄金日落/斜阳原片定格 0 回归破坏 ② 双场景 24fps 单帧 GPU 耗时保持原门限（Sonoma `< 9.5ms`）③ 生成春/夏/秋/冬多季节、有月/无月夜间对比图并完成实测验收 |

---

## 1. 架构与模块职责

```
Sources/
├── WallpaperKit/
│   └── SkyEphemeris.swift                  # [新增] 共享天球历算与西南向观星标定（J2000赤道基、太阳地平坐标、Meeus月球轨道、视野辅助判定）
├── GoldenGate/
│   ├── GoldenGateCore/GoldenGateSnapshot.swift
│   │   # 依赖 WallpaperKit，调用 SkyEphemeris；升级夜间月相联动色板与暗适应光影驱动
│   └── GoldenGateRenderer/
│       ├── GoldenGateShaders.metal.swift   # 增强银河/微星/M31/M45/导航星亮度；月面半径调至 0.0175；修复夜间地景与暗适应
│       └── GoldenGateShaders2.metal.swift  # 解除夜间海水过度压暗，恢复夜空反射与月光波光路，后处理夜间暗视觉保护
└── SonomaHorizon/
    ├── SonomaHorizonCore/SonomaSnapshot.swift
    │   # 依赖 WallpaperKit，调用 SkyEphemeris；入夜云量平滑疏透；升级夜间月相联动色板
    ├── SonomaHorizonGeometry/SonomaFogAndActorsBuilder.swift
    │   # 扩充约 70 颗 J2000 导航亮星星座表（含 B-V 色温指数与真实星等），对齐金门标准
    └── SonomaHorizonRenderer/
        ├── SonomaShaders.metal.swift       # 升级银河(双旋臂/尘埃裂隙/微星沙)、M31、新增M45、统一高质量3D月面着色、夜间云层轻盈半透
        └── SonomaShaders2.metal.swift      # 亮星 B-V 色温/艾里斑/月面实体遮星；谷雾夜间月银提亮；后处理夜间暗视觉保护
```

`Package.swift` 中为 `GoldenGateCore` 与 `SonomaHorizonCore` 添加 `"WallpaperKit"` 依赖（与 `GoldenGatePlugin` / `SonomaHorizonPlugin` 既有依赖方向一致，无循环依赖）。

---

## 2. 共享天文历算与夜间天球方位标定 (`SkyEphemeris`)

### 2.1 输入参数 (`SkySiteConfig`)
- `latitudeDeg: Double`（金门 `37.8199`，索诺玛 `38.2919`）
- `solarTimeMeridianOffsetHours: Double`（真太阳时经度修正：金门 `-0.22`，索诺玛 `-0.164`）
- `sceneAzimuthOffsetRad: Double`（地理场景轴线偏角，用于白昼太阳地平坐标投影：金门 `-14°`，索诺玛 `-12°`）
- `celestialAzimuthOffsetRad: Double`（天球观测方位标定角，独立旋转 J2000 星空与月球轨位到偏西/西南观星窗口）

### 2.2 输出状态 (`SkyEphemerisState`)
1. `sunElevationRad: Double` / `sunAzimuthRad: Double`：真实地理太阳仰角与真方位角（北=0 顺时针）。
2. `sceneTrueSunDir: SIMD3<Float>`：在 `sceneAzimuthOffsetRad` 坐标系下的未截断真实太阳三维方向，驱动白昼太阳圆盘与日光方向，保证白昼与原片定格 100% 不变。
3. `eqAxisX: SIMD3<Float>`, `eqAxisY: SIMD3<Float>`, `eqAxisZ: SIMD3<Float>`：在 `celestialAzimuthOffsetRad` 坐标系下构建的严格单位正交 J2000 赤道基向量（春分点、RA=6h、北天极）。
4. `moonDir: SIMD3<Float>` / `moonIllumination: Float` / `moonLitSunDir: SIMD3<Float>`：
   - Meeus 黄道 6+4 主摄动项解算月球真实黄经 `moonLonRad` 与黄纬 `moonLatRad`，再经黄赤交角转换与**同一个** `celestialAzimuthOffsetRad` 基向量矩阵投影为 `moonDir` 与用于计算月球 3D 球面明暗界线的 `moonLitSunDir`。
   - 关键约束：`moonDir`、`moonLitSunDir` 与 `eqAxisX/Y/Z` 始终同处同一正交标架，且**全天 24 小时采用固定 `celestialAzimuthOffsetRad`**（无昼夜切换旋转），从而确保：
     - 任一时刻亮面朝向与天球相对太阳方向 100% 物理吻合（如上弦月西侧朝太阳亮、下弦月东侧朝太阳亮）；
     - 从黄昏到深夜再到黎明，月亮与星座连续运行零跳变。
5. `moonAzimuthDeg: Double` / `moonElevationDeg: Double`：月亮真地平方位与仰角（便于诊断及跨季节单测验证）。

### 2.3 西南观星方位角标定与跨季节入画检验
两场景相机固定朝向场景世界 `+Z`（带有小幅相机 `yaw`），设真北为 `0°` 顺时针：
- 当天球基准偏角设为 `celestialAzimuthOffsetRad` 时，世界坐标方向 `(sin(camYaw), cos(camYaw))` 对应真方位 `celestialAzimuthOffsetDeg + camYawDeg`。
- **金门海岸**：`cameraYaw ≈ -12.0°`，取 `celestialAzimuthOffset = 274°`（对应相机中心眺望真方位 **`262°`（西偏南 8°）**）。16:10 水平 FOV `63.7°` 覆盖真方位 **`230° ~ 294°`**，天空仰角 `+0.5° ~ +21°`。
- **索诺玛天际**：`cameraYaw ≈ +1.6°`，取 `celestialAzimuthOffset = 256°`（对应相机中心眺望真方位 **`257.6°`（西偏南 12.4°）**）。16:10 水平 FOV `45.3°` 覆盖真方位 **`235° ~ 280°`**，纯天区仰角 `+2.2° ~ +10.1°`。

在此西南向观星标定下：
- 北纬 ~38°N 的月球在西落/西南降落段主要分布于 `235° ~ 305°`，不同季节黄白道倾角变化会真实体现为：
  - **春季**：高赤纬蛾眉/上弦/凸月偏右（`275° ~ 294°`）高位挂空；
  - **夏季**：低赤纬满月/盈凸月在偏左南侧（`234° ~ 256°`）低空掠过海面/山脊，与夏季银河银心同框；
  - **秋季**：上弦/残月与 M31 仙女座星系先后穿过画面中左到右上；
  - **冬季**：高悬盈凸月/娥眉月伴随猎户座、天狼星、昴星团落向西天际。
- 当月亮处于东方升起段、正南高空或视野外/地平线以下/新月朔日时，自然不在画面天空中渲染。

---

## 3. 夜间亮度分级、地景照明与暗适应机制

### 3.1 根因分析与设计原则
现有两引擎夜间过黑的原因是：① 地景与森林固有反照率极低（`0.01~0.18`）；② 现行夜晚天光 `ambientSky` 仅 `0.026~0.038`，无月夜 `sunColor` 近乎归零；③ 金门海水附加 `dayLight = 0.08..0.12` 压暗与 `0.86` 预曝光衰减；④ ACES Filmic 曲线对 `< 0.02` 线性值产生约 4 倍脚趾压扁，最终 sRGB 仅 `8~20/255`。

为同时保证**“月相联动物理梯度”**与**“白昼/原片定格 0 回归”**：
1. 夜晚基准色板与光照参数全部按 `nightFactor` 插值生效；`nightFactor == 0`（白昼、日落、黄金斜阳定格）数值严格保持不变。
2. 针对夜间有效月亮光照定义连续物理权重：
   - `moonAboveWeight = smoothstep(-0.015, 0.16, sky.moonDir.y)`
   - `activeMoonLight = moonAboveWeight * pow(sky.moonIllumination, 1.15)`

### 3.2 月相联动双梯度参数设计

#### 金门海岸（`GoldenGateSnapshot` + Shaders）
- **夜间照明主光源**：
  - 月在地平线以上（`moonDir.y > 0.02` 且 `moonIllumination > 0.02`）时，`sunDir` 指向真实 `moonDir`（微抬最小高度 `max(moonDir.y, 0.08)` 保证海洋波光路与礁石斜照稳定）；无月夜采用高空星光漫射方向。
  - 当月亮处于视野前方半天区（`dot(moonDir, cameraForward) > 0`）时，海面波峰自然反射出银白色月光路径；若月亮位于屏幕外上方或右侧偏南未出画面，海面依然受对应方位斜射月光勾勒浪形银边（或根据实际方向减弱海面正面光柱），物理完全自洽。
- **夜色板与月相梯度**：
  - **无月晴夜基准（`night` 基础，相比原版 ~3.2x 天空与环境光抬升）**：
    - `zenithWest/East`: `(0.024, 0.040, 0.092)` / `(0.028, 0.044, 0.100)`
    - `horizonWest/East`: `(0.056, 0.084, 0.148)` / `(0.082, 0.086, 0.138)`
    - `ambientSky`: `(0.092, 0.126, 0.205)`
    - `sunColor`: `(0.095, 0.125, 0.210)`（星光天顶漫射，保证礁石海崖轮廓可辨）
    - `hazeCool/Warm`: `(0.055, 0.078, 0.130)` / `(0.080, 0.090, 0.138)`
  - **有月附加增益（随 `activeMoonLight` 叠加，满月 `activeMoonLight ≈ 1.0` 时清澈明亮）**：
    - `sunColor` 直射月银蓝光混合升至 `~(0.95, 1.12, 1.48) * (0.28 + 0.72 * activeMoonLight)`，突出月夜强侧光；
    - 叠加月光天幕散射 `moonSkyGlow = (0.042, 0.062, 0.108) * activeMoonLight` 到天顶、地平与 `ambientSky`。
- **金门海面与后处理修复 (`GoldenGateShaders2.metal.swift`)**：
  - 海洋 `dayLight` 在夜间底限从 `0.08` 提升至 **`0.34 + 0.28 * activeMoonLight`**（受 `moonLit` 调节），且夜间海面菲涅尔反射不再被 `0.68` 强制砍暗（夜间升至 `~0.92`），让清透海蓝夜空与银河/月影映在涌浪波面；海沫 `skyAmbientFoam` 同步保留夜间青蓝与月白浪冠层次。
  - 后处理 `gg_composite_fragment` 增加以 `u.timeNightGolden.y` 为权重的夜间暗视觉曝光提升（如夜间曝光系数由 `0.86` 平滑过渡到 `1.38`，白昼仍为 `0.86`），并保持桥灯、车流与一等亮星的高光宽容度不死爆。

#### 索诺玛天际（`SonomaSnapshot` + Shaders）
- **夜间云层自动疏透**：
  - 白昼与定格保持 `cloudDeckCoverage ≈ 0.58..0.70`。
  - 入夜后 `cloudDeckCoverage = mix(dayCoverage, 0.19, smoothstep(0.15, 0.85, nightFactor))`，仅保留疏朗丝缕云带；
  - `sh_sky_fragment` 中云层透明度在夜间乘以 `mix(0.92, 0.38, night)`，令银河、星座与月亮穿过薄云清晰闪耀，薄云暗腹与迎月银边保持冷蓝透光质感。
- **夜色板与月相梯度**：
  - **无月晴夜基准**：
    - `nightZen`: `(0.022, 0.036, 0.086)`
    - `nightHorW/E`: `(0.052, 0.078, 0.140)` / `(0.046, 0.070, 0.128)`
    - `nightHazeW/C`: `(0.058, 0.082, 0.142)` / `(0.048, 0.072, 0.126)`
    - `nightAmb`: `(0.088, 0.122, 0.195)`（相比原 `0.026` 抬升 ~3.2x，让葡萄藤行、红杉剪影、远山层次分明可见）
    - `nightSun`（无月时星夜漫射）: `(0.085, 0.115, 0.195)`
  - **有月附加增益（随 `activeMoonLight` 平滑叠加）**：
    - 月升起后，`sunColor` 混合至清冷银辉 `(0.90, 1.06, 1.38) * (0.25 + 0.75 * activeMoonLight)`，`ambientSky` 与天空色板叠加 `moonSkyGlow = (0.044, 0.064, 0.112) * activeMoonLight`；
    - 地面云隙 `sh_cloudGobo` 在夜间（`nightFactor > 0.5`）降低遮暗深度（`minTrans = 0.82`），避免薄云影把夜坡黑成一块；
    - 山谷流雾 `sh_fog_fragment` 在无月夜呈清透夜青蓝，在有月夜呈现被月光染亮的半透明银蓝谷雾；
    - 后处理 `sh_composite_fragment` 传入帧参数（或沿用统一 `SHUniforms` 在 composite pass 绑定 buffer(0)），按 `u.timeAndFactors.z` 在夜间平滑提升曝光 `1.14 -> 1.62` 并在极端低亮度区施加温和柔化抬升，而白天/定格维持 `1.14` 完全不变。

---

## 4. 星空、银河与统一 3D 月球渲染规格

### 4.1 星空与银河强化（双场景对齐）
1. **银河清晰度**：
   - `nightSkyClarity` 范围调整为 **`1.0 - 0.36 * activeMoonLight`**（最亮满月下仍有 `0.64` 清晰度，避免满月夜银河完全消失；无月夜 `1.0` 全亮）。
   - **金门海岸**：银河增益系数由 `1.08` 提升至 `~2.35`，星沙粒子权重提升 `1.7x`，大裂隙暗尘埃保留鲜明对比；Cube-Sphere 背景星点亮度提升 `~1.75x` 并适当放宽阈值展示更丰富星野；M31/M45 亮度提升 `~1.65x`。
   - **索诺玛天际**：重写银河采样分支，引入银心人马座暖金核球、天鹅/仙后双旋臂蓝星云、银河大裂隙与高频微星沙颗粒，补全 M45 昴星团蓝色反射星云，加入与金门同源的 Cube-Sphere 自转微星场。
2. **J2000 导航亮星表对齐**：
   - 将索诺玛 `SonomaFogAndActorsBuilder.buildStarFieldMesh()` 的名星数量从 15 颗扩展为完整的 **~70 颗** 北半球与黄道主要星座亮星（共享或对齐金门 `buildCelestialStars` 星表，含准确 `RA/Dec/Vmag/B-V`），并在 `sh_star_vertex`/`sh_star_fragment` 复现金门同级普格森光度、B-V 黑体色温、一等亮星纤细十字星芒以及**被月球实体遮挡剔除**逻辑。

### 4.2 统一高质量 3D 月球着色（两场景一致）
两场景均采用一致的球面月球渲染标准：
- **角半径**：`moonRadius = 0.0175 rad`（~1.0° 视觉角半径，兼顾长焦清晰月海轮廓与宽阔星野构图）。
- **几何朝向与明暗界线**：使用统一标架的 `moonLitSunDir`（`trueSunAndClarity.xyz`）与球面外法线 `normalize(-moonDir * mz + mRight * mx + mUp * my)` 计算 `dot(moonN, moonLitSunDir)`；明暗界线叠加环形山微起伏扰动；Lommel-Seeliger 风化层散射避免边缘发平。
- **潮汐锁定月海**：精确绘制风暴洋、雨海、澄海、静海、危海五处暗月海与高地微陨石坑，确保两场景月球外观品质完全一致。
- **地球反照 & 大气月晕**：蛾眉/残月暗面显示柔和蓝灰地球反照（`earthshine`），低空近地平线呈现温暖琥珀大气消光、高空转为清澈银白；外围叠加细腻月晕与大气华光。
- **白昼与黄昏可见度**：高照度盈凸月/满月在黄昏暮色中自然微现，深夜完整皎洁。

---

## 5. 测试与多季节夜间对比图验收方案

### 5.1 单元测试（`TOOLCHAINS=swift swift test`）
1. **`Tests/WallpaperKitTests/SkyEphemerisTests.swift`（新增）**：
   - 验证已知历史朔/望/弦月日期的 `moonIllumination` 误差（满月 `> 0.96`、新月 `< 0.04`、弦月 `0.45..0.55`）；
   - 验证 `eqAxisX/Y/Z` 全时段单位正交；
   - 验证春/夏/秋/冬跨季节同钟点下，月亮方位与仰角随黄白道真实迁移，且 24 小时呈现东升西落周期。
2. **`Tests/GoldenGateTests/GoldenGateRenderTests.swift`（扩展）**：
   - 保留原有全部黄金日落、潮汐、白昼全周期及性能测试 100% 通过；
   - 新增夜间月相梯度与跨季节入画渲染验证：对比「无月/月在地平线下晴夜」vs「满月高悬夜」vs「不同季节弯月/凸月夜」，校验无月夜地景与海洋脱离死黑、满月夜地景显著更亮、银河区亮度高于周边暗天区、月亮在视野外时不误画假月盘。
3. **`Tests/SonomaHorizonTests/SonomaHorizonTests.swift`（扩展）**：
   - 保留原有 `canonicalHorizonDate`、晨昏谷雾、单帧 GPU `< 9.5ms` 与 24fps 时域零闪烁验证 100% 通过；
   - 新增夜间疏云系数、70+ 星座亮星与跨季节有月/无月夜间亮度对比验证。

### 5.2 多季节夜间对比图实测交付
通过测试或离屏渲染器为金门海岸与索诺玛天际生成以下真实时间戳对比拼图（压缩轻量 JPEG 供目视/像素巡检，不将调试临时图或调试宏留在提交代码）：
- **场景 A（无月晴夜 / 月在视野外）**：校验暗部地景清晰度、银河旋臂/银心/M31、稀疏夜晚薄云；
- **场景 B（春季高赤纬弦月/凸月夜）**：月亮偏右高位入画；
- **场景 C（夏季低空满月 + 银河银心夜）**：月亮偏左低空升/落伴随明亮海面月影与山谷月晖；
- **场景 D（冬季峨眉弯月 + 猎户/天狼星野夜）**：校验地球反照弯月切角与冬季星座。

验收通过后清理临时产物，重新编译安装 Release 版 `dist/SolarWallpaper.app` 与 `~/Library/Screen Savers/SolarSaver.saver`，重启看门狗托管的桌面壁纸供真机实测。
