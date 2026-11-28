# 索诺玛草地牧群生态（牛与羊）设计文档

日期：2026-11-27
分支：`dev`
范围：「索诺玛天际 (Sonoma Horizon)」动态壁纸与屏保；不影响「太阳系」与「金门海岸」

---

## 0. 需求定案

| 决策点 | 结论 |
|---|---|
| 牧群物种与规模 | **牛群 + 羊群混合，自然小群落（共 34 只）**：右下牧场草坡 **9 头牛 + 14 只绵羊**（分成 4 个松散小群），远中景第 3 叠绿草甸 **11 头牛** |
| 真实物理比例 | 严格对齐场景 1.1m 木栅栏、1.2m 葡萄藤与 16m 老谷橡树：**牛**体长 ~2.30m / 肩高 ~1.42m / 体宽 ~0.85m；**绵羊**体长 ~1.20m / 高 ~0.82m / 体宽 ~0.62m |
| 昼夜与倍速生态 | **全天 24 小时持续放牧**（含深夜月光下吃草漫步）；动画由平滑防鬼畜积分时间 `windTime` 驱动，在 `1x` / `10分钟` / `1小时` / `1天` 各倍速下均自然缓步无瞬移 |
| 实现方案 | **确定性无状态状态机漫步轨迹 + 实时地形贴地采样 + GPU 硬件实例化绘制**（单批次实例化 + 投射 2048² 太阳阴影贴图） |

---

## 1. 架构与模块划分

现有模块依赖中 `SonomaHorizonGeometry` 独立承载地形与全部 3D 几何构建器（`SonomaTerrainBuilder`、`SonomaVineyardBuilder`、`SonomaForestBuilder`、`SonomaFogAndActorsBuilder`），`SonomaHorizonRenderer` 依赖 `SonomaHorizonCore` 与 `SonomaHorizonGeometry`。为保持 `SonomaHorizonCore` 轻量化且不新增跨模块依赖，牧群几何原型与确定性贴地漫步模拟器均放在 `SonomaHorizonGeometry` 中：

```
Sources/SonomaHorizon/
├── SonomaHorizonGeometry/
│   ├── SonomaVertex.swift               # [修改] 新增 SonomaLivestockVertex (48B) 与 SonomaLivestockInstance (48B)
│   ├── SonomaLivestockBuilder.swift     # [新增] 构建分体关节 3D 牛/羊原型网格（躯干、颈头、对角四肢、尾）
│   └── SonomaLivestockSimulator.swift   # [新增] 34 只动物牧区安全围栏校验、漫步状态机与前后蹄贴地姿态计算
└── SonomaHorizonRenderer/
    ├── SonomaMetalRenderer.swift        # [修改] 初始化牛/羊原型与动态实例缓冲，在 Pass 0（阴影）与 Pass 1（4x MSAA）绘制
    └── SonomaShaders2.metal.swift       # [修改] 新增 sh_shadow_livestock_vertex、sh_livestock_vertex 与 sh_livestock_fragment
```

---

## 2. 三维模型原型与物理比例（`SonomaLivestockBuilder`）

### 2.1 局部坐标系与部位编码
- 原型局部坐标系：`+Z` 为前方（行进方向）、`+Y` 为上方、`+X` 为右侧；**四蹄底面精确位于 `y = 0.0`**。
- 顶点布局 `SonomaLivestockVertex`（48 字节，16 字节对齐）：
  - `position: SIMD3<Float>`（16B，局部米制坐标）
  - `normal: SIMD3<Float>`（16B，平滑表面法线）
  - `uvAndPart: SIMD4<Float>`（16B）：
    - `xy`：体表花斑连续坐标（供黑白花奶牛程序化斑纹使用）；
    - `z`：关节/部位编码（`0.0` 静态躯干、`1.0` 左前+右后对角腿、`2.0` 右前+左后对角腿、`3.0` 颈头耳角、`4.0` 尾巴）；
    - `w`：毛色分区码（`0.0` 牛主毛色、`0.15` 牛白斑/白腹面、`0.30` 牛角/蹄/深鼻、`0.50` 羊绒体、`0.75` 羊深炭灰头耳蹄）。

### 2.2 写实低面数几何规格
- **牛（CattlePrototype）**：
  - 总长 ~2.30m（鼻尖至尾根）、肩高 ~1.42m、腹宽 ~0.85m（以圆角八面/六面棱柱体与锥台拼接出肩峰、厚实胸腹、略窄腰臀、修长颈头、双耳短角、四条带蹄细腿及下垂尾巴，单原型约 220–280 顶点）；
  - 对应 `SonomaLivestockInstance` 个体缩放 `0.92 .. 1.12`（小牛至壮硕成年牛自然体型差）。
- **绵羊（SheepPrototype）**：
  - 总长 ~1.20m、背高 ~0.82m、体宽 ~0.62m（圆润蓬松多环羊绒躯干、前倾小巧头颈与垂耳、四条细短羊腿与小短尾，单原型约 180–240 顶点）；
  - 对应 `SonomaLivestockInstance` 个体缩放 `0.88 .. 1.10`。

