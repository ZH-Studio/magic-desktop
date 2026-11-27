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
        #expect(abs(reconstructedIllum - st.moonIllumination) < 1e-4)
    }

    @Test("金门观测站双标架解耦与 sceneTrueSunDir 方位一致性校验")
    func goldenGateDualFrameDecouplingAndSunDirections() {
        let pst = TimeZone(secondsFromGMT: -8 * 3600)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = pst
        let site = SkySiteConfig.goldenGate

        let expectedPolY = Float(sin(site.latitudeDeg * .pi / 180.0))
        let offSceneRad = site.sceneAzimuthOffsetDeg * .pi / 180.0

        var expectedDeltaDeg = (site.celestialAzimuthOffsetDeg - site.sceneAzimuthOffsetDeg)
            .truncatingRemainder(dividingBy: 360.0)
        if expectedDeltaDeg > 180.0 { expectedDeltaDeg -= 360.0 }
        if expectedDeltaDeg <= -180.0 { expectedDeltaDeg += 360.0 }
        let expectedDeltaRad = expectedDeltaDeg * .pi / 180.0

        let morning = cal.date(from: DateComponents(year: 2026, month: 8, day: 27, hour: 7, minute: 0))!
        let noon = cal.date(from: DateComponents(year: 2026, month: 8, day: 27, hour: 12, minute: 15))!
        let evening = cal.date(from: DateComponents(year: 2026, month: 8, day: 27, hour: 17, minute: 30))!

        for (label, dt) in [("Morning", morning), ("Noon", noon), ("Evening", evening)] {
            let s = SkyEphemeris.compute(at: dt, timeZone: pst, site: site)

            #expect(abs(simd_length(s.eqAxisX) - 1.0) < 1e-4, "\(label) eqAxisX 应为单位向量")
            #expect(abs(simd_length(s.eqAxisY) - 1.0) < 1e-4, "\(label) eqAxisY 应为单位向量")
            #expect(abs(simd_length(s.eqAxisZ) - 1.0) < 1e-4, "\(label) eqAxisZ 应为单位向量")
            #expect(abs(simd_dot(s.eqAxisX, s.eqAxisY)) < 1e-4)
            #expect(abs(simd_dot(s.eqAxisY, s.eqAxisZ)) < 1e-4)
            #expect(abs(simd_dot(s.eqAxisX, s.eqAxisZ)) < 1e-4)
            #expect(abs(s.eqAxisZ.y - expectedPolY) < 1e-4, "\(label) 北天极仰角应匹配金门纬度")

            // 两个标架仅绕天顶 +Y 旋转，仰角分量 .y 必须严格相等
            #expect(abs(s.sceneTrueSunDir.y - s.moonLitSunDir.y) < 1e-5, "\(label) 双标架太阳仰角应一致")

            // 水平面内旋转角差应严格等于 celestialAzimuthOffsetDeg - sceneAzimuthOffsetDeg
            let crossY = s.sceneTrueSunDir.x * s.moonLitSunDir.z - s.sceneTrueSunDir.z * s.moonLitSunDir.x
            let dotXZ = s.sceneTrueSunDir.x * s.moonLitSunDir.x + s.sceneTrueSunDir.z * s.moonLitSunDir.z
            let measuredDeltaRad = Double(atan2(crossY, dotXZ))
            #expect(abs(measuredDeltaRad - expectedDeltaRad) < 1e-3, "\(label) 双标架水平方位角差不匹配: \(measuredDeltaRad) vs \(expectedDeltaRad)")

            // sceneTrueSunDir 应严格吻合 sunElevationRad / sunAzimuthRad 经 sceneAzimuthOffsetDeg 旋转后的方向
            let expectedSceneSun = SIMD3<Float>(
                Float(cos(s.sunElevationRad) * sin(s.sunAzimuthRad - offSceneRad)),
                Float(sin(s.sunElevationRad)),
                Float(cos(s.sunElevationRad) * cos(s.sunAzimuthRad - offSceneRad))
            )
            #expect(simd_length(s.sceneTrueSunDir - expectedSceneSun) < 1e-4, "\(label) sceneTrueSunDir 方向偏差过大")
        }

        let sMorning = SkyEphemeris.compute(at: morning, timeZone: pst, site: site)
        let sNoon = SkyEphemeris.compute(at: noon, timeZone: pst, site: site)
        let sEvening = SkyEphemeris.compute(at: evening, timeZone: pst, site: site)

        #expect(sMorning.sceneTrueSunDir.x > 0 && sMorning.sceneTrueSunDir.y > 0, "07:00 PST 太阳应在东天区升起")
        #expect(sNoon.sceneTrueSunDir.z < 0 && sNoon.sceneTrueSunDir.y > 0.8, "12:15 PST 正午太阳应过南方高空 (-Z)")
        #expect(sEvening.sceneTrueSunDir.x < 0 && sEvening.sceneTrueSunDir.y > 0, "17:30 PST 傍晚太阳应在西天区 (-X) 西落")
    }

    @Test("24 小时昼夜东升西落周日循环、天球连续自转与亚秒级插值连续性")
    func diurnalEastToWestCycleAndSubSecondContinuity() {
        let pst = TimeZone(secondsFromGMT: -8 * 3600)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = pst
        let dayStart = cal.date(from: DateComponents(year: 2026, month: 8, day: 27, hour: 0, minute: 0))!

        #expect(SkySiteConfig.goldenGate != SkySiteConfig.sonomaHorizon)

        for (siteName, site) in [("goldenGate", SkySiteConfig.goldenGate), ("sonomaHorizon", SkySiteConfig.sonomaHorizon)] {
            let hourly: [SkyEphemerisState] = (0...24).map { h in
                SkyEphemeris.compute(at: dayStart.addingTimeInterval(Double(h) * 3600.0), timeZone: pst, site: site)
            }

            // 1. 数值健康、方位角规范化 [0, 360) 且无 -0.0
            for (h, s) in hourly.enumerated() {
                #expect(!s.sunElevationDeg.isNaN && !s.sunAzimuthDeg.isNaN, "\(siteName) h=\(h) 太阳角度含 NaN")
                #expect(!s.moonElevationDeg.isNaN && !s.moonAzimuthDeg.isNaN, "\(siteName) h=\(h) 月球角度含 NaN")
                #expect(s.sunAzimuthDeg >= 0.0 && s.sunAzimuthDeg < 360.0)
                #expect(s.moonAzimuthDeg >= 0.0 && s.moonAzimuthDeg < 360.0)
                #expect(s.sunAzimuthDeg.bitPattern != (-0.0).bitPattern)
                #expect(s.moonAzimuthDeg.bitPattern != (-0.0).bitPattern)
                #expect(!s.sceneTrueSunDir.x.isNaN && !s.eqAxisX.x.isNaN && !s.moonDir.x.isNaN)
            }

            // 2. 太阳仰角负 -> 正单峰 -> 负，且白昼 sceneTrueSunDir 从东 (+X) 经南 (-Z) 至西 (-X)
            let elevations = hourly[0..<24].map(\.sunElevationDeg)
            #expect(elevations[0] < 0.0 && elevations[23] < 0.0, "\(siteName) 午夜太阳应在地平线下")
            let peakIndex = elevations.enumerated().max(by: { $0.element < $1.element })!.offset
            #expect(peakIndex >= 11 && peakIndex <= 13, "\(siteName) 正午峰值应在 11..13h: \(peakIndex)")
            #expect(elevations[peakIndex] > 50.0, "\(siteName) 8 月正午仰角应大于 50°")

            let daytimeIndices = elevations.indices.filter { elevations[$0] > 0.0 }
            #expect(daytimeIndices == Array(daytimeIndices.first!...daytimeIndices.last!), "\(siteName) 白昼应为单一连续区间")
            for i in daytimeIndices.first!..<peakIndex {
                #expect(elevations[i] < elevations[i + 1], "\(siteName) 上午仰角应单调递增")
            }
            for i in peakIndex..<daytimeIndices.last! {
                #expect(elevations[i] > elevations[i + 1], "\(siteName) 下午仰角应单调递减")
            }

            #expect(hourly[daytimeIndices.first!].sceneTrueSunDir.x > 0.0, "\(siteName) 日出后应位于东侧 (+X)")
            #expect(hourly[peakIndex].sceneTrueSunDir.z < -0.1, "\(siteName) 正午应经过南侧 (-Z)")
            #expect(hourly[daytimeIndices.last!].sceneTrueSunDir.x < 0.0, "\(siteName) 日落前应位于西侧 (-X)")

            // 3. eqAxisX 与 moonDir 在 24 小时内围绕北天极 eqAxisZ 连续周日旋转约 360° 无跳变
            var eqTotalAngle: Double = 0.0
            var moonTotalAngle: Double = 0.0
            let pole = hourly[0].eqAxisZ
            for h in 0..<24 {
                let a0 = hourly[h].eqAxisX
                let a1 = hourly[h + 1].eqAxisX
                let eqStepSin = Double(simd_dot(simd_cross(a0, a1), pole))
                let eqStepCos = Double(simd_dot(a0, a1))
                let eqStep = atan2(eqStepSin, eqStepCos)
                #expect(abs(eqStep) > 0.24 && abs(eqStep) < 0.29, "\(siteName) eqAxisX 每小时旋转应约 15°: \(eqStep)")
                eqTotalAngle += eqStep

                // 将月球方向投影至赤道平面再累加周日转角
                let m0 = simd_normalize(hourly[h].moonDir - pole * simd_dot(hourly[h].moonDir, pole))
                let m1 = simd_normalize(hourly[h + 1].moonDir - pole * simd_dot(hourly[h + 1].moonDir, pole))
                let mStepSin = Double(simd_dot(simd_cross(m0, m1), pole))
                let mStepCos = Double(simd_dot(m0, m1))
                let mStep = atan2(mStepSin, mStepCos)
                #expect(abs(mStep) > 0.20 && abs(mStep) < 0.30, "\(siteName) moonDir 每小时周日旋转应平滑连续: \(mStep)")
                moonTotalAngle += mStep
            }
            #expect(abs(abs(eqTotalAngle) - 2.0 * .pi) < 0.04, "\(siteName) eqAxisX 24h 应完成约 360° 恒星日旋转: \(eqTotalAngle)")
            #expect(abs(abs(moonTotalAngle) - 2.0 * .pi) < 0.35, "\(siteName) moonDir 24h 应完成近 360° 周日旋转: \(moonTotalAngle)")

            // 4. 亚秒级 nanosecond 连续性（0.5s 不应发生 1 Hz 阶梯定格）与 Equatable 校验
            let t0 = dayStart.addingTimeInterval(15.25 * 3600.0)
            let s0 = SkyEphemeris.compute(at: t0, timeZone: pst, site: site)
            let s0Copy = SkyEphemeris.compute(at: t0, timeZone: pst, site: site)
            let sHalf = SkyEphemeris.compute(at: t0.addingTimeInterval(0.5), timeZone: pst, site: site)
            let s1 = SkyEphemeris.compute(at: t0.addingTimeInterval(1.0), timeZone: pst, site: site)

            #expect(s0 == s0Copy)
            #expect(s0 != sHalf && sHalf != s1, "\(siteName) 0.5s 间隔应产生连续变化的历算状态")
            let dHalf = simd_distance(s0.eqAxisX, sHalf.eqAxisX)
            let dFull = simd_distance(s0.eqAxisX, s1.eqAxisX)
            #expect(dHalf > 0.0 && abs(dHalf - 0.5 * dFull) < 1e-6, "\(siteName) eqAxisX 亚秒步进应线性连续")
            #expect(abs((sHalf.sunElevationRad - s0.sunElevationRad) - 0.5 * (s1.sunElevationRad - s0.sunElevationRad)) < 1e-6)
        }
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
