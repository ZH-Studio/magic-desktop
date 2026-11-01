import AppKit

// AppKit 引导（原 @main SwiftUI 入口退场）。可执行目标里 main.swift 是唯一允许顶层
// 语句的文件，App.swift 只放类型声明，二者共存合法。
// delegate 用顶层常量持有：NSApplication.delegate 是弱引用，局部变量会在 runloop 前被释放。
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// 无 Dock 图标（LSUIElement 的运行时等价；裸二进制无 Info.plist 时全靠这一行，
// .app 形态下与 make-app.sh 的 LSUIElement 双保险）。
app.setActivationPolicy(.accessory)
app.run()
