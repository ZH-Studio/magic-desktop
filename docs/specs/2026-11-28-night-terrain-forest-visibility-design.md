# 无月深夜草地、森林与海岸山体暗视觉清晰度优化设计文档

日期：2026-11-28
分支：`dev`
范围：「索诺玛天际 (Sonoma Horizon)」与「金门海岸 (Golden Gate)」两套 3D 动态壁纸/屏保；「太阳系」不变

---

## 0. 问题背景与设计目标

在此前恢复夜空天顶深邃反差（`734c8f7`）后，夜幕与银河的明暗对比达到理想状态；但在**无月深夜**（新月或月亮尚未升起时段），地表与植被存在两处叠加强衰减：
1. 无月基准环境光 `nightAmb`（`~0.05`）与高空星光方向光 `nightSun * 0.85`（`~0.044`）偏低；
2. 红杉针叶（`albedo.b ≈ 0.008`）、草坡/葡萄藤（`albedo.b ≈ 0.014`）及马林岬角灌丛（`albedo.b ≈ 0.038`）采用纯白昼明视觉反照率，蓝色通道极低，与偏蓝的夜间星光相乘时损失了约 80%–85% 光能，导致草地、葡萄园与森林在日常屏幕环境光下塌陷为 `~15/255` 的死黑剪影。

| 维度 | 设计定案（方案 A + Purkinje 暗视觉光谱迁移） |
|---|---|
| 覆盖范围 | **索诺玛天际**（五重山坡草地、葡萄藤垄、远近红杉/谷橡树林）+ **金门海岸**（马林岬角山体、近景海蚀礁石与沙滩）同步优化 |
| 夜空与银河保护 | **夜空天幕与后处理曝光保持 0 改动**（`nightZen` / `nightHor` 不变，`mlSky` 保持在 `0.07 .. 0.22` 深邃区间） |
| 白昼与定格原片保护 | 所有暗视觉反照率迁移与星光补光严格受 `nightFactor` 门控（`nightFactor == 0` 时数学恒等为 0 增量），白昼、晨昏与经典原片定格 **0 回归** |
| 月相亮度梯度保持 | 在提亮无月星光基准的同时，同步匹配上调真月亮升起时的 `moonSunBoost` 与 `moonSkyGlow` 环境光权重，确保满月/凸月夜地表均值仍比无月晴夜高出 **`>= 25%`** |

---

## 1. 光学与着色器设计

### 1.1 人眼视杆暗视觉光谱响应（Purkinje Shift）
真实人眼在暗光环境下由视锥细胞切换至峰值敏感度位于 `507nm`（青绿波段）的视杆细胞，深绿针叶与暖褐草坡不再吞没蓝青色星光，而是呈现清冷的银青灰绿层次。

在着色器中定义统一的暗视觉反照率自适应函数（仅随 `night = u.timeAndFactors.z` 或 `u.timeNightGolden.y` 生效）：
$$\text{lum} = \text{dot}(\text{albedo}, (0.24, 0.64, 0.12)), \quad \text{scotopic} = (0.70, 0.88, 1.14) \cdot \max(\text{lum}, \text{floorLum})$$
$$\text{albedo}_{\text{eff}} = \text{mix}(\text{albedo}, \text{scotopic}, \text{night} \cdot k_{\text{shift}})$$

- **索诺玛（`SonomaShaders.metal.swift` & `SonomaShaders2.metal.swift`）**：
  - 地形与草坡（`sh_opaque_fragment`，排除自发光窗户 `mat == 9`）：`floorLum = 0.036, k_shift = 0.48`，并保留微弱夜间天际漫射半球补光以拉开山脊迎天面与冲沟背阴面层次；
  - 架空葡萄藤叶篱（`sh_vine_fragment`）：`floorLum = 0.042, k_shift = 0.50`，让 78+ 条葡萄垄脊在星光下清晰浮现条理；
  - 近景与远景红杉/谷橡树林（`sh_tree_fragment` & `sh_far_tree_fragment`）：`floorLum = 0.038, k_shift = 0.54`，并在夜间为树冠外缘保留柔和星光冠层包裹透射（`crownTranslucency`），使红杉塔尖与橡树团冠脱离死黑墨块。
- **金门海岸（`GoldenGateShaders.metal.swift`）**：
  - 马林岬角山体（`mat == 6`）与海岸礁石/鹅卵石（`mat == 8 / 11`）：引入温和暗视觉银蓝岩草光谱响应（`floorLum = 0.040, k_shift = 0.42`），并适度上调 `nightCliffLift` 与西侧太平洋星光侧补光 `nightWestFill`，清晰勾勒海崖沟壑与近景礁石棱面。

