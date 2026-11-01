# Solar Wallpaper（太阳系动态壁纸）

macOS 实时太阳系壁纸：真实天文历算（JPL/Standish 行星根数 + Meeus 月球）+ Metal 单着色器渲染，天体按**真实速度**运行（地球一年公转一圈），初始位置按当天日期计算。

## 环境要求

- macOS 13+
- **Swift 6.0+ 工具链（含 swift-testing）**：本机默认 Xcode 15.3/5.10 工具链不含 swift-testing，需安装用户级 Swift 6 工具链后用 `TOOLCHAINS=swift` 前缀（工具链装在 `~/Library/Developer/Toolchains/swift-6.0.3-RELEASE.xctoolchain`）

## 构建 / 测试

```bash
TOOLCHAINS=swift swift build
TOOLCHAINS=swift swift test   # 41 个测试（历算物理真值 + 渲染 golden 基线 + 窗口集成）
```

## 安装

```bash
./Scripts/make-app.sh && open dist/SolarWallpaper.app
```

菜单栏控制：暂停 · 性能档（省电=按需帧，默认最长 60s 一帧 / 流畅=24fps 观赏）· 登录时启动 · 退出。无 Dock 图标。

## 功耗

空闲 CPU≈0 / GPU≈0（省电档约 1 帧/分钟）；显示器睡眠自动暂停、Space 切换自动刷新帧。流畅档持续渲染约 1–3% CPU（含被全屏 App 盖住期间——遮挡暂停已移除，见设计文档勘误）。

## 手工验收清单

- [ ] 安装后壁纸立即生效（所有屏、所有 Space；换虚拟桌面壁纸不动）
- [ ] 桌面图标可见、可点击、可框选（壁纸不挡操作）
- [ ] 全屏 App 盖住桌面时 CPU 趋零（活动监视器观察 10 分钟）
- [ ] 合盖/显示器睡眠再唤醒，壁纸恢复
- [ ] 热插显示器自动增删壁纸窗
- [ ] 登录项重启验证（菜单栏勾选后重启）
- [ ] 流畅档天体可见运动（卫星最快：木卫一 1.77 天一圈）
- [ ] 退出后系统壁纸还原

## 资源署名

贴图来自 SolarSystemScope（CC BY 4.0），见 `Sources/WallpaperRenderer/Resources/textures/ATTRIBUTION.md`。
