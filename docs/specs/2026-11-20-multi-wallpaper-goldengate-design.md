# 多壁纸架构 + 金门日落壁纸（第二壁纸）设计文档

日期：2026-11-20
状态：已基于 macOS 内置 `Golden Gate Sunset` (`GG_A_SUNSET_MarshallsBeach`) 原片完成构图/材质/运镜标定，直接进入正式 Metal 工程实现
前置：v1.0.3（壁纸+屏保双形态完成）；本设计为 v1.1.0
范围：①多壁纸配置式拔插架构（含太阳系零回归重构）②金门日落壁纸（全 3D Metal 程序化建模 + 离线 ASTC PBR 贴图，壁纸+屏保双形态）

## 0. 需求定案

| 决策点 | 结论 |
|---|---|
| 参考基准 | macOS 内置 Aerial 壁纸 **`Golden Gate Sunset` (`GG_A_SUNSET_MarshallsBeach`)**——旧金山 Marshall's Beach 礁石海岸低空贴海向北偏东仰望金门大桥的真实电影级画面 |
| 视觉路线 | **A. 全 3D Metal 原生复刻 + 离线 ASTC 程序化 PBR 贴图**（不使用任何 Apple 视频/照片素材；通过真 3D 顶点网格、深度缓冲、MSAA、PBR 贴图材质、3D 水面折射/反射与 HDR 多级泛光还原电影实拍质感） |
| 相机运镜 | 复刻原片的**低空贴海缓速三维推进（3D Dolly Forward）循环运镜**：相机沿 Marshall's Beach 海岸线贴水 3.5~5.5m 缓速推进，近景海蚀礁石群产生真实三维视差滑过画面左下方，远景山体与大桥保持真实远焦稳定 |
| 时间语义 | **默认锁定黄金日落巅峰（Golden Sunset 经典时段，与 Apple 原版视觉完全一致）+ 可选真实时间联动 / 快进观赏**（支持「黄金日落定格」「真实时间」「1秒=1小时」「1秒=1天」：白天清爽海湾、黄昏琥珀霞光、入夜桥体航标/路灯/主缆轮廓灯与星海） |
| 模块隔离 | **严格目录与编译模块隔离**：公用基础设施归 `Sources/WallpaperKit/`，两套壁纸各自封闭于 `Sources/SolarSystem/` 与 `Sources/GoldenGate/`，两个壁纸模块之间 **零互相依赖** |
| 硬约束 | ①太阳系重构后效果/性能零回归（像素级 golden 测试全绿）②屏保 `SolarSaver.saver` 自动跟随当前选中壁纸与流速配置 ③CPU < 0.8%（24fps 流畅档） |

## 1. 模块架构与目录层次隔离

```
Sources/
├── WallpaperKit/                     # ★ 公用基础设施模块（不认识任何具体壁纸）
│   ├── ScenePlugin.swift             #   壁纸插件协议 + ClockSpec + FrameStrategy
│   ├── MenuRegistry.swift            #   [MenuSection] 数据声明 → NSMenu 构建与状态同步
│   ├── FrameClock.swift              #   模拟时钟（锚点 + 倍率连续重锚）+ 帧调度器
│   ├── RenderSurface.swift           #   壁纸窗口管理 + CAMetalLayer 视图（封装三坑经验）
│   └── BundleResourceLocator.swift   #   跨 SwiftPM / .app / .saver 统一资源查找器
├── SolarSystem/                      # ★ 壁纸包 1：太阳系（三子模块内聚，与 GoldenGate 零耦合）
│   ├── EphemerisKit/                 #   行星历算（内部零改动迁入）
│   ├── SolarSystemMapper/            #   原 SceneMapper（内部零改动迁入）
│   ├── SolarSystemRenderer/          #   原 WallpaperRenderer（含行星 ASTC 贴图）
│   └── SolarSystemPlugin/            #   SolarSystemPlugin: WallpaperPlugin 薄适配层
├── GoldenGate/                       # ★ 壁纸包 2：金门日落（纯 3D Metal，独立闭环）
│   ├── GoldenGateCore/               #   NOAA 太阳/月相历算 + 运镜轨迹 + GoldenGateSnapshot
│   ├── GoldenGateGeometry/           #   真 3D 网格生成：双塔/悬索/钢拱/混凝土墩/堡垒/山脉/礁石/海滩
│   ├── GoldenGateRenderer/           #   HDR 多 Pass Metal 管线 + 3D 海浪/碎浪 + ASTC PBR 贴图加载
│   │   └── Resources/textures/       #   离线生成的岩石/混凝土/钢材/水沫 ASTC 贴图
│   └── GoldenGatePlugin/             #   GoldenGatePlugin: WallpaperPlugin 薄适配层
├── SolarWallpaperApp/                # 菜单栏壳：持有 [any WallpaperPlugin]，负责壁纸切换与屏保联动
├── SolarSaver/                       # 屏保壳：读 config.json 装配对应 WallpaperPlugin + IOSurface 呈现
└── PaperSaverKit/                    # macOS 14–26 屏保系统设置通道（不变）
```

