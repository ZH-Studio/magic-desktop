import Foundation
import simd

/// 动态生机与气象演员顶点（32 字节对齐）：
/// 承载：① 桥面双向微车流光点 ② 解剖级 3D 远中近三层海鸟系统 ③ 18站流线放样远洋集装箱船 + 湾区白帆船 ④ 太平洋平流海雾。
public struct GGActorVertex {
    /// actorKind: 1=桥面车流, 2=解剖级3D海鸟, 3=远洋集装箱巨轮, 4=平流薄雾, 5=湾区迎风白帆游艇
    public var localPosAndKind: SIMD4<Float>
    public var params: SIMD4<Float>

    public init(localPos: SIMD3<Float>, kind: Float, params: SIMD4<Float>) {
        self.localPosAndKind = SIMD4<Float>(localPos.x, localPos.y, localPos.z, kind)
        self.params = params
    }
}

public enum DynamicActorsBuilder {
    public static let shipLaneZ: Float = 580.0
    public static let shipSpeed: Float = 5.4
    public static let shipSpanX: Float = 2500.0 // x 从 -1500 航行至 +1000

    public static func buildSolidActors() -> (vertices: [GGActorVertex], indices: [UInt32]) {
        var verts: [GGActorVertex] = []
        var idx: [UInt32] = []

        // 1. 精细工业级远洋集装箱船（流线破浪外飘首 + 7贝位错落波纹箱堆 + 5层飞桥驾驶室 + 雷达桅杆）
        buildDetailedCargoShip(&verts, &idx)

        // 2. 旧金山湾远景迎风倾斜白帆游艇（2 艘，弧面鼓风主帆 + 前三角帆 + 流线船体）
        buildSailingYacht(&verts, &idx, yachtID: 0.0, scale: 1.0)
        buildSailingYacht(&verts, &idx, yachtID: 1.0, scale: 0.82)

        // 3. 远、中、近三层共 17 只真实解剖比例 3D 海鸥（纺锤鸟身 + 双折弯鸥翼 + 独立盘旋侧倾运动）
        for bIdx in 0..<17 {
            let birdID = Float(bIdx)
            let sizeVar: Float = 0.90 + 0.22 * MarinHeadlandsBuilder.hash2(birdID, 2.7, seed: 5100 + bIdx)
            let halfSpan: Float = 0.64 * sizeVar
            let bodyLen: Float  = 0.42 * sizeVar
            appendAnatomicalGull(&verts, &idx, birdID: birdID, halfSpan: halfSpan, bodyLen: bodyLen)
        }

        return (verts, idx)
    }

    // MARK: - 1. 工业级流线曲面远洋集装箱巨轮建模（总长 ~196m，型宽 27m）

