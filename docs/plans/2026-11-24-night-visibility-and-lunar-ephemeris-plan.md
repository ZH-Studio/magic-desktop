# 夜间视觉增强与跨季节真实月相轨位实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 为「金门海岸 (Golden Gate)」与「索诺玛天际 (Sonoma Horizon)」实现月相联动物理夜间亮度提升、银河/深空天体/导航星座清晰度增强、统一高质量 3D 月球渲染，并通过独立西南向观星方位标定使不同季节与日期的真实 Meeus 月亮轨迹在视野内自然穿过（地平线下或视野外自然隐去）。

**Architecture:** 在 `WallpaperKit` 中提炼零重复纯值类型 `SkyEphemeris`（输出独立白昼太阳 `sceneTrueSunDir` 与统一西南观星标架下的 `eqAxisX/Y/Z`、`moonDir`、`moonLitSunDir`、`moonIllumination`），让 `GoldenGateCore` 与 `SonomaHorizonCore` 共同依赖 `WallpaperKit` 并在白昼 100% 保持原片定格与全天光影不变的前提下，升级夜间色板、海面反射、索诺玛疏云、银河微星与统一 3D 月面着色及夜间暗适应后处理。

**Tech Stack:** Swift 5.10 (`TOOLCHAINS=swift`), Swift Testing (`import Testing`), Metal Shading Language (MSL), Apple Silicon TBDR (Memoryless MSAA + ACES Filmic).

---

## 文件变动清单

| 文件 | 操作 | 核心职责 |
|---|---|---|
| `Package.swift` | 修改 | `GoldenGateCore` 与 `SonomaHorizonCore` 增加 `"WallpaperKit"` 依赖 |
| `Sources/WallpaperKit/SkyEphemeris.swift` | 新增 | 统一太阳地平坐标、西南向天球正交标架、Meeus 6+4 摄动月球历算与视野辅助判断 |
| `Tests/WallpaperKitTests/SkyEphemerisTests.swift` | 新增 | 历史朔/望/弦月验证、J2000 正交性、季节轨位变化与视野边界单测 |
| `Sources/GoldenGate/GoldenGateCore/GoldenGateSnapshot.swift` | 修改 | 接入 `SkyEphemeris`（`celestialAzimuthOffsetDeg = 274°`），新增 `sceneTrueSunDir` 与月相联动夜间色板/月光梯度 |
| `Sources/GoldenGate/GoldenGateRenderer/GoldenGateMetalRenderer.swift` | 修改 | Uniforms 传递 `sceneTrueSunDir`（保留 `trueSunAndClarity` 专供月亮照明） |
| `Sources/GoldenGate/GoldenGateRenderer/GoldenGateShaders.metal.swift` | 修改 | 太阳圆盘改用 `sceneTrueSunDir`；银河/微星/M31/M45/导航星显著提亮；月面角半径调至 `0.0175`；夜间星野照亮调整 |
| `Sources/GoldenGate/GoldenGateRenderer/GoldenGateShaders2.metal.swift` | 修改 | 解除金门夜晚海水过度压暗，恢复夜空反射与月光波光路；后处理增加夜间曝光适配 |
| `Sources/SonomaHorizon/SonomaHorizonCore/SonomaSnapshot.swift` | 修改 | 接入 `SkyEphemeris`（`celestialAzimuthOffsetDeg = 256°`），新增 `sceneTrueSunDir`、入夜云层自动疏透、月相联动夜间色板 |
| `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaFogAndActorsBuilder.swift` | 修改 | 将 15 颗名星扩充为 ~70 颗完整北天与黄道主要星座 J2000 导航星表（含真实 Vmag 与 B-V 色温） |
| `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaMetalRenderer.swift` | 修改 | Uniforms 传递 `sceneTrueSunDir`，且为 Pass 5 `compositePipeline` 绑定 Uniforms buffer(0) 以支持夜间曝光适配 |
| `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders.metal.swift` | 修改 | 对齐金门级银河双旋臂/尘埃裂隙/微星沙、M31、新增 M45、Cube-Sphere 微星场、统一高质量 3D 月面着色（`0.0175 rad`）、夜间轻盈半透薄云与云影减弱 |
| `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift` | 修改 | 对齐亮星 B-V 色温/星芒/月球遮挡剔除、夜间谷雾月银提亮、后处理夜间暗视觉曝光适配 |
| `Tests/GoldenGateTests/GoldenGateRenderTests.swift` | 修改 | 扩展多季节夜间对比、月相亮度梯度、银河亮度与地平线下/视野外无假月盘校验，并可选导出对比图验证 |
| `Tests/SonomaHorizonTests/SonomaHorizonTests.swift` | 修改 | 扩展夜间疏云、70+ 亮星、月相亮度梯度、多季节月球入画与无假月盘校验（保持 GPU `<9.5ms` 与时域无闪烁） |

---

### Task 1: 在 `WallpaperKit` 实现共享天文历算组件 `SkyEphemeris`（TDD）

**Files:**
- Create: `Sources/WallpaperKit/SkyEphemeris.swift`
- Test: `Tests/WallpaperKitTests/SkyEphemerisTests.swift`