### `WallpaperPlugin` 协议形态（面向壳层的统一类型擦除接口）

```swift
public protocol WallpaperPlugin: AnyObject {
    var id: String { get }                        // 持久化标识："solar" / "goldengate"
    var displayName: String { get }               // 菜单展示名："太阳系" / "金门日落 (Golden Gate Sunset)"
    var clockSpec: ClockSpec { get }              // 该壁纸支持的时间模式列表与默认项
    var extraMenuSections: [MenuSection] { get }  // 壁纸专属菜单项（配置式插拔）

    /// 初始化 GPU 管线与资源（首次激活时懒加载，切换离开可释放大纹理或驻留设备）
    func prepare(device: MTLDevice) throws

    /// 省电档下一帧间隔（秒）；返回 nil 表示按恒定 24fps 驱动
    func saverFrameInterval(at simDate: Date, timeScale: Double) -> TimeInterval?

    /// 编码一帧画面到目标 `.rgba8Unorm` 纹理（壁纸 drawable.texture 与屏保 IOSurface 纹理通用）
    func encodeFrame(at simDate: Date, realTime: TimeInterval, to target: MTLTexture) throws -> MTLCommandBuffer
}
```

- **窗口复用零闪烁切换**：切换壁纸时，`WallpaperWindowController` 与每屏的 `CAMetalLayer` / 屏保的 `IOSurface` 完全复用，仅替换当前激活的 `WallpaperPlugin` 并立即编码首帧。
- **独立命名空间持久化**：
  - 全局键：`wallpaper`（默认 `"solar"`，切换后记 `"goldengate"`）、`paused`、`mode`。
  - 壁纸专属键：`<id>.timeMode`（如 `solar.timeMode = "real"`，`goldengate.timeMode = "sunset"`）。
- **屏保 `config.json` 同步**：扩展为 `{"wallpaper": "goldengate", "timeMode": "sunset"}`，壁纸菜单切换壁纸或修改时间模式时实时写入 `.saver/Contents/Resources/config.json`，屏保唤醒即刻呈现同一壁纸。

## 2. 太阳系零回归重构（先于金门开发）

1. **Step A**：新建 `Sources/WallpaperKit/`，抽入 `FrameClock`、`MenuRegistry`、`RenderSurface`、`BundleResourceLocator` 并补齐单元测试。
2. **Step B**：将 `EphemerisKit`、`SceneMapper`、`WallpaperRenderer` 迁入 `Sources/SolarSystem/` 对应目录（保留原模块名或平滑别名以确保 47 个现有测试包括像素级 golden 测试 **100% 零修改或仅路径更新全绿**），新建 `SolarSystemPlugin` 薄封装。
3. **Step C**：`SolarWallpaperApp` 与 `SolarSaver` 换装 `WallpaperKit` 插件驱动架构，验证太阳系壁纸与屏保行为、菜单、CPU 占用与重构前完全一致。

## 3. 金门日落壁纸——参照 Apple 原片 (`GG_A_SUNSET_MarshallsBeach`) 的 3D 场景与渲染规格

基于对系统原片 4 个时间点（2s / 60s / 120s / 240s）关键帧的精确拆解，场景由以下 **7 大真实 3D 子系统** 组成：

### 3.1 真实世界坐标系与 3D 贴海推进相机
- **坐标系**：以南塔中心海平面为原点 `(0, 0, 0)`，`+X` 向东（旧金山湾内侧），`-X` 向西（太平洋/落日方向），`+Y` 向上，`+Z` 向北（指向 Marin 北塔 `(0, 0, +1280m)`）。
- **相机轨迹**：位于南塔西南侧 Marshall's Beach 浅滩上空，起点约 `(-108m, 4.6m, -740m)`，沿海岸线方向朝 `(-92m, 4.2m, -630m)` 极缓推进（周期 240s 平滑往复/无缝循环），偏航角约 `-9.5°`（桥在画面右侧 `x ∈ [0.68, 1.0]`，Marin 双峰山脊在左侧 `x ∈ [0.0, 0.69]`），垂直 FOV `32°`。近景礁石（距相机 8m~90m）产生完全真实的电影级三维透视视差。

