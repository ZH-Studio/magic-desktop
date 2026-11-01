import Testing
import Foundation
@testable import SceneMapper

// Task 13 帧调度器：0.25px 位移阈值 → 渲染间隔；多源暂停状态机。

@Test func intervalFromAngularSpeed() {
    // 0.25px 阈值公式本体（未触界）：864 px/天 → 0.25/864 天 = 25s（spec §5「自然间隔 5–30s」区间内）
    #expect(abs(FrameScheduler.renderInterval(maxVisualAngularSpeed: 864.0) - 25) < 1e-9)
    // 8 px/天 → 自然间隔 0.25/8 天 = 2700s，超上限被 clamp 到 60s。
    // （原任务稿期望 2700 与 clamp [2,60] 矛盾——2700 > 60；spec §5 明定 clamp [2s,60s]，
    //   且 clamped 测试钉死上限恰为 60，故按 spec 取 clamp，公式用未触界速度验证。）
    #expect(FrameScheduler.renderInterval(maxVisualAngularSpeed: 8.0) == 60)
}

@Test func clamped() {
    #expect(FrameScheduler.renderInterval(maxVisualAngularSpeed: 0.001) == 60)
    #expect(FrameScheduler.renderInterval(maxVisualAngularSpeed: 1e7) == 2)
    #expect(FrameScheduler.renderInterval(maxVisualAngularSpeed: 0) == 60)   // 防御除零
}

@Test func stateMachine() {
    let s = FrameScheduler()
    #expect(!s.paused)
    s.pause(reason: .occluded)
    #expect(s.paused)
    s.pause(reason: .screenSleep)
    s.resume(reason: .occluded)      // 仍被睡眠暂停
    #expect(s.paused)
    s.resume(reason: .screenSleep)
    #expect(!s.paused)
}
