import Foundation
import EphemerisKit

public enum RenderBodyKind: Equatable, Sendable {
    case sun, planet(Planet), satellite(Satellite), dwarf, comet
}

public struct RenderBody: Sendable {
    public var center: (x: Double, y: Double)   // 720×450 逻辑坐标
    public var radius: Double
    public var texIndex: Int                    // -1 = 无贴图（点渲染）
    public var kind: RenderBodyKind
    public var atmosphere: Bool
    public var clouds: Bool
    public var ring: Bool
    public var retrograde: Bool
    /// 自转经度偏移（弧度；顺行随时间增，符号自带逆行）。不取模——着色器 fmod 回绕，
    /// 避免大数累积下 CPU/精度路径分叉。卫星/矮行星/彗星/太阳恒 0。
    public var rotation: Double
    public var color: (r: Double, g: Double, b: Double)  // texIndex<0 时的点色

    /// public 成员逐一初始化（隐式 memberwise init 是 internal，测试/调用方构造快照变体需要跨模块可用）
    public init(center: (x: Double, y: Double), radius: Double, texIndex: Int, kind: RenderBodyKind,
                atmosphere: Bool, clouds: Bool, ring: Bool, retrograde: Bool,
                rotation: Double = 0,
                color: (r: Double, g: Double, b: Double)) {
        self.center = center
        self.radius = radius
        self.texIndex = texIndex
        self.kind = kind
        self.atmosphere = atmosphere
        self.clouds = clouds
        self.ring = ring
        self.retrograde = retrograde
        self.rotation = rotation
        self.color = color
    }
}

public struct OrbitLine: Sendable {
    public enum LineKind: Equatable, Sendable {
        case planetOrbit(Planet), dwarfOrbit(SmallBody), cometOrbit, satelliteOrbit
    }
    public let kind: LineKind
    public var planet: Planet?
    public let points: [(x: Double, y: Double)]
    public let color: (r: Double, g: Double, b: Double, a: Double)

    public init(kind: LineKind, planet: Planet? = nil, points: [(x: Double, y: Double)],
                color: (r: Double, g: Double, b: Double, a: Double)) {
        self.kind = kind
        self.planet = planet
        self.points = points
        self.color = color
    }
}

public struct BeltPoint: Sendable {
    public var x: Double, y: Double, size: Double, alpha: Double

    public init(x: Double, y: Double, size: Double, alpha: Double) {
        self.x = x
        self.y = y
        self.size = size
        self.alpha = alpha
    }
}

public struct SceneSnapshot: Sendable {
    public let bodies: [RenderBody]
    public let orbits: [OrbitLine]
    public let asteroidPoints: [BeltPoint]
    public let kuiperPoints: [BeltPoint]
    /// 最快天体的角速度（rad/天）×视觉半径（px），用于帧调度
    public let maxVisualAngularSpeed: Double

    public init(bodies: [RenderBody], orbits: [OrbitLine], asteroidPoints: [BeltPoint],
                kuiperPoints: [BeltPoint], maxVisualAngularSpeed: Double) {
        self.bodies = bodies
        self.orbits = orbits
        self.asteroidPoints = asteroidPoints
        self.kuiperPoints = kuiperPoints
        self.maxVisualAngularSpeed = maxVisualAngularSpeed
    }
}

public struct SceneMapper {
    public let tiltRad = 12 * Double.pi / 180
    var sinT: Double { sin(tiltRad) }
    var cosT: Double { cos(tiltRad) }
    let W = 720.0, H = 450.0
    var scale: Double { min((W / 2 - 26) / 390, (H / 2 - 26) / (390 * sinT)) }

    public init() {}

