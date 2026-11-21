import Foundation

/// 帧调度器（Task 13）：按需渲染的「下一帧时刻」计算 + 多源暂停状态机。
///
/// 纯逻辑、无 AppKit——放 SceneMapper 模块以便无头测试；驱动侧（App 层）在 Task 14 接线。
///
/// Sendable 说明：有意不声明。本类带可变状态（pauseReasons / mode），按契约仅限主线程访问
/// （暂停源——occlusion KVO、屏幕睡眠通知、手动开关——全部在主线程到达）。包为 Swift 5 语言
/// 模式（minimal 并发检查），编译器不要求 Sendable；标 @unchecked 会向跨线程使用虚假背书，
/// 掩盖契约。若未来升级 strict concurrency，应由驱动方在主线程持有并以 actor 隔离重构。
public final class FrameScheduler {
    /// 暂停来源：多源可叠加（Set 语义，任一在即暂停）。
    /// occluded = 任一壁纸窗被全屏 App 遮挡；screenSleep = 显示器睡眠；
    /// hidden = 壁纸窗全部不可见；manual = 用户/系统手动暂停。
    public enum PauseReason: Hashable { case occluded, screenSleep, manual, hidden }

    /// saver = 平时按需慢速帧；smooth = 高频连续帧（预览/过渡动画等场景）。
    public enum Mode: Equatable, Sendable { case saver, smooth }

    var pauseReasons: Set<PauseReason> = []
    public var paused: Bool { !pauseReasons.isEmpty }
    public private(set) var mode: Mode = .saver

    public init() {}

    /// 天体累计位移 ≥0.25px 的最早时刻（秒）；clamp [2, 60]（spec §5）。
    /// - Parameter pxPerDay: 场景中最快天体的视觉角速度（px/天，SceneSnapshot.maxVisualAngularSpeed）。
    ///   位移阈值 0.25px ≪ 单像素 → 相邻两帧视觉上不可分辨（亚像素级时间离散化）。
    ///   下限 2s 防御极速下的忙轮询；上限 60s 保证最大间隔下画面仍是「活」的（时钟/历算漂移可容忍）。
    ///   实测量级：真实场景最快为木卫一 ≈64 px/天 → 自然间隔 ≈338s，恒触 60s 上限；
    ///   公式本体只在速度 >360 px/天（0.25×86400/60）时才产出 <60s 的动态值。
    public static func renderInterval(maxVisualAngularSpeed pxPerDay: Double) -> TimeInterval {
        guard pxPerDay > 0 else { return 60 }
        let t = 0.25 / pxPerDay * 86400
        return min(max(t, 2), 60)
    }

    public func pause(reason: PauseReason) { pauseReasons.insert(reason) }
    public func resume(reason: PauseReason) { pauseReasons.remove(reason) }
    public func setMode(_ m: Mode) { mode = m }
}
