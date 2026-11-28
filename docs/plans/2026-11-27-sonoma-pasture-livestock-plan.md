# 索诺玛草地牧群生态（牛与羊）实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 为「索诺玛天际 (Sonoma Horizon)」右下牧场草坡与远中景绿草甸新增 34 只按真实物理比例缩放、全天 24 小时走来走去低头吃草的 3D 牛群与绵羊群。

**Architecture:** 在 `SonomaHorizonGeometry` 中新增 `SonomaLivestockBuilder`（分体关节低面数牛/羊原型）与无状态 `SonomaLivestockSimulator`（确定性分段周期漫步状态机 + 安全草地围栏校验 + 前后蹄贴地采样），在 `SonomaHorizonRenderer`（`SonomaMetalRenderer` + `SonomaShaders2.metal.swift`）接入硬件实例化绘制与太阳阴影投射，并按 `windTime` 保持全倍速优雅漫步且兼顾高帧率性能。

**Tech Stack:** Swift 5.10 (`TOOLCHAINS=swift`), Swift Testing (`import Testing`), Metal Shading Language (MSL), Apple Silicon TBDR (Memoryless 4x MSAA + Early-Z + 2048² Shadow Map).

---

## 文件变动清单

| 文件 | 操作 | 核心职责 |
|---|---|---|
| `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaVertex.swift` | 修改 | 新增 48B `SonomaLivestockVertex` 与 48B `SonomaLivestockInstance` |
| `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaLivestockBuilder.swift` | 新增 | 构建真实米制比例分体关节 3D 牛（~2.30m×1.42m）与绵羊（~1.20m×0.82m）原型网格 |
| `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaLivestockSimulator.swift` | 新增 | 34 只牛羊牧区分布、安全草地校验、C¹ 连续漫步/吃草/转向状态机与四蹄贴地坡度计算 |
| `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaMetalRenderer.swift` | 修改 | 初始化牛羊原型/实例缓冲、Pass 0 增量阴影刷新（`abs(windTime - cached) >= 0.20`）与 Pass 1 实例化绘制 |
| `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift` | 修改 | 新增 `sh_deformLivestock` 关节变形、`sh_shadow_livestock_vertex`、`sh_livestock_vertex` 与 `sh_livestock_fragment` |
| `Tests/SonomaHorizonTests/SonomaHorizonTests.swift` | 修改 | 增补几何比例、牧区安全边界、随机移动与吃草切换、贴地精确度及渲染/GPU 性能测试 |

---

### Task 1: 扩展顶点/实例数据结构并构建 3D 牛与绵羊原型网格（TDD）

**Files:**
- Modify: `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaVertex.swift`
- Create: `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaLivestockBuilder.swift`
- Test: `Tests/SonomaHorizonTests/SonomaHorizonTests.swift`

- [ ] **Step 1: 在 `Tests/SonomaHorizonTests/SonomaHorizonTests.swift` 先行编写失败单测（几何比例与完整性）**

在 `SonomaHorizonGeometryTests` 套件末尾添加测试：
```swift
    @Test("牛羊 3D 原型网格比例真实（对齐 1.1m 栅栏）、四蹄精确接地 y=0 且无 NaN/退化面")
    func livestockPrototypeDimensionsAndIntegrity() {
        let cattle = SonomaLivestockBuilder.buildCattlePrototype()
        let sheep = SonomaLivestockBuilder.buildSheepPrototype()

        for (label, mesh, lenRange, heightRange) in [
            ("cattle", cattle, Float(2.05)...Float(2.55), Float(1.25)...Float(1.62)),
            ("sheep",  sheep,  Float(1.00)...Float(1.40), Float(0.70)...Float(0.95)),
        ] {
            #expect(!mesh.vertices.isEmpty && !mesh.indices.isEmpty, "\(label) 非空")
            #expect(mesh.indices.count % 3 == 0, "\(label) 索引为完整三角形")
            var minP = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
            var maxP = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
            for v in mesh.vertices {
                #expect(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
                #expect(v.normal.x.isFinite && v.normal.y.isFinite && v.normal.z.isFinite)
                #expect(abs(simd_length(v.normal) - 1.0) < 0.05)
                minP = simd_min(minP, v.position)
                maxP = simd_max(maxP, v.position)
            }
            let lengthZ = maxP.z - minP.z
            let heightY = maxP.y - minP.y
            #expect(abs(minP.y) < 0.03, "\(label) 四蹄最低点应严格贴合 y=0: minY=\(minP.y)")
            #expect(lenRange.contains(lengthZ), "\(label) 体长应符合真实比例: \(lengthZ)m")
            #expect(heightRange.contains(heightY), "\(label) 体高应符合真实比例: \(heightY)m")

            // 必须同时包含躯干(0)、两组对角腿(1,2)、颈头(3)与尾巴(4)部位编码
            let parts = Set(mesh.vertices.map { Int($0.uvAndPart.z.rounded()) })
            #expect(parts.isSuperset(of: [0, 1, 2, 3, 4]), "\(label) 关节部位完整: \(parts)")
        }
    }
```

- [ ] **Step 2: 运行单测确认失败（`SonomaLivestockBuilder` 尚未创建）**

Run: `TOOLCHAINS=swift swift test --filter livestockPrototypeDimensionsAndIntegrity`
Expected: FAIL — `cannot find 'SonomaLivestockBuilder' in scope`

- [ ] **Step 3: 在 `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaVertex.swift` 末尾追加动物顶点与实例结构体**

在 `SonomaVertex.swift`（`SonomaStarVertex` 之后、`SonomaMeshAccumulator` 之前）添加：
```swift
/// 48 字节对齐牧群动物 3D 顶点（与 MSL `SHLivestockIn` 严格同构；+Z 为前方，+Y 为上，y=0 为四蹄底面）
public struct SonomaLivestockVertex: Sendable {
    public var position: SIMD3<Float>   // 16B
    public var normal: SIMD3<Float>     // 16B
    /// x,y = 体表花斑坐标; z = 关节部位(0躯干, 1左前右后腿, 2右前左后腿, 3颈头耳角, 4尾); w = 毛色分区(0牛主色, 0.15牛白斑, 0.30角蹄鼻, 0.50羊绒体, 0.75羊深头蹄)
    public var uvAndPart: SIMD4<Float>  // 16B -> 合计 48B

    public init(position: SIMD3<Float>, normal: SIMD3<Float>, uv: SIMD2<Float>, part: Float, coatMask: Float) {
        self.position = position
        self.normal = normal
        self.uvAndPart = SIMD4<Float>(uv.x, uv.y, part, coatMask)
    }
}

/// 48 字节对齐硬件实例化牧群动物描述（与 MSL `SHLivestockInstance` 严格同构）
public struct SonomaLivestockInstance: Sendable {
    /// xyz = 实时贴地世界坐标, w = 个体体型缩放
    public var posAndScale: SIMD4<Float>
    /// x = cos(yaw), y = 坡度俯仰倾角(rad), z = sin(yaw), w = 行走步态相位(rad)
    public var dirAndGait: SIMD4<Float>
    /// x = 低头吃草权重(0..1), y = 迈步幅度(0..1), z = 毛色品种变体(0..1), w = 物种(0牛, 1羊)
    public var animAndCoat: SIMD4<Float>

    public init(
        position: SIMD3<Float>,
        scale: Float,
        yaw: Float,
        slopePitch: Float,
        gaitPhase: Float,
        grazeAmount: Float,
        moveSpeedNorm: Float,
        coatVariant: Float,
        speciesFlag: Float
    ) {
        self.posAndScale = SIMD4<Float>(position.x, position.y, position.z, scale)
        self.dirAndGait = SIMD4<Float>(cos(yaw), slopePitch, sin(yaw), gaitPhase)
        self.animAndCoat = SIMD4<Float>(grazeAmount, moveSpeedNorm, coatVariant, speciesFlag)
    }
}
```