- [ ] **Step 1: 编写失败单测 `Tests/WallpaperKitTests/SkyEphemerisTests.swift`**

```swift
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
```

- [ ] **Step 2: 运行测试确认失败（`SkyEphemeris` 尚未创建）**

Run: `TOOLCHAINS=swift swift test --filter SkyEphemerisTests`
Expected: FAIL — `cannot find 'SkyEphemeris' in scope`

- [ ] **Step 3: 实现 `Sources/WallpaperKit/SkyEphemeris.swift`**

```swift
import Foundation
import simd

/// 观测站地理与方位标定参数（支持白昼地理取景方位与夜间天球观星方位独立解耦）。
public struct SkySiteConfig: Sendable {
    public let latitudeDeg: Double
    public let solarTimeMeridianOffsetHours: Double
    public let sceneAzimuthOffsetDeg: Double
    public let celestialAzimuthOffsetDeg: Double

    public init(
        latitudeDeg: Double,
        solarTimeMeridianOffsetHours: Double,
        sceneAzimuthOffsetDeg: Double,
        celestialAzimuthOffsetDeg: Double
    ) {
        self.latitudeDeg = latitudeDeg
        self.solarTimeMeridianOffsetHours = solarTimeMeridianOffsetHours
        self.sceneAzimuthOffsetDeg = sceneAzimuthOffsetDeg
        self.celestialAzimuthOffsetDeg = celestialAzimuthOffsetDeg
    }

    /// 金门海岸：37.8199°N, 122.4783°W；白昼桥轴偏西 -14°，天球中心定标 274°（配合相机 -12° 眺望正西偏南 262° 太平洋海空）
    public static let goldenGate = SkySiteConfig(
        latitudeDeg: 37.8199,
        solarTimeMeridianOffsetHours: -0.22,
        sceneAzimuthOffsetDeg: -14.0,
        celestialAzimuthOffsetDeg: 274.0
    )

    /// 索诺玛天际：38.2919°N, 122.4580°W；白昼谷轴偏西 -12°，天球中心定标 256°（配合相机 +1.6° 眺望正西偏南 257.6° 海岸天际）
    public static let sonomaHorizon = SkySiteConfig(
        latitudeDeg: 38.2919,
        solarTimeMeridianOffsetHours: -0.164,
        sceneAzimuthOffsetDeg: -12.0,
        celestialAzimuthOffsetDeg: 256.0
    )
}

/// 统一天球坐标与 Meeus 月相历算结果（白昼太阳方向与西南向观星标架正交自洽）。
public struct SkyEphemerisState: Sendable {
    public let sunElevationRad: Double
    public let sunAzimuthRad: Double
    public let sunElevationDeg: Double
    public let sunAzimuthDeg: Double
    /// 白昼地理取景标架下的未截断太阳单位方向（驱动白昼太阳圆盘）
    public let sceneTrueSunDir: SIMD3<Float>

    /// 观星天球标架下的 J2000 赤道正交基（春分点、RA=6h、北天极）
    public let eqAxisX: SIMD3<Float>
    public let eqAxisY: SIMD3<Float>
    public let eqAxisZ: SIMD3<Float>

    /// 与 eqAxis 同标架的月球三维方向、月相照明比 (0..1)、及同一标架下的太阳照明方向（驱动 3D 月球明暗界线）
    public let moonDir: SIMD3<Float>
    public let moonIllumination: Float
    public let moonLitSunDir: SIMD3<Float>

    /// 真实地平坐标（真北=0°顺时针）
    public let moonAzimuthDeg: Double
    public let moonElevationDeg: Double
}

public enum SkyEphemeris {
    public static func compute(
        at date: Date,
        timeZone: TimeZone = .current,
        site: SkySiteConfig
    ) -> SkyEphemerisState {
        let jd = date.timeIntervalSince1970 / 86400.0 + 2440587.5
        let n = jd - 2451545.0
        let tCent = n / 36525.0
        let deg2rad = Double.pi / 180.0
        let latRad = site.latitudeDeg * deg2rad

        // 1. 太阳赤经、赤纬与均时差（Equation of Time）
        let meanLonDeg = fmod(280.460 + 0.9856474 * n, 360.0)
        let meanAnomRad = fmod(357.528 + 0.9856003 * n, 360.0) * deg2rad
        let sunEclLonRad = (meanLonDeg + 1.915 * sin(meanAnomRad) + 0.020 * sin(2.0 * meanAnomRad)) * deg2rad
        let obliqRad = (23.43929 - 0.01300 * tCent) * deg2rad

        let sinDec = sin(obliqRad) * sin(sunEclLonRad)
        let dec = asin(max(-1.0, min(1.0, sinDec)))
        let sunRA = atan2(cos(obliqRad) * sin(sunEclLonRad), cos(sunEclLonRad))

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.hour, .minute, .second], from: date)
        let localHours = Double(comps.hour ?? 12)
            + Double(comps.minute ?? 0) / 60.0
            + Double(comps.second ?? 0) / 3600.0

        let bRad = 2.0 * .pi * (n - 81.0) / 365.0
        let eotMinutes = 9.87 * sin(2.0 * bRad) - 7.53 * cos(bRad) - 1.5 * sin(bRad)
        let solarTimeHours = localHours + eotMinutes / 60.0 + site.solarTimeMeridianOffsetHours
        let ha = (solarTimeHours - 12.0) * (15.0 * deg2rad)

        // 本地恒星时 LST = RA_sun + HA_sun，确保太阳、星空与月亮在本地表盘时间下严格自洽
        let lst = sunRA + ha

        let sinEl = sin(latRad) * sin(dec) + cos(latRad) * cos(dec) * cos(ha)
        let el = asin(max(-1.0, min(1.0, sinEl)))
        let yAz = -sin(ha) * cos(dec)
        let xAz = sin(dec) * cos(latRad) - cos(dec) * sin(latRad) * cos(ha)
        let az = atan2(yAz, xAz)

        let cosLat = cos(latRad), sinLat = sin(latRad)
        let cosLST = cos(lst), sinLST = sin(lst)

        func makeBasis(azimuthOffsetDeg: Double) -> (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>) {
            let offRad = azimuthOffsetDeg * deg2rad
            let cosOff = cos(offRad), sinOff = sin(offRad)

            @inline(__always)
            func enuToWorld(e: Double, u: Double, north: Double) -> SIMD3<Float> {
                let wx = e * cosOff - north * sinOff
                let wy = u
                let wz = north * cosOff + e * sinOff
                return simd_normalize(SIMD3<Float>(Float(wx), Float(wy), Float(wz)))
            }

            let ax = enuToWorld(e: -sinLST, u: cosLat * cosLST, north: -sinLat * cosLST)
            let ay = enuToWorld(e:  cosLST, u: cosLat * sinLST, north: -sinLat * sinLST)
            let azAxis = enuToWorld(e: 0.0, u: sinLat, north: cosLat)
            return (ax, ay, azAxis)
        }

        let sceneBasis = makeBasis(azimuthOffsetDeg: site.sceneAzimuthOffsetDeg)
        let celBasis = makeBasis(azimuthOffsetDeg: site.celestialAzimuthOffsetDeg)

        @inline(__always)
        func project(_ basis: (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>), _ qx: Double, _ qy: Double, _ qz: Double) -> SIMD3<Float> {
            simd_normalize(basis.x * Float(qx) + basis.y * Float(qy) + basis.z * Float(qz))
        }

        let sunEqX = cos(sunEclLonRad)
        let sunEqY = cos(obliqRad) * sin(sunEclLonRad)
        let sunEqZ = sin(obliqRad) * sin(sunEclLonRad)
        let sceneTrueSunDir = project(sceneBasis, sunEqX, sunEqY, sunEqZ)
        let moonLitSunDir = project(celBasis, sunEqX, sunEqY, sunEqZ)

        // 2. Meeus 月球黄道轨道历算（6 主黄经摄动项 + 4 主黄纬项）
        func normRad(_ deg: Double) -> Double {
            var d = fmod(deg, 360.0)
            if d < 0 { d += 360.0 }
            return d * deg2rad
        }
        let Lp = normRad(218.31645 + 481267.88123 * tCent)
        let D  = normRad(297.85020 + 445267.11140 * tCent)
        let M  = normRad(357.52911 +  35999.05029 * tCent)
        let Mp = normRad(134.96340 + 477198.86751 * tCent)
        let F  = normRad( 93.27210 + 483202.01753 * tCent)

        let moonLonRad = Lp
            + (6.28877 * sin(Mp)
             + 1.27402 * sin(2.0 * D - Mp)
             + 0.65831 * sin(2.0 * D)
             + 0.21362 * sin(2.0 * Mp)
             - 0.18512 * sin(M)
             - 0.11433 * sin(2.0 * F)) * deg2rad

        let moonLatRad = (5.12812 * sin(F)
                        + 0.28060 * sin(Mp + F)
                        + 0.27769 * sin(Mp - F)
                        + 0.17324 * sin(2.0 * D - F)) * deg2rad

        let cosB = cos(moonLatRad), sinB = sin(moonLatRad)
        let cosL = cos(moonLonRad), sinL = sin(moonLonRad)
        let moonEqX = cosB * cosL
        let moonEqY = cos(obliqRad) * cosB * sinL - sin(obliqRad) * sinB
        let moonEqZ = sin(obliqRad) * cosB * sinL + cos(obliqRad) * sinB
        let moonWorld = project(celBasis, moonEqX, moonEqY, moonEqZ)

        // 真实地平方位与仰角（与标定旋转解耦，供校验跨季节真实轨迹）
        let mEnuE = (-sinLST) * moonEqX + cosLST * moonEqY
        let mEnuU = (cosLat * cosLST) * moonEqX + (cosLat * sinLST) * moonEqY + sinLat * moonEqZ
        let mEnuN = (-sinLat * cosLST) * moonEqX + (-sinLat * sinLST) * moonEqY + cosLat * moonEqZ
        var mAzDeg = atan2(mEnuE, mEnuN) * 180.0 / .pi
        if mAzDeg < 0 { mAzDeg += 360.0 }
        let mElDeg = asin(max(-1.0, min(1.0, mEnuU))) * 180.0 / .pi

        // 真实月相照明比例（0=新月，0.5=上下弦月，1=满月）
        let cosElong = -(sunEqX * moonEqX + sunEqY * moonEqY + sunEqZ * moonEqZ)
        let moonIllum = Float(max(0.0, min(1.0, 0.5 * (1.0 + cosElong))))

        var sunAzDeg = az * 180.0 / .pi
        if sunAzDeg < 0 { sunAzDeg += 360.0 }

        return SkyEphemerisState(
            sunElevationRad: el,
            sunAzimuthRad: az,
            sunElevationDeg: el * 180.0 / .pi,
            sunAzimuthDeg: sunAzDeg,
            sceneTrueSunDir: sceneTrueSunDir,
            eqAxisX: celBasis.x,
            eqAxisY: celBasis.y,
            eqAxisZ: celBasis.z,
            moonDir: moonWorld,
            moonIllumination: moonIllum,
            moonLitSunDir: moonLitSunDir,
            moonAzimuthDeg: mAzDeg,
            moonElevationDeg: mElDeg
        )
    }
}
```