### 3.2 金门大桥与 Fort Point 真 3D 实体网格（`GoldenGateGeometry/BridgeMeshBuilder.swift`）
拒绝 2D 纸片画法，全部生成带三维法线、UV 与材质 ID 的真实立体三角网格：
1. **南塔（z=0）与北塔（z=+1280m）**：双肢 Art Deco 四级阶梯收分箱型钢塔柱（高 227m，带竖向凹槽法线细节）、水上 4 道镂空门式横梁（Portal Struts）、桥面下 2 层巨型斜交叉钢支撑（X-Bracing）及底部混凝土防撞基座（Fender Pier）。
2. **主跨与边跨加劲桁架桥面（y=67m）**：双侧立体镂空 Warren 交叉钢桁架（上下弦杆 + 竖杆 + 斜腹杆真实三维几何，逆光透出天空，绝非实心长方体）+ 桥面护栏 + 等距路灯杆。
3. **悬索系统**：东西两根直径 0.92m 的三维管状悬链主缆 + 每隔 15.24m 一组的双股竖直钢吊索。
4. **Fort Point 钢拱跨与灰白混凝土桥墩（画面右侧核心近景 `z ∈ [-343m, -510m]`）**：
   - 南边跨末端矗立两座高耸的 **Art Deco 灰白暖光混凝土巨型塔墩（Pylon S1 & S2，材质为风化混凝土而非橙色钢材！）**；
   - 两混凝土墩之间横跨真实的 **Fort Point 抛物线镂空钢桁架拱肋 + 拱上竖排立柱**；
   - 拱门正下方坐落暖红砖色的 **Fort Point 历史堡垒立方建筑**（带多层拱窗阴影阵列）；
   - 最右侧连接灰白混凝土锚碇挡墙与 Marshall's Beach 褐黄色海蚀崖壁。

### 3.3 海岸线：湿润镜面沙滩、鹅卵石滩与 3D 海蚀礁石群（`TerrainAndRocksBuilder.swift`）
原片最抓眼球的写实近景来源：
1. **Marshall's Beach 斜向湿润沙滩**：位于画面右下方斜切向远方 Fort Point，退潮浸湿的平坦沙面具有极低粗糙度（Roughness 0.08~0.22），像镜面一样真实反射上方橙红桥影与金色暮光。
2. **28+ 块多尺度真 3D 海蚀礁石网格（Sea Stacks & Shore Boulders）**：
   - 基于二十面体细分 + 三维 Voronoi 节理切割 + 多频 FBM 位移生成棱角分明的真实三维岩体（近景大礁石左低右高带锋利折面，中景标志性主礁石矗立于 `z ≈ -590m` 海面，右侧岸边密集堆叠大小鹅卵石与棱角岩块）。
   - **真实水下插入**：每块礁石网格真实延伸至海平面以下 `-2m`，由硬件深度缓冲（Z-Buffer）与 3D 海面网格自然相交，并在交界处根据波高动态生成拍岸飞沫与湿润暗色水线（彻底消灭“漂浮感”）。
3. **Marin Headlands 多层三维山脊网格**：在 `z ≈ +2600m..+5500m` 构建真实三维地形网格（还原左侧双主峰、马鞍坳口与山坡沟壑法线），叠加体积感夕阳前向散射霞雾（Aerial Perspective）。

### 3.4 离线程序化 ASTC PBR 贴图包（`Scripts/generate_goldengate_textures.py`）
沿用太阳系壁纸验证成熟的 `astcenc` 管线，构建期离线生成高精度无缝 PBR 贴图（打入 `.astc`，总包体增量 < 4MB）：
1. `rock_chert_albedo.astc` & `rock_chert_normal.astc`（1024²）：旧金山 Franciscan 硅质岩/玄武岩真实肌理、石英细脉、海藻暗斑与微裂隙法线。
2. `concrete_weathered.astc`（1024²）：Fort Point 桥墩与挡墙的分层浇筑模板印、海风盐雾风化斑驳纹理。
3. `steel_io_normal.astc`（512²）：金门国际橘钢结构的铆钉阵列、拼接板缝与微起伏法线。
4. `sea_foam_lace.astc`（1024²）：高真实度多层破碎海浪泡沫网纹（Lace Foam），消除纯数学噪声的塑料感。