- [ ] **Step 4: 创建 `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaLivestockBuilder.swift`**

实现低面数写实分体关节牛与绵羊原型构建器（全局部坐标系 `+Z` 向前、`+Y` 向上、四蹄底面 `y = 0`）：
```swift
import Foundation
import simd

/// 索诺玛草原牧群三维低面数关节原型构建器（牛：体长 ~2.30m / 肩高 ~1.42m；绵羊：体长 ~1.20m / 背高 ~0.82m）
public enum SonomaLivestockBuilder {

    public struct LivestockMesh: Sendable {
        public let vertices: [SonomaLivestockVertex]
        public let indices: [UInt32]
    }

    public static func buildCattlePrototype() -> LivestockMesh {
        var verts: [SonomaLivestockVertex] = []
        var idx: [UInt32] = []

        // 1. 强壮牛躯干（肩峰略隆起、胸腹厚实、腰臀饱满：总躯干 z ∈ [-0.88, +0.76], y ∈ [0.64, 1.42]）
        appendLoftedBody(
            stations: [
                (z: -0.88, centerY: 1.04, rx: 0.16, ry: 0.20, coatMask: 0.00), // 尾臀端
                (z: -0.62, centerY: 1.04, rx: 0.36, ry: 0.35, coatMask: 0.00), // 后胯
                (z: -0.15, centerY: 0.99, rx: 0.42, ry: 0.39, coatMask: 0.00), // 腹中段
                (z:  0.34, centerY: 1.02, rx: 0.39, ry: 0.39, coatMask: 0.00), // 胸肩隆起
                (z:  0.66, centerY: 1.06, rx: 0.28, ry: 0.30, coatMask: 0.00), // 前胸颈根
                (z:  0.76, centerY: 1.12, rx: 0.16, ry: 0.18, coatMask: 0.00), // 颈接口
            ],
            sides: 8, part: 0.0, vertices: &verts, indices: &idx
        )

        // 2. 牛颈、头部、口鼻与双耳短角（part = 3.0，绕肩颈根 (0, 1.06, 0.66) 随 grazeAmount 低头吃草）
        appendLoftedBody(
            stations: [
                (z: 0.64, centerY: 1.08, rx: 0.17, ry: 0.20, coatMask: 0.00), // 颈基
                (z: 0.92, centerY: 1.18, rx: 0.14, ry: 0.17, coatMask: 0.00), // 颈中
                (z: 1.12, centerY: 1.24, rx: 0.15, ry: 0.16, coatMask: 0.15), // 后脑（带白脸区域标定）
                (z: 1.32, centerY: 1.13, rx: 0.12, ry: 0.13, coatMask: 0.15), // 鼻梁
                (z: 1.44, centerY: 1.04, rx: 0.09, ry: 0.09, coatMask: 0.30), // 深色口鼻端
            ],
            sides: 8, part: 3.0, vertices: &verts, indices: &idx
        )
        // 双耳与短角
        for side in [Float(-1.0), Float(1.0)] {
            appendTaperedLimb(
                from: SIMD3<Float>(0.10 * side, 1.30, 1.10),
                to: SIMD3<Float>(0.25 * side, 1.38, 1.06),
                rBase: 0.045, rTip: 0.015, sides: 5,
                part: 3.0, coatMask: 0.30, vertices: &verts, indices: &idx
            )
            appendTaperedLimb(
                from: SIMD3<Float>(0.12 * side, 1.25, 1.12),
                to: SIMD3<Float>(0.27 * side, 1.23, 1.13),
                rBase: 0.038, rTip: 0.014, sides: 5,
                part: 3.0, coatMask: 0.00, vertices: &verts, indices: &idx
            )
        }

        // 3. 四条粗细收束的牛腿与深色牛蹄（底面严格抵达 y = 0.00；对角配对：左前+右后 part=1，右前+左后 part=2）
        let legs: [(x: Float, zTop: Float, zBot: Float, part: Float)] = [
            (-0.22,  0.42,  0.44, 1.0), // 左前
            ( 0.22, -0.62, -0.64, 1.0), // 右后
            ( 0.22,  0.42,  0.44, 2.0), // 右前
            (-0.22, -0.62, -0.64, 2.0), // 左后
        ]
        for leg in legs {
            appendTaperedLimb(
                from: SIMD3<Float>(leg.x, 0.80, leg.zTop),
                to: SIMD3<Float>(leg.x, 0.10, leg.zBot),
                rBase: 0.095, rTip: 0.055, sides: 6,
                part: leg.part, coatMask: 0.15, vertices: &verts, indices: &idx
            )
            appendTaperedLimb(
                from: SIMD3<Float>(leg.x, 0.10, leg.zBot),
                to: SIMD3<Float>(leg.x, 0.00, leg.zBot + 0.01),
                rBase: 0.055, rTip: 0.058, sides: 6,
                part: leg.part, coatMask: 0.30, vertices: &verts, indices: &idx
            )
        }

        // 4. 下垂摆尾（part = 4.0）
        appendTaperedLimb(
            from: SIMD3<Float>(0.0, 1.10, -0.84),
            to: SIMD3<Float>(0.0, 0.56, -0.92),
            rBase: 0.032, rTip: 0.022, sides: 5,
            part: 4.0, coatMask: 0.30, vertices: &verts, indices: &idx
        )

        return LivestockMesh(vertices: verts, indices: idx)
    }

    public static func buildSheepPrototype() -> LivestockMesh {
        var verts: [SonomaLivestockVertex] = []
        var idx: [UInt32] = []

        // 1. 圆润蓬松羊绒躯干（z ∈ [-0.46, +0.36], y ∈ [0.34, 0.82]）
        appendLoftedBody(
            stations: [
                (z: -0.46, centerY: 0.56, rx: 0.14, ry: 0.14, coatMask: 0.50),
                (z: -0.30, centerY: 0.57, rx: 0.29, ry: 0.25, coatMask: 0.50),
                (z: -0.04, centerY: 0.56, rx: 0.31, ry: 0.26, coatMask: 0.50),
                (z:  0.22, centerY: 0.57, rx: 0.27, ry: 0.24, coatMask: 0.50),
                (z:  0.36, centerY: 0.60, rx: 0.16, ry: 0.16, coatMask: 0.50),
            ],
            sides: 8, part: 0.0, vertices: &verts, indices: &idx
        )

        // 2. 小巧深色羊头、垂耳（part = 3.0，总长至 +0.74m -> 总长 ~1.20m）
        appendLoftedBody(
            stations: [
                (z: 0.32, centerY: 0.60, rx: 0.12, ry: 0.13, coatMask: 0.50), // 毛领颈根
                (z: 0.50, centerY: 0.67, rx: 0.11, ry: 0.11, coatMask: 0.75), // 后颅
                (z: 0.66, centerY: 0.60, rx: 0.08, ry: 0.08, coatMask: 0.75), // 鼻梁
                (z: 0.74, centerY: 0.54, rx: 0.055, ry: 0.055, coatMask: 0.75), // 吻端
            ],
            sides: 7, part: 3.0, vertices: &verts, indices: &idx
        )
        for side in [Float(-1.0), Float(1.0)] {
            appendTaperedLimb(
                from: SIMD3<Float>(0.08 * side, 0.68, 0.52),
                to: SIMD3<Float>(0.18 * side, 0.62, 0.50),
                rBase: 0.032, rTip: 0.015, sides: 5,
                part: 3.0, coatMask: 0.75, vertices: &verts, indices: &idx
            )
        }

        // 3. 四条细短深色羊腿（y = 0.00 严格贴地）
        let legs: [(x: Float, z: Float, part: Float)] = [
            (-0.15,  0.20, 1.0),
            ( 0.15, -0.28, 1.0),
            ( 0.15,  0.20, 2.0),
            (-0.15, -0.28, 2.0),
        ]
        for leg in legs {
            appendTaperedLimb(
                from: SIMD3<Float>(leg.x, 0.44, leg.z),
                to: SIMD3<Float>(leg.x, 0.00, leg.z),
                rBase: 0.052, rTip: 0.034, sides: 6,
                part: leg.part, coatMask: 0.75, vertices: &verts, indices: &idx
            )
        }

        // 4. 短小羊尾（part = 4.0）
        appendTaperedLimb(
            from: SIMD3<Float>(0.0, 0.58, -0.44),
            to: SIMD3<Float>(0.0, 0.42, -0.49),
            rBase: 0.045, rTip: 0.025, sides: 5,
            part: 4.0, coatMask: 0.50, vertices: &verts, indices: &idx
        )

        return LivestockMesh(vertices: verts, indices: idx)
    }

    // MARK: - 通用分体棱柱与锥台几何辅助

    private static func appendLoftedBody(
        stations: [(z: Float, centerY: Float, rx: Float, ry: Float, coatMask: Float)],
        sides: Int,
        part: Float,
        vertices: inout [SonomaLivestockVertex],
        indices: inout [UInt32]
    ) {
        guard stations.count >= 2 else { return }
        let ringBase = UInt32(vertices.count)
        let stride = UInt32(sides + 1)

        // 前端与后端中心封盖顶点索引延后生成，先放环面
        for (si, st) in stations.enumerated() {
            let vCoord = Float(si) / Float(stations.count - 1)
            for s in 0...sides {
                let uCoord = Float(s) / Float(sides)
                let ang = uCoord * 2.0 * .pi
                let ca = cos(ang), sa = sin(ang)
                let pos = SIMD3<Float>(ca * st.rx, st.centerY + sa * st.ry, st.z)
                // 法线结合径向与略微端面倾斜
                let zTilt: Float = (si == 0) ? -0.45 : ((si == stations.count - 1) ? 0.45 : 0.0)
                let nrm = simd_normalize(SIMD3<Float>(ca / max(st.rx, 0.05), sa / max(st.ry, 0.05), zTilt))
                vertices.append(SonomaLivestockVertex(
                    position: pos,
                    normal: nrm,
                    uv: SIMD2<Float>(uCoord * 2.0, vCoord * 2.0),
                    part: part,
                    coatMask: st.coatMask
                ))
            }
        }
        for r in 0..<(stations.count - 1) {
            for s in 0..<sides {
                let i0 = ringBase + UInt32(r) * stride + UInt32(s)
                let i1 = i0 + 1
                let i2 = i0 + stride
                let i3 = i2 + 1
                indices.append(contentsOf: [i0, i2, i3, i0, i3, i1])
            }
        }

        // 前后端封口盖帽，防止俯视或斜视出现空心断面
        let backCapIdx = UInt32(vertices.count)
        let stBack = stations.first!
        vertices.append(SonomaLivestockVertex(
            position: SIMD3<Float>(0, stBack.centerY, stBack.z - 0.02),
            normal: SIMD3<Float>(0, 0, -1),
            uv: SIMD2<Float>(0.5, 0.0),
            part: part,
            coatMask: stBack.coatMask
        ))
        for s in 0..<sides {
            let i0 = ringBase + UInt32(s)
            let i1 = i0 + 1
            indices.append(contentsOf: [backCapIdx, i1, i0])
        }

        let frontCapIdx = UInt32(vertices.count)
        let stFront = stations.last!
        let frontRow = ringBase + UInt32(stations.count - 1) * stride
        vertices.append(SonomaLivestockVertex(
            position: SIMD3<Float>(0, stFront.centerY, stFront.z + 0.02),
            normal: SIMD3<Float>(0, 0, 1),
            uv: SIMD2<Float>(0.5, 1.0),
            part: part,
            coatMask: stFront.coatMask
        ))
        for s in 0..<sides {
            let i0 = frontRow + UInt32(s)
            let i1 = i0 + 1
            indices.append(contentsOf: [frontCapIdx, i0, i1])
        }
    }

    private static func appendTaperedLimb(
        from a: SIMD3<Float>,
        to b: SIMD3<Float>,
        rBase: Float,
        rTip: Float,
        sides: Int,
        part: Float,
        coatMask: Float,
        vertices: inout [SonomaLivestockVertex],
        indices: inout [UInt32]
    ) {
        let axis = b - a
        let len = simd_length(axis)
        guard len > 1e-4 else { return }
        let dir = axis / len
        let ref = abs(dir.y) < 0.92 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let t1 = simd_normalize(simd_cross(ref, dir))
        let t2 = simd_cross(dir, t1)

        let base = UInt32(vertices.count)
        for i in 0...sides {
            let u = Float(i) / Float(sides)
            let ang = u * 2.0 * .pi
            let radial = t1 * cos(ang) + t2 * sin(ang)
            vertices.append(SonomaLivestockVertex(
                position: a + radial * rBase,
                normal: radial,
                uv: SIMD2<Float>(u, 0.0),
                part: part,
                coatMask: coatMask
            ))
            vertices.append(SonomaLivestockVertex(
                position: b + radial * rTip,
                normal: radial,
                uv: SIMD2<Float>(u, 1.0),
                part: part,
                coatMask: coatMask
            ))
        }
        for i in 0..<sides {
            let i0 = base + UInt32(i * 2)
            indices.append(contentsOf: [i0, i0 + 1, i0 + 3, i0, i0 + 3, i0 + 2])
        }
    }
}
```

