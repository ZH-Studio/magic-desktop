import Foundation
import simd
import Testing
import WallpaperKit
@testable import SonomaHorizonCore

@Suite("Sonoma Horizon Core & Atmosphere")
struct SonomaHorizonCoreTests {

    @Test("经典原片定格时刻精确复刻左上方低角黄金斜阳与山谷浓雾")
    func canonicalHorizonSnapshot() {
        let snap = SonomaSceneBuilder.makeSnapshot(
            simDate: SonomaSceneBuilder.canonicalHorizonDate,
            realElapsed: 0.0,
            aspect: 16.0 / 10.0
        )
        #expect(snap.sunElevationDeg > 4.0 && snap.sunElevationDeg < 13.0)
        #expect(snap.sunDir.x < -0.35)
        #expect(snap.sunDir.y > 0.06)
        #expect(snap.goldenFactor > 0.78)
        #expect(snap.nightFactor < 0.05)
        #expect(snap.fogDensity > 0.85 && snap.fogDensity < 1.15)
        #expect(snap.hawkVisibility > 0.8)
    }

    @Test("晨昏谷雾生理周期：索诺玛清晨辐射雾浓于正午白昼，正午自动收缩曝光防草坡过曝")
    func morningFogHigherThanMiddayAndExposureControlled() {
        let tz = TimeZone(identifier: "America/Los_Angeles")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz

        let morning = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 7, minute: 20))!
        let midday  = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 12, minute: 45))!

        let snapMorning = SonomaSceneBuilder.makeSnapshot(simDate: morning, realElapsed: 10, aspect: 1.6, timeZone: tz)
        let snapMidday  = SonomaSceneBuilder.makeSnapshot(simDate: midday, realElapsed: 10, aspect: 1.6, timeZone: tz)

        #expect(snapMorning.fogDensity > snapMidday.fogDensity + 0.30)
        #expect(snapMidday.sunElevationDeg > 35.0)
        // 正午直射光被自动曝光压制，避免高仰角 cos(theta) 导致绿草地惨白过曝
        #expect(simd_length(snapMidday.sunColor) < 3.6)
    }

    @Test("深夜天球正交基自洽、红尾鵟归巢清零且农舍暖光点亮")
    func midnightEcologyAndEquatorialBasis() {
        let tz = TimeZone(identifier: "America/Los_Angeles")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let midnight = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 1, minute: 30))!

        let snap = SonomaSceneBuilder.makeSnapshot(simDate: midnight, realElapsed: 30, aspect: 1.6, timeZone: tz)
        #expect(snap.sunElevationDeg < -20.0)
        #expect(snap.nightFactor > 0.92)
        #expect(snap.hawkVisibility == 0.0)
        #expect(snap.homesteadWarmth > 0.85)

        // J2000 赤道基向量严格单位正交
        #expect(abs(simd_length(snap.eqAxisX) - 1.0) < 1e-4)
        #expect(abs(simd_length(snap.eqAxisY) - 1.0) < 1e-4)
        #expect(abs(simd_length(snap.eqAxisZ) - 1.0) < 1e-4)
        #expect(abs(simd_dot(snap.eqAxisX, snap.eqAxisY)) < 1e-3)
        #expect(abs(simd_dot(snap.eqAxisY, snap.eqAxisZ)) < 1e-3)
    }

    @Test("240 秒低空航拍推进轨迹平滑往复闭合且屏保配置兼容 sonoma 缺省值")
    func aerialDollyClosedLoopAndSaverConfigDefault() throws {
        let s0 = SonomaSceneBuilder.makeSnapshot(simDate: SonomaSceneBuilder.canonicalHorizonDate, realElapsed: 0, aspect: 1.6)
        let sMid = SonomaSceneBuilder.makeSnapshot(simDate: SonomaSceneBuilder.canonicalHorizonDate, realElapsed: 120, aspect: 1.6)
        let sEnd = SonomaSceneBuilder.makeSnapshot(simDate: SonomaSceneBuilder.canonicalHorizonDate, realElapsed: 240, aspect: 1.6)

        #expect(simd_distance(s0.cameraPos, sEnd.cameraPos) < 1e-3)
        #expect(sMid.cameraPos.z > s0.cameraPos.z + 35.0)

        let tmpURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sonoma_cfg_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        try Data("{\"wallpaper\":\"sonoma\"}".utf8).write(to: tmpURL)
        let loaded = SaverSharedConfig.load(from: tmpURL)
        #expect(loaded.wallpaper == "sonoma")
        #expect(loaded.timeMode == "real")
    }
}
