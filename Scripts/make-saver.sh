#!/bin/bash
# 构建太阳系屏保 .saver bundle 并装到 ~/Library/Screen Savers/。
# 编译策略：swift build（SwiftPM，SolarSaver target 随主构建类型检查）→
# 链接四 target 的对象文件成 MH_BUNDLE。跨模块 import 由 SwiftPM 模块化
# 解决；Bundle.module 由 SolarSaverView.swift 的 shim 扩展提供（指向
# .saver 主 bundle），WallpaperRenderer 源码零改动。
#
# 实测定案（26A434，2026-11-18 spike）：
# - ad-hoc 签名必须：未签名 .saver 被系统屏保面板静默过滤（列表不出现）
# - 模块选择以 GUI 面板点选为权威（旧式 moduleDict defaults 非权威）
# - 引擎不接受命令行直跑（秒退 exit 0），验证用热角或面板预览
# - Swift stdlib 动态链接 + rpath /usr/lib/swift（-static-stdlib 已移除）
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE="SolarSaver.saver"
OUT="dist/$BUNDLE"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"

TOOLCHAINS=swift swift build -c release

BUILDDIR=$(find .build -maxdepth 2 -type d -name release | head -1)
OBJS=$(find "$BUILDDIR"/{EphemerisKit,SceneMapper,WallpaperRenderer,SolarSaver}.build -name '*.o')

swiftc \
    -Xlinker -bundle \
    -Xlinker -rpath -Xlinker /usr/lib/swift \
    -framework AppKit -framework Metal -framework QuartzCore -framework ScreenSaver \
    $OBJS \
    -o "$OUT/Contents/MacOS/SolarSaver"

# 贴图拍平拷入（对应 SwiftPM .process 行为；Bundle.module shim 在主 bundle 根查找）
cp Sources/WallpaperRenderer/Resources/textures/*.astc "$OUT/Contents/Resources/"
cp Sources/WallpaperRenderer/Resources/textures/2k_saturn_ring.png "$OUT/Contents/Resources/"
cp Sources/WallpaperRenderer/Resources/textures/ATTRIBUTION.md "$OUT/Contents/Resources/"

# config.json（屏保读的唯一沙盒可读通道，壁纸 App 写入）：重装保留 + 缺省补 day
SAVERCFG="$HOME/Library/Screen Savers/$BUNDLE/Contents/Resources/config.json"
if [ -f "$SAVERCFG" ]; then
    cp "$SAVERCFG" "$OUT/Contents/Resources/config.json"
else
    printf '{"timeScale":"day"}' > "$OUT/Contents/Resources/config.json"
fi

cat > "$OUT/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
    <key>CFBundleExecutable</key><string>SolarSaver</string>
    <key>CFBundleIdentifier</key><string>com.zoyanhui.solarsaver</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>SolarSaver</string>
    <key>CFBundlePackageType</key><string>BNDL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>NSPrincipalClass</key><string>SolarSaverView</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$OUT"

install -d "$HOME/Library/Screen Savers"
rm -rf "$HOME/Library/Screen Savers/$BUNDLE"
cp -R "$OUT" "$HOME/Library/Screen Savers/$BUNDLE"

# 杀缓存的屏保宿主：26 上第三方 .saver 跑在常驻的 legacyScreenSaver.appex 进程里，
# 该进程对已加载的 bundle 不做失效检测——重装后必须杀掉才加载新版（系统按需自动重启）
pkill -f legacyScreenSaver.appex 2>/dev/null || true

echo "已构建并安装：$OUT → ~/Library/Screen Savers/$BUNDLE"
echo "  激活：系统设置 → 屏幕保护程序 → 点选 SolarSaver，或热角/空闲触发"

echo "已构建并安装：$OUT → ~/Library/Screen Savers/$BUNDLE"
echo "  激活：系统设置 → 屏幕保护程序 → 点选 SolarSaver，或热角/空闲触发"