- [ ] **Step 5: 运行单测确认通过**

Run: `TOOLCHAINS=swift swift test --filter livestockPrototypeDimensionsAndIntegrity`
Expected: PASS

- [ ] **Step 6: 提交 Task 1**

```bash
git add Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaVertex.swift Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaLivestockBuilder.swift Tests/SonomaHorizonTests/SonomaHorizonTests.swift
git commit -m "feat(sonoma): 新增牛羊 3D 关节原型网格与实例数据结构"
```

---

### Task 2: 实现确定性贴地漫步吃草模拟器 `SonomaLivestockSimulator`（TDD）

**Files:**
- Create: `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaLivestockSimulator.swift`
- Test: `Tests/SonomaHorizonTests/SonomaHorizonTests.swift`

- [ ] **Step 1: 在 `Tests/SonomaHorizonTests/SonomaHorizonTests.swift` 编写失败单测（牧群规模、安全草地、位移与吃草姿态切换、精确贴地）**

```swift
    @Test("牧群漫步模拟器：34 只牛羊全天安全贴地游走并交替低头吃草")
    func livestockSimulatorGrazeWanderAndGrounding() {
        let s0 = SonomaLivestockSimulator.simulate(windTime: 0.0)
        let s1 = SonomaLivestockSimulator.simulate(windTime: 18.0)
        let s2 = SonomaLivestockSimulator.simulate(windTime: 42.0)

        #expect(s0.cattle.count == 20, "牛群应包含右下 9 头 + 远草甸 11 头 = 20 头")
        #expect(s0.sheep.count == 14, "羊群应包含右下近前 7 只 + 中坡 7 只 = 14 只")

        // 1. 校验任意时刻所有牛羊均落在安全草地且严格贴合 terrainHeight(x, z)
        for sample in [s0, s1, s2] {
            for inst in sample.cattle + sample.sheep {
                let p = SIMD3<Float>(inst.posAndScale.x, inst.posAndScale.y, inst.posAndScale.z)
                #expect(p.x.isFinite && p.y.isFinite && p.z.isFinite)
                #expect(SonomaTerrainBuilder.mainVineyardMask(x: p.x, z: p.z) < 0.05, "牛羊不得闯入葡萄园: \(p)")
                if p.z < 200.0 {
                    #expect(p.x > SonomaTerrainBuilder.fencePathX(z: p.z) + 3.5, "右下牛羊不得穿越木栅栏: \(p)")
                }
                let expectedY = SonomaTerrainBuilder.terrainHeight(x: p.x, z: p.z)
                #expect(abs(p.y - expectedY) < 0.25, "四蹄必须贴合地面高程: y=\(p.y) vs ground=\(expectedY)")
            }
        }

        // 2. 验证动物真实发生移动与低头吃草切换（非静止模型）
        let all0 = s0.cattle + s0.sheep
        let all1 = s1.cattle + s1.sheep
        let all2 = s2.cattle + s2.sheep
        var movedCount = 0
        var grazingValues: [Float] = []
        for i in 0..<all0.count {
            let p0 = SIMD2<Float>(all0[i].posAndScale.x, all0[i].posAndScale.z)
            let p1 = SIMD2<Float>(all1[i].posAndScale.x, all1[i].posAndScale.z)
            let p2 = SIMD2<Float>(all2[i].posAndScale.x, all2[i].posAndScale.z)
            if simd_distance(p0, p1) > 1.2 || simd_distance(p1, p2) > 1.2 {
                movedCount += 1
            }
            grazingValues.append(all0[i].animAndCoat.x)
            grazingValues.append(all1[i].animAndCoat.x)
        }
        #expect(movedCount >= 20, "绝大多数牛羊应在 18s~42s 周期内明显在草地走动: moved=\(movedCount)")
        #expect((grazingValues.min() ?? 1.0) < 0.15 && (grazingValues.max() ?? 0.0) > 0.75,
                "牧群应同时包含抬头走动(≈0)与低头吃草(≈1)状态")
    }
```

