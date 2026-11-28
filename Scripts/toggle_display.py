#!/usr/bin/env python3
"""程序化触发 didChangeScreenParametersNotification：切换一个显示器分辨率再还原。

用途：复现/验证「屏幕重配置 → AppKit 显示配置回调 NSArray 过度释放 → SIGSEGV」崩溃。
切换用 kCGConfigureForAppOnly（脚本退出即还原），退出前再显式还原一次双保险。
运行中屏幕会短暂闪一下，属预期。

结果判读（2026-11-10 定案）：带 layer 的桌面层级窗口在「显示器数量变化」类事件必崩
（AppKit 26A434 bug，详见 WallpaperWindowManager.swift）；装了看门狗 LaunchAgent 后
本脚本的「存活 ✓」可能是看门狗 ≤1s 拉起的新实例——验证崩溃本身请临时
`launchctl bootout gui/$(id -u)/com.zhstudio.solarwallpaper.watchdog` 再跑。
另：显示器布局变化（镜像）用 CGConfigureDisplayMirrorOfDisplay 复现（见
docs/ 会话记录），比本脚本的分辨率切换更致命。

用法：python3 Scripts/toggle_display.py
"""
import subprocess
import sys
import time

import Quartz


def mode_size(m):
    return (Quartz.CGDisplayModeGetWidth(m), Quartz.CGDisplayModeGetHeight(m))


def find_toggle_target():
    """挑第一个有多余可选模式的显示器，返回 (display_id, alt_mode)。"""
    _, displays, _ = Quartz.CGGetActiveDisplayList(8, None, None)
    for d in displays:
        cur = Quartz.CGDisplayCurrentMode(d)
        cur_key = (cur["Width"], cur["Height"])
        modes = Quartz.CGDisplayCopyAllDisplayModes(d, None) or []
        for m in modes:
            if mode_size(m) != cur_key and mode_size(m)[1] > 500:
                return d, m, cur_key
    return None, None, None


def apply_mode(display, mode):
    _, cfg = Quartz.CGBeginDisplayConfiguration(None)
    Quartz.CGConfigureDisplayMode(cfg, display, mode)
    Quartz.CGCompleteDisplayConfiguration(cfg, Quartz.kCGConfigureForAppOnly)


def app_alive():
    return subprocess.run(["pgrep", "-x", "SolarWallpaper"],
                          capture_output=True).returncode == 0


def main():
    d, alt, cur_key = find_toggle_target()
    if d is None:
        print("无可切换的显示器模式，退出")
        return 1
    print(f"目标显示器 {hex(d)}: {cur_key[0]}x{cur_key[1]} → "
          f"{mode_size(alt)[0]}x{mode_size(alt)[1]}，4 秒后还原")
    apply_mode(d, alt)
    time.sleep(4)
    # 还原：重新找与初始尺寸一致的模式
    modes = Quartz.CGDisplayCopyAllDisplayModes(d, None) or []
    back = next((m for m in modes if mode_size(m) == cur_key), None)
    if back is not None:
        apply_mode(d, back)
    time.sleep(3)
    # 通知在主队列异步处理，再多等一拍
    time.sleep(2)
    alive = app_alive()
    print("SolarWallpaper: " + ("存活 ✓" if alive else "已崩溃 ✗"))
    return 0 if alive else 2


if __name__ == "__main__":
    sys.exit(main())
