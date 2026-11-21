import AppKit
import CoreGraphics
import Foundation

/// 智能桌面遮挡检测器：
/// 绕开 macOS 26 上对桌面层级窗口失效且易崩溃的 `NSWindow.occlusionState` KVO，
/// 直接查询 WindowServer 当前在屏不透明前景窗口几何矩形：当所有显示器的有效工作区均被大型窗口（全屏 App 或最大化窗口）覆盖 ≥95% 时，
/// 判定桌面完全不可见，触发 0fps 零功耗休眠；Space 切换或前台应用切换时立即重检恢复。
public enum DesktopOcclusionMonitor {

    /// 判断给定屏幕工作区集合是否全部被给定的前景窗口矩形列表遮挡（纯函数，支持单元测试直接注入验证）
    public static func areAllScreensCovered(
        screenVisibleFrames: [CGRect],
        onScreenWindowBounds: [CGRect],
        coverageThreshold: CGFloat = 0.95
    ) -> Bool {
        guard !screenVisibleFrames.isEmpty else { return false }
        for screenRect in screenVisibleFrames {
            let screenArea = screenRect.width * screenRect.height
            guard screenArea > 1.0 else { continue }

            var covered = false
            for winRect in onScreenWindowBounds {
                let inter = screenRect.intersection(winRect)
                if !inter.isNull {
                    let ratio = (inter.width * inter.height) / screenArea
                    if ratio >= coverageThreshold {
                        covered = true
                        break
                    }
                }
            }
            if !covered {
                return false
            }
        }
        return true
    }

    /// 查询当前 macOS WindowServer 实时状态，判断所有显示器桌面是否均被前景不透明大窗口完全遮挡
    public static func isDesktopCompletelyOccluded() -> Bool {
        let screens = NSScreen.screens
        guard !screens.isEmpty,
              let primaryHeight = screens.first?.frame.height else {
            return false
        }

        // AppKit NSScreen 采用左下角原点，而 CGWindowList 采用主屏左上角原点，在此做精确坐标系对齐：
        let cgScreenFrames: [CGRect] = screens.map { scr in
            let vf = scr.visibleFrame
            let cgY = primaryHeight - (vf.origin.y + vf.height)
            return CGRect(x: vf.origin.x, y: cgY, width: vf.width, height: vf.height)
        }

        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return false
        }

        let myPID = ProcessInfo.processInfo.processProcessIdentifier
        var opaqueForegroundRects: [CGRect] = []
        opaqueForegroundRects.reserveCapacity(16)

        for entry in infoList {
            if let ownerPID = entry[kCGWindowOwnerPID as String] as? Int32, ownerPID == myPID {
                continue
            }
            guard let layer = entry[kCGWindowLayer as String] as? Int,
                  layer >= 0, layer < 24 else {
                // 仅统计正常应用窗口层与全屏窗口（排除桌面层 <0 及菜单栏/通知浮层 >=24）
                continue
            }
            let alpha = (entry[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha >= 0.96 else { continue }

            if let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: boundsDict),
               rect.width >= 600, rect.height >= 400 {
                opaqueForegroundRects.append(rect)
            }
        }

        return areAllScreensCovered(screenVisibleFrames: cgScreenFrames, onScreenWindowBounds: opaqueForegroundRects)
    }
}

private extension ProcessInfo {
    var processProcessIdentifier: Int32 { processIdentifier }
}