- [ ] **Step 2: 运行测试确认失败**

Run: `TOOLCHAINS=swift swift test --filter livestockSimulatorGrazeWanderAndGrounding`
Expected: FAIL — `cannot find 'SonomaLivestockSimulator' in scope`

- [ ] **Step 3: 创建 `Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaLivestockSimulator.swift`**

实现确定性无状态牧群模拟器，包括安全围栏校验、橡树/灌木避让、五次平滑航点步进、提前原地平滑转向、以及前后蹄坡度采样：
```swift
import Foundation
import simd

/// 索诺玛草原牧群（牛与羊）确定性无状态漫步、吃草与实时地形贴地模拟器
public enum SonomaLivestockSimulator {

    public struct HerdSnapshot: Sendable {
        public let cattle: [SonomaLivestockInstance]
        public let sheep: [SonomaLivestockInstance]
    }

    private struct AnimalSpec {
        let id: Int
        let speciesFlag: Float // 0 = 牛, 1 = 羊
        let homeCenter: SIMD2<Float>
        let wanderRadius: Float
        let isFarMeadow: Bool
        let cycleDuration: Float
        let phaseOffset: Float
        let scale: Float
        let coatVariant: Float
    }

    // 避让右下牧场 5 棵老橡树中心及近旁主要树干基座
    private static let rightPastureOakObstacles: [(x: Float, z: Float, r: Float)] = [
        ( 58.0, -68.0, 6.2),
        ( 71.0, -78.0, 5.0),
        ( 49.0, -82.0, 4.8),
        ( 94.0, -64.0, 5.4),
        (114.0, -88.0, 5.4),
    ]

    private static let herdSpecs: [AnimalSpec] = {
        var specs: [AnimalSpec] = []
        var idSeq = 0

        func addGroup(count: Int, species: Float, center: SIMD2<Float>, radius: Float, isFar: Bool, scaleRange: ClosedRange<Float>) {
            for k in 0..<count {
                let h1 = SonomaNoise.hash2i(Int32(idSeq), 11, seed: 6101)
                let h2 = SonomaNoise.hash2i(Int32(idSeq), 29, seed: 6121)
                let h3 = SonomaNoise.hash2i(Int32(idSeq), 47, seed: 6143)
                let cycle = 26.0 + h1 * 18.0
                let phase = h2 * cycle + Float(k) * 3.7
                let scale = scaleRange.lowerBound + h3 * (scaleRange.upperBound - scaleRange.lowerBound)
                specs.append(AnimalSpec(
                    id: idSeq,
                    speciesFlag: species,
                    homeCenter: center,
                    wanderRadius: radius,
                    isFarMeadow: isFar,
                    cycleDuration: cycle,
                    phaseOffset: phase,
                    scale: scale,
                    coatVariant: h1
                ))
                idSeq += 1
            }
        }

        // 右下牧场西翼牛群 (5)、东翼牛群 (4) + 远中景第 3 叠绿草甸牛群 (11) = 20 头牛
        addGroup(count: 5,  species: 0.0, center: SIMD2<Float>( 74.0, -88.0), radius: 22.0, isFar: false, scaleRange: 0.92...1.12)
        addGroup(count: 4,  species: 0.0, center: SIMD2<Float>(124.0, -24.0), radius: 24.0, isFar: false, scaleRange: 0.92...1.10)
        addGroup(count: 11, species: 0.0, center: SIMD2<Float>(-8.0,  592.0), radius: 48.0, isFar: true,  scaleRange: 0.94...1.14)

        // 右下牧场近前羊群 (7) + 中坡羊群 (7) = 14 只羊
        addGroup(count: 7, species: 1.0, center: SIMD2<Float>(66.0, -124.0), radius: 18.0, isFar: false, scaleRange: 0.88...1.10)
        addGroup(count: 7, species: 1.0, center: SIMD2<Float>(98.0,  -42.0), radius: 20.0, isFar: false, scaleRange: 0.88...1.10)

        return specs
    }()

    public static func simulate(windTime: Float) -> HerdSnapshot {
        var cattle: [SonomaLivestockInstance] = []
        var sheep: [SonomaLivestockInstance] = []
        cattle.reserveCapacity(20)
        sheep.reserveCapacity(14)

        for spec in herdSpecs {
            let inst = evaluateAnimal(spec, windTime: windTime)
            if spec.speciesFlag < 0.5 {
                cattle.append(inst)
            } else {
                sheep.append(inst)
            }
        }
        return HerdSnapshot(cattle: cattle, sheep: sheep)
    }

    private static func evaluateAnimal(_ spec: AnimalSpec, windTime: Float) -> SonomaLivestockInstance {
        let localT = max(0.0, windTime) + spec.phaseOffset
        let cycleIdx = Int(floor(localT / spec.cycleDuration))
        let u = (localT / spec.cycleDuration) - Float(cycleIdx)

        let p0 = waypoint(for: spec, cycleIndex: cycleIdx)
        let p1 = waypoint(for: spec, cycleIndex: cycleIdx + 1)
        let p2 = waypoint(for: spec, cycleIndex: cycleIdx + 2)

        let dir01 = p1 - p0
        let yaw01 = simd_length_squared(dir01) > 1e-4 ? atan2(dir01.x, dir01.y) : 0.0
        let dir12 = p2 - p1
        let yaw12 = simd_length_squared(dir12) > 1e-4 ? atan2(dir12.x, dir12.y) : yaw01

        let posXZ: SIMD2<Float>
        let yaw: Float
        let moveSpeedNorm: Float
        let grazeAmount: Float

        if u < 0.36 {
            // 缓步从 p0 走往 p1（五次平滑起停）
            let s = smootherstep(0.0, 0.36, u)
            posXZ = simd_mix(p0, p1, SIMD2<Float>(repeating: s))
            yaw = yaw01
            moveSpeedNorm = sin(min(1.0, max(0.0, u / 0.36)) * .pi)
            grazeAmount = 0.0
        } else if u < 0.43 {
            // 到达停稳并低头吃草
            posXZ = p1
            yaw = yaw01
            moveSpeedNorm = 0.0
            grazeAmount = smoothstep(0.36, 0.43, u)
        } else if u < 0.90 {
            // 低头专心吃草，伴有轻微自然啃草点头
            posXZ = p1
            yaw = yaw01
            moveSpeedNorm = 0.0
            let nibble = 0.08 * sin((u - 0.43) * 28.0 + Float(spec.id) * 1.7)
            grazeAmount = min(1.0, max(0.78, 0.92 + nibble))
        } else {
            // 吃饱抬头并提前平滑转向下一段朝向 p1 -> p2
            posXZ = p1
            let turnT = smoothstep(0.90, 1.00, u)
            yaw = lerpAngle(yaw01, yaw12, t: turnT)
            moveSpeedNorm = 0.0
            grazeAmount = 1.0 - smoothstep(0.90, 0.96, u)
        }

        // 按前后蹄间距采集精确地形高程与沿纵轴坡度俯仰角
        let fwdXZ = SIMD2<Float>(sin(yaw), cos(yaw))
        let probeHalf: Float = (spec.speciesFlag < 0.5 ? 0.72 : 0.40) * spec.scale
        let pf = posXZ + fwdXZ * probeHalf
        let pb = posXZ - fwdXZ * probeHalf
        let hFront = SonomaTerrainBuilder.terrainHeight(x: pf.x, z: pf.y)
        let hBack  = SonomaTerrainBuilder.terrainHeight(x: pb.x, z: pb.y)
        let groundY = 0.5 * (hFront + hBack) - 0.02
        let slopePitch = max(-0.48, min(0.48, atan2(hFront - hBack, 2.0 * probeHalf)))

        let stepDist = simd_distance(p0, p1)
        let walkProgress = min(1.0, max(0.0, u / 0.36))
        let gaitPhase = Float(cycleIdx) * 12.0 + walkProgress * stepDist * (spec.speciesFlag < 0.5 ? 3.2 : 4.8)

        return SonomaLivestockInstance(
            position: SIMD3<Float>(posXZ.x, groundY, posXZ.y),
            scale: spec.scale,
            yaw: yaw,
            slopePitch: slopePitch,
            gaitPhase: gaitPhase,
            grazeAmount: grazeAmount,
            moveSpeedNorm: moveSpeedNorm,
            coatVariant: spec.coatVariant,
            speciesFlag: spec.speciesFlag
        )
    }

    private static func waypoint(for spec: AnimalSpec, cycleIndex: Int) -> SIMD2<Float> {
        let seedBase = Int32(spec.id * 97 + cycleIndex * 31)
        for attempt in 0..<12 {
            let r1 = SonomaNoise.hash2i(seedBase + Int32(attempt * 13), 3, seed: 6203)
            let r2 = SonomaNoise.hash2i(seedBase + Int32(attempt * 17), 7, seed: 6217)
            let ang = r1 * 2.0 * .pi
            let dist = sqrt(r2) * spec.wanderRadius
            let cand = spec.homeCenter + SIMD2<Float>(cos(ang) * dist, sin(ang) * dist * 0.85)
            if isSafePasturePoint(cand, isFarMeadow: spec.isFarMeadow) {
                return cand
            }
        }
        return spec.homeCenter
    }

    private static func isSafePasturePoint(_ p: SIMD2<Float>, isFarMeadow: Bool) -> Bool {
        if SonomaTerrainBuilder.mainVineyardMask(x: p.x, z: p.y) > 0.01 { return false }
        if SonomaTerrainBuilder.upperVineyardMask(x: p.x, z: p.y) > 0.01 { return false }
        if SonomaTerrainBuilder.terrainNormal(x: p.x, z: p.y).y < 0.70 { return false }

        if isFarMeadow {
            let meadowMask = SonomaNoise.gaussian2D(p.x, p.y, cx: -6.0, cz: 635.0, rx: 175.0, rz: 155.0, angle: 0.06)
            return meadowMask > 0.45
        } else {
            if p.x < SonomaTerrainBuilder.fencePathX(z: p.y) + 5.5 { return false }
            if p.x > 160.0 || p.y < -172.0 || p.y > 38.0 { return false }
            for obs in rightPastureOakObstacles {
                if hypot(p.x - obs.x, p.y - obs.z) < obs.r { return false }
            }
            return true
        }
    }

    @inline(__always)
    private static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - e0) / (e1 - e0)))
        return t * t * (3.0 - 2.0 * t)
    }

    @inline(__always)
    private static func smootherstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - e0) / (e1 - e0)))
        return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
    }

    @inline(__always)
    private static func lerpAngle(_ a: Float, _ b: Float, t: Float) -> Float {
        var diff = (b - a).truncatingRemainder(dividingBy: 2.0 * .pi)
        if diff > .pi { diff -= 2.0 * .pi }
        if diff < -.pi { diff += 2.0 * .pi }
        return a + diff * t
    }
}
```