- [ ] **Step 4: 运行测试确认通过**

Run: `TOOLCHAINS=swift swift test --filter SkyEphemerisTests`
Expected: PASS（3 个测试全绿）

- [ ] **Step 5: 提交 Task 1**

```bash
git add Sources/WallpaperKit/SkyEphemeris.swift Tests/WallpaperKitTests/SkyEphemerisTests.swift
git commit -m "feat(wallpaperkit): 新增共享天球历算与西南向观星标定 SkyEphemeris"
```

---

### Task 2: 更新 `Package.swift` 依赖，并升级 `GoldenGateCore` 与 `GoldenGateMetalRenderer` 接入 `SkyEphemeris`

**Files:**
- Modify: `Package.swift:38-80`
- Modify: `Sources/GoldenGate/GoldenGateCore/GoldenGateSnapshot.swift`
- Modify: `Sources/GoldenGate/GoldenGateRenderer/GoldenGateMetalRenderer.swift:86-113,493-520`

- [ ] **Step 1: 在 `Package.swift` 为 `GoldenGateCore` 与 `SonomaHorizonCore` 添加 `"WallpaperKit"` 依赖**

```swift
        // MARK: - 壁纸包 2：金门日落（独立目录层次 Sources/GoldenGate/）
        .target(
            name: "GoldenGateCore",
            dependencies: ["WallpaperKit"],
            path: "Sources/GoldenGate/GoldenGateCore"
        ),
```
以及：
```swift
        // MARK: - 壁纸包 3：索诺玛天际（独立目录层次 Sources/SonomaHorizon/）
        .target(
            name: "SonomaHorizonCore",
            dependencies: ["WallpaperKit"],
            path: "Sources/SonomaHorizon/SonomaHorizonCore"
        ),
```

