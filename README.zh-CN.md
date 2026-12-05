# Solar Wallpaper（macOS 原生 Metal 多壁纸动态壁纸与屏保套件）

[English](README.md) | **简体中文**

基于原生 Swift + Metal 打造的超低功耗实时三维动态壁纸与系统屏保套件。通过零耦合插件基础设施 `WallpaperKit`，壁纸主程序与系统屏保共享同一套 GPU 渲染核心——菜单栏一键毫秒级无黑闪热切换，屏保自动同步生效。

## 实机渲染预览

| 索诺玛天际 · 经典黄金斜阳 | 索诺玛天际 · 清朗白昼与草地牧群 |
| :---: | :---: |
| ![索诺玛黄金斜阳](docs/images/sonoma-golden-horizon.jpg) | ![索诺玛白昼牧群](docs/images/sonoma-day-pasture.jpg) |
| **金门海岸 · 经典太平洋黄金日落** | **金门海岸 · 满月星河与碎钻波光** |
| ![金门黄金日落](docs/images/goldengate-sunset.jpg) | ![金门满月星河](docs/images/goldengate-moonlight.jpg) |
| **索诺玛天际 · 跨季节真实月相与松翠星夜** | **太阳系 · 真实天文历算全景** |
| ![索诺玛星夜月相](docs/images/sonoma-starry-moon.jpg) | ![太阳系全景](docs/images/solar-system.jpg) |

## 内置动态壁纸 / 屏保

| 壁纸 | 渲染核心 | 实时联动与视觉特性 |
|---|---|---|
| **太阳系（Solar System）** | JPL/Standish 行星根数 + Meeus 月球历算 + 80 张 ASTC 星体贴图 | 按当天真实宇宙日期初始化天体轨道与行星自转，支持 1x 真实速度至快进观赏，含日冕辉光、土星环、恩克彗星与小行星带 |
| **金门海岸（Golden Gate）** | 参照 `Golden Gate Sunset` 原片标定的纯程序化 3D Metal 场景 | 1937 铆接钢塔悬索桥与 Fort Point、沉海基座礁石群、太平洋斜交涌浪与随波双层海沫、破晓至日落四段色温、NOAA 四分潮、昼行海鸥、J2000 实时星河与西南观星 Meeus 3D 月相 |
| **索诺玛天际（Sonoma Horizon）** | 参照 `Sonoma Horizon` 航拍标定的真 3D 丘陵与 GPU 实例化森林 | 205m 无人机高空俯瞰连绵三叠葡萄园山丘与 78+ 条真三维葡萄藤垄、海岸红杉/冷杉与秋色加州谷橡树、日出而牧/日落归圈的 34 只草地牛羊群、云隙阳光斑、深度软交界半体积峡谷流雾、昼行红尾鵟、东方破晓朝霞与 J2000 69 星星座/银河/3D 月相/无月暗视觉清晰度 |

## 环境要求