### 2.3 205m 无人机俯瞰屏幕视觉检验
在 205m 高空视角（`camStart = (-28, 205, -475)`, `FOV_Y = 39°`）：
- 右下牧场距离相机 `310–460m`，牛在 2560×1600 屏上占约 `~12–16 × 7–10 px`，绵羊占约 `~6–9 × 4–6 px`；
- 远中景第 3 叠绿草甸距离 `980–1120m`，牛占约 `~5 × 3 px`；
- 在大小上与 `1.1m` 木栅栏（~6 px 高）、`16m` 老谷橡树（~90 px 高）保持严格 1:1 真实物理比例，杜绝过巨玩具感。

---

## 3. 安全牧区、确定性漫步状态机与贴地算法（`SonomaLivestockSimulator`）

### 3.1 牧群分配与安全草地边界
共 34 只动物，全部归属 5 个自然小群中心（由唯一确定性种子分布）：
1. **右下牧场近前羊群（7 只羊）**：围绕 `(68, -125)`（`z ∈ [-152, -100]`），远离葡萄园栅栏与红杉边缘；
2. **右下牧场中坡羊群（7 只羊）**：围绕 `(98, -42)`（`z ∈ [-72, -12]`）；
3. **右下牧场西翼牛群（5 头牛）**：围绕 `(72, -88)`（`z ∈ [-118, -58]`，靠近老橡树东南侧开阔草坡）；
4. **右下牧场东翼牛群（4 头牛）**：围绕 `(124, -22)`（`z ∈ [-54, +14]`，上坡开阔草甸）；
5. **远中景第 3 叠绿草甸牛群（11 头牛）**：分布在 `z ∈ [538, 645], x ∈ [-62, +52]`（纯绿草坡山腰，避让周围红杉边界）。

每个候选航点必须同时满足安全围栏校验 `isValidPasturePoint(x, z, species, zone)`：
- **右下牧场**：严格位于栅栏东侧外（`x > SonomaTerrainBuilder.fencePathX(z) + 5.5`）、远离主葡萄园（`mainVineyardMask < 0.02`）、远离 5 棵老橡树中心（距树干 `> 5.5m`）及灌丛聚落核心（距 `groveCenters` 核心避让半径安全）且地形坡度平滑（`terrainNormal.y > 0.72`）。
- **远中景草甸**：处于 `meadowMask > 0.45` 且远离边缘红杉林。

### 3.2 无状态 C¹ 连续吃草与漫步状态机
对任意连续时间 `t = snapshot.windTime`（由 `SonomaHorizonPlugin` 保证全倍速 `1.0x .. 1.35x` 平滑连续递增）：
- 每只动物拥有独立循环时长 `cycleDur ∈ [26.0, 44.0]` 秒与初始相位 `phaseOffset`；
- 计算当前周期 `cycleIdx = floor((t + phaseOffset) / cycleDur)` 与归一化进度 `u ∈ [0, 1)`：
  - **航点链**：由确定性哈希生成的安全航点 `P0 = waypoint(id, cycleIdx)`、`P1 = waypoint(id, cycleIdx + 1)`、`P2 = waypoint(id, cycleIdx + 2)`（相邻航点步距 `2.8 .. 6.8m`）；
  - **`u ∈ [0.00, 0.36]`（缓步走动）**：使用五次平滑插值 `smootherstep(0, 0.36, u)` 从 `P0` 走向 `P1`（折算真实速度 ~0.35–0.55 m/s），行走权重 `moveSpeedNorm` 从 0 平滑升至 1 再归 0，迈腿相位 `gaitPhase` 连续积分，`grazeAmount = 0.0`（抬头行进）；
  - **`u ∈ [0.36, 0.43]`（停步低头）**：原地停稳，`grazeAmount` 平滑从 `0.0 -> 1.0`；
  - **`u ∈ [0.43, 0.90]`（专注吃草）**：保持 `grazeAmount ≈ 0.85..1.0` 附带柔和低频低头啃草起伏与摆尾；
  - **`u ∈ [0.90, 1.00]`（抬头张望与原地转向）**：`grazeAmount` 平滑回到 `0.0`，同时体朝向 `yaw` 从 `angle(P1 - P0)` 按最短角差平滑插值转向 `angle(P2 - P1)`，保证迈步前朝向已就绪，全程无横移与突然回头。

### 3.3 四蹄贴地与坡度倾角
在实时坐标 `(x, z)` 沿朝向 `fwdXZ = (sin(yaw), cos(yaw))` 前后各取 `±0.6m` 采样 `SonomaTerrainBuilder.terrainHeight`：
- 中心接地高程 `y = 0.5 * (hFront + hBack)`（微沉 `0.02m` 消除凹凸地面极细微缝隙）；
- 纵轴俯仰倾角 `slopePitch = atan2(hFront - hBack, 1.2)`（限幅至 `±0.48 rad`）。