- [ ] **Step 2: 升级 `Sources/GoldenGate/GoldenGateCore/GoldenGateSnapshot.swift`**
  - 在文件顶部 `import WallpaperKit`；
  - 在 `GoldenGateSnapshot` 新增 `public let sceneTrueSunDir: SIMD3<Float>`（`init` 默认参数设为 `nil`，回退 `sunDir`），并保留 `trueSunDir` 语义为“与 `moonDir` 同标架、用于月球明暗界线的真实太阳方向”；
  - 删除重复的 `celestialState` 内部实现，直接委托 `SkyEphemeris.compute(at: date, timeZone: timeZone, site: .goldenGate)`，保留 `GoldenGateSceneBuilder.CelestialState` 公开结构体（增加 `sceneTrueSunDir`、`moonLitSunDir`）以兼容既有调用与单测；
  - 升级夜晚色板与月相联动光照梯度（白昼/晨昏/`canonicalSunsetDate` 参数保持 100% 不变）：
    - `night` 基底（无月晴夜明显可见的深蓝夜空与礁石岸线轮廓）：
      - `sunColor = SIMD3<Float>(0.11, 0.14, 0.24)`
      - `zenithWest = SIMD3<Float>(0.015, 0.026, 0.062)`
      - `zenithEast = SIMD3<Float>(0.020, 0.032, 0.070)`
      - `horizonWest = SIMD3<Float>(0.038, 0.056, 0.105)`
      - `horizonEast = SIMD3<Float>(0.062, 0.064, 0.102)`
      - `hazeWarm = SIMD3<Float>(0.068, 0.076, 0.112)`
      - `hazeCool = SIMD3<Float>(0.042, 0.060, 0.098)`
      - `ambientSky = SIMD3<Float>(0.105, 0.138, 0.215)`
    - 夜间月相增益（当 `moonDir.y > 0.015` 时主光 `sunDir` 指向真实 `moonDir`；并按 `activeMoonLight = smoothstep(-0.015, 0.16, moonDir.y) * pow(moonIllumination, 1.15)` 叠加）：
      - `moonSunBoost = SIMD3<Float>(0.88, 1.04, 1.38) * activeMoonLight`
      - `palette.sunColor = simd_mix(palette.sunColor, palette.sunColor * 0.85 + moonSunBoost, SIMD3<Float>(repeating: nightBlend))`
      - `moonSkyGlow = SIMD3<Float>(0.026, 0.040, 0.074) * activeMoonLight * nightBlend`（同步叠加至 `zenith` / `horizon` / `haze` / `ambientSky * 1.45`）
      - `nightSkyClarity = 1.0 - 0.36 * activeMoonLight`（保证即便满月当空银河仍保有 `0.64` 清晰度）。