### 1.2 无月星光基准与月光增益重平衡
1. **索诺玛（`SonomaSnapshot.swift`）**：
   - 上调无月夜晚地表照明基准：`nightSun` 由 `(0.052, 0.070, 0.118)` 提至 `(0.105, 0.138, 0.215)`，`nightAmb` 由 `(0.050, 0.066, 0.108)` 提至 `(0.092, 0.118, 0.182)`；取消无月时 `palette.sunColor * 0.85` 的额外压暗折损（改为 `1.0` 全额保留星光方向光）；
   - 保持 `nightZen` / `nightHorW` / `nightHorE` 不变，守住夜空深邃度；
   - 同步上调有月夜 `moonSunBoost`（至 `(0.66, 0.78, 1.06)`）与 `moonSkyGlow` 对 `ambientSky` 的耦合系数（至 `2.10`），使无月夜 `mlVine` / `mlForest` 提升至 `~0.095..0.120`（约 `25~31/255`，局部受光脊线 `~45/255`）的同时，满月/凸月夜仍保持 `>= +25%` 以上的清朗银白增亮。
2. **金门海岸（`GoldenGateSnapshot.swift`）**：
   - 上调无月夜晚地表照明基准：`night.sunColor` 提至 `(0.098, 0.126, 0.202)`，`night.ambientSky` 提至 `(0.082, 0.108, 0.172)`，同样移除无月 `sunColor * 0.85` 折损，保持 `zenith` / `horizon` 夜空底色不变；
   - 同步上调有月夜 `moonSunBoost`（至 `(0.68, 0.80, 1.10)`）与 `ambientSky` 月辉系数（至 `2.15`），确保无月夜马林岬角 `mlHeads` 提升至 `~0.090..0.112` 的同时，同潮位满月夜海崖与整体均值仍比无月夜高出 `>= 25%`（注意保持海面夜间漫反射克制，避免海面泛白）。

---

## 2. 模块改动清单

| 文件 | 改动职责 |
|---|---|
| `Sources/SonomaHorizon/SonomaHorizonCore/SonomaSnapshot.swift` | 上调无月 `nightSun`/`nightAmb` 并重平衡月光耦合增益，保持夜空色值不变 |
| `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders.metal.swift` | 在地形草坡与葡萄藤篱片元中增加夜间 Purkinje 暗视觉光谱响应与微弱天顶漫射层次 |
| `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift` | 在远近红杉/橡树片元中增加夜间 Purkinje 光谱响应与星光树梢层次 |
| `Sources/GoldenGate/GoldenGateCore/GoldenGateSnapshot.swift` | 上调无月 `night.sunColor`/`ambientSky` 并匹配上调有月增益，保持夜空与海面克制 |
| `Sources/GoldenGate/GoldenGateRenderer/GoldenGateShaders.metal.swift` | 在马林岬角与近景礁石中增加夜间暗视觉光谱响应与侧向海天补光（严格隔离海面水体） |
| `Tests/SonomaHorizonTests/SonomaHorizonTests.swift` | 将无月晴夜葡萄园与森林最低亮度门限从 `> 0.035` 收紧提升至 `> 0.085` 并保留满月 `>= +25%` 梯度断言 |
| `Tests/GoldenGateTests/GoldenGateRenderTests.swift` | 将无月晴夜马林岬角与海岸最低亮度门限从 `> 0.040` 收紧提升至 `> 0.078` 并保留满月 `>= +25%` 梯度断言 |

---

## 3. 验收标准

1. **定量像素门限**：
   - 索诺玛无月晴夜：`mlVine > 0.085`、`mlForest > 0.085`（较原 `~0.060` 显著脱离死黑），同时 `mlSky < 0.22`（星空不发灰）、`noonVine > mlVine * 2.0`（远暗于白天）、满月/凸月夜 `meanL >= mlLandMean * 1.25`；
   - 金门无月晴夜：`mlHeads > 0.078`、`mlShore > 0.080`（较原 `0.061 / 0.075` 清晰显露山脊与礁石），同时 `mlSky < 0.22`、满月夜 `summerAvg >= mlLowAvg * 1.25` 且 `summerHeads >= mlHeads * 1.25`。
2. **视觉与真机巡检**：
   - 导出索诺玛与金门无月深夜、满月深夜对比图（`<=1040px` JPEG）目视确认草坡、葡萄垄、红杉林冠与马林山脊立体清晰、夜空依然深邃；
   - 全量 **79/79** 测试通过，GPU 稳态耗时 `< 5.5ms`，24fps 昼夜无闪烁，更新部署 Release 版 `SolarWallpaper.app` 与 `SolarSaver.saver`。
