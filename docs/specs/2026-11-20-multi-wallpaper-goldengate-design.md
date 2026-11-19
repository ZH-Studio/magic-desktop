# 多壁纸架构 + 金门日落壁纸（第二壁纸）设计文档

日期：2026-11-20
状态：设计已逐节确认（架构/重构/内容/菜单/测试五节），待用户终审
前置：v1.0.3（壁纸+屏保双形态完成）；本设计为 v1.1.0
范围：①多壁纸配置式拔插架构（含太阳系零回归重构）②金门日落壁纸（全程序化，双形态）

## 0. 需求定案

| 决策点 | 结论 |
|---|---|
| 视觉路线 | **A. 全程序化复刻**（Metal 建模海浪/大桥/光照——不使用照片或 Apple 素材；工程的最大价值与技术特色） |
| 效果定位 | 实时渲染的电影感（AAA 级水质感），非逐像素拟照片 |
| 时间语义 | **真实时间联动**（各时段都做精：白天清爽海景/日落巅峰/夜晚桥灯星海）+ **时间流速复用**（菜单可选 1秒=1小时等快进观赏，时钟内容=光照而非天文） |
| 动效元素（第一版全含） | 海浪系统、光照叙事（含暮色桥灯/星海/月相——复用 EphemerisKit）、云雾系统、船/鸟点缀 |
| 构图 | **海面低视角迎桥**（水面占 ~58%、桥横跨中景、落日悬于桥塔侧——海浪系统主场，日落氛围最浓） |
| 架构方案 | **方案 1：ScenePlugin 协议 + 壁纸包**（目录即拔插边界） |
| 硬约束 | ①太阳系重构后效果/性能零回归（三重验收关卡保障）②WallpaperKit 足够扩展（协议基于两真实样本设计，后续样本小步演化） |
| 性能目标 | CPU < 0.5%（低于太阳系 0.7%——无全量历算快照）；帧结构 5 pass/帧 @ 3456×2234；省电档走按需帧同款策略 |

## 1. 模块架构与 ScenePlugin 协议

```
Sources/
├── WallpaperKit/              # ★ 公用模块
│   ├── ScenePlugin            #   协议（见下）
│   ├── RenderSurface          #   CAMetalLayer 封装（三坑经验：rgba8Unorm/尺寸同步/每帧新 drawable）
│   ├── FrameClock             #   时钟+流速+暂停（从 App 壳抽出）
│   └── MenuRegistry           #   [MenuSection] 声明 → NSMenu 渲染（壳里唯一菜单代码）
├── SolarSystem/               # ★ 壁纸包1（现有三模块重组迁入）
│   ├── EphemerisKit/          #   历算（原样，改路径）
│   ├── SolarSystemMapper/     #   原 SceneMapper
│   ├── SolarSystemRenderer/   #   原 WallpaperRenderer（含 ASTC 贴图）
│   └── Plugin.swift           #   实现 ScenePlugin（薄适配层，三模块内部零改动）
├── GoldenGate/                # ★ 壁纸包2（新建）
│   ├── Ocean/ Bridge/ Atmosphere/ Actors/   # 分层源码
│   └── Plugin.swift           #   实现 ScenePlugin
├── SolarWallpaperApp/         # 壳：插件注册 + 切换菜单 + 装配（不再认识具体壁纸）
├── SolarSaver/                # 屏保壳（挂当前壁纸插件，config.json 的 wallpaper 键跟随）
└── PaperSaverKit/             # 屏保选择通道（不变）
```

**ScenePlugin 协议形态**：

```swift
protocol ScenePlugin {
    associatedtype Snapshot
    var displayName: String { get }
    func snapshot(at: Date) -> Snapshot
    func render(_ snapshot: Snapshot, to: MTLTexture) throws -> MTLCommandBuffer
    var frameStrategy: FrameStrategy { get }      // 恒帧 24fps / 按需帧（亚像素阈值）
    var menuSpec: [MenuSection] { get }           // 菜单树声明（数据驱动）
    var clock: ClockSpec { get }                  // 时间流速语义（选项集与含义各壁纸定义）
    // 资源：插件 target 自带 resources（Bundle.module per target，天然隔离）
}
```

- App 壳持有 `[any ScenePlugin]` + 当前索引；切换菜单由 MenuRegistry 从插件列表自动生成
- 持久化键入 namespace：`solar.timeScale` / `goldengate.timeScale`（各自流速互不干扰）；`wallpaper` 键（全局当前壁纸）
- 屏保壳读 config.json `{"wallpaper":"goldengate","timeScale":"day"}` 装配对应插件

## 2. 太阳系零回归重构（五步原子化，先于金门开发）

