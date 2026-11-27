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

    /// 切换时间选项：
    /// - 切到「真实时间」（`rate == 1.0`）：立即回到当前系统真实时刻 `realNow`；
    /// - 从定格态切到倍速流逝态：以 `realNow` 起步开始快进；
    /// - 在不同快进倍率之间切换（如 `3600x <-> 86400x`）或从真实时间进入快进：保留当前模拟时刻连续推进不跳变。
    public func selectOption(_ newOption: ClockOption, at realNow: Date = Date()) {
        let previousBehavior = currentOption.behavior
        let currentSim = simulatedDate(at: realNow)
        currentOption = newOption
        realAnchor = realNow
        switch newOption.behavior {
        case .pinned(let d):
            simAnchor = d
        case .scaled(let newRate):
            if abs(newRate - 1.0) < 1e-9 {
                simAnchor = realNow
            } else if case .pinned = previousBehavior {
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