    /// - Parameter aspect: 当前未使用；渲染层按屏幕分辨率自适应宽度。保留给未来布局策略（如超宽屏构图）。
    public func snapshot(date: Date, aspect: Double) -> SceneSnapshot {
        let d = Ephemeris.julianDay(date) - 2451545.0
        let sc = scale
        var bodies: [RenderBody] = []
        var orbits: [OrbitLine] = []
        var maxSpeed = 0.0

        // 太阳
        bodies.append(RenderBody(center: (0, 0), radius: BodySpec.sunSpec.r * sc,
                                 texIndex: -1, kind: .sun, atmosphere: false, clouds: false,
                                 ring: false, retrograde: false, color: (1, 0.85, 0.45)))

        // 行星 + 卫星
        for p in Planet.allCases {
            let spec = BodySpec.spec(p)
            let pos = PlanetEphemeris.position(planet: p, date: date)
            let (x, y) = project(angle: pos.eclipticLongitude, r: visR(spec: spec, angle: pos.eclipticLongitude), z: pos.z / max(pos.distance, 0.001) * visR(spec: spec, angle: pos.eclipticLongitude))
            // 深度缩放（spec §2.1 近大远小）：近侧行星 +15%、远侧 -15%，只作用于行星显示半径
            let yPx = y * sc
            let depth = 1 + 0.15 * max(-1, min(1, yPx / (390 * sc * sinT)))
            bodies.append(RenderBody(center: (x * sc, y * sc), radius: spec.r * sc * depth,
                                     texIndex: spec.texIndex, kind: .planet(p),
                                     atmosphere: spec.atmosphere, clouds: spec.clouds,
                                     ring: spec.ring, retrograde: false,
                                     // 真实自转（恒星日）：经度偏移 = 2π·d/P；逆行周期为负自带反向。
                                     // 历元相位取 0（J2000 星面朝向任意近似，见 BodySpec.rotationPeriodDays 注释）
                                     rotation: 2 * .pi * d / spec.rotationPeriodDays,
                                     color: (0, 0, 0)))
            maxSpeed = max(maxSpeed, 2 * .pi / PlanetEphemeris.periodDays(p) * spec.a * sc)

            // 轨道线（i/node 取真实根数，折线 z 相位对齐节点，保证 body 落在折线上）
            let el = PlanetEphemeris.elements[p]!
            orbits.append(orbitLine(kind: .planetOrbit(p), planet: p, a: spec.a, e: spec.e,
                                    peri: spec.peri, incl: el.i.0 * .pi / 180, node: el.node.0 * .pi / 180,
                                    color: p == .earth ? (160.0 / 255, 190.0 / 255, 1.0, 0.22) : (1, 1, 1, 0.12)))

            // 卫星（含卫星轨道细线：压扁椭圆随掠射投影，以行星当前位置为圆心，alpha 0.07）
            for (sat, sspec) in BodySpec.satelliteSpecs where sspec.kind == .satellite(sat, parent: p) {
                let phase = SatelliteEphemeris.phaseAngle(sat, date: date)
                let md = sspec.satelliteVisualD * sc
                let mx = x * sc + cos(phase) * md
                let my = y * sc + sin(phase) * md * sinT
                bodies.append(RenderBody(center: (mx, my), radius: max(sspec.r * sc, 0.6),
                                         texIndex: sspec.texIndex, kind: .satellite(sat),
                                         atmosphere: sspec.atmosphere, clouds: false, ring: false,
                                         retrograde: sspec.retrograde,
                                         color: satColors[sat] ?? (0.7, 0.7, 0.7)))
                orbits.append(satelliteOrbitLine(cx: x * sc, cy: y * sc, rx: md, ry: md * sinT))
                maxSpeed = max(maxSpeed, 2 * .pi / SatelliteEphemeris.period(sat) * sspec.satelliteVisualD * sc)
            }
        }

        // 矮行星 + 彗星
        for b in SmallBody.allCases {
            let spec = BodySpec.dwarfSpecs[b]!
            let pos = SmallBodyEphemeris.position(b, date: date)
            let vis = visR(spec: spec, angle: atan2(pos.y, pos.x))
            let (x, y) = project(angle: atan2(pos.y, pos.x), r: vis, z: pos.z / pos.distance * vis)
            let isComet = spec.kind == .comet(.encke)
            bodies.append(RenderBody(center: (x * sc, y * sc), radius: spec.r * sc,
                                     texIndex: -1, kind: isComet ? .comet : .dwarf,
                                     atmosphere: false, clouds: false, ring: false, retrograde: false,
                                     color: isComet ? (0.85, 0.92, 1.0) : (0.72, 0.65, 0.55)))
            orbits.append(orbitLine(
                kind: isComet ? .cometOrbit : .dwarfOrbit(b), planet: nil, a: spec.a, e: spec.e,
                peri: spec.peri,
                incl: SmallBodyEphemeris.elements[b]!.i, node: SmallBodyEphemeris.elements[b]!.node,
                color: isComet ? (160.0 / 255, 210.0 / 255, 1.0, 0.12) : (220.0 / 255, 210.0 / 255, 190.0 / 255, 0.10)))
            let periodDays = 365.25 * pow(SmallBodyEphemeris.elements[b]!.a, 1.5)
            maxSpeed = max(maxSpeed, 2 * .pi / periodDays * spec.a * sc)
        }

        // 统计带
        let asteroid = beltPoints(BeltField.asteroidBelt, d: d, alpha: 0.55)
        let kuiper = beltPoints(BeltField.kuiperBelt, d: d, alpha: 0.4)

        return SceneSnapshot(bodies: bodies, orbits: orbits, asteroidPoints: asteroid,
                             kuiperPoints: kuiper, maxVisualAngularSpeed: maxSpeed)
    }

