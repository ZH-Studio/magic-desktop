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

# 拷入所有壁纸渲染插件的 SwiftPM 资源 bundle 至标准 Contents/Resources/ 目录（满足 codesign 严格签名规范）
cp -R .build/release/SolarWallpaper_WallpaperRenderer.bundle "$APP/Contents/Resources/SolarWallpaper_WallpaperRenderer.bundle"
cp -R .build/release/SolarWallpaper_GoldenGateRenderer.bundle "$APP/Contents/Resources/SolarWallpaper_GoldenGateRenderer.bundle"
cp -R .build/release/SolarWallpaper_SonomaHorizonRenderer.bundle "$APP/Contents/Resources/SolarWallpaper_SonomaHorizonRenderer.bundle"
cp Sources/SolarSystem/WallpaperRenderer/Resources/textures/ATTRIBUTION.md "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>SolarWallpaper</string>
    <key>CFBundleIdentifier</key><string>com.zhstudio.solarwallpaper</string>
    <key>CFBundleExecutable</key><string>SolarWallpaper</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>4</string>
    <key>CFBundleShortVersionString</key><string>1.2.1</string>
    <key>NSHumanReadableCopyright</key><string>Copyright © 2026 ZH-Studio. Licensed under Apache-2.0 with ZH-Studio Additional Terms (noncommercial use only).</string>
    <key>LSUIElement</key><true/>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP"
echo "已生成并完成签名 $APP (v1.2.1，Identifier=com.zhstudio.solarwallpaper)"
