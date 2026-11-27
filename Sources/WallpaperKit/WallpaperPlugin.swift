import Foundation
import Metal

// MARK: - 时间模式与流速声明（各壁纸插件自主配置）

/// 单个时间选项：支持「模拟时钟倍率流逝」与「锁定经典时刻（如黄金日落定格，但海浪/运镜照常实时运动）」双语义。
public struct ClockOption: Equatable, Sendable {
    public enum Behavior: Equatable, Sendable {
        /// 模拟时钟按 `rate` 倍真实时间推进（1 = 真实时间，3600 = 1秒1小时，86400 = 1秒1天）
        case scaled(rate: Double)
        /// 锁定在固定展示时刻（光照/天体定格于最美瞬间，`realTime` 仍实时递增驱动海浪与运镜）
        case pinned(Date)
    }

    public let id: String
    public let title: String
    public let behavior: Behavior
    /// 选中该项时是否自动将省电档提升为 24fps 流畅档
    public let autoPromoteSmooth: Bool

    public init(id: String, title: String, behavior: Behavior, autoPromoteSmooth: Bool) {
        self.id = id
        self.title = title
        self.behavior = behavior
        self.autoPromoteSmooth = autoPromoteSmooth
    }
}

/// 壁纸插件的时间控制规格
public struct ClockSpec: Equatable, Sendable {
    public let submenuTitle: String
    public let options: [ClockOption]
    public let defaultOptionID: String

    public init(submenuTitle: String = "时间流速", options: [ClockOption], defaultOptionID: String) {
        precondition(!options.isEmpty, "ClockSpec 至少需要一个选项")
        self.submenuTitle = submenuTitle
        self.options = options
        self.defaultOptionID = defaultOptionID
    }

    public func option(for id: String?) -> ClockOption {
        if let id, let hit = options.first(where: { $0.id == id }) {
            return hit
        }
        return options.first(where: { $0.id == defaultOptionID }) ?? options[0]
    }
}

// MARK: - 壁纸专属配置式菜单声明

public struct MenuItemSpec {
    public let id: String
    public let title: String
    public let isChecked: () -> Bool
    public let action: () -> Void

    public init(id: String, title: String, isChecked: @escaping () -> Bool = { false }, action: @escaping () -> Void) {
        self.id = id
        self.title = title
        self.isChecked = isChecked
        self.action = action
    }
}

public struct MenuSection {
    public let submenuTitle: String?
    public let items: [MenuItemSpec]

    public init(submenuTitle: String? = nil, items: [MenuItemSpec]) {
        self.submenuTitle = submenuTitle
        self.items = items
    }
}

// MARK: - 壁纸插件协议

public enum PerformanceMode: String, Equatable, Sendable {
    case saver = "saver"
    case smooth = "smooth"
}

/// 所有壁纸/屏保场景的统一拔插接口。壳层（App 与 ScreenSaver）仅面向此协议编程，不感知具体壁纸实现。
public protocol WallpaperPlugin: AnyObject {
    /// 持久化唯一标识（如 `"solar"` / `"goldengate"`）
    var id: String { get }
    /// 菜单栏与切换列表中展示的名称
    var displayName: String { get }
    /// 菜单顶部标题文案（如 `"太阳系动态壁纸"` / `"金门日落动态壁纸"`）
    var headerTitle: String { get }
    /// 该壁纸首次使用时的推荐默认性能档（太阳系默认省电按需帧，海浪类壁纸默认 24fps 流畅）
    var defaultPerformanceMode: PerformanceMode { get }
    /// 时间模式菜单声明
    var clockSpec: ClockSpec { get }
    /// 壁纸独有扩展菜单组（切换壁纸时由 MenuRegistry 动态插拔）
    var extraMenuSections: [MenuSection] { get }

    /// 懒加载初始化 GPU 管线与贴图资源（幂等：已初始化则直接返回）
    func prepare(device: MTLDevice) throws

    /// 省电档下的下一帧等待秒数（`aspect` 为主窗口宽高比）
    func saverFrameInterval(simDate: Date, rate: Double, aspect: Double) -> TimeInterval

    /// 编码一帧画面到目标 `.rgba8Unorm` 纹理
    /// - Parameters:
    ///   - simDate: 当前模拟日历时刻（驱动太阳/天体/潮汐角度）
    ///   - realElapsed: 自启动以来的单调真实秒数
    ///   - rate: 当前模拟时钟倍率（1 = 真实/定格，3600 = 1s/1h，86400 = 1s/1d，供壁纸做延时摄影分级运动适配）
    ///   - target: 目标 `.rgba8Unorm` 渲染纹理
    func encodeFrame(simDate: Date, realElapsed: TimeInterval, rate: Double, to target: MTLTexture) throws -> MTLCommandBuffer
}

public extension WallpaperPlugin {
    func encodeFrame(simDate: Date, realElapsed: TimeInterval, to target: MTLTexture) throws -> MTLCommandBuffer {
        try encodeFrame(simDate: simDate, realElapsed: realElapsed, rate: 1.0, to: target)
    }
}

// MARK: - 跨进程屏保共享配置（config.json）

/// 壁纸 App 写入 `.saver/Contents/Resources/config.json`、屏保在 appex 沙盒内读取的配置结构。
public struct SaverSharedConfig: Codable, Equatable, Sendable {
    public var wallpaper: String
    public var timeMode: String
    /// 兼容 v1.0.3 旧字段
    public var timeScale: String?

    public init(wallpaper: String, timeMode: String) {
        self.wallpaper = wallpaper
        self.timeMode = timeMode
        self.timeScale = timeMode
    }

    public static var defaultSaverConfigURL: URL {
        FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Screen Savers/SolarSaver.saver/Contents/Resources/config.json")
    }

    public static func load(from url: URL) -> SaverSharedConfig {
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return SaverSharedConfig(wallpaper: "solar", timeMode: "day")
        }
        let wp = raw["wallpaper"] ?? "solar"
        let defaultMode: String
        switch wp {
        case "goldengate": defaultMode = "sunset"
        case "sonoma": defaultMode = "real"
        default: defaultMode = "day"
        }
        let mode = raw["timeMode"] ?? raw["timeScale"] ?? defaultMode
        return SaverSharedConfig(wallpaper: wp, timeMode: mode)
    }

    public func save(to url: URL = SaverSharedConfig.defaultSaverConfigURL) {
        let payload: [String: String] = [
            "wallpaper": wallpaper,
            "timeMode": timeMode,
            "timeScale": timeMode
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
