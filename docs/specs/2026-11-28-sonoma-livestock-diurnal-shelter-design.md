# 索诺玛草地牧群昼夜归牧与延时分级可见度设计文档

日期：2026-11-28
分支：`dev`
范围：「索诺玛天际 (Sonoma Horizon)」动态壁纸与屏保；在 `2026-11-27-sonoma-pasture-livestock-design.md` 基础上升级牧群昼夜生物钟与多倍率可见度契约

---

## 0. 背景与需求定案

在 205m 无人机俯瞰实测中，夜间山谷进入深邃月色后，暴露在空旷草坡与远中景第 3 叠绿草甸上的牛羊违背真实牧场作息（现实中傍晚牛羊会归圈回棚以避开夜间低温与郊狼/美洲狮活动），且远景暗色牛点易与夜色噪点混淆。同时，远草甸上的 3 处农舍暖窗（`.homesteadWindow`）属于合理的远谷农庄夜灯，予以原样保留。

| 决策点 | 结论 |
|---|---|
| 昼夜作息生物钟 | **日出而牧、日落归圈**：白昼（`sunElevationDeg >= +4.5°`）34 只牛羊全员在场漫步吃草；入夜（`sunElevationDeg <= -2.0°`）全员归隐停绘（实例数清零、GPU 零开销） |
| `1x` 真实时间过渡方式 | **分批错峰步行走出视野 / 归入密林**：在晨昏太阳仰角窗口 `[-2.0°, +4.5°]`（真实时长约 35 分钟）内，每只牛羊分配约 `1.15°`（约 6 分钟）的独立错峰窗口，以正常 `~0.35–0.55 m/s` 步速走向就近林缘或右下画框外归牧点，在抵达林荫边缘末段柔和隐入树影后停绘；清晨破晓沿反方向漫步回场 |
| 快进延时档表现（方案 A） | **`1秒=10分钟`（600x）**：白天正常吃草漫步，关闭步行归圈长位移以防快进飞奔，在 `sunElevationDeg ∈ [-2.0°, +3.5°]` 随暮色通过 4x MSAA `alphaToCoverage` 柔和淡出/淡入；**`1秒=1小时`（3600x）与 `1秒=1天`（86400x）**：与红尾鵟一致，目标可见度为 `0.0`，切换时指数平滑收起牧群 |
| 黄金斜阳定格模式 | `canonicalHorizonDate` 太阳仰角恒为 `+11.5°`，34 只牛羊全员正常在草场漫步吃草 |
| 远谷农舍灯光 | 保留 `SonomaVineyardBuilder` 现有 `.homesteadWindow` 远谷农舍暖窗点位不变 |

---

## 1. 架构与模块变动

保持现有模块边界不变，仅在 `SonomaHorizonCore`、`SonomaHorizonPlugin`、`SonomaHorizonGeometry` 与 `SonomaHorizonRenderer` 内做增量演进：

```
Sources/SonomaHorizon/
├── SonomaHorizonCore/
│   └── SonomaSnapshot.swift             # [修改] 新增 livestockVisibility (0..1) 与 livestockWalkCommute (Bool) 及晨昏朝向判定
├── SonomaHorizonPlugin/
│   └── SonomaHorizonPlugin.swift        # [修改] motionTargets 新增 livestockVisibility + walkCommute 契约，状态机新增 smoothedLivestockVis
├── SonomaHorizonGeometry/
│   ├── SonomaVertex.swift               # [修改] SonomaLivestockInstance 兼容打包单实例透明度权重 opacity (保持 48B 布局不变)
│   └── SonomaLivestockSimulator.swift   # [修改] 新增个体归牧终点、贝塞尔避障归牧走廊、晨昏错峰进度计算与夜间空列表短路
└── SonomaHorizonRenderer/
    ├── SonomaMetalRenderer.swift        # [修改] livestockPipeline 开启 alphaToCoverage，Uniforms 传递全局可见度，夜间 0 实例短路
    └── SonomaShaders2.metal.swift       # [修改] sh_livestock_vertex / fragment 解包单实例与全局可见度输出 alpha
```

---

## 2. 晨昏错峰归圈路线与运动学设计（`SonomaLivestockSimulator`）

