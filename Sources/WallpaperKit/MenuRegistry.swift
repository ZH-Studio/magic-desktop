import AppKit

/// 配置式菜单构建器：根据已注册的 `[WallpaperPlugin]` 与当前激活插件的 `ClockSpec` / `extraMenuSections`
/// 动态生成状态栏菜单。切换壁纸后重新构建插件相关区段，公用控制项保持统一体验。
public final class MenuRegistry: NSObject {
    public struct Actions {
        public var onSelectWallpaper: (String) -> Void
        public var onTogglePause: () -> Void
        public var onSelectMode: (PerformanceMode) -> Void
        public var onSelectClockOption: (String) -> Void
        public var onToggleLogin: () -> Void
        public var onToggleScreenSaver: () -> Void
        public var onQuit: () -> Void

        public init(
            onSelectWallpaper: @escaping (String) -> Void,
            onTogglePause: @escaping () -> Void,
            onSelectMode: @escaping (PerformanceMode) -> Void,
            onSelectClockOption: @escaping (String) -> Void,
            onToggleLogin: @escaping () -> Void,
            onToggleScreenSaver: @escaping () -> Void,
            onQuit: @escaping () -> Void
        ) {
            self.onSelectWallpaper = onSelectWallpaper
            self.onTogglePause = onTogglePause
            self.onSelectMode = onSelectMode
            self.onSelectClockOption = onSelectClockOption
            self.onToggleLogin = onToggleLogin
            self.onToggleScreenSaver = onToggleScreenSaver
            self.onQuit = onQuit
        }
    }

    public struct StateSnapshot {
        public var activePluginID: String
        public var isPaused: Bool
        public var mode: PerformanceMode
        public var activeClockOptionID: String
        public var isLoginEnabled: Bool
        public var isSaverActive: Bool

        public init(
            activePluginID: String,
            isPaused: Bool,
            mode: PerformanceMode,
            activeClockOptionID: String,
            isLoginEnabled: Bool,
            isSaverActive: Bool
        ) {
            self.activePluginID = activePluginID
            self.isPaused = isPaused
            self.mode = mode
            self.activeClockOptionID = activeClockOptionID
            self.isLoginEnabled = isLoginEnabled
            self.isSaverActive = isSaverActive
        }
    }

    private let plugins: [WallpaperPlugin]
    private let actions: Actions
    private var customActionHandlers: [Int: () -> Void] = [:]

    public init(plugins: [WallpaperPlugin], actions: Actions) {
        self.plugins = plugins
        self.actions = actions
        super.init()
    }