---

## 4. 着色器与渲染管线设计（`SonomaMetalRenderer` + `SonomaShaders2.metal.swift`）

1. **硬件实例化管线**：
   - `SonomaMetalRenderer` 启动时上传静态 `cattleVB/IB`、`sheepVB/IB`（均用 `SonomaLivestockVertex` 48B 属性布局）与动态缓冲 `cattleInstanceBuf`（20 实例）、`sheepInstanceBuf`（14 实例）（`.storageModeShared` 极小每帧更新 ~1.6 KB）。
   - **Pass 0（2048² 太阳阴影贴图）**：在原有 `cachedShadowSunDir` 脏判断基础上增加 `abs(snapshot.windTime - cachedShadowWindTime) >= 0.20` 条件（约每 0.2s 随牧群漫步微移刷新一次阴影贴图），既让移动中的牛羊始终在草坡投射贴地短影，又保留绝大部分帧的阴影缓存收益，确保稳态单帧 GPU 耗时保持 `< 6ms`。
   - **Pass 1（4x MSAA 不透明通道）**：在森林之后绘制牛群与羊群（`alphaToCoverage: false`，走全速 Early-Z HSR）。
2. **顶点关节变形（`sh_livestock_vertex` & `sh_shadow_livestock_vertex`）**：
   - 阴影与主通道共享完全一致的顶点关节函数 `sh_deformLivestock`（保证阴影轮廓与实体低头吃草、迈腿动作 100% 同步）：
     - 腿部 (`part == 1, 2`)：绕肩胯枢轴高度（牛 `0.78m` / 羊 `0.44m`）按 `±sin(gaitPhase)` 前后摆动 `moveSpeedNorm * 0.28 rad`；
     - 颈头 (`part == 3`)：绕肩颈根枢轴（牛 `(0, 1.02, 0.72)` / 羊 `(0, 0.58, 0.36)`）按 `grazeAmount * 0.75 rad` 向下俯仰低头，吃草时叠加微弱正弦啃草点头；
     - 尾巴 (`part == 4`)：围绕尾根轻摆。
   - 再依次施加纵轴坡度俯仰 `slopePitch`、偏航角 `yaw` 并平移至 `posAndScale.xyz`。
3. **片元写实毛色与环境融合（`sh_livestock_fragment`）**：
   - **牛毛色（`coatVariant` 三系）**：
     - `< 0.38`：荷斯坦黑白花奶牛（以局部 `uv` 采样连续 3D 噪声 `sh_fbm3` 生成自然非对称黑白斑块 + 白色腹/蹄）；
     - `0.38 .. 0.72`：海福特棕红白脸牛（温暖深栗棕背配乳白面部/胸腹/四蹄）；
     - `> 0.72`：安格斯深褐黑牛（深炭褐暗光泽短毛）。
   - **绵羊毛色**：温润奶白/浅米灰羊绒毛配深炭灰脸耳与四蹄，略带轻微绒毛次表面柔光。
   - **全天候光影集成**：使用场景统一 `sh_sampleShadow`、`sh_cloudGobo`、`sh_applyAerialPerspective`、以及夜间月光与暗部天光，白昼、日出、黄金斜阳与月夜均自然融于草坡之中。

---

## 5. 测试与验收计划

1. **几何与比例测试（`SonomaHorizonTests.swift`）**：
   - 验证 `SonomaLivestockBuilder` 牛/羊网格非空、顶点有限、四蹄最底端对齐 `y = 0`、体长与肩高严格符合真实米制尺度（牛 `length ∈ [2.0, 2.6]`、`height ∈ [1.25, 1.60]`；羊 `length ∈ [1.0, 1.4]`、`height ∈ [0.68, 0.95]`）。
2. **漫步、吃草与贴地测试（`SonomaHorizonTests.swift`）**：
   - 验证 `SonomaLivestockSimulator.simulate(windTime:)` 返回 20 头牛 + 14 只羊；
   - 采样多个时刻（`t = 0, 10, 25, 60, 120`）验证至少有动物发生真实位移（`distance > 1.5m`）和吃草姿态切换（`grazeAmount` 跨 `0..1` 区间变化），同时所有动物始终落在安全草地边界（未穿入葡萄园与木栅栏）且中心高度紧贴 `terrainHeight`（误差 `< 0.15m`）。
3. **GPU 渲染、性能与 24fps 稳定性验收**：
   - 确认 `TOOLCHAINS=swift swift test` 全量通过；24fps 昼夜亮度差、稳态单帧 GPU 耗时（`< 9.5ms` 门限、目标 `< 6ms`）保持达标；
   - 导出 205m 无人机视角右下牧场特写与全景图（`/tmp/` 巡检），确认牛羊大小自然协调、贴地无悬空且夜晚月光下柔和可见，最后再重新编译部署 Release App & Saver。
