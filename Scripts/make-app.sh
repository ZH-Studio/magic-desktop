#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="dist/SolarWallpaper.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# 兼容 Xcode 16+ 默认工具链与旧版 Xcode + Swift.org 6.0 工具链
if [ -z "${TOOLCHAINS:-}" ] && ! swift --version 2>/dev/null | grep -qE "Swift version [6-9]\."; then
    if TOOLCHAINS=swift swift --version 2>/dev/null | grep -qE "Swift version [6-9]\."; then
        export TOOLCHAINS=swift
    fi
fi

swift build -c release
cp .build/release/SolarWallpaperApp "$APP/Contents/MacOS/SolarWallpaper"

# 拷入所有壁纸渲染插件的 SwiftPM 资源 bundle（包根自包含布局）
cp -R .build/release/SolarWallpaper_WallpaperRenderer.bundle "$APP/SolarWallpaper_WallpaperRenderer.bundle"
cp -R .build/release/SolarWallpaper_GoldenGateRenderer.bundle "$APP/SolarWallpaper_GoldenGateRenderer.bundle"
cp -R .build/release/SolarWallpaper_SonomaHorizonRenderer.bundle "$APP/SolarWallpaper_SonomaHorizonRenderer.bundle"
cp Sources/SolarSystem/WallpaperRenderer/Resources/textures/ATTRIBUTION.md "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>SolarWallpaper</string>
    <key>CFBundleIdentifier</key><string>com.zoyanhui.solarwallpaper</string>
    <key>CFBundleExecutable</key><string>SolarWallpaper</string>
    <key>CFBundleVersion</key><string>3</string>
    <key>CFBundleShortVersionString</key><string>1.2.0</string>
    <key>NSHumanReadableCopyright</key><string>Copyright © 2026 zoyanhui. Licensed under Apache-2.0.</string>
    <key>LSUIElement</key><true/>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

codesign --force --sign - "$APP" || \
    echo "warn: codesign 退出非零（包根多余 bundle 的已知告警）"
echo "已生成 $APP (v1.2.0，含太阳系 + 金门海岸 + 索诺玛天际三壁纸)"