### 2.1 分群就近归牧终点与安全走廊
每只动物 `spec` 在初始化时绑定确定性的归牧终点 `shelterPos` 与中继控制点 `corridorMid`（构成二次贝塞尔平滑曲线 $B(t) = (1-t)^2 P_{\text{grazing}} + 2(1-t)t P_{\text{mid}} + t^2 P_{\text{shelter}}$，确保全段避开右下牧场全部 27 处橡树、裸岩堆、倒伏枯木、高灌丛及木栅栏）：

1. **右下牧场近前羊群（7 只，中心 `(68, -134)`）**：
   - 向右下坡底林缘与画框外归牧点 `(186..198, -156..-138)` 缓步离场（途经开阔南坡走廊，绕开 `(98, -152)` 与 `(145, -134)` 裸岩群）；
2. **右下牧场中坡羊群（7 只，中心 `(98, -42)`）与两群牛（9 头，中心 `(74, -88)` / `(124, -28)`）**：
   - 向东侧红杉/阔叶混交密林深处 `(172..188, -82..-18)` 缓步归隐（穿行于裸岩群间隙的开阔草坡走廊）；
3. **远中景第 3 叠绿草甸牛群（11 头，中心 `(-8, 592)`）**：
   - 按个体锚点 `homeCenter.x` 左右就近分流：`x < 0` 走向草甸西侧红杉密林深处 `(-128..-118, 566..618)`，`x >= 0` 走向草甸东侧红杉密林深处 `(114..126, 562..614)`。

### 2.2 个体错峰仰角窗口与步速匹配
- 设全局晨昏归牧太阳仰角总区间为 `[-2.0°, +4.5°]`（跨度 `6.5°`，在索诺玛 `38.3°N` 对应 `1x` 真实时长约 `34` 分钟）。
- 每只动物拥有确定性错峰窗口 `[elLow, elHigh]`：
  - 窗口宽度固定 `Δel = 1.15°`（对应 `1x` 真实时长约 `360s`）；
  - 下界 `elLow` 由哈希均匀分布在 `[-2.0°, +3.35°]`，因此 `elHigh = elLow + 1.15°` 分布在 `[-0.85°, +4.50°]`。
- 当 `walkCommute == true` 时：
  - **`sunElevationDeg >= elHigh`**：动物处于正常白昼放牧态（执行原有的周期漫步与低头吃草状态机）；
  - **`sunElevationDeg <= elLow`**：动物已完全归圈或尚未出栏，**直接跳过该实例生成**（当 `sunElevationDeg <= -2.0°` 时，模拟器 O(1) 直接返回空 `HerdSnapshot(cattle: [], sheep: [])`）；
  - **`elLow < sunElevationDeg < elHigh`**：
    - 归一化归圈进度 $w = \text{clamp}\!\left(\frac{\text{elHigh} - \text{sunElevationDeg}}{\Delta\text{el}}, 0, 1\right)$，平滑插值参数 $s = \text{smootherstep}(0, 1, w)$；
    - 位置沿二次贝塞尔曲线 $B(s)$ 从当前白昼航点平滑移向 `shelterPos`（路程 `~75–115m`，历时 `~360s`，平均移速 `~0.25 m/s`、峰值 `~0.48 m/s`，与白昼漫步速度严格一致）；
    - **朝向判定（区分黄昏归圈与清晨出栏）**：传入 `isMorning: Bool`（由真太阳位于东方天区 `sceneTrueSunDir.x > 0` 判定）。黄昏归圈（`!isMorning`）时车头朝向曲线切线 $+B'(s)$（面向密林/画外）；清晨出栏（`isMorning`）时车头朝向 $-B'(s)$（面向草场），杜绝清晨倒退走路；
    - **姿态与林缘隐入**：归圈/出栏途中抬头行进（`grazeAmount = 0`），迈步幅度 `moveSpeedNorm = sin(w * .pi)`，步态相位 `gaitPhase` 按累计弧长连续驱动；在靠近密林/画框外的末段 $w \in [0.82, 1.0]$，单实例不透明度 `opacity = 1.0 - smoothstep(0.82, 1.0, w)` 平滑过渡至 `0`，消除进出树林瞬间的像素硬跳变。

---

## 3. 时间倍率分级契约与 GPU 渲染联动

### 3.1 各时间模式下的牧群参数表