### 3.5 真 3D 海洋、浅滩碎浪与夕阳散射管线（5 GPU Passes / Frame）
1. **Pass 1 — 大气天空与远景预积分环境图（Sky & IBL Lut Pass，低分辨率 256×128）**：物理瑞利+米氏散射天空（左下方琥珀金太阳辉光平滑过渡至右上方深邃钢蓝暮色），供水面与湿沙滩做精确物理反射采样。
2. **Pass 2 — 不透明 3D 几何主通道（Opaque 3D MSAA 4x + Depth Buffer，`rgba16Float` HDR）**：渲染天空穹顶、Marin 3D 山脉、金门大桥与混凝土桥墩/堡垒全量 3D 网格、海岸悬崖、湿沙滩与 3D 礁石群（全部带阴影方向遮蔽与日落双光源：左侧低角暖阳直射 + 上方冷蓝天光漫射）。
3. **Pass 3 — 3D 海洋网格与浅滩卷浪通道（Ocean & Surf HDR Pass，读取场景深度）**：
   - 高密度自适应透视海面三维网格（Gerstner 多向频散波系顶点位移 + 细节法线贴图）；
   - 读取 Pass 2 深度缓冲计算精确水深 `waterDepth`：深水区呈现深青蓝海面与左侧金橙波光路径；浅滩与礁石周围触发波浪变陡、次表面暖金透射（波峰被夕阳照亮呈琥珀透光）以及采样 `sea_foam_lace.astc` 的立体翻滚碎浪与退潮拉丝白沫！
4. **Pass 4 — 多级降采样电影泛光（Dual-Kawase HDR Bloom，3 级 mip）**：左侧低空太阳霞光、海面高光闪烁与桥体受光金边产生柔和真实的镜头光晕（Halation）。
5. **Pass 5 — ACES 电影级色调映射与胶片输出（Composite to `.rgba8Unorm`）**：ACES Filmic 曲线（高光柔顺滚降不死白）、微妙暖金/暮蓝电影调色、极轻光学暗角与防色带抖动。

## 4. 菜单配置式交互

```
菜单栏 (☀)
├── 金门日落                    （当前壁纸标题，动态切换显示「太阳系动态壁纸」/「金门日落」）
├── 切换壁纸 ▸
│   ├── ✓ 太阳系
│   └──   金门日落
├── ──────────────
├── 暂停                       (⌘P)
├── 性能档 ▸
│   ├──   省电（按需帧）
│   └── ✓ 流畅（24fps 观赏）
├── 时间模式 ▸                  （由当前插件 ClockSpec 动态生成）
│   ├── ✓ 黄金日落（经典定格）   ← 金门默认：锁定原版最美夕阳角度，海浪/运镜实时流动
│   ├──   真实时间（旧金山天文）
│   ├──   1秒 = 1小时
│   └──   1秒 = 1天
├── ──────────────
├── 登录时启动
├── 设置为屏保 / 取消设置为屏保  （屏保自动跟随当前壁纸）
├── ──────────────
└── 退出                       (⌘Q)
```

## 5. 测试与验收标准

1. **太阳系零回归关卡**：现有 47 项测试（含像素级 Golden 对比与木星大红斑探针）100% 通过。
2. **WallpaperKit 单元测试**：插件注册切换、模拟时钟连续重锚、命名空间持久化、`config.json` 序列化测试。
3. **GoldenGate 几何与渲染探针测试**：
   - 3D 网格完整性测试（双塔、主缆、拱肋、礁石群顶点/索引非空且无 NaN，投影落入与原片一致的屏幕象限）；
   - 离屏 Metal 渲染像素探针：验证左侧天空暖金 vs 右侧暮蓝梯度、右侧桥塔国际橘色度、近景礁石与浅滩浪花亮度分布、两帧之间海浪与相机视差的动态变化、入夜模式下航标灯与路灯点亮。
4. **实机双形态与性能验收**：打包 `dist/SolarWallpaper.app` 与 `~/Library/Screen Savers/SolarSaver.saver`，实测菜单一键秒切太阳系 ↔ 金门日落、24fps 流畅度与 `ps` CPU 采样对比。