- [ ] **Step 3: 更新 `Sources/GoldenGate/GoldenGateRenderer/GoldenGateMetalRenderer.swift` 的 Uniforms 结构体与赋值**

在 `FrameUniforms` 末尾添加 `var sceneTrueSunDir: SIMD4<Float>`（16 字节对齐，确保与 Metal `GGFrameUniforms` 一一对应）：
```swift
        var sceneTrueSunDir: SIMD4<Float>
```
并在 `buildUniforms` 填充：
```swift
        sceneTrueSunDir: pack(snapshot.sceneTrueSunDir)
```
注意：`trueSunAndClarity` 继续传递 `pack(snapshot.trueSunDir, snapshot.nightSkyClarity)` 专供 3D 月球球面明暗界线使用。

- [ ] **Step 4: 编译验证包与 Swift 模块链接**

Run: `TOOLCHAINS=swift swift build`
Expected: BUILD SUCCEEDED（此时 Metal Shader 尚未加 `sceneTrueSunDir` 但字段挂在末尾不会引起读取错位）

---

### Task 3: 升级金门海岸 Metal 着色器（夜间提亮、银河星野强化、3D 月面放大与海面夜光）

**Files:**
- Modify: `Sources/GoldenGate/GoldenGateRenderer/GoldenGateShaders.metal.swift`
- Modify: `Sources/GoldenGate/GoldenGateRenderer/GoldenGateShaders2.metal.swift`

- [ ] **Step 1: 在 `GoldenGateShaders.metal.swift` 同步 Uniform 并升级天穹/银河/亮星/月面**
  1. 在 `struct GGFrameUniforms` 末尾追加 `float4 sceneTrueSunDir;`；
  2. 在 `gg_skyColor`（~144 行）将太阳圆盘改用 `normalize(u.sceneTrueSunDir.xyz)`，确保暮光双日月/白昼太阳圆盘严格跟随白昼太阳坐标而不受天球西南偏角影响；同时月晕 `moonHalo` 增强约 `1.45x`；
  3. 增强 `gg_sky_fragment` 中的星野、银河、M31 与 M45：
     - 银河增益系数 `1.08 -> 2.15`，`starSand * 0.55 -> starSand * 0.95`，外旋臂 `(0.052, 0.070, 0.112) -> (0.068, 0.092, 0.148)`，银心 `(0.135, 0.102, 0.076) -> (0.175, 0.132, 0.094)`；
     - M31 与 M45 增亮约 `1.65x`；
     - Cube-Sphere 背景微星场：门槛从 `sHash > 0.986` 略放宽至 `sHash > 0.978`，星点倍乘 `1.45 -> 2.10`；
  4. 升级 3D 月球：
     - 将 `const float moonRadius = 0.0175;`（对应 `cosM > 0.99964`，`gg_star_vertex` 月球遮星阈值同步更新为 `0.99984`）；
     - 保持 `trueSun = normalize(u.trueSunAndClarity.xyz)`（即 `moonLitSunDir`），地球反照微提至 `float3(0.022, 0.032, 0.052)`，让弯月暗面轮廓柔和可见；
  5. 在 `gg_opaque_fragment`（~766 行）：确保夜间有月/无月均保留适当天光反射与山脊轮廓，避免 `westOceanBounce` 归零后西面礁石完全塌陷：
     - 将海崖远山（`mat == 6`）及礁石沙滩暗部基础天光反射因子轻微兜底，使无月星夜海崖和沙滩呈清晰的暗灰蓝。

- [ ] **Step 2: 在 `GoldenGateShaders2.metal.swift` 解除夜间海水死黑并增加夜间暗视觉曝光曲线**
  1. 海洋主体照度（~272 行）：
     - `float moonLitFactor = clamp(smoothstep(-0.02, 0.16, u.moonDirAndIllum.y) * u.moonDirAndIllum.w, 0.0, 1.0);`
     - `float dayLight = clamp(1.0 - u.timeNightGolden.y * (0.64 - 0.28 * moonLitFactor), 0.36, 1.0);`（白昼 `night=0` 时恒等于 `1.0`，夜间最低保留 `0.36` 并在月夜可达 `0.64`，海面不再黑成沥青）；
  2. 海面天空反射与海沫（~292, 386 行）：
     - `mix(waterBody, skyRefl * mix(0.76, 0.90, max(u.timeNightGolden.z, u.timeNightGolden.y)), fresnel)`，让夜景水波清晰映出深蓝天幕与月/星辉；
     - 夜间高光波光路（~302 行）：当月亮升在天上时，让 `sunSpec` 随月光在波峰拉出清晰碎银海波路；
  3. 后处理 `gg_composite_fragment`（~725 行）：
     - 曝光缩放改为 `float expScale = mix(0.86, 1.48, u.timeNightGolden.y); col *= expScale;`（白昼/夕阳 `night=0` 仍精确为 `0.86`）；
     - 在极端低亮度暗部（`nightFactor > 0`）施加微弱暗部阴影保护以防 ACES 脚趾吞细节，保持星夜深蓝高对比与桥灯不刺眼过曝。

