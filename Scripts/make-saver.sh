#!/bin/bash
# 编译屏保 spike 并组装 .saver bundle，装到 ~/Library/Screen Savers/。
# spike 阶段 swiftc 直接单文件编译（-bundle 产 MH_BUNDLE，屏保引擎用
# CFBundle 机制加载），不进 SwiftPM——三模块接入是正式立项的事。
#
# Swift stdlib 动态链接 + rpath 指向系统 Swift runtime：屏保运行在系统的
# ScreenSaverEngine 进程里，-static-stdlib 在 Apple 平台已被移除。
#
# 实测定案（26A434，2026-11-18）：
# - ad-hoc 签名是必须步骤：未签名 .saver 被系统屏保面板静默过滤（列表不出现）
# - 模块选择以 GUI 面板点选为权威（旧式 moduleDict defaults 非权威存储）
# - 引擎不接受命令行直跑（秒退 exit 0），验证用热角或面板预览触发
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE="SolarSaver.saver"
OUT="dist/$BUNDLE"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"

swiftc \
    -O \
    -Xlinker -bundle \
    -Xlinker -rpath -Xlinker /usr/lib/swift \
    -framework AppKit -framework Metal -framework QuartzCore -framework ScreenSaver \
    spike/SolarSaverView.swift \
    -o "$OUT/Contents/MacOS/SolarSaver"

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
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>NSPrincipalClass</key><string>SolarSaverView</string>
</dict>
</plist>
EOF

install -d "$HOME/Library/Screen Savers"
rm -rf "$HOME/Library/Screen Savers/$BUNDLE"
codesign --force --deep --sign - "$OUT"
cp -R "$OUT" "$HOME/Library/Screen Savers/$BUNDLE"

echo "已组装并安装：$OUT → ~/Library/Screen Savers/$BUNDLE"
echo "激活方式：open -a ScreenSaverEngine（或系统设置选择 SolarSaver 后等空闲）"