| 时间模式 | `rate` | `walkCommute` | 模式目标可见度 | 晨昏可见度曲线 | 实际视觉效果 |
|---|---|---|---|---|---|
| 真实时间 (`real`) | `1x` | `true` | `1.0` | `1.0`（由个体抵达归牧点自然消隐） | 白昼吃草，黄昏分批缓步走入密林/走出右下视野，入夜全空，破晓分批漫步回场 |
| 黄金斜阳 (`horizon`) | 定格 `1x` | `false` | `1.0` | `1.0`（定格仰角 `+11.5°`） | 全员在阳光草坡悠闲吃草漫步 |
| `1秒 = 10分钟` (`tenMin`) | `600x` | `false` | `1.0` | `smoothstep(-2.0°, +3.5°, sunElDeg)` | 白天正常漫步吃草，日落约 3 秒内随暮色柔和隐去，入夜全空，日出柔和浮现，无快进飞奔 |
| `1秒 = 1小时` (`hour`) | `3600x` | `false` | `0.0` | `0.0` | 切入该档位 ~0.8s 内平滑淡出收起，全程 0 GPU 牧群开销 |
| `1秒 = 1天` (`day`) | `86400x` | `false` | `0.0` | `0.0` | 同上，全程收起防闪烁 |

### 3.2 零扩容数据传递与 MSAA 覆盖率淡隐
1. **单实例透明度编码（保持 48B 结构体与默认 `0.0 / 1.0` 语义完全兼容）**：
   - `SonomaLivestockInstance.animAndCoat.w` 编码为 `(speciesFlag >= 0.5 ? 1.0 : 0.0) + (1.0 - clamp(opacity, 0.0, 1.0)) * 0.90`（当默认 `opacity = 1.0` 时牛仍为 `0.0`、羊仍为 `1.0`）；
   - MSL 中解码：`species = (w >= 0.95) ? 1.0 : 0.0`，`instOpacity = clamp(1.0 - (w - species) / 0.90, 0.0, 1.0)`。
2. **全局可见度 Uniform 传递**：
   - 复用 `SHUniforms.starMotion.w`（原预留 `0` 槽位）传入 `snapshot.livestockVisibility`。
3. **MSAA Alpha-to-Coverage 与阴影联动**：
   - `livestockPipeline` 开启 `isAlphaToCoverageEnabled = true`（与 `vinePipeline` / `treePipeline` 一致，复用主 Pass 4x MSAA 无额外带宽开销），`sh_livestock_fragment` 输出最终 `alpha = instOpacity * u.starMotion.w`；
   - 当 `snapshot.livestockVisibility <= 0.005` 或模拟结果为空（如深夜）时，`SonomaMetalRenderer` 直接跳过牛羊实例拷贝、Pass 1F 绘制及 Pass 0 牛羊阴影绘制；当 `livestockVisibility < 0.25`（快进淡出尾声）时亦提前停绘牛羊投射阴影，避免地面残留孤立暗影。

---

## 4. 测试与验收标准

1. **昼夜归牧模拟器单测**：
   - 正午/白昼（`sunElevationDeg = +25°`）返回完整 20 牛 + 14 羊，`opacity == 1.0`；
   - 深夜（`sunElevationDeg = -12°`）返回 0 牛 + 0 羊；
   - 黄昏过渡段（如 `sunElevationDeg = +1.0°`，`walkCommute = true`）部分早归个体已退场、在途个体朝向林缘/画外（黄昏与清晨朝向相反），且在 `[-2.0°, +4.5°]` 细粒度扫描下全部在途个体均不穿入右下牧场 27 处障碍物或跨越木栅栏。
2. **插件倍率契约单测**：
   - 校验 `SonomaHorizonPlugin.motionTargets(forRate:)` 在 `1x`、`600x`、`3600x`、`86400x` 下的 `livestockVisibility` 与 `livestockWalkCommute` 返回值正确。
3. **离屏渲染与真机验收**：
   - 白昼与黄昏归牧帧渲染正常、深夜渲染远草甸与右下草坡无残留动物噪点（3 处远谷农舍暖窗正常亮起）、GPU 单帧耗时保持 `< 5.5ms`、24fps 昼夜无闪烁，重新打包部署 Release 版 `SolarWallpaper.app` 与 `SolarSaver.saver`。