- [ ] **Step 3: 运行 `GoldenGateTests` 确认原有全部测试 100% 通过**

Run: `TOOLCHAINS=swift swift test --filter GoldenGateTests`
Expected: PASS（黄金日落、潮汐、白昼全周期、昼夜天文学 5 个测试全部 PASS）

- [ ] **Step 4: 提交 Task 2 + Task 3**

```bash
git add Package.swift Sources/GoldenGate/
git commit -m "feat(goldengate): 接入 SkyEphemeris 西南观星标定并增强夜间亮度、星河与月夜海面"
```

---

### Task 4: 升级 `SonomaHorizonCore` 与 `SonomaFogAndActorsBuilder`（`SkyEphemeris` + 夜间疏云 + 70 颗 J2000 导航星座）

**Files:**
- Modify: `Sources/SonomaHorizon/SonomaHorizonCore/SonomaSnapshot.swift`
- Modify: `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaFogAndActorsBuilder.swift:210-275`

- [ ] **Step 1: 升级 `Sources/SonomaHorizon/SonomaHorizonCore/SonomaSnapshot.swift`**
  - 顶部 `import WallpaperKit`；
  - 新增 `public let sceneTrueSunDir: SIMD3<Float>`（默认值 `nil` 回退 `sunDir`），并保留 `trueSunDir` 为天球月照方向 `moonLitSunDir`；
  - `celestialState(at:timeZone:)` 直接委托 `SkyEphemeris.compute(at: date, timeZone: timeZone, site: .sonomaHorizon)`；
  - 升级夜晚色板与月相联动梯度（`isCanonical`、黄金斜阳、暖午后、正午四段参数保持 100% 不动）：
    - `nightSun = SIMD3<Float>(0.10, 0.135, 0.22)`
    - `nightZen = SIMD3<Float>(0.012, 0.022, 0.056)`
    - `nightHorW = SIMD3<Float>(0.028, 0.044, 0.088)`
    - `nightHorE = SIMD3<Float>(0.024, 0.038, 0.078)`
    - `nightHazeW = SIMD3<Float>(0.034, 0.052, 0.098)`
    - `nightHazeC = SIMD3<Float>(0.028, 0.044, 0.086)`
    - `nightAmb = SIMD3<Float>(0.098, 0.132, 0.205)`
    - 有月附加增益（`activeMoonLight = smoothstep(-0.015, 0.16, sky.moonDir.y) * pow(sky.moonIllumination, 1.15)`）：
      - `moonSunBoost = SIMD3<Float>(0.85, 1.02, 1.35) * activeMoonLight`
      - `palette.sunColor = simd_mix(palette.sunColor, palette.sunColor * 0.85 + moonSunBoost, SIMD3<Float>(repeating: nightBlend))`
      - `moonSkyGlow = SIMD3<Float>(0.024, 0.038, 0.072) * activeMoonLight * nightBlend`（叠加到 `zenith`/`horizon`/`haze` 与 `ambientSky * 1.4`）；
      - `nightSkyClarity = 1.0 - 0.36 * activeMoonLight`；
  - **入夜云层自动疏透**：
    - 非 `isCanonical` 时：
      `let dayCloud = 0.58 + 0.12 * palette.goldenFactor`
      `let nightCloudFactor = Self.smoothstep(0.15, 0.85, palette.nightFactor)`
      `cloudDeckCoverage = dayCloud * (1.0 - nightCloudFactor) + 0.19 * nightCloudFactor`
      （白天仍为 `0.58..0.70`，入夜平滑收拢为 `0.19` 疏云，露大片夜空星河月亮）。

- [ ] **Step 2: 升级 `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaFogAndActorsBuilder.swift` 星表**
  - 在 `buildStarFieldMesh()` 中将原先 15 颗名星扩充为与金门同等完整的 **~70 颗** J2000 真实亮星星座表（小熊座北极星、北斗七星、仙后 W、夏季大三角及天鹅北十字、飞马仙女链、英仙御夫、金牛昴星团、猎户座、大犬小犬双子、狮子牧夫室女、天蝎人马），将真实 `Vmag` 与 `B-V` 转化为精确光度 `lum` 与色温参数 `colorTemp`（将 `0.0=红巨星 .. 0.5=白星 .. 1.0=蓝星` 精确映射），再配以 2,200 颗按银道面富集的背景星野，让索诺玛夜晚也具备辨识度极高的真实星座。

- [ ] **Step 3: 运行 `SonomaHorizonCore` & 几何单测验证**

