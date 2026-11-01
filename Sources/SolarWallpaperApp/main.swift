import AppKit
import SceneMapper
import WallpaperRenderer

// 临时冒烟入口（Task 14 将重写为常驻菜单栏 App）：
// 起壁纸窗 → 每窗立即渲一帧真实快照 → 8 秒后 exit(0)。
// 运行期间桌面会真的被太阳系壁纸盖住 8 秒——这是预期的真实验证（配合 python Quartz 窗口层级探测）。

let app = NSApplication.shared
let delegate = Bootstrap()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

final class Bootstrap: NSObject, NSApplicationDelegate {
    /// 必须持有控制器：否则 applicationDidFinishLaunching 返回后控制器释放 → deinit 移除 KVO、窗口关闭
    private var controller: WallpaperWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let renderer = MetalRenderer() else { print("Metal 不可用"); exit(1) }
        let controller = WallpaperWindowController(renderer: renderer)
        controller.rebuild()
        self.controller = controller
        print("smoke: \(controller.windows.count) 个壁纸窗已上屏")

        let mapper = SceneMapper()
        let drawAll = { (tag: String) in
            var drawn = 0
            for window in controller.windows {
                guard let v = window.contentView as? WallpaperMetalView else { continue }
                let snapshot = mapper.snapshot(date: Date(),
                                               aspect: window.frame.width / window.frame.height)
                if v.drawSnapshot(snapshot) { drawn += 1 }
            }
            print("smoke[\(tag)]: 呈现帧 \(drawn)/\(controller.windows.count)")
        }
        drawAll("launch")   // 立即渲染一帧真实快照到所有窗口
        // 窗口经 window server 真正上屏可能晚于首个 drawable → 1.5s 补一帧兜底
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { drawAll("retry") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { exit(0) }
    }
}
