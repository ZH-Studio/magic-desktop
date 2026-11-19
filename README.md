# Solar Wallpaper（太阳系动态壁纸）

macOS 实时太阳系壁纸 + 屏保：真实天文历算（JPL/Standish 行星根数 + Meeus 月球）+ Metal 渲染，天体按**真实速度**运行（地球一年公转一圈），初始位置按当天日期计算。壁纸与屏保共享同一渲染核心——内容升级两边同步生效。

## 环境要求

- macOS 14+（屏保功能；壁纸部分支持 macOS 13+）
- Swift 6.0+ 工具链（含 swift-testing）：若系统工具链不含 swift-testing，需安装用户级 Swift 6 工具链后用 `TOOLCHAINS=swift` 前缀

## 构建 / 测试

```bash
TOOLCHAINS=swift swift build
TOOLCHAINS=swift swift test   # 47 个测试（历算物理真值 + 渲染 golden 基线 + 贴图质量探针 + 窗口集成）
```

## 安装

```bash
./Scripts/make-app.sh && open dist/SolarWallpaper.app
```

推荐用看门狗管理生命周期（崩溃自动拉起，见 `Scripts/install-watchdog.sh`）：

```bash
./Scripts/install-watchdog.sh   # 安装 LaunchAgent 并启动
```

菜单栏控制：暂停 · 性能档（省电=按需帧，默认最长 60s 一帧 / 流畅=24fps 观赏）· 时间流速 · 登录时启动 · 退出。无 Dock 图标。

## 屏保

菜单栏「**设置为屏保**」一键把太阳系设为系统屏保（含智能联动：空闲触发为「永不」时顺带设为 5 分钟；「取消设置为屏保」还原系统默认）。屏保默认流畅档 24fps，时间流速与壁纸共享（菜单栏改流速，屏保同步）；实测 CPU 平均 0.7%。

手动构建安装屏保：`./Scripts/make-saver.sh`（构建 `.saver` bundle 并装入 `~/Library/Screen Savers/`，需 ad-hoc 签名——未签名 bundle 会被系统屏保面板静默过滤）。

屏保的设置/取消依赖 [PaperSaverKit](Sources/PaperSaverKit/)（[AerialScreensaver/PaperSaver](https://github.com/AerialScreensaver/PaperSaver)，MIT，源码内置）——macOS 14+ 上系统屏保选择的编程通道。

## 功耗

壁纸：空闲 CPU≈0 / GPU≈0（省电档约 1 帧/分钟）；显示器睡眠自动暂停、Space 切换自动刷新帧。流畅档持续渲染约 1–3% CPU。屏保：IOSurface 零拷贝渲染，实测平均 0.7% / 峰值 3.1%。

## 手工验收清单

- [ ] 安装后壁纸立即生效（所有屏、所有 Space；换虚拟桌面壁纸不动）
- [ ] 桌面图标可见、可点击、可框选（壁纸不挡操作）
- [ ] 全屏 App 盖住桌面时 CPU 趋零（活动监视器观察 10 分钟）
- [ ] 合盖/显示器睡眠再唤醒，壁纸恢复
- [ ] 热插显示器自动增删壁纸窗
- [ ] 登录项重启验证（菜单栏勾选后重启）
- [ ] 流畅档天体可见运动（卫星最快：木卫一 1.77 天一圈）
- [ ] 退出后系统壁纸还原

## License

代码以 [Apache License 2.0](LICENSE) 发布。

贴图资产（`textures-src/` 与 `Sources/WallpaperRenderer/Resources/textures/`）来自 [SolarSystemScope](https://www.solarsystemscope.com/textures/)，以 CC BY 4.0 协议发布（允许任何用途含商用，需署名），见 `Sources/WallpaperRenderer/Resources/textures/ATTRIBUTION.md`。