    /// colorID 约定：
    /// 0 = 流线钢船壳（Shader 内自动按吃水高度切分水下防污暗红漆、白色吃水标线、深海蓝灰干舷钢板与锚孔！）
    /// 1 = 主甲板深灰防滑钢面与绑扎桥钢架
    /// 2 = 集装箱堆阵列（Shader 内按真实 12.2m×2.6m×2.44m 切分几百个独立多色波纹钢标准柜与箱缝深 AO！）
    /// 3 = 多层舰桥白色上层建筑（Shader 内按层高切分深色驾驶室舷窗带与甲板挑檐阴影！）
    /// 4 = 烟囱涂装（暖橙红企业涂装 + 顶部黑烟罩）
    /// 5 = 雷达桅杆与通讯天线钢构
    /// 6 = 航海桅灯与驾驶台微光
    private static func buildDetailedCargoShip(_ verts: inout [GGActorVertex], _ idx: inout [UInt32]) {
        func addQuad(_ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>, colorID: Float) {
            let e1 = p1 - p0, e2 = p3 - p0
            let crossV = simd_cross(e1, e2)
            let len = simd_length(crossV)
            guard len > 1e-5 else { return }
            let n = crossV / len
            let b = UInt32(verts.count)
            for p in [p0, p1, p2, p3] {
                verts.append(GGActorVertex(localPos: p, kind: 3.0, params: SIMD4<Float>(n.x, n.y, n.z, colorID)))
            }
            idx.append(contentsOf: [b, b + 1, b + 2, b, b + 2, b + 3])
        }

        func addBox(x0: Float, x1: Float, y0: Float, y1: Float, z0: Float, z1: Float, taperTopX: Float = 0, taperTopZ: Float = 0, colorID: Float) {
            let b00 = SIMD3<Float>(x0, y0, z0), b10 = SIMD3<Float>(x1, y0, z0)
            let b11 = SIMD3<Float>(x1, y0, z1), b01 = SIMD3<Float>(x0, y0, z1)
            let t00 = SIMD3<Float>(x0 + taperTopX, y1, z0 + taperTopZ)
            let t10 = SIMD3<Float>(x1 - taperTopX, y1, z0 + taperTopZ)
            let t11 = SIMD3<Float>(x1 - taperTopX, y1, z1 - taperTopZ)
            let t01 = SIMD3<Float>(x0 + taperTopX, y1, z1 - taperTopZ)

            addQuad(b00, b10, t10, t00, colorID: colorID) // 南舷 (-Z，正对海滩相机主立面！)
            addQuad(b11, b01, t01, t11, colorID: colorID) // 北舷 (+Z)
            addQuad(b01, b00, t00, t01, colorID: colorID) // 尾端 (-X)
            addQuad(b10, b11, t11, t10, colorID: colorID) // 首端 (+X)
            addQuad(t00, t10, t11, t01, colorID: colorID) // 顶面 (+Y)
        }

        // A. 16 站流线曲面放样船壳（Lofted Curved Ship Hull：含前倾破浪外飘船首 Raked Flared Bow 与内收巡洋舰尾 Transom Stern！）
        // 纵向站位 s ∈ [0..1] 对应 x 从船尾 -96m 到船首最尖端 +100m
        let nStations = 16
        let vLevels = 5 // 从水下龙骨 y=-2.5m 到干舷顶甲板 y=9.2m（船首外飘抬升至 12.2m！）
        var hullGrid: [[SIMD3<Float>]] = [] // [station][vIdx] (南舷 z <= 0；北舷镜像)

        for i in 0...nStations {
            let u = Float(i) / Float(nStations) // 0=船尾 .. 1=船首
            // 甲板高度舷弧线（Sheer Line）：中段平直 8.8m，船尾微翘 9.6m，船首昂扬上扬至 12.6m 挡浪墙！
            let deckY: Float = 8.8
                + pow(max(0.0, (0.20 - u) / 0.20), 1.8) * 0.9
                + pow(max(0.0, (u - 0.76) / 0.24), 1.6) * 3.8

            // 纵向位置：水线船首在 u=1 时 x=+92m，而甲板前倾外伸（Bow Rake）到 x=+101m！
            var colPts: [SIMD3<Float>] = []
            for iv in 0...vLevels {
                let v = Float(iv) / Float(vLevels) // 0=水下底 .. 1=甲板舷顶
                let y = -2.2 + (deckY + 2.2) * v

                // 水线半宽（Waterline Half-Beam）与甲板外飘半宽（Deck Flare Half-Beam）
                let midBody: Float = 13.5
                let waterHalfB: Float
                let deckHalfB: Float
                if u < 0.18 {
                    // 船尾：水线下收窄供螺旋桨水流，甲板保持方尾饱满
                    let t = u / 0.18
                    waterHalfB = midBody * pow(t, 0.65) * 0.92 + 0.8
                    deckHalfB  = midBody * (0.58 + 0.42 * sin(t * .pi * 0.5))
                } else if u > 0.72 {
                    // 船首：水线呈流线刀锋收尖至 0，甲板向外优雅外飘翻卷（Bow Flare）！
                    let t = (1.0 - u) / 0.28
                    waterHalfB = midBody * pow(max(t, 0.0), 1.35)
                    deckHalfB  = midBody * pow(max(t, 0.0), 0.72)
                } else {
                    waterHalfB = midBody
                    deckHalfB  = midBody
                }

                // 垂向截面过渡（舭部圆弧 + 船首外飘凹曲）
                let halfZ = waterHalfB + (deckHalfB - waterHalfB) * pow(v, 1.45)

                // 船首前倾角（Rake）+ 水下球鼻首微突（Bulbous Bow）
                var x = -96.0 + u * 188.0
                if u > 0.82 {
                    let bowFrac = (u - 0.82) / 0.18
                    x += bowFrac * v * 9.2 // 上部强烈前倾伸出！
                    if v < 0.28 {
                        x += bowFrac * sin((1.0 - v / 0.28) * .pi) * 3.4 // 水线球鼻首
                    }
                } else if u < 0.08 {
                    x -= (0.08 - u) / 0.08 * v * 3.2 // 船尾微后倾
                }

                colPts.append(SIMD3<Float>(x, y, -halfZ))
            }
            hullGrid.append(colPts)
        }

        // 生成南北两舷光滑放样曲面与主甲板盖面
        for i in 0..<nStations {
            for iv in 0..<vLevels {
                let s00 = hullGrid[i][iv],     s10 = hullGrid[i + 1][iv]
                let s11 = hullGrid[i + 1][iv + 1], s01 = hullGrid[i][iv + 1]
                addQuad(s00, s10, s11, s01, colorID: 0.0) // 南舷曲面

                let n00 = SIMD3(s00.x, s00.y, -s00.z), n10 = SIMD3(s10.x, s10.y, -s10.z)
                let n11 = SIMD3(s11.x, s11.y, -s11.z), n01 = SIMD3(s01.x, s01.y, -s01.z)
                addQuad(n10, n00, n01, n11, colorID: 0.0) // 北舷曲面
            }
            // 甲板封顶
            let ds0 = hullGrid[i][vLevels], ds1 = hullGrid[i + 1][vLevels]
            let dn0 = SIMD3(ds0.x, ds0.y, -ds0.z), dn1 = SIMD3(ds1.x, ds1.y, -ds1.z)
            addQuad(ds0, ds1, dn1, dn0, colorID: 1.0)
        }
        // 船尾封板（Transom）
        for iv in 0..<vLevels {
            let s0 = hullGrid[0][iv], s1 = hullGrid[0][iv + 1]
            let n0 = SIMD3(s0.x, s0.y, -s0.z), n1 = SIMD3(s1.x, s1.y, -s1.z)
            addQuad(n0, s0, s1, n1, colorID: 0.0)
        }

        // B. 7 个独立贝位（Bays）错落起伏的集装箱堆阵列 + 贝间钢制绑扎桥（Lashing Bridges）！
        // 每个贝位横向再分 3 摞不同高度，彻底打破呆板平顶方块，露出真实天际参差轮廓！
        let bays: [(xc: Float, len: Float, heights: (Float, Float, Float))] = [
            (-78.0, 12.2, (14.2, 16.8, 14.2)), // 船尾后贝位
            (-36.0, 12.2, (16.8, 19.4, 16.8)),
            (-21.5, 12.2, (19.4, 21.8, 19.4)),
            ( -7.0, 12.2, (16.8, 19.4, 14.2)),
            (  7.5, 12.2, (19.4, 21.8, 19.4)),
            ( 22.0, 12.2, (16.8, 16.8, 14.2)),
            ( 36.5, 12.2, (14.2, 16.8, 11.6)),
            ( 51.0, 12.2, (11.6, 14.2, 11.6)), // 船首前低贝位（不挡驾驶台视线！）
        ]
        for bay in bays {
            let hx = bay.len * 0.5
            let rowSpecs: [(z0: Float, z1: Float, topY: Float)] = [
                (-11.6, -3.9, bay.heights.0),
                ( -3.7,  3.7, bay.heights.1),
                (  3.9, 11.6, bay.heights.2),
            ]
            for rs in rowSpecs {
                addBox(x0: bay.xc - hx, x1: bay.xc + hx, y0: 8.8, y1: rs.topY, z0: rs.z0, z1: rs.z1, colorID: 2.0)
            }
            // 贝位之间的浅灰钢制绑扎走道架（Lashing Bridge）
            addBox(x0: bay.xc + hx + 0.4, x1: bay.xc + hx + 1.4, y0: 8.8, y1: 13.8, z0: -11.8, z1: 11.8, colorID: 1.0)
        }

        // C. 精细 5 层阶梯内收白色尾楼上层建筑 + 外挑驾驶室飞桥翼台（Bridge Wings）+ 斜削烟囱 + 雷达桅杆！
        let deckhouseX: Float = -58.0
        addBox(x0: deckhouseX - 9.5, x1: deckhouseX + 8.5, y0:  8.8, y1: 15.2, z0: -11.2, z1: 11.2, colorID: 3.0) // 底层生活区
        addBox(x0: deckhouseX - 8.2, x1: deckhouseX + 7.6, y0: 15.2, y1: 20.8, z0: -10.0, z1: 10.0, colorID: 3.0) // 中层甲板室
        addBox(x0: deckhouseX - 6.8, x1: deckhouseX + 6.8, y0: 20.8, y1: 25.4, z0:  -8.8, z1:  8.8, colorID: 3.0) // 船长层
        // 顶层宽阔向两舷外挑的驾驶台与飞桥翼（Bridge & Overhanging Wings，延伸到 z=±14.2m 超出船宽，远洋巨轮灵魂特征！）
        addBox(x0: deckhouseX - 4.2, x1: deckhouseX + 6.4, y0: 25.4, y1: 28.6, z0: -14.2, z1: 14.2, colorID: 3.0)
        // 驾驶台遮阳顶檐
        addBox(x0: deckhouseX - 4.6, x1: deckhouseX + 7.2, y0: 28.6, y1: 29.3, z0: -14.5, z1: 14.5, colorID: 3.0)

        // 后方独立流线斜削烟囱（暖红企业色 + 顶部黑烟罩）
        addBox(x0: deckhouseX - 9.2, x1: deckhouseX - 3.6, y0: 20.8, y1: 31.2, z0: -2.8, z1: 2.8, taperTopX: 0.9, taperTopZ: 0.4, colorID: 4.0)
        addBox(x0: deckhouseX - 8.4, x1: deckhouseX - 4.4, y0: 31.2, y1: 33.0, z0: -2.3, z1: 2.3, taperTopX: 0.3, taperTopZ: 0.2, colorID: 1.0)

        // 驾驶台顶部纤细雷达主桅杆、横桁与船首前桅杆
        addBox(x0: deckhouseX + 0.4, x1: deckhouseX + 1.4, y0: 29.3, y1: 39.5, z0: -0.5, z1: 0.5, taperTopX: 0.3, taperTopZ: 0.3, colorID: 5.0)
        addBox(x0: deckhouseX + 0.6, x1: deckhouseX + 1.2, y0: 35.2, y1: 35.8, z0: -4.2, z1: 4.2, colorID: 5.0) // 雷达横桁
        addBox(x0: 82.0, x1: 82.8, y0: 11.8, y1: 21.5, z0: -0.4, z1: 0.4, taperTopX: 0.2, taperTopZ: 0.2, colorID: 5.0) // 船首前桅

        // 航海桅灯与驾驶台暖光点
        addBox(x0: deckhouseX + 0.5, x1: deckhouseX + 1.5, y0: 39.5, y1: 40.6, z0: -0.6, z1: 0.6, colorID: 6.0)
        addBox(x0: 82.0, x1: 83.0, y0: 21.5, y1: 22.5, z0: -0.5, z1: 0.5, colorID: 6.0)
    }

