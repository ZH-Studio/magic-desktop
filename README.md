# Solar Wallpaper（太阳系动态壁纸）

macOS 实时太阳系壁纸：真实天文历算（JPL/Standish 行星根数 + Meeus 月球）+ Metal 单着色器渲染，天体按**真实速度**运行（地球一年公转一圈），初始位置按当天日期计算。

## 环境要求

- macOS 13+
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

## 功耗

空闲 CPU≈0 / GPU≈0（省电档约 1 帧/分钟）；显示器睡眠自动暂停、Space 切换自动刷新帧。流畅档持续渲染约 1–3% CPU（含被全屏 App 盖住期间——遮挡暂停已移除）。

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