- [ ] **Step 4: 运行测试确认通过**

Run: `TOOLCHAINS=swift swift test --filter livestockSimulatorGrazeWanderAndGrounding`
Expected: PASS

- [ ] **Step 5: 提交 Task 2**

```bash
git add Sources/SonomaHorizon/SonomaHorizonGeometry/SonomaLivestockSimulator.swift Tests/SonomaHorizonTests/SonomaHorizonTests.swift
git commit -m "feat(sonoma): 实现 34 只牛羊确定性漫步吃草与四蹄贴地模拟器"
```

---

### Task 3: 升级 `SonomaMetalRenderer` 与 `SonomaShaders2.metal.swift` 渲染牧群与投射阴影

**Files:**
- Modify: `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaMetalRenderer.swift`
- Modify: `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift`

- [ ] **Step 1: 在 `SonomaShaders2.metal.swift` 新增 `SHLivestockIn`、`SHLivestockInstance`、`sh_deformLivestock`、`sh_shadow_livestock_vertex`、`sh_livestock_vertex` 与 `sh_livestock_fragment`**

在 `SonomaShaders2.metal.swift` 的 `sh_hawk_fragment` 之后、`Pass 2` 雾通道之前插入以下完整 Pass 1F 着色器代码：
```metal
    // =========================================================================
    // Pass 1F: 草原放牧牛羊群（3D 分体关节变形 + 荷斯坦/海福特/安格斯/绵羊毛色 + 太阳阴影）
    // =========================================================================
    struct SHLivestockIn {
        float3 position  [[attribute(0)]];
        float3 normal    [[attribute(1)]];
        float4 uvAndPart [[attribute(2)]]; // xy=uv, z=part(0躯干,1/2腿,3颈头,4尾), w=coatMask
    };

    struct SHLivestockInstance {
        float4 posAndScale; // xyz=贴地世界坐标, w=体型缩放
        float4 dirAndGait;  // x=cos(yaw), y=slopePitch, z=sin(yaw), w=gaitPhase
        float4 animAndCoat; // x=grazeAmount, y=moveSpeedNorm, z=coatVariant, w=species(0牛,1羊)
    };

    struct SHLivestockVaryings {
        float4 position [[position]];
        float3 worldPos;
        float3 normal;
        float2 uv;
        float  coatMask;
        float  coatVariant;
        float  species;
    };

    inline void sh_deformLivestock(
        SHLivestockIn in,
        SHLivestockInstance inst,
        float windTime,
        thread float3& outWorldPos,
        thread float3& outWorldNrm
    ) {
        float3 p = in.position;
        float3 n = in.normal;
        int part = int(round(in.uvAndPart.z));
        float species = inst.animAndCoat.w;
        float graze = inst.animAndCoat.x;
        float moveAmp = inst.animAndCoat.y;
        float gait = inst.dirAndGait.w;

        if (part == 1 || part == 2) {
            float pivotY = mix(0.78, 0.44, species);
            float legSgn = (part == 1) ? 1.0 : -1.0;
            float ang = sin(gait) * legSgn * moveAmp * 0.28;
            float c = cos(ang), s = sin(ang);
            float dy = p.y - pivotY;
            float zOff = (p.z > 0.0) ? mix(0.42, 0.20, species) : mix(-0.62, -0.28, species);
            float dz = p.z - zOff;
            p.y = pivotY + dy * c - dz * s;
            p.z = zOff   + dy * s + dz * c;
            float ny = n.y * c - n.z * s;
            float nz = n.y * s + n.z * c;
            n.y = ny; n.z = nz;
        } else if (part == 3) {
            float3 neckPivot = (species < 0.5) ? float3(0.0, 1.04, 0.64) : float3(0.0, 0.58, 0.32);
            float nibble = sin(windTime * 2.6 + inst.posAndScale.x * 1.3) * 0.045 * graze;
            float headPitch = graze * 0.72 + nibble; // 正值绕 X 轴向下俯仰低头吃草
            float c = cos(headPitch), s = sin(headPitch);
            float3 rel = p - neckPivot;
            p.y = neckPivot.y + rel.y * c - rel.z * s;
            p.z = neckPivot.z + rel.y * s + rel.z * c;
            float ny = n.y * c - n.z * s;
            float nz = n.y * s + n.z * c;
            n.y = ny; n.z = nz;
        } else if (part == 4) {
            float swish = sin(windTime * 2.1 + inst.posAndScale.z * 1.7) * 0.05;
            p.x += swish * max(0.0, mix(1.10, 0.58, species) - p.y);
        }

        // 缩放并施加沿体纵轴坡度俯仰 (slopePitch: +Z 抬高对应 -X 旋转)
        p *= inst.posAndScale.w;
        float pitch = inst.dirAndGait.y;
        float cp = cos(pitch), sp = sin(pitch);
        float py = p.y * cp + p.z * sp;
        float pz = -p.y * sp + p.z * cp;
        p.y = py; p.z = pz;
        float ny = n.y * cp + n.z * sp;
        float nz = -n.y * sp + n.z * cp;
        n.y = ny; n.z = nz;

        // 偏航旋转至世界朝向 (sinY, 0, cosY) = (dir.z, 0, dir.x)
        float cy = inst.dirAndGait.x;
        float sy = inst.dirAndGait.z;
        outWorldPos = inst.posAndScale.xyz + float3(p.x * cy + p.z * sy, p.y, -p.x * sy + p.z * cy);
        outWorldNrm = normalize(float3(n.x * cy + n.z * sy, n.y, -n.x * sy + n.z * cy));
    }

    vertex float4 sh_shadow_livestock_vertex(
        SHLivestockIn in [[stage_in]],
        uint iid [[instance_id]],
        constant SHUniforms& u [[buffer(0)]],
        device const SHLivestockInstance* instances [[buffer(2)]]
    ) {
        float3 wp, wn;
        sh_deformLivestock(in, instances[iid], u.timeAndFactors.x, wp, wn);
        return u.lightViewProj * float4(wp, 1.0);
    }

    vertex SHLivestockVaryings sh_livestock_vertex(
        SHLivestockIn in [[stage_in]],
        uint iid [[instance_id]],
        constant SHUniforms& u [[buffer(0)]],
        device const SHLivestockInstance* instances [[buffer(2)]]
    ) {
        SHLivestockInstance inst = instances[iid];
        float3 wp, wn;
        sh_deformLivestock(in, inst, u.timeAndFactors.x, wp, wn);
        SHLivestockVaryings out;
        out.position = u.viewProj * float4(wp, 1.0);
        out.worldPos = wp;
        out.normal = wn;
        out.uv = in.uvAndPart.xy;
        out.coatMask = in.uvAndPart.w;
        out.coatVariant = inst.animAndCoat.z;
        out.species = inst.animAndCoat.w;
        return out;
    }

    fragment float4 sh_livestock_fragment(
        SHLivestockVaryings in [[stage_in]],
        constant SHUniforms& u [[buffer(0)]],
        texture2d<float> cloudTex  [[texture(1)]],
        depth2d<float>   shadowTex [[texture(3)]],
        sampler smp [[sampler(0)]]
    ) {
        float3 N = normalize(in.normal);
        float3 L = normalize(u.sunDirAndFog.xyz);
        float mask = in.coatMask;
        float v = in.coatVariant;
        float3 albedo;

        if (in.species < 0.5) {
            if (mask > 0.24) {
                albedo = float3(0.035, 0.030, 0.028); // 深色角、蹄、鼻
            } else if (mask > 0.08) {
                albedo = (v < 0.72) ? float3(0.74, 0.72, 0.67) : float3(0.042, 0.035, 0.030);
            } else if (v < 0.38) {
                float patchNoise = sh_fbm3(float3(in.uv * 2.2, v * 17.0 + 1.3));
                float spot = smoothstep(0.46, 0.54, patchNoise);
                albedo = mix(float3(0.028, 0.028, 0.032), float3(0.76, 0.74, 0.70), spot); // 荷斯坦黑白花奶牛
            } else if (v < 0.72) {
                albedo = float3(0.24, 0.085, 0.032); // 海福特栗棕红牛
            } else {
                albedo = float3(0.042, 0.034, 0.028); // 安格斯深褐黑牛
            }
        } else {
            if (mask > 0.62) {
                albedo = float3(0.062, 0.058, 0.055); // 绵羊深炭灰头耳蹄
            } else {
                float wool = 0.90 + 0.16 * sh_noise3(float3(in.uv * 6.5, v * 11.0));
                float3 creamWool = float3(0.72, 0.69, 0.63);
                float3 greyWool  = float3(0.48, 0.46, 0.44);
                albedo = mix(creamWool, greyWool, smoothstep(0.75, 0.95, v)) * wool;
            }
        }

        float ndotl = max(dot(N, L), 0.0);
        float shadow = sh_sampleShadow(in.worldPos, N, u, shadowTex);
        float gobo = sh_cloudGobo(in.worldPos, u, cloudTex, smp);
        float hemi = 0.55 + 0.45 * N.y;
        float3 ambient = u.ambientSky.xyz * hemi;
        float wrap = smoothstep(-0.35, 0.85, dot(N, L)) * 0.18;
        float3 lit = albedo * (ambient + u.sunColor.xyz * (ndotl * shadow * gobo + wrap * gobo));
        lit = sh_applyAerialPerspective(lit, in.worldPos, u);
        return float4(max(lit, 0.0), 1.0);
    }
```