Run: `TOOLCHAINS=swift swift test --filter SonomaHorizonCoreTests && TOOLCHAINS=swift swift test --filter SonomaHorizonGeometryTests`
Expected: PASS

---

### Task 5: 升级 `SonomaMetalRenderer` 与索诺玛 Metal 着色器（银河、M31/M45、统一 3D 月面、夜间疏云、暗适应后处理）

**Files:**
- Modify: `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaMetalRenderer.swift`
- Modify: `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders.metal.swift`
- Modify: `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift`

- [ ] **Step 1: 更新 `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaMetalRenderer.swift`**
  - 在 `FrameUniforms` 末尾添加 `var sceneTrueSunDir: SIMD4<Float>` 并于 `buildUniforms` 填充 `pack(snapshot.sceneTrueSunDir)`；
  - 在 `runPostPass` 支持传入 Uniforms（在 `compositePipeline` 调用时 `withUnsafeBytes(of: &uniforms) { enc.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0) }`），使 `sh_composite_fragment` 能感知 `u.timeAndFactors.z`（`nightFactor`）进行夜间曝光适配。

- [ ] **Step 2: 升级 `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders.metal.swift`**
  1. `struct SHUniforms` 末尾追加 `float4 sceneTrueSunDir;`；
  2. `sh_cloudGobo`（~132 行）：夜间降低云影压暗下限：`float minTrans = mix(mix(0.20, 0.26, u.timeAndFactors.w), 0.84, u.timeAndFactors.z);`；
  3. 重写 `sh_sky_fragment` 夜间天球分支（~248–305 行），全面对齐金门高水准：
     - **银河系**：IAU 银道坐标系（`galX`/`galY`/`galZ`），计算银心人马座暖金核球、天鹅座与仙后旋臂蓝白星云、无奇点 3D/连续纹理采样的银河大裂隙以及高频细碎微星沙粒子，亮度和对比度充足；
     - **M31 仙女座大星系 & M45 昴星团**：加入倾斜 3.4:1 旋涡银盘 M31 与蓝色反射星云 M45；
     - **Cube-Sphere 随地球自转的背景微星场**：对齐金门分辨率与亮暗星幂律分布；
     - **统一高质量 3D 月球**：`moonRadiusRad = 0.0175`，正面外法线 `normalize(-mDir * mz + mRight * disk.x + mOrthoUp * disk.y)`，用 `u.trueSunAndClarity.xyz`（`moonLitSunDir`）驱动粗糙陨石坑晨昏界线与 Lommel-Seeliger 散射，还原风暴洋、雨海、澄海、静海、危海五处潮汐锁定月海，加低空琥珀消光、地球反照与月晕；
     - **夜间云层疏透轻盈感**（~327–350 行）：`col = mix(col, cloudCol, cloudAlpha * mix(0.92, 0.38, night));`，且夜晚薄云 `darkCloudBelly` 与 `brightCloudTop` 随月光强度呈现通透青灰银边而非死黑遮挡。

- [ ] **Step 3: 升级 `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift`**
  1. 升级 `sh_star_vertex` 与 `sh_star_fragment`：
     - 增加被月球圆盘实体遮挡剔除（`dot(worldDir, moonDir) > 0.99984`）；
     - 加入一等亮星柔和十字星芒与自适应分辨率锐利艾里斑，调高高空清晰亮度；
  2. 升级 `sh_fog_fragment`（~496–506 行）：夜间峡谷流雾由死黑 `(0.018..0.065)` 提升至可辨识的冷蓝与月银柔雾（无月夜清浅蓝灰 `(0.042, 0.062, 0.105)`，有月夜银亮月雾 `(0.115, 0.145, 0.215)`）；
  3. 升级 `sh_composite_fragment`（~558 行）：接收 `constant SHUniforms& u [[buffer(0)]]`，按 `u.timeAndFactors.z` 将曝光缩放从白昼的 `1.14` 平滑提升至夜间的 `1.48`，保留白昼与 `canonicalHorizonDate` 100% 原始影调不变。

- [ ] **Step 4: 运行全量测试验证编译与既有性能/时域稳定性**

Run: `TOOLCHAINS=swift swift test`
Expected: PASS（全套测试全部通过，包含 Sonoma GPU `<9.5ms` 与 24fps 零闪烁校验）

- [ ] **Step 5: 提交 Task 4 + Task 5**

```bash
git add Sources/SonomaHorizon/
git commit -m "feat(sonoma): 接入 SkyEphemeris、70+ J2000 星座、统一 3D 月相与夜间疏云提亮"
```

---

### Task 6: 扩充多季节夜间渲染自动化测试 & 生成春/夏/秋/冬对比图巡检实测

**Files:**
- Modify: `Tests/GoldenGateTests/GoldenGateRenderTests.swift`
- Modify: `Tests/SonomaHorizonTests/SonomaHorizonTests.swift`

- [ ] **Step 1: 在 `GoldenGateRenderTests.swift` 与 `SonomaHorizonTests.swift` 写入跨季节夜间与月相亮度梯度测试**