    let satColors: [Satellite: (Double, Double, Double)] = [
        .moon: (0.72, 0.72, 0.72), .phobos: (0.53, 0.52, 0.47), .deimos: (0.56, 0.54, 0.50),
        .io: (0.88, 0.79, 0.41), .europa: (0.87, 0.84, 0.79), .ganymede: (0.75, 0.69, 0.63),
        .callisto: (0.66, 0.63, 0.60), .enceladus: (0.90, 0.94, 0.97), .titan: (0.91, 0.72, 0.38),
        .titania: (0.69, 0.69, 0.72), .triton: (0.86, 0.80, 0.77),
    ]

    /// 极角 → 视觉椭圆上的半径（开普勒极坐标，太阳在焦点）
    func visR(spec: BodySpec, angle: Double) -> Double {
        spec.a * (1 - spec.e * spec.e) / (1 + spec.e * cos(angle - spec.peri))
    }

    /// 黄道坐标 → 掠射投影后的逻辑坐标（未乘 sc）
    func project(angle: Double, r: Double, z: Double) -> (Double, Double) {
        let x = cos(angle) * r
        let y = sin(angle) * r * sinT + z * cosT
        return (x, y)
    }

    func orbitLine(kind: OrbitLine.LineKind, planet: Planet?, a: Double, e: Double,
                   peri: Double, incl: Double, node: Double,
                   color: (Double, Double, Double, Double)) -> OrbitLine {
        var pts: [(Double, Double)] = []
        pts.reserveCapacity(97)
        for i in 0...96 {
            let th = Double(i) / 96 * 2 * .pi
            let r = a * (1 - e * e) / (1 + e * cos(th - peri))
            let u = cos(th) * r
            let v = sin(th) * r
            let y = v * sinT * cos(incl)   // 倾角近似：轨道面绕 x 轴旋转
            let z = r * sin(incl) * sin(th - node)   // z 相位对齐升交点（node=0 时退化为 v·sin(incl)），与天体真实 z 投影一致
            let py = y + z * cosT
            let sc = scale
            pts.append((u * sc, py * sc))
        }
        return OrbitLine(kind: kind, planet: planet, points: pts, color: color)
    }

    /// 卫星轨道细线：以行星中心为圆心的压扁椭圆折线（随掠射投影，33 点），
    /// 为全部 11 颗卫星各生成一环（不仅月球）
    func satelliteOrbitLine(cx: Double, cy: Double, rx: Double, ry: Double) -> OrbitLine {
        var pts: [(Double, Double)] = []
        pts.reserveCapacity(33)
        for i in 0...32 {
            let th = Double(i) / 32 * 2 * .pi
            pts.append((cx + cos(th) * rx, cy + sin(th) * ry))
        }
        return OrbitLine(kind: .satelliteOrbit, planet: nil, points: pts,
                         color: (1, 1, 1, 0.07))
    }

    func beltPoints(_ field: BeltField, d: Double, alpha: Double) -> [BeltPoint] {
        let sc = scale
        return field.objects.map { o in
            let th = o.theta0 + 2 * .pi * d / o.periodDays
            let x = cos(th) * o.a * o.yFactor
            let y = sin(th) * o.a * o.yFactor * sinT + o.zOffset * cosT
            return BeltPoint(x: x * sc, y: y * sc, size: o.size, alpha: alpha)
        }
    }
}

extension PlanetEphemeris {
    static func periodDays(_ p: Planet) -> Double {
        365.25 * pow(PlanetEphemeris.elements[p]!.a.0, 1.5)
    }
}

extension SceneSnapshot {
#if DEBUG
    /// 渲染冒烟测试用：太阳 + 地球两个天体（earth texIndex 2，大气+云，半径 7）。
    /// 仅测试/调试用途 → DEBUG 包裹（swift test 用 debug 配置，测试不受影响）
    public static let testSnapshot = SceneSnapshot(
        bodies: [
            RenderBody(center: (0, 0), radius: 13, texIndex: -1, kind: .sun, atmosphere: false,
                       clouds: false, ring: false, retrograde: false, color: (1, 0.85, 0.45)),
            RenderBody(center: (124, 30), radius: 7, texIndex: 2, kind: .planet(.earth),
                       atmosphere: true, clouds: true, ring: false, retrograde: false, color: (0, 0, 0)),
        ],
        orbits: [], asteroidPoints: [], kuiperPoints: [],
        maxVisualAngularSpeed: 8)
#endif
}