- [ ] **Step 2: 更新 `Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaMetalRenderer.swift`**

1. 新增管线与缓冲成员（配合 3 帧环形缓冲槽位消除 CPU/GPU 数据竞争）：
   ```swift
   let shadowLivestockPipeline: MTLRenderPipelineState
   let livestockPipeline: MTLRenderPipelineState
   let cattleVB: MTLBuffer
   let cattleIB: MTLBuffer
   let cattleIndexCount: Int
   let sheepVB: MTLBuffer
   let sheepIB: MTLBuffer
   let sheepIndexCount: Int
   let cattleInstanceBuf: MTLBuffer
   let sheepInstanceBuf: MTLBuffer
   let cattleCount: Int
   let sheepCount: Int
   private let maxCattleInstances = 24
   private let maxSheepInstances = 18
   private var livestockRingSlot = 0
   private var cachedShadowWindTime: Float = -999.0
   ```
2. 在 `init` 中定义 `livestockVD`（attributes 0/1/2 在 `bufferIndex = 1`，stride `MemoryLayout<SonomaLivestockVertex>.stride`），构建 `shadowLivestockPipeline` 与 `livestockPipeline`，创建 `cattleVB/IB`、`sheepVB/IB` 与 3 倍环形共享实例缓冲 `cattleInstanceBuf`、`sheepInstanceBuf`（长度为 `MemoryLayout<SonomaLivestockInstance>.stride * maxCount * 3`）。
3. 在 `encode(snapshot:to:)` 每帧写入当前环形槽位 `slotOffset = livestockRingSlot * MemoryLayout<SonomaLivestockInstance>.stride * maxCount`（随后 `livestockRingSlot = (livestockRingSlot + 1) % 3`），并在 Pass 0（触发条件 `simd_distance(curSunDir, cachedShadowSunDir) > 0.0012 || abs(snapshot.windTime - cachedShadowWindTime) >= 0.20`）与 Pass 1（在森林之后、红尾鵟之前）按同一槽位偏移分别渲染牛群与羊群实例。

