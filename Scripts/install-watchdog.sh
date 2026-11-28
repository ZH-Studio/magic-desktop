#!/bin/bash
# SolarWallpaper 看门狗 LaunchAgent：崩溃（非正常退出）后自动拉起。
#
# 为什么需要：macOS 26A434 AppKit/WindowServer bug——带 layer 的桌面层级窗口在
# 「显示器移除」类事件（合盖/拔屏/镜像合并）中被搬移时内部 NSArray 过度释放
# SIGSEGV（2026-11-10 二分定案，见 WallpaperWindowManager.swift 类注释）。观察者层
# 无解，去层化渲染在 backlog；本脚本以 KeepAlive.Crashed 兜底：崩溃后 launchd 秒级
# 重启，用户只在恰好看屏幕的瞬间可能见到 1-2s 壁纸黑闪。
#
# KeepAlive 用 {Crashed=true} 而非 true：用户菜单栏「退出」是正常退出（exit 0），
# 不被复活——看门狗只管意外死亡。ThrottleInterval=10：连续崩溃（如显示器持续
# 折腾）下限速至 10s 一次，不刷日志。
#
# ProcessType 必须 Interactive（2026-11-10 实测定案）：用 Background 会让 launchd
# 把进程 QoS 压到后台档，Timer 唤醒被系统合并到 ~10Hz——smooth 档 24fps 直接掉到
# 8fps（前台直跑同二进制 41.7ms 完美 24fps，launchd Background 拉起 125ms）。
# 壁纸常驻前台显示，Interactive 语义本就正确。
#
# 用法：
#   安装/更新守护：./Scripts/install-watchdog.sh [app-bundle-路径]
#   卸载/回退守护：./Scripts/install-watchdog.sh --uninstall
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LABEL="com.zhstudio.solarwallpaper.watchdog"
LEGACY_LABEL="com.zoyanhui.solarwallpaper.watchdog"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LEGACY_PLIST="$HOME/Library/LaunchAgents/$LEGACY_LABEL.plist"

cleanup_legacy_watchdog() {
    if [ -f "$LEGACY_PLIST" ] || launchctl print "gui/$(id -u)/$LEGACY_LABEL" >/dev/null 2>&1; then
        launchctl bootout "gui/$(id -u)/$LEGACY_LABEL" 2>/dev/null || true
        rm -f "$LEGACY_PLIST"
    fi
}

case "${1:-}" in
    -h|--help|help)
        cat <<EOF
用法: $(basename "$0") [选项 | app-bundle-路径]

  $(basename "$0") [路径]        注册/更新 launchd 看门狗守护并开机自启（默认查找 /Applications/SolarWallpaper.app）
  $(basename "$0") --uninstall   卸载看门狗守护、停止托管进程并移除 LaunchAgent plist（保留应用本体）
  $(basename "$0") --help        显示本帮助说明
EOF
        exit 0
        ;;
    -u|--uninstall|uninstall|remove|--remove)
        cleanup_legacy_watchdog
        launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
        rm -f "$PLIST"
        echo "已卸载看门狗守护并移除配置：$PLIST"
        echo "  （应用本体未删除，后续可按需手动启动或删除 /Applications/SolarWallpaper.app）"
        exit 0
        ;;
esac

if [ $# -ge 1 ]; then
    APP_PATH="$1"
elif [ -d "/Applications/SolarWallpaper.app" ]; then
    APP_PATH="/Applications/SolarWallpaper.app"
elif [ -d "$SCRIPT_DIR/SolarWallpaper.app" ]; then
    APP_PATH="$SCRIPT_DIR/SolarWallpaper.app"
else
    APP_PATH="$SCRIPT_DIR/../dist/SolarWallpaper.app"
fi

APP_PATH="$(cd "$APP_PATH" && pwd)"
EXEC="$APP_PATH/Contents/MacOS/SolarWallpaper"

[ -x "$EXEC" ] || { echo "找不到可执行文件：$EXEC" >&2; exit 1; }

mkdir -p "$(dirname "$PLIST")"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$EXEC</string>
    </array>
    <key>KeepAlive</key>
    <dict>
        <key>Crashed</key><true/>
    </dict>
    <key>ThrottleInterval</key><integer>10</integer>
    <key>RunAtLoad</key><true/>
    <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
EOF

# 卸载旧实例（含旧版域名迁移与幂等重装）再加载；注册持久化（登录自动生效，替代 SMAppService）
cleanup_legacy_watchdog
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "看门狗已安装：$PLIST"
echo "  监管对象：$EXEC"
echo "  行为：崩溃后 ≤10s 自动拉起；正常退出（菜单栏「退出」）不复活"
