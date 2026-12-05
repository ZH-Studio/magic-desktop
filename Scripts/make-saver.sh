#!/bin/bash
# 构建多壁纸动态屏保 .saver bundle（含太阳系 + 金门海岸 + 索诺玛天际三插件）并安装到 ~/Library/Screen Savers/。
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE="SolarSaver.saver"
OUT="dist/$BUNDLE"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"

# 兼容 Xcode 16+ 默认工具链与旧版 Xcode + Swift.org 6.0 工具链
if [ -z "${TOOLCHAINS:-}" ] && ! swift --version 2>/dev/null | grep -qE "Swift version [6-9]\."; then
    if TOOLCHAINS=swift swift --version 2>/dev/null | grep -qE "Swift version [6-9]\."; then
        export TOOLCHAINS=swift
    fi
fi

swift build -c release

BUILDDIR=$(find .build -maxdepth 2 -type d -name release | head -1)
OBJS=$(find \
    "$BUILDDIR"/WallpaperKit.build \
    "$BUILDDIR"/EphemerisKit.build \
    "$BUILDDIR"/SceneMapper.build \
    "$BUILDDIR"/WallpaperRenderer.build \
    "$BUILDDIR"/SolarSystemPlugin.build \
    "$BUILDDIR"/GoldenGateCore.build \
    "$BUILDDIR"/GoldenGateGeometry.build \
    "$BUILDDIR"/GoldenGateRenderer.build \
    "$BUILDDIR"/GoldenGatePlugin.build \
    "$BUILDDIR"/SonomaHorizonCore.build \
    "$BUILDDIR"/SonomaHorizonGeometry.build \
    "$BUILDDIR"/SonomaHorizonRenderer.build \
    "$BUILDDIR"/SonomaHorizonPlugin.build \
    "$BUILDDIR"/SolarSaver.build \
    -name '*.o')

swiftc \
    -Xlinker -bundle \
    -Xlinker -rpath -Xlinker /usr/lib/swift \
    -framework AppKit -framework Metal -framework QuartzCore -framework ScreenSaver -framework IOSurface \
    $OBJS \
    -o "$OUT/Contents/MacOS/SolarSaver"

# 拍平拷入太阳系、金门海岸与索诺玛天际三套壁纸的全部 ASTC / PNG 贴图资源（SolarSaverView 显式传入主 bundle）
cp Sources/SolarSystem/WallpaperRenderer/Resources/textures/*.astc "$OUT/Contents/Resources/"
cp Sources/SolarSystem/WallpaperRenderer/Resources/textures/2k_saturn_ring.png "$OUT/Contents/Resources/"
cp Sources/SolarSystem/WallpaperRenderer/Resources/textures/ATTRIBUTION.md "$OUT/Contents/Resources/"
cp Sources/GoldenGate/GoldenGateRenderer/Resources/textures/*.astc "$OUT/Contents/Resources/"
cp Sources/SonomaHorizon/SonomaHorizonRenderer/Resources/textures/*.astc "$OUT/Contents/Resources/"

# 保留已有 config.json（记录当前选中的壁纸与时间模式），缺省初始化为太阳系 1秒=1天
SAVERCFG="$HOME/Library/Screen Savers/$BUNDLE/Contents/Resources/config.json"
if [ -f "$SAVERCFG" ]; then
    cp "$SAVERCFG" "$OUT/Contents/Resources/config.json"
else
    printf '{"wallpaper":"solar","timeMode":"day","timeScale":"day"}' > "$OUT/Contents/Resources/config.json"
fi

cat > "$OUT/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
    <key>CFBundleExecutable</key><string>SolarSaver</string>
    <key>CFBundleIdentifier</key><string>com.zhstudio.solarsaver</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>SolarSaver</string>
    <key>CFBundlePackageType</key><string>BNDL</string>
    <key>CFBundleShortVersionString</key><string>1.2.1</string>
    <key>CFBundleVersion</key><string>4</string>
    <key>NSHumanReadableCopyright</key><string>Copyright © 2026 ZH-Studio. Licensed under Apache-2.0 with ZH-Studio Additional Terms (noncommercial use only).</string>
    <key>NSPrincipalClass</key><string>SolarSaverView</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$OUT"

install -d "$HOME/Library/Screen Savers"
rm -rf "$HOME/Library/Screen Savers/$BUNDLE"
cp -R "$OUT" "$HOME/Library/Screen Savers/$BUNDLE"

pkill -f legacyScreenSaver.appex 2>/dev/null || true

echo "已构建并安装：$OUT → ~/Library/Screen Savers/$BUNDLE (v1.2.1)"