| 步 | 内容 | 验证关卡 |
|---|---|---|
| A | WallpaperKit 骨架（纯新增） | build 全绿 |
| B | 三模块 git mv 迁入 SolarSystem/ + 改名 + import 改 + 测试 target 跟随 | **47/47 全绿（golden 像素级）**；纯 move commit 可审查 |
| C | SolarSystemPlugin 薄适配（三模块内部零改动） | 测试全绿 + 实机目视 |
| D | 壳层换装（MenuRegistry/FrameClock/插件接口） | 测试全绿 + 实机全功能 |
| E | 性能验收（smooth 档 CPU 采样 vs 重构前基线 1-3%） | CPU 数据对比 |

## 3. 金门日落壁纸——渲染技术栈

| 层 | 方案 | GPU pass |
|---|---|---|
| 海浪 | Gerstner 波 4-6 组方向波叠加 + 菲涅尔 + 各向异性太阳高光链（波向拉伸=粼光）+ 桥剪影低频平面反射；水面网格顶点位移 | 与桥合并 1 |
| 桥体 | 程序建模：2 桥塔 + 悬链主缆 + 吊索 + 桥面（静态几何，程序生成顶点）；国际橘 PBR + 逆光响应 | 合并 |
| 天空/大气 | 程序天空穹顶：太阳高度角→色温曲线 + 太阳盘 + 光晕；**太阳角度复用 EphemerisKit（金门坐标天文计算）**；月相同理 | 合并 |
| 云 | 2-3 层 FBM 噪声云带时变漂移（平面云，非体积云——构图 A 中云是配角） | 合并 |
| 雾 | 距离雾（海平线渐隐）+ 低高度水面薄雾 | 合并 |
| 光照叙事 | 太阳角驱动全局色；暮色阈值（太阳高度 < -2°）桥灯点亮（点光+泛光）；夜晚程序星海+银河（复用系数经验） | — |
| 船/鸟 | 慢速货轮程序路径横渡+尾迹衰减波带；海鸟远景剪影低频掠过 | 合并 |
| 后处理 | **Bloom（电影感核心）** + ACES tonemap + 轻暗角；色差/颗粒调参后定 | bloom 2 + 合成 1 |

快照模型：`GoldenGateSnapshot{ 太阳角, 色温参数, 波参数组, 船位置, 雾密度, 时刻 }`——时间流速驱动时钟。

**镜头漂移**：极缓 Ken Burns 式呼吸运镜（构图内微平移/微推拉，周期 ~90s）——电影感增益，两构图通用。

## 4. 菜单配置式与切换交互

```
菜单栏
├── [当前壁纸名]（插件 displayName）
├── 切换壁纸 ▸（MenuRegistry 从插件列表自动生成）
├── ── 暂停 / 性能档 ▸（公用）
├── 时间流速 ▸（公用入口；选项集与语义由插件 clock 声明：太阳系=天文、金门=光照）
├── [壁纸特有项区]（插件 MenuSpec；第一版金门无额外项——视觉参数内化，YAGNI）
└── ── 登录启动 / 设置为屏保 / 退出（公用）
```

- 切换：旧插件停渲染 → 新插件接管**现有窗口/屏保 view**（RenderSurface 归公用层，窗口不重建）→ 持久化 `wallpaper` 键；直切无过场（首帧 <100ms）
- 屏保 config.json 扩展 `{"wallpaper":..., "timeScale":...}`，与壁纸切换同源

## 5. 测试与交付

测试：重构 47/47 贯穿护航；WallpaperKit 单测（MenuRegistry/FrameClock/注册表）；金门物理真值（太阳角 vs 官方天文数据、桥灯阈值）；金门 golden（日落中点固定时刻）；金门探针（三时刻色温曲线/桥灯点亮区域亮度/两帧水面分布变化——GRS 探针同款思路）；集成手验（切换/屏保跟随/CPU 对比）。

```
M1 架构重构（五步零回归关卡）        → 太阳系行为无变化（用户验收）
M2 金门核心画面（天空+海浪+桥+日落+真实时间）→ 画面成型（用户目视验收）
M3 电影感完整版（云雾+桥灯/星海+船鸟+bloom） → 效果收尾（验收）
M4 菜单切换+屏保跟随+打磨           → v1.1.0 发布
```

## 6. 不做的（YAGNI）

- 体积云、屏幕空间反射、FFT 海浪（Gerstner 多八度已够电影感，效果不足再升级）
- 金门的视觉参数调节菜单（雾量/波涛档——先内化，需求出现再加 MenuSpec 条目即插即现）
- 壁纸切换过场动画；动态加载插件机制（两个壁纸用编译期注册足够）
- Apple 素材/照片合成（已否决——纯程序是工程价值核心）