    // MARK: - 2. 旧金山湾迎风倾斜白帆游艇（Sailing Yacht：流线船体 + 鼓风弧面主帆与前三角帆）

    private static func buildSailingYacht(_ verts: inout [GGActorVertex], _ idx: inout [UInt32], yachtID: Float, scale: Float) {
        // 船长 ~16m，桅高 ~22m，受海风微倾 12°（Heeling Angle）尽显灵动优雅！
        let heelRad: Float = 11.5 * .pi / 180.0
        let ch = cos(heelRad), sh = sin(heelRad)
        func tilt(_ p: SIMD3<Float>) -> SIMD3<Float> {
            let s = p * scale
            return SIMD3<Float>(s.x, s.y * ch - s.z * sh, s.y * sh + s.z * ch)
        }
        func addTri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, part: Float) {
            let ta = tilt(a), tb = tilt(b), tc = tilt(c)
            let cr = simd_cross(tb - ta, tc - ta)
            let len = max(simd_length(cr), 1e-5)
            let n = cr / len
            let base = UInt32(verts.count)
            for p in [ta, tb, tc] {
                verts.append(GGActorVertex(localPos: p, kind: 5.0, params: SIMD4<Float>(n.x, n.y, n.z, yachtID + part)))
            }
            idx.append(contentsOf: [base, base + 1, base + 2])
        }

