#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="dist/SolarWallpaper.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
TOOLCHAINS=swift swift build -c release
cp .build/release/SolarWallpaperApp "$APP/Contents/MacOS/SolarWallpaper"
# SPM 资源不在可执行文件里：生成的 Bundle.module 先找
# Bundle.main.bundleURL/SolarWallpaper_WallpaperRenderer.bundle（.app 形态即 app 包根），
# 找不到才回退编译机的 .build 绝对路径（实测缺包时启动即 fatalError 崩溃）。
# 故拷到 app 包根使 .app 自包含。代价：codesign 对包根多余内容报
# "unsealed contents in the bundle root" 警告且 --verify 不通过（ad-hoc 本地分发可运行，
# 实测 open/渲染正常）；Contents/Resources 布局会被 seal 但 accessor 不认，弃。
cp -R .build/release/SolarWallpaper_WallpaperRenderer.bundle "$APP/SolarWallpaper_WallpaperRenderer.bundle"
cp Sources/WallpaperRenderer/Resources/textures/ATTRIBUTION.md "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>SolarWallpaper</string>
    <key>CFBundleIdentifier</key><string>com.zoyanhui.solarwallpaper</string>
    <key>CFBundleExecutable</key><string>SolarWallpaper</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>LSUIElement</key><true/>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF
# 本机 macOS 26 上 codesign 对包根多余内容不只告警还退出非零（set -e 会在此掐断脚本，
# dist 已完整产出且签名已替换、open 实测正常）——降级为告警，保住「构建即成功」语义。
codesign --force --sign - "$APP" || \
    echo "warn: codesign 退出非零（包根多余 bundle 的已知告警，见上注释）"
echo "已生成 $APP"