- [ ] **Step 3: 运行测试验证编译、渲染、GPU 耗时与 24fps 稳定性**

Run: `TOOLCHAINS=swift swift test`
Expected: ALL 77 TESTS PASS，GPU `< 9.5ms`（预期 `< 5.5ms`），24fps 昼夜无闪烁！

- [ ] **Step 4: 提交 Task 3**

```bash
git add Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaMetalRenderer.swift Sources/SonomaHorizon/SonomaHorizonRenderer/SonomaShaders2.metal.swift
git commit -m "feat(sonoma): 接入草原牛羊硬件实例化渲染、低头吃草动画与太阳投射阴影"
```

---

### Task 4: 增补渲染视觉验证与全量端到端巡检、Release 部署

**Files:**
- Modify: `Tests/SonomaHorizonTests/SonomaHorizonTests.swift`

- [ ] **Step 1: 在 `SonomaHorizonTests.swift` 增补牧群端到端渲染像素与运动帧差验证**

在 `SonomaHorizonRendererTests` 的 `multiSeasonNightVisibilityLunarAndTemporal` 之后添加测试，校验牧群渲染稳定（零 NaN、白昼牧场有动物像素变化且 24fps 保持无闪烁）：
```swift
    @Test("草原牛羊全天渲染：昼夜安全零坏点、跨时段行走产生真实画面变化且保持 24fps 稳定")
    func livestockEndToEndRenderAndMotion() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsFamily(.apple1) else {
            return
        }
        let renderer = try #require(SonomaMetalRenderer(device: device))
        let tz = TimeZone(identifier: "America/Los_Angeles")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let noon = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 13, minute: 30))!
        let night = cal.date(from: DateComponents(year: 2026, month: 8, day: 27, hour: 4, minute: 20))!

        let w = 960, h = 600
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        let tex = try #require(device.makeTexture(descriptor: desc))

        func renderBytes(date: Date, windTime: Float) throws -> [UInt8] {
            let snap = SonomaSceneBuilder.makeSnapshot(
                simDate: date, realElapsed: 30.0, aspect: Float(w) / Float(h),
                timeZone: tz, enableDolly: false, windTimeOverride: windTime, cloudFogTimeOverride: 0.0
            )
            let cmd = try renderer.encode(snapshot: snap, to: tex)
            cmd.commit()
            cmd.waitUntilCompleted()
            if let err = cmd.error { throw err }
            var px = [UInt8](repeating: 0, count: w * h * 4)
            tex.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            return px
        }

        let pxA = try renderBytes(date: noon, windTime: 0.0)
        let pxB = try renderBytes(date: noon, windTime: 18.0)
        let pxNight = try renderBytes(date: night, windTime: 18.0)

        // 右下牧场区域 (u ∈ [0.52, 0.96], v ∈ [0.55, 0.96]) 在固定风场与云雾下因牛羊移动应有像素变化
        var changedPixels = 0
        for y in Int(Double(h) * 0.55)..<Int(Double(h) * 0.96) {
            for x in Int(Double(w) * 0.52)..<Int(Double(w) * 0.96) {
                let i = (y * w + x) * 4
                let diff = abs(Int(pxA[i]) - Int(pxB[i])) + abs(Int(pxA[i + 1]) - Int(pxB[i + 1])) + abs(Int(pxA[i + 2]) - Int(pxB[i + 2]))
                if diff > 15 { changedPixels += 1 }
            }
        }
        #expect(changedPixels >= 20, "固定云风与相机下牛羊行走应导致右下牧场产生清晰像素变化: changed=\(changedPixels)")

        // 无品红坏点
        for px in [pxA, pxB, pxNight] {
            var bad = 0
            for i in stride(from: 0, to: px.count, by: 4) {
                if px[i] > 235 && px[i + 2] > 235 && px[i + 1] < 25 { bad += 1 }
            }
            #expect(bad == 0)
        }
    }
```