    /// 原地重建 `NSMenu` 的所有条目，支持在壁纸切换或 `menuNeedsUpdate` 时直接刷新
    public func populate(menu m: NSMenu, state: StateSnapshot) {
        m.removeAllItems()
        customActionHandlers.removeAll()

        guard let active = plugins.first(where: { $0.id == state.activePluginID }) ?? plugins.first else {
            return
        }

        // 1. 顶部当前壁纸标题
        let header = NSMenuItem(title: active.headerTitle, action: nil, keyEquivalent: "")
        header.isEnabled = false
        m.addItem(header)

        // 2. 切换壁纸子菜单（多于 1 个壁纸时展示）
        if plugins.count > 1 {
            let wpSub = NSMenu(title: "切换壁纸")
            for (idx, plugin) in plugins.enumerated() {
                let it = NSMenuItem(title: plugin.displayName, action: #selector(handlePickWallpaper(_:)), keyEquivalent: "")
                it.target = self
                it.tag = idx
                it.state = (plugin.id == active.id) ? .on : .off
                wpSub.addItem(it)
            }
            let wpItem = NSMenuItem(title: "切换壁纸", action: nil, keyEquivalent: "")
            wpItem.submenu = wpSub
            m.addItem(wpItem)
        }

        m.addItem(.separator())

        // 3. 暂停 & 性能档（公用）
        let pauseItem = NSMenuItem(title: "暂停", action: #selector(handleTogglePause), keyEquivalent: "p")
        pauseItem.target = self
        pauseItem.state = state.isPaused ? .on : .off
        m.addItem(pauseItem)

        let modeMenu = NSMenu(title: "性能档")
        let saver = NSMenuItem(title: "省电（按需帧）", action: #selector(handlePickMode(_:)), keyEquivalent: "")
        saver.target = self
        saver.tag = 0
        saver.state = (state.mode == .saver) ? .on : .off
        let smooth = NSMenuItem(title: "流畅（24fps 观赏）", action: #selector(handlePickMode(_:)), keyEquivalent: "")
        smooth.target = self
        smooth.tag = 1
        smooth.state = (state.mode == .smooth) ? .on : .off
        modeMenu.addItem(saver)
        modeMenu.addItem(smooth)
        let modeItem = NSMenuItem(title: "性能档", action: nil, keyEquivalent: "")
        modeItem.submenu = modeMenu
        m.addItem(modeItem)

        // 4. 当前壁纸声明的时间模式菜单
        let clockSpec = active.clockSpec
        let clockMenu = NSMenu(title: clockSpec.submenuTitle)
        for (idx, opt) in clockSpec.options.enumerated() {
            let it = NSMenuItem(title: opt.title, action: #selector(handlePickClock(_:)), keyEquivalent: "")
            it.target = self
            it.tag = idx
            it.representedObject = opt.id
            it.state = (opt.id == state.activeClockOptionID) ? .on : .off
            clockMenu.addItem(it)
        }
        let clockItem = NSMenuItem(title: clockSpec.submenuTitle, action: nil, keyEquivalent: "")
        clockItem.submenu = clockMenu
        m.addItem(clockItem)

        // 5. 当前壁纸专属菜单区（配置式插拔）
        var nextCustomTag = 1000
        for section in active.extraMenuSections where !section.items.isEmpty {
            if let subTitle = section.submenuTitle {
                let sub = NSMenu(title: subTitle)
                for spec in section.items {
                    let it = makeCustomItem(spec: spec, tag: nextCustomTag)
                    nextCustomTag += 1
                    sub.addItem(it)
                }
                let parent = NSMenuItem(title: subTitle, action: nil, keyEquivalent: "")
                parent.submenu = sub
                m.addItem(parent)
            } else {
                m.addItem(.separator())
                for spec in section.items {
                    let it = makeCustomItem(spec: spec, tag: nextCustomTag)
                    nextCustomTag += 1
                    m.addItem(it)
                }
            }
        }

        m.addItem(.separator())

        // 6. 系统集成与退出（公用）
        let loginItem = NSMenuItem(title: "登录时启动", action: #selector(handleToggleLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = state.isLoginEnabled ? .on : .off
        m.addItem(loginItem)

        let saverTitle = state.isSaverActive ? "取消设置为屏保" : "设置为屏保"
        let saverItem = NSMenuItem(title: saverTitle, action: #selector(handleToggleSaver), keyEquivalent: "")
        saverItem.target = self
        m.addItem(saverItem)

        m.addItem(.separator())

        let quit = NSMenuItem(title: "退出", action: #selector(handleQuit), keyEquivalent: "q")
        quit.target = self
        m.addItem(quit)
    }

    private func makeCustomItem(spec: MenuItemSpec, tag: Int) -> NSMenuItem {
        let it = NSMenuItem(title: spec.title, action: #selector(handleCustomAction(_:)), keyEquivalent: "")
        it.target = self
        it.tag = tag
        it.state = spec.isChecked() ? .on : .off
        customActionHandlers[tag] = spec.action
        return it
    }

    @objc private func handlePickWallpaper(_ sender: NSMenuItem) {
        guard sender.tag >= 0, sender.tag < plugins.count else { return }
        actions.onSelectWallpaper(plugins[sender.tag].id)
    }

    @objc private func handleTogglePause() { actions.onTogglePause() }

    @objc private func handlePickMode(_ sender: NSMenuItem) {
        actions.onSelectMode(sender.tag == 1 ? .smooth : .saver)
    }

    @objc private func handlePickClock(_ sender: NSMenuItem) {
        guard let optID = sender.representedObject as? String else { return }
        actions.onSelectClockOption(optID)
    }

    @objc private func handleToggleLogin() { actions.onToggleLogin() }
    @objc private func handleToggleSaver() { actions.onToggleScreenSaver() }
    @objc private func handleQuit() { actions.onQuit() }

    @objc private func handleCustomAction(_ sender: NSMenuItem) {
        customActionHandlers[sender.tag]?()
    }
}
