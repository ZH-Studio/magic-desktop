import Foundation
import simd
import Testing
@testable import WallpaperKit

@Suite("SkyEphemeris 共享天球历算、Meeus 月相与跨季节轨位")
struct SkyEphemerisTests {

    @Test("已知历史朔望弦月月相照明比精确吻合")
    func historicalMoonPhases() {
        let tz = TimeZone(secondsFromGMT: 0)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz

        let newMoon = cal.date(from: DateComponents(year: 2026, month: 10, day: 10, hour: 15, minute: 50))!
        let fullMoon = cal.date(from: DateComponents(year: 2026, month: 8, day: 28, hour: 4, minute: 18))!
        let quarterMoon = cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 20, minute: 40))!

        let sNew = SkyEphemeris.compute(at: newMoon, timeZone: tz, site: .goldenGate)
        let sFull = SkyEphemeris.compute(at: fullMoon, timeZone: tz, site: .goldenGate)
        let sQuarter = SkyEphemeris.compute(at: quarterMoon, timeZone: tz, site: .goldenGate)

        #expect(sNew.moonIllumination < 0.04, "新月照明应接近 0: \(sNew.moonIllumination)")
        #expect(sFull.moonIllumination > 0.96, "满月照明应接近 1: \(sFull.moonIllumination)")
        #expect(sQuarter.moonIllumination > 0.40 && sQuarter.moonIllumination < 0.60, "弦月应居中: \(sQuarter.moonIllumination)")
    }

    @Test("J2000 天球正交基严格单位正交，且北天极仰角等于观测站纬度")
    func orthonormalEquatorialBasisMatchesLatitude() {
        let tz = TimeZone(secondsFromGMT: 8 * 3600)!
        let date = Date(timeIntervalSince1970: 1_786_546_800)
        let st = SkyEphemeris.compute(at: date, timeZone: tz, site: .sonomaHorizon)

        #expect(abs(simd_length(st.eqAxisX) - 1.0) < 1e-4)
        #expect(abs(simd_length(st.eqAxisY) - 1.0) < 1e-4)
        #expect(abs(simd_length(st.eqAxisZ) - 1.0) < 1e-4)
        #expect(abs(simd_dot(st.eqAxisX, st.eqAxisY)) < 1e-4)
        #expect(abs(simd_dot(st.eqAxisY, st.eqAxisZ)) < 1e-4)
        #expect(abs(simd_dot(st.eqAxisX, st.eqAxisZ)) < 1e-4)

        let expectedPolY = Float(sin(SkySiteConfig.sonomaHorizon.latitudeDeg * .pi / 180.0))
        #expect(abs(st.eqAxisZ.y - expectedPolY) < 1e-4)

        // 月亮照明太阳方向应与月球单位向量形成对应照明夹角：0.5*(1 - dot(moonDir, moonLitSunDir)) == moonIllumination
        let reconstructedIllum = 0.5 * (1.0 - simd_dot(st.moonDir, st.moonLitSunDir))
        #expect(abs(reconstructedIllum - st.moonIllumination) < 0.02)
    }

    @Test("西南观星标定下跨季节夜间月亮真实迁移，地平线外或东天区自然判不可见")
    func seasonalMoonTrajectoriesAndVisibility() {
        // 使用北美太平洋标准时区以按本地夜晚表盘对照天文事件
        let pst = TimeZone(secondsFromGMT: -8 * 3600)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = pst

        func sampleSonoma(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> SkyEphemerisState {
            let dt = cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
            return SkyEphemeris.compute(at: dt, timeZone: pst, site: .sonomaHorizon)
        }

        // 春季深夜、夏季满月凌晨、秋季盈凸月、冬季峨眉夜均落入 235°..281° 西南天窗与地平线以上
        let spring = sampleSonoma(2026, 4, 29, 3, 25)
        let summer = sampleSonoma(2026, 8, 27, 4, 10)
        let autumn = sampleSonoma(2026, 10, 22, 2, 10)
        let winter = sampleSonoma(2026, 12, 14, 21, 20)

        for (label, s) in [("Spring", spring), ("Summer", summer), ("Autumn", autumn), ("Winter", winter)] {
            #expect(s.sunElevationDeg < -7.5, "\(label) 应为天文/航海深夜")
            #expect(s.moonElevationDeg > 2.0, "\(label) 月亮应升在地平线之上: \(s.moonElevationDeg)°")
            #expect(s.moonAzimuthDeg > 235.0 && s.moonAzimuthDeg < 282.0, "\(label) 月亮方位应落在观星西窗内: \(s.moonAzimuthDeg)°")
        }

        // 新月（太阳同向地平线下）与高悬东南夜空的满月应自然不在西向视野中
        let newMoon = sampleSonoma(2026, 10, 10, 23, 0)
        #expect(newMoon.moonElevationDeg < 0.0)
        #expect(newMoon.moonIllumination < 0.03)

        let easternFullMoon = sampleSonoma(2026, 12, 23, 23, 30)
        #expect(easternFullMoon.moonElevationDeg > 50.0)
        #expect(easternFullMoon.moonDir.z < 0.0, "月亮位于相机背后天区 (+Z 为前方)，画面内自然不可见")
    }
}
