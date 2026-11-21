import Foundation

/// 模拟时钟与多源暂停调度状态机：
/// - 支持 `scaled(rate)`（连续重锚：切换流速瞬间画面不跳变）与 `pinned(date)`（定格特定太阳时刻，同时 `realElapsed` 照常走动驱动海浪/运镜）。
public final class SimulationClock {
    public enum PauseReason: Hashable {
        case occluded
        case screenSleep
        case manual
        case hidden
    }

    private var simAnchor: Date
    private var realAnchor: Date
    private let bootRealDate: Date
    public private(set) var currentOption: ClockOption
    public private(set) var pauseReasons: Set<PauseReason> = []
    public private(set) var mode: PerformanceMode = .saver

    public var isPaused: Bool { !pauseReasons.isEmpty }

    public init(initialOption: ClockOption, now: Date = Date()) {
        self.currentOption = initialOption
        self.bootRealDate = now
        self.realAnchor = now
        switch initialOption.behavior {
        case .scaled:
            self.simAnchor = now
        case .pinned(let pinnedDate):
            self.simAnchor = pinnedDate
        }
    }

    /// 当前模拟时刻
    public func simulatedDate(at realNow: Date = Date()) -> Date {
        switch currentOption.behavior {
        case .scaled(let rate):
            return simAnchor.addingTimeInterval(realNow.timeIntervalSince(realAnchor) * rate)
        case .pinned(let pinnedDate):
            return pinnedDate
        }
    }

    /// 单调递增的真实流逝秒数（驱动波浪/镜头推进等物理时间动画）
    public func realElapsed(at realNow: Date = Date()) -> TimeInterval {
        max(0, realNow.timeIntervalSince(bootRealDate))
    }

    /// 当前等效倍率（定格模式下返回 1.0）
    public var effectiveRate: Double {
        switch currentOption.behavior {
        case .scaled(let rate): return rate
        case .pinned: return 1.0
        }
    }

    /// 切换时间选项：若从流逝态切到另一流逝态，先以当前模拟时刻重锚保持连续；若从定格态切回真实时间，锚定到真实当前时刻。
    public func selectOption(_ newOption: ClockOption, at realNow: Date = Date()) {
        let previousBehavior = currentOption.behavior
        let currentSim = simulatedDate(at: realNow)
        currentOption = newOption
        realAnchor = realNow
        switch newOption.behavior {
        case .pinned(let d):
            simAnchor = d
        case .scaled:
            if case .pinned = previousBehavior {
                simAnchor = realNow
            } else {
                simAnchor = currentSim
            }
        }
    }

    /// 切换壁纸插件时重置时钟选项
    public func resetForPlugin(option: ClockOption, mode: PerformanceMode, at realNow: Date = Date()) {
        self.currentOption = option
        self.mode = mode
        self.realAnchor = realNow
        switch option.behavior {
        case .scaled:
            self.simAnchor = realNow
        case .pinned(let d):
            self.simAnchor = d
        }
    }

    public func pause(reason: PauseReason) { pauseReasons.insert(reason) }
    public func resume(reason: PauseReason) { pauseReasons.remove(reason) }
    public func setMode(_ newMode: PerformanceMode) { mode = newMode }
}