验证要点：
1. **无月晴夜清晰可见（摆脱死黑）**：索诺玛主葡萄园斜坡、金门海岸海崖礁石与太平洋海面均值显着高于 `0.06..0.10`（sRGB 均亮可辨纹理），同时保持显著暗于正午白昼；
2. **月相联动亮度梯度**：同一深夜，高仰角满月夜场景均值显著高于无月晴夜（至少 `+25%` 以上照度差）；
3. **跨季节月亮真实进入画面 + 视野外不误画**：
   - 春（`2026-04-29 03:25 PST`）、夏（`2026-08-27 04:10 PST`）、秋（`2026-10-22 02:10 PST`）、冬（`2026-12-14 21:20 PST`）下，利用 3D 方向向屏幕 UV 投影，采样月亮中心周围极小框的峰值亮度明显高于邻近夜空（确认真实月面落在投影坐标处且明亮可见）；
   - 新月/月落（`2026-10-10 23:00 PST`）与月亮高悬相机背后东天区（`2026-12-23 23:30 PST`）时，全天区不出现虚假月球圆盘。

- [ ] **Step 2: 运行全量测试确认全部 PASS**

Run: `TOOLCHAINS=swift swift test`
Expected: ALL TESTS PASSED

- [ ] **Step 3: 渲染春/夏/秋/冬与无月晴夜双场景对比图至 `/tmp` 并压缩轻量 JPEG 巡检**

使用一个临时的 Swift 脚本（或通过测试内置环境变量在 `/tmp` 下输出，**巡检完清理环境变量或不污染正式提交代码**）分别对金门海岸与索诺玛天际渲染：
- 无月晴夜（银河 + 星空 + 地形清晰度）
- 春季高赤纬盈凸月夜（`2026-04-29 03:25 PST`）
- 夏季低空满月夜（`2026-08-27 04:10 PST`）
- 秋季凸月夜（`2026-10-22 02:10 PST`）
- 冬季峨眉弯月夜（`2026-12-14 21:20 PST`）
- 白昼/黄金定格对照（确认零回归）

用 `sips` 或 Python `PIL` 拼合为两张 `<= 1040px` 宽的轻量 JPEG 对比长图（如 `/tmp/gg_night_seasons.jpg`、`/tmp/sonoma_night_seasons.jpg`），调用 `Read` 目视自检每张图的月面、月海、银河、星空、疏云与地景暗部曝光是否达标。如有需要微调参数，立即微调重测直到满意。

- [ ] **Step 4: 重新编译安装 Release 版 App & Saver 并启动验收**

```bash
rm -rf .build/arm64-apple-macosx/release/SolarWallpaper_SonomaHorizonRenderer.bundle .build/release/SolarWallpaper_SonomaHorizonRenderer.bundle
rm -rf .build/arm64-apple-macosx/release/SolarWallpaper_GoldenGateRenderer.bundle .build/release/SolarWallpaper_GoldenGateRenderer.bundle
bash Scripts/make-app.sh && bash Scripts/make-saver.sh
rm -rf /Applications/SolarWallpaper.app && cp -R dist/SolarWallpaper.app /Applications/SolarWallpaper.app
launchctl kickstart -k gui/$(id -u)/com.zoyanhui.solarwallpaper.watchdog
```

- [ ] **Step 5: 提交全部代码并向用户展示多季节夜间对比图路径与实测情况**

```bash
git add Tests/GoldenGateTests/GoldenGateRenderTests.swift Tests/SonomaHorizonTests/SonomaHorizonTests.swift
git commit -m "test: 补充多季节月相轨位与夜间视觉亮度自动化验收"
```

---

## Self-Review 检查结果

1. **Spec 覆盖度**：
   - `WallpaperKit/SkyEphemeris.swift` + `Package.swift` 依赖解耦 → Task 1 & 2；
   - 金门 & 索诺玛西南观星标定（`274°` / `256°`）且白昼 `sceneTrueSunDir` 零回归 → Task 1, 2, 4；
   - 月相联动夜间亮度梯度、金门海水去黑与暗视觉曝光、索诺玛入夜云层疏透（`0.19`）与云影减弱 → Task 2, 3, 4, 5；
   - 银河增强、M31/M45、索诺玛扩充至 70 颗星与两场景统一 `0.0175 rad` 高质量 3D 月面 → Task 3, 4, 5；
   - 单测 + 春夏秋冬与无月夜间对比图巡检 + Release 部署 → Task 6。
2. **类型与接口一致性**：`SkySiteConfig`、`.goldenGate`、`.sonomaHorizon`、`SkyEphemerisState` 字段名（`sceneTrueSunDir`、`moonLitSunDir`、`eqAxisX/Y/Z`、`moonDir`、`moonIllumination`、`moonAzimuthDeg`、`moonElevationDeg`）全篇一致；`GGFrameUniforms` 与 `SHUniforms` 末尾均追加 `float4 sceneTrueSunDir`，并注意 `SonomaMetalRenderer` 为 `compositePipeline` 绑定 buffer(0) 供夜间曝光缩放读取。
3. **无占位符**：所有核心结构体、接口和验证命令行均完整给出。