        // 白色流线游艇船壳（6 点梭形艇身）
        let bow = SIMD3<Float>( 8.5, 1.4,  0.0)
        let stn = SIMD3<Float>(-7.5, 1.1,  0.0)
        let midS = SIMD3<Float>(0.5, 1.2, -2.1)
        let midN = SIMD3<Float>(0.5, 1.2,  2.1)
        let keel = SIMD3<Float>(0.0, -0.6, 0.0)
        addTri(stn, midS, bow, part: 0.1)
        addTri(bow, midN, stn, part: 0.1)
        addTri(stn, keel, midS, part: 0.1)
        addTri(midS, keel, bow, part: 0.1)

        // 鼓风微弧面雪白主三角帆（Mainsail，细分 4 层呈现受风鼓起的饱满曲面！）+ 前置大前帆（Jib）
        let mastX: Float = 1.2
        let mastTop = SIMD3<Float>(mastX - 0.6, 21.5, 0.0)
        let boomEnd = SIMD3<Float>(-6.8, 2.8, -0.8)
        let mastFoot = SIMD3<Float>(mastX, 2.4, 0.0)
        // 帆腹受风鼓出 -Z 侧弧度
        let belly = SIMD3<Float>(-1.8, 9.5, -1.65)
        addTri(mastFoot, boomEnd, belly, part: 0.4)
        addTri(mastFoot, belly, mastTop, part: 0.4)
        addTri(belly, boomEnd, mastTop, part: 0.4)
        // 反面双面可见
        addTri(mastFoot, belly, boomEnd, part: 0.4)
        addTri(mastFoot, mastTop, belly, part: 0.4)
        addTri(belly, mastTop, boomEnd, part: 0.4)

