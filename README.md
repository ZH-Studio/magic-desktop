# Solar Wallpaper（macOS 原生 Metal 多壁纸动态壁纸与屏保套件）

基于原生 Swift + Metal 打造的超低功耗实时三维动态壁纸与系统屏保套件。通过零耦合插件基础设施 `WallpaperKit`，壁纸主程序与系统屏保共享同一套 GPU 渲染核心——菜单栏一键毫秒级无黑闪热切换，屏保自动同步生效。

## 内置动态壁纸 / 屏保

| 壁纸 | 渲染核心 | 实时联动与视觉特性 |
|---|---|---|
| **太阳系（Solar System）** | JPL/Standish 行星根数 + Meeus 月球历算 + 80 张 ASTC 星体贴图 | 按当天真实宇宙日期初始化天体轨道，支持 1x 真实速度至快进观赏，含日冕辉光与土星环 |
| **金门海岸（Golden Gate）** | 参照 `Golden Gate Sunset` 原片标定的纯程序化 3D Metal 场景 | 1937 铆接钢塔悬索桥与 Fort Point、沉海基座礁石群、太平洋斜交涌浪与随波双层海沫、慢节奏破晓日出至正午/日落四段色温、NOAA 四分潮、昼行海鸥、J2000 实时星河与西南观星 Meeus 3D 月相 |
| **索诺玛天际（Sonoma Horizon）** | 参照 `Sonoma Horizon` 航拍标定的真 3D 丘陵与 GPU 实例化森林 | 205m 无人机高空俯瞰连绵三叠葡萄园山丘与 78+ 条真三维葡萄藤垄、海岸红杉/冷杉与秋色加州谷橡树、日出而牧/日落归圈的 34 只草地牛羊群、云隙阳光斑、深度软交界半体积峡谷流雾、昼行红尾鵟、东方破晓朝霞与 J2000 69 星星座/银河/3D 月相/无月暗视觉清晰度 |

## 架构目录

```
Sources/
├── WallpaperKit/          # 公用插件协议、双语义模拟时钟、多屏 Display P3 表面与跨沙盒配置
├── PaperSaverKit/         # macOS 14+ 系统屏保编程控制通道（Aerial MIT vendored）
├── SolarSystem/           # 壁纸包 1：太阳系（与其余壁纸零耦合）
├── GoldenGate/            # 壁纸包 2：金门海岸（与其余壁纸零耦合）
├── SonomaHorizon/         # 壁纸包 3：索诺玛天际（与其余壁纸零耦合）
├── SolarWallpaperApp/     # 菜单栏主程序壳（无 Dock 图标）
└── SolarSaver/            # 系统屏保壳（GCD 24fps + 三缓冲 IOSurface 零拷贝通道）
```

## 环境要求

- Apple Silicon Mac（依赖 Apple GPU 原生硬件解码 ASTC 6×6 压缩纹理与 `.memoryless` Tile Memory）
- macOS 14+（屏保一键联动功能；桌面壁纸支持 macOS 13+）
- Swift 6.0+ 工具链（含 `swift-testing`）：若系统默认工具链不含 `swift-testing`，安装用户级 Swift 6 工具链后使用 `TOOLCHAINS=swift` 前缀

## 构建与测试

```bash
TOOLCHAINS=swift swift build
TOOLCHAINS=swift swift test   # 79 个自动化测试（天文历算 + Golden 基线 + 三维几何/牧群运动学 + 跨季节月相与多时段 GPU 光学探针）
```

若需要重新烘焙「金门海岸」或「索诺玛天际」的离线程序化 ASTC 6×6 PBR 贴图（需安装 `astcenc` 5.x 与 Python `numpy`、`Pillow`）：

```bash
python3 Scripts/generate_goldengate_textures.py
python3 Scripts/generate_sonoma_textures.py
```

## 安装与部署

### 1. 桌面动态壁纸（推荐看门狗托管）

```bash
./Scripts/make-app.sh
rm -rf /Applications/SolarWallpaper.app && cp -R dist/SolarWallpaper.app /Applications/SolarWallpaper.app
./Scripts/install-watchdog.sh   # 安装 LaunchAgent 守护并在崩溃/屏幕重配置时秒级恢复
```

若已安装看门狗，更新 `/Applications/SolarWallpaper.app` 后使用以下命令平滑重启（请勿手动 `open` 导致双实例）：

```bash
launchctl kickstart -k gui/$(id -u)/com.zoyanhui.solarwallpaper.watchdog
```

菜单栏控制：切换壁纸 · 暂停 · 性能档（省电按需帧 / 24fps 流畅观赏）· 时间模式（真实时间 / 经典时刻定格 / 1秒=10分钟 / 1秒=1小时 / 1秒=1天）· 登录时启动 · 设置为屏保 · 退出。

### 2. 系统动态屏保

```bash
./Scripts/make-saver.sh   # 构建 ad-hoc 签名 SolarSaver.saver 并安装至 ~/Library/Screen Savers/
```

安装后可在菜单栏直接点击「**设置为屏保**」一键启用（若系统空闲触发为「永不」，会自动调整为 5 分钟；点击「取消设置为屏保」即恢复默认）。壁纸菜单切换壁纸或时间流速时，屏保配置实时自动同步。

## 性能与功耗

- **Apple Silicon TBDR 深度优化**：4x/2x MSAA 颜色与深度缓冲均驻留片上 `.memoryless` Tile Memory，配合 `2048²` 太阳方向脏标记阴影缓存、长边 `1920p` Display P3 硬件超采样与在途 `MTLCommandBuffer` 背压锁，彻底消除跨通道带宽争抢。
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

代码以 [Apache License 2.0](LICENSE) 发布。

- 「太阳系」星体贴图（`Sources/SolarSystem/WallpaperRenderer/Resources/textures/`）来自 [SolarSystemScope](https://www.solarsystemscope.com/textures/)，遵循 CC BY 4.0 协议发布，详见 [`ATTRIBUTION.md`](Sources/SolarSystem/WallpaperRenderer/Resources/textures/ATTRIBUTION.md)。
- 屏保控制模块 `Sources/PaperSaverKit/` 源自 PaperSaver / Aerial 社区实现，遵循 [MIT License](Sources/PaperSaverKit/LICENSE)。
- 「金门海岸」与「索诺玛天际」的全部三维网格与 PBR 材质均由仓库内脚本与算法 100% 程序化生成，不包含任何第三方受版权保护的影视或图像素材。