- **硬件**：Apple Silicon Mac（`M1` 及以上，依赖 Apple GPU 硬件解码 ASTC 6×6 压缩纹理与 `.memoryless` 片上 Tile Memory）
- **系统**：macOS 14 Sonoma 及以上（支持菜单栏一键设置屏保；纯桌面壁纸模式支持 macOS 13+）
- **编译环境**（仅源码构建需要）：Xcode 16+（自带 Swift 6 与 `swift-testing`）；若使用旧版 Xcode 15，可安装 [Swift.org 6.0+ 工具链](https://www.swift.org/install/macos/)（打包脚本会自动检测并启用 `TOOLCHAINS=swift`）

## 快速开始

提供**直接下载预编译安装包**（无需安装 Xcode）与**从源码一键编译**两种方式：

### 方式 A：直接下载 Release 预编译包（免编译，无需 Xcode）

1. 前往 [**GitHub Releases**](../../releases) 页面下载最新的 `SolarWallpaper-v*-macos-arm64.zip` 并解压；
2. 因发布包使用本地签名（未购买 Apple 开发者公证证书），首次运行前清除一次 macOS 下载隔离属性即可直接体验或常驻安装：

```bash
cd ~/Downloads/SolarWallpaper-v1.2.3-macos-arm64
xattr -cr SolarWallpaper.app SolarSaver.saver

# 直接启动试跑体验：
open SolarWallpaper.app

# 或安装至 /Applications 并开启开机自启与看门狗守护（含可选屏保安装）：
rm -rf /Applications/SolarWallpaper.app && cp -R SolarWallpaper.app /Applications/
mkdir -p ~/Library/Screen\ Savers && rm -rf ~/Library/Screen\ Savers/SolarSaver.saver && cp -R SolarSaver.saver ~/Library/Screen\ Savers/
./install-watchdog.sh /Applications/SolarWallpaper.app
```

---

### 方式 B：从源码构建运行

仓库已内置预烘焙好的全部 158 张 ASTC/PNG 压缩纹理，从源码克隆后无需安装任何 Python 依赖即可直接编译运行：

#### 1. 编译并直接试跑桌面壁纸（免安装）

```bash
git clone https://github.com/ZH-Studio/magic-desktop.git
cd magic-desktop

# 编译 Release 版应用包（输出至 dist/SolarWallpaper.app）
./Scripts/make-app.sh

# 直接启动体验
open dist/SolarWallpaper.app
```

> **使用提示**：本应用为纯粹的菜单栏常驻程序（`LSUIElement=true`，**不会在底部 Dock 程序坞显示图标**）。启动后壁纸会立即铺满所有显示器桌面图标层下方，请点击**屏幕右上角菜单栏图标**进行控制：
> - 毫秒级切换「太阳系 / 金门海岸 / 索诺玛天际」三款壁纸
> - 切换性能档（省电按需帧 / 24fps 流畅观赏）与暂停状态
> - 切换时间模式（真实时间联动 / 经典原片时刻定格 / `1秒=10分钟` / `1秒=1小时` / `1秒=1天`）
> - 点击菜单「退出」后，系统原有静态壁纸会自动恢复。

#### 2. 正式安装至 `/Applications` 并开启守护常驻（推荐日常使用）

若先执行过上面的免安装试跑，请先在菜单栏点击「退出」，再安装到 `/Applications` 并注册 `launchd` 看门狗守护（支持开机自启与显示器热插拔异常秒级自愈）：

```bash
rm -rf /Applications/SolarWallpaper.app
cp -R dist/SolarWallpaper.app /Applications/SolarWallpaper.app
./Scripts/install-watchdog.sh /Applications/SolarWallpaper.app
```

后续拉取新代码重新执行 `./Scripts/make-app.sh` 并覆盖 `/Applications/SolarWallpaper.app` 后，使用以下命令平滑重启（**开启看门狗后请勿再手动 `open`，以免同时运行两个实例**）：

```bash
launchctl kickstart -k gui/$(id -u)/com.zhstudio.solarwallpaper.watchdog
```

#### 3. 构建并启用系统动态屏保（可选）

```bash
./Scripts/make-saver.sh   # 编译 SolarSaver.saver 并自动安装至 ~/Library/Screen Savers/
```

安装完成后，直接在右上角壁纸菜单栏点击「**设置为屏保**」即可一键生效（若系统原屏保闲置时间为「永不」，会自动设为 5 分钟；再次点击「取消设置为屏保」即恢复默认）。在菜单栏切换壁纸或时间流速时，屏保配置会自动实时同步。

### 卸载与回退

```bash
# 仅取消开机自启与看门狗守护（保留应用与屏保）：
./Scripts/install-watchdog.sh --uninstall

# 彻底卸载全部组件（守护 + 桌面应用 + 动态屏保）：
./Scripts/install-watchdog.sh --uninstall
pkill -x SolarWallpaper 2>/dev/null || true
rm -rf /Applications/SolarWallpaper.app ~/Library/Screen\ Savers/SolarSaver.saver
```

## 开发者构建、测试与贴图重烘焙

```bash
# Xcode 16+ 直接运行构建与 79 项自动化测试：
swift build
swift test

# 若默认 Xcode 为 15.x 且安装了用户级 Swift 6 工具链，请加 TOOLCHAINS=swift 前缀：
TOOLCHAINS=swift swift build
TOOLCHAINS=swift swift test   # 79 个自动化测试（天文历算 + Golden 基线 + 三维几何/牧群运动学 + 跨季节月相与多时段 GPU 光学探针）
```

若修改了程序化材质生成算法、需要重新烘焙「金门海岸」或「索诺玛天际」的离线 ASTC 6×6 7-mip 贴图（需安装 `astcenc` 5.x 与 Python `numpy`、`Pillow`）：

```bash
python3 Scripts/generate_goldengate_textures.py
python3 Scripts/generate_sonoma_textures.py
```

## 架构目录

```
Sources/
├── WallpaperKit/          # 公用插件协议、双语义模拟时钟、共享天球历算 SkyEphemeris、多屏 Display P3 表面与跨沙盒配置
├── PaperSaverKit/         # macOS 14+ 系统屏保编程控制通道（MIT vendored）
├── SolarSystem/           # 壁纸包 1：太阳系（与其余壁纸零耦合）
├── GoldenGate/            # 壁纸包 2：金门海岸（与其余壁纸零耦合）
├── SonomaHorizon/         # 壁纸包 3：索诺玛天际（与其余壁纸零耦合）
├── SolarWallpaperApp/     # 菜单栏主程序壳（无 Dock 图标）
└── SolarSaver/            # 系统屏保壳（GCD 24fps + 三缓冲 IOSurface 零拷贝通道）
```

## 性能与功耗

- **Apple Silicon TBDR 深度优化**：4x/2x MSAA 颜色与深度缓冲均驻留片上 `.memoryless` Tile Memory，配合 `2048²` 太阳方向与牧群节流阴影缓存、长边 `1920p` Display P3 硬件超采样与在途 `MTLCommandBuffer` 背压锁，彻底消除跨通道带宽争抢。
- **桌面壁纸**：
  - **省电档**：太阳系最长 60s/帧，风景壁纸 4s/帧，空闲 CPU ≈ 0% / GPU ≈ 0%；显示器休眠自动停帧。
  - **24fps 流畅档**：实测单帧 GPU 仅 **3.4ms–5.5ms（整机 GPU ~8%–12%）**，整机 CPU 约 **0.3%**，窗口拖拽保持满帧丝滑。
- **系统屏保**：三缓冲 `IOSurface` 零拷贝上屏，实测 CPU 平均 **0.7%**。

## 手工验收清单

- [ ] 安装后壁纸在所有显示器与所有 Space 立即生效，切换壁纸毫秒级无黑闪
- [ ] 桌面图标可见、可点击、可框选（壁纸窗口位于桌面图标层之下且忽略鼠标事件）
- [ ] 显示器休眠再唤醒、合盖开盖或热插拔外接屏后壁纸自动恢复正常
- [ ] 切换真实时间 / 经典时刻定格 / 1秒=10分钟 / 1秒=1小时 / 1秒=1天时画面连续过渡零跳变
- [ ] 菜单栏勾选「设置为屏保」后触发屏保，画面与当前选中壁纸及流速一致
- [ ] 退出应用后系统原壁纸立即还原

## License

代码以「Apache License 2.0 + ZH-Studio 补充条款」发布，完整条款见 [LICENSE](LICENSE)（中英双语，以中文为准）。简言之：

- **可以**：非经营性的使用、修改与分发（含修改版本），须随附完整许可文本并标注修改。
- **需书面授权**：经营性使用须事先取得 ZH-Studio 的书面授权，包括出售或收费分发、随付费商品或服务捆绑、基于本软件提供收费托管或支持，以及企业或店铺用于门店或展台展示、广告片、付费课程等经营场景。如需授权，请通过 Issue 联系。
- **不算经营性使用**：个人作为壁纸或屏保自用（含在办公电脑上），以及个人创作的视频、直播、文章中作为桌面背景出现。

本许可属于「源码公开」许可，不是 OSI 定义的开源许可。

- 「太阳系」星体贴图（`Sources/SolarSystem/WallpaperRenderer/Resources/textures/`）来自 [SolarSystemScope](https://www.solarsystemscope.com/textures/)，遵循 CC BY 4.0 协议发布，详见 [`ATTRIBUTION.md`](Sources/SolarSystem/WallpaperRenderer/Resources/textures/ATTRIBUTION.md)。
- 屏保控制模块 `Sources/PaperSaverKit/` 源自 PaperSaver / Aerial 社区实现，遵循 [MIT License](Sources/PaperSaverKit/LICENSE)。
- 「金门海岸」与「索诺玛天际」的全部三维网格与 PBR 材质均由仓库内脚本与算法 100% 程序化生成，不包含任何第三方受版权保护的影视或图像素材。