        // 前三角帆（Jib Sail）
        let forestayFoot = SIMD3<Float>(8.2, 1.6, 0.0)
        let jibTop = SIMD3<Float>(mastX - 0.3, 17.5, 0.0)
        let jibClew = SIMD3<Float>(2.0, 2.5, -1.25)
        addTri(forestayFoot, jibClew, jibTop, part: 0.4)
        addTri(forestayFoot, jibTop, jibClew, part: 0.4)
    }

    // MARK: - 3. 解剖级真 3D 远中近三层海鸥网格

    private static func appendAnatomicalGull(
        _ verts: inout [GGActorVertex],
        _ idx: inout [UInt32],
        birdID: Float,
        halfSpan: Float,
        bodyLen: Float
    ) {
        let stations: [(z: Float, rx: Float, ry: Float, yc: Float, zone: Float)] = [
            (-1.00, 0.085, 0.010,  0.015, 0.05),
            (-0.62, 0.032, 0.022,  0.005, 0.05),
            (-0.20, 0.058, 0.052, -0.008, 0.00),
            ( 0.15, 0.066, 0.060, -0.010, 0.00),
            ( 0.52, 0.045, 0.044,  0.012, 0.00),
            ( 0.80, 0.030, 0.028,  0.020, 0.00),
            ( 1.00, 0.005, 0.005,  0.014, 0.25),
        ]
        let ringSides = 6
        let bodyBase = UInt32(verts.count)
        for st in stations {
            let zPos = st.z * (bodyLen * 0.5)
            for s in 0...ringSides {
                let ang = Float(s) / Float(ringSides) * 2.0 * .pi
                let nx = sin(ang)
                let ny = cos(ang)
                let p = SIMD3<Float>(nx * st.rx * bodyLen, st.yc * bodyLen + ny * st.ry * bodyLen, zPos)
                verts.append(GGActorVertex(
                    localPos: p,
                    kind: 2.0,
                    params: SIMD4<Float>(birdID, 0.0, ny, st.zone)
                ))
            }
        }
        let ringStride = UInt32(ringSides + 1)
        for r in 0..<(stations.count - 1) {
            for s in 0..<UInt32(ringSides) {
                let i0 = bodyBase + UInt32(r) * ringStride + s
                let i1 = i0 + 1
                let i2 = i0 + ringStride + 1
                let i3 = i0 + ringStride
                idx.append(contentsOf: [i0, i1, i2, i0, i2, i3])
            }
        }

        let wingSegs = 14
        func wingPlanform(uAbs: Float) -> (zLead: Float, zTrail: Float, camberY: Float, thick: Float, zone: Float) {
            let wristFwd: Float = (uAbs < 0.40)
                ? (uAbs / 0.40) * 0.075
                : (0.075 - pow((uAbs - 0.40) / 0.60, 1.35) * 0.26)
            let chord: Float = (uAbs < 0.45)
                ? (0.165 - uAbs * 0.05)
                : (0.142 * pow(max(1.0 - (uAbs - 0.45) / 0.55, 0.0), 0.78) + 0.008)
            let zLead  = 0.08 * bodyLen + wristFwd * halfSpan
            let zTrail = zLead - chord * halfSpan * 1.35
            let camber = sin(min(uAbs * 1.4, 1.0) * .pi) * 0.018 * halfSpan
            let thick  = (1.0 - uAbs * 0.85) * 0.014 * halfSpan
            let zone: Float = uAbs > 0.76 ? 1.0 : (uAbs > 0.12 ? 0.55 : 0.10)
            return (zLead, zTrail, camber, thick, zone)
        }

        for side in [Float(1.0), Float(-1.0)] {
            let wBase = UInt32(verts.count)
            for s in 0...wingSegs {
                let u = (Float(s) / Float(wingSegs)) * 2.0 - 1.0
                let plan = wingPlanform(uAbs: abs(u))
                let x = u * halfSpan
                let ySurf = plan.camberY + side * plan.thick
                let zone = (side > 0) ? plan.zone : (abs(u) > 0.78 ? 0.95 : 0.08)

                let pLead  = SIMD3<Float>(x, ySurf, plan.zLead)
                let pTrail = SIMD3<Float>(x, plan.camberY - side * plan.thick * 0.3, plan.zTrail)
                verts.append(GGActorVertex(localPos: pLead,  kind: 2.0, params: SIMD4<Float>(birdID, u, side, zone)))
                verts.append(GGActorVertex(localPos: pTrail, kind: 2.0, params: SIMD4<Float>(birdID, u, side, zone)))
            }
            for s in 0..<wingSegs {
                let i0 = wBase + UInt32(s * 2)
                if side > 0 {
                    idx.append(contentsOf: [i0, i0 + 1, i0 + 3, i0, i0 + 3, i0 + 2])
                } else {
                    idx.append(contentsOf: [i0, i0 + 3, i0 + 1, i0, i0 + 2, i0 + 3])
                }
            }
        }
    }

    /// 半透明动态演员（桥面双向微车流灯光 + Karl the Fog 平流海雾）
    public static func buildTranslucentActors() -> (vertices: [GGActorVertex], indices: [UInt32]) {
        var verts: [GGActorVertex] = []
        var idx: [UInt32] = []

        for c in 0..<56 {
            let fc = Float(c)
            let isNorthbound = (c % 2 == 0)
            let laneX: Float = isNorthbound ? 5.2 : -5.2
            let initPhase = MarinHeadlandsBuilder.hash2(fc, 3.7, seed: 4100 + c)
            let speedVar  = 0.88 + 0.26 * MarinHeadlandsBuilder.hash2(fc, 8.1, seed: 4200 + c)
            let dirSign: Float = isNorthbound ? 1.0 : -1.0

            let b = UInt32(verts.count)
            let corners: [SIMD2<Float>] = [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(1, 1), SIMD2(-1, 1)]
            for uv in corners {
                verts.append(GGActorVertex(
                    localPos: SIMD3<Float>(laneX, BridgeMeshBuilder.deckTopY + 1.85, initPhase),
                    kind: 1.0,
                    params: SIMD4<Float>(uv.x, uv.y, dirSign * speedVar, fc * 0.17)
                ))
            }
            idx.append(contentsOf: [b, b + 1, b + 2, b, b + 2, b + 3])
        }

        for fIdx in 0..<12 {
            let ff = Float(fIdx)
            let zDepth: Float = 380.0 + ff * 195.0
            let centerX: Float = -650.0 + sin(ff * 1.7) * 380.0
            let halfW: Float = 820.0 + (ff * 35.0)
            let baseH: Float = 2.0 + (ff * 1.2)
            let topH: Float  = 36.0 + 18.0 * sin(ff * 2.1 + 1.0)
            let seed = ff * 0.23 + 0.11

            let segs = 8
            let b = UInt32(verts.count)
            for s in 0...segs {
                let u = Float(s) / Float(segs)
                let x = centerX - halfW + 2.0 * halfW * u
                let zCurve = zDepth + sin(u * .pi) * 65.0
                verts.append(GGActorVertex(localPos: SIMD3(x, baseH, zCurve), kind: 4.0, params: SIMD4(u, 0.0, seed, ff)))
                verts.append(GGActorVertex(localPos: SIMD3(x, topH,  zCurve), kind: 4.0, params: SIMD4(u, 1.0, seed, ff)))
            }
            for s in 0..<segs {
                let i0 = b + UInt32(s * 2)
                idx.append(contentsOf: [i0, i0 + 1, i0 + 3, i0, i0 + 3, i0 + 2])
            }
        }

        return (verts, idx)
    }

    // MARK: - 4. J2000 全天真实导航亮星与核心星座星表（Yale Bright Star Catalog 实测赤经/赤纬/视星等/色指数）

    /// 构建真实天球亮星顶点网格：
    /// - `localPos`: J2000 赤道单位向量 `(cosDec*cosRA, cosDec*sinRA, sinDec)`
    /// - `kind`: 恒星视星等 `Vmag`（如天狼星 -1.46，织女星 0.03，北极星 1.98）
    /// - `params`: `(quadU, quadV, bvColorIndex, twinkleSeed)`
    public static func buildCelestialStars() -> (vertices: [GGActorVertex], indices: [UInt32]) {
        // (RA_deg, Dec_deg, Vmag, B-V色温指数: -0.2蓝白 .. +0.0纯白 .. +0.8金黄 .. +1.6橙红巨星)
        let catalog: [(Float, Float, Float, Float)] = [
            // 小熊座（北极星 Polaris —— 常年悬于金门大桥北侧夜空不动的天球旋转轴心！）
            ( 37.95,  89.26,  1.98,  0.60), (222.68,  74.16,  2.08,  1.47), (230.18,  71.83,  3.05,  0.06),
            // 大熊座（北斗七星 Big Dipper：天枢、天璇、天玑、天权、玉衡、开阳、瑶光）
            (165.93,  61.75,  1.79,  1.07), (165.46,  56.38,  2.37, -0.02), (178.46,  53.69,  2.44,  0.00),
            (183.86,  57.03,  3.31,  0.08), (193.51,  55.96,  1.77, -0.02), (200.98,  54.93,  2.27,  0.02),
            (206.89,  49.31,  1.86, -0.19),
            // 仙后座（标志性 W 五星，横跨秋冬季北方银河）
            (  2.29,  59.15,  2.27,  0.34), ( 10.13,  56.54,  2.23,  1.17), ( 14.18,  60.72,  2.47, -0.15),
            ( 21.45,  60.24,  2.68,  0.13), ( 28.60,  63.67,  3.37, -0.15),
            // 夏季大三角与天鹅座北十字（织女 Vega、牛郎 Altair、天津四 Deneb、辇道增七、天津一/二/九）
            (279.23,  38.78,  0.03,  0.00), (297.70,   8.87,  0.77,  0.22), (310.36,  45.28,  1.25,  0.09),
            (305.56,  40.26,  2.20,  0.67), (292.68,  27.96,  3.08,  1.13), (296.24,  45.13,  2.87, -0.03),
            (311.55,  33.97,  2.46,  1.03),
            // 飞马座秋季四边形与仙女座星链（奎宿九、天大将军一，指引仙女座大星系 M31！）
            (  2.10,  29.09,  2.06, -0.11), ( 17.43,  35.62,  2.06,  1.58), ( 30.97,  42.33,  2.26,  1.37),
            (346.19,  15.21,  2.49, -0.04), (345.94,  28.08,  2.42,  1.67), (  3.31,  15.18,  2.83, -0.23),
            // 英仙座与御夫座（大陵五、天船三、五车二 Capella、五车三）
            ( 51.08,  49.86,  1.79,  0.48), ( 47.04,  40.96,  2.12, -0.05), ( 79.17,  45.99,  0.08,  0.80),
            ( 89.88,  44.95,  1.90,  0.02), ( 74.25,  33.17,  2.69,  1.53),
            // 金牛座与昴星团七姊妹（毕宿五 Aldebaran、五车五、昴宿六 Alcyone 簇）
            ( 68.98,  16.51,  0.85,  1.54), ( 81.57,  28.61,  1.65, -0.13), ( 56.87,  24.11,  2.87, -0.09),
            ( 57.29,  24.05,  3.63, -0.08), ( 56.22,  24.11,  3.70, -0.11),
            // 猎户座璀璨群星（参宿四 Betelgeuse、参宿七 Rigel、参宿五、腰带三星参宿一/二/三、参宿六）
            ( 88.79,   7.41,  0.42,  1.85), ( 78.63,  -8.20,  0.13, -0.03), ( 81.28,   6.35,  1.64, -0.22),
            ( 84.05,  -1.20,  1.70, -0.19), ( 85.19,  -1.94,  1.77, -0.21), ( 83.00,  -0.30,  2.23, -0.20),
            ( 86.94,  -9.67,  2.06, -0.17),
            // 大犬座、小犬座与双子座（全天第一亮星天狼星 Sirius、南河三 Procyon、北河二 Castor、北河三 Pollux）
            (101.29, -16.72, -1.46,  0.00), (104.66, -28.97,  1.50, -0.21), (107.10, -26.39,  1.84,  0.67),
            (114.83,   5.22,  0.34,  0.42), (113.65,  31.89,  1.58,  0.03), (116.33,  28.03,  1.14,  1.00),
            ( 99.43,  16.40,  1.93,  0.00),
            // 狮子座、牧夫座与室女座（轩辕十四 Regulus、五帝座一、大角星 Arcturus、角宿一 Spica、北冕贯索四）
            (152.09,  11.97,  1.35, -0.11), (177.26,  14.57,  2.14,  0.09), (154.99,  19.84,  2.08,  1.15),
            (213.92,  19.18, -0.05,  1.23), (201.30, -11.16,  0.97, -0.23), (233.67,  26.71,  2.23, -0.02),
            // 天蝎座与人马座（心宿二 Antares、房宿四、尾宿八、南斗六星箕宿三/斗宿四）
            (247.35, -26.43,  1.06,  1.83), (240.08, -22.62,  2.32, -0.12), (263.40, -37.10,  1.63, -0.22),
            (276.04, -34.38,  1.85, -0.03), (283.82, -26.30,  2.02, -0.22), (344.41, -29.62,  1.16,  0.09),
            // 白羊、鲸鱼、英仙与北天补充导航星（娄宿三、土司空、天龙天棓四、武仙帝座）
            ( 31.79,  23.46,  2.00,  1.15), ( 10.90, -17.99,  2.02,  1.02), (269.15,  51.49,  2.23,  1.52),
            (247.55,  21.49,  2.77,  0.94), (326.05,   9.88,  2.39,  1.52),
        ]

        var verts: [GGActorVertex] = []
        var idx: [UInt32] = []
        verts.reserveCapacity(catalog.count * 4)
        idx.reserveCapacity(catalog.count * 6)

        let corners: [SIMD2<Float>] = [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(1, 1), SIMD2(-1, 1)]
        for (i, star) in catalog.enumerated() {
            let raRad  = star.0 * .pi / 180.0
            let decRad = star.1 * .pi / 180.0
            let eqVec = SIMD3<Float>(
                cos(decRad) * cos(raRad),
                cos(decRad) * sin(raRad),
                sin(decRad)
            )
            let b = UInt32(verts.count)
            for uv in corners {
                verts.append(GGActorVertex(
                    localPos: eqVec,
                    kind: star.2, // Vmag
                    params: SIMD4<Float>(uv.x, uv.y, star.3, Float(i) * 0.37)
                ))
            }
            idx.append(contentsOf: [b, b + 1, b + 2, b, b + 2, b + 3])
        }
        return (verts, idx)
    }
}