- [ ] **Step 2: 运行全量测试 `TOOLCHAINS=swift swift test`**

Expected: ALL TESTS PASSED（0 failures）

- [ ] **Step 3: 渲染右下牧场特写与全景多时段对比图至 `/tmp` 并 `Read` 巡检**

渲染 4 张：
1. 右下牧场正午特写（看清黑白花/棕红牛与乳白绵羊的物理比例、贴地姿态、与木栅栏/老橡树的比例关系，以及地面短影）
2. 连续 2 帧漫步对比（`t = 0` vs `t = 12s`，确认牛羊位置移动与低头/抬头变化）
3. 205m 无人机高空全景白天（确认远草甸牛群与右下牧群协调自然、不过大突兀）
4. 月夜俯瞰全景（确认深夜月光下牧群仍在草坡微光可见）

压缩 JPEG 至 `/tmp/sonoma_livestock_check.jpg` 并 `Read` 目视审片；如有比例或亮度微调需求立即调整重测。

- [ ] **Step 4: 提交测试并重新编包部署 Release App & Saver（重启看门狗）**

```bash
git add Tests/SonomaHorizonTests/SonomaHorizonTests.swift
git commit -m "test(sonoma): 补充牧群几何比例、贴地漫步吃草与全天渲染验收测试"

rm -rf .build/arm64-apple-macosx/release/SolarWallpaper_SonomaHorizonRenderer.bundle .build/release/SolarWallpaper_SonomaHorizonRenderer.bundle
bash Scripts/make-app.sh && bash Scripts/make-saver.sh
rm -rf /Applications/SolarWallpaper.app && cp -R dist/SolarWallpaper.app /Applications/SolarWallpaper.app
launchctl kickstart -k gui/$(id -u)/com.zoyanhui.solarwallpaper.watchdog
```

---

## Self-Review 检查结果

1. **Spec 覆盖度**：
   - 牛/羊 3D 关节原型与真实米制比例 → Task 1；
   - 34 只数量分布（右下 9 牛 + 14 羊，远草甸 11 牛）、安全边界避让、C¹ 随机漫步/吃草/转向状态机、四蹄贴地 → Task 2；
   - GPU 实例化渲染、关节动画、3 种牛毛色/绵羊绒毛、太阳阴影、24 小时持续放牧 → Task 3；
   - 自动化单测、特写与全景视觉巡检、Release 部署 → Task 4。
2. **模块依赖一致性**：所有几何与模拟器均放置在 `SonomaHorizonGeometry` 中，无需修改 `Package.swift` 跨模块依赖。
3. **线程安全**：在 `SonomaMetalRenderer` 为动态实例缓冲分配 3 帧环形偏移槽位，防止 GPU 在途帧与 CPU 写入竞争。
