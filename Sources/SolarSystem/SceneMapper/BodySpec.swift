import EphemerisKit

public enum BodyKind: Equatable, Sendable {
    case sun
    case planet(Planet)
    case satellite(Satellite, parent: Planet)
    case dwarf(SmallBody)
    case comet(SmallBody)
}

public struct BodySpec: Sendable {
    public let kind: BodyKind
    public let a: Double        // 视觉轨道半径（720×450 逻辑 px）
    public let r: Double        // 显示半径
    public let e: Double        // 视觉偏心率 = 真实
    public let peri: Double     // 近日点方向（弧度，真实 ϖ）
    public let texIndex: Int    // 纹理数组层
    public let atmosphere: Bool
    public let clouds: Bool
    public let ring: Bool
    public let satelliteVisualD: Double  // 卫星视觉轨道半径（绕行星）
    public let retrograde: Bool
    /// 自转周期（恒星日，天；负 = 逆行）。0 = 不自转（卫星/矮行星/彗星/太阳）。
    /// 历元相位取 0：J2000 时哪面朝向相机是任意近似——壁纸尺度无需对应真实星面朝向。
    public let rotationPeriodDays: Double

    static func spec(_ p: Planet) -> BodySpec {
        let real = PlanetEphemeris.elements[p]!
        let e = real.e.0
        let peri = real.peri.0 * .pi / 180
        func mk(a: Double, r: Double, tex: Int, atmo: Bool = false, clouds: Bool = false,
                ring: Bool = false, rot: Double = 0) -> BodySpec {
            BodySpec(kind: .planet(p), a: a, r: r, e: e, peri: peri, texIndex: tex,
                     atmosphere: atmo, clouds: clouds, ring: ring,
                     satelliteVisualD: 0, retrograde: false, rotationPeriodDays: rot)
        }
        // 自转周期 = IAU 恒星日（天，负 = 逆行）：金星 -243.02（逆）、天王星 -0.718（侧躺逆行）
        switch p {
        case .mercury: return mk(a: 60,  r: 3.5,  tex: 0, rot: 58.6462)
        case .venus:   return mk(a: 90,  r: 6.5,  tex: 1, rot: -243.0185)
        case .earth:   return mk(a: 124, r: 7,    tex: 2, atmo: true, clouds: true, rot: 0.99726968)
        case .mars:    return mk(a: 158, r: 5,    tex: 4, rot: 1.02595676)
        case .jupiter: return mk(a: 215, r: 17,   tex: 5, rot: 0.41354042)
        case .saturn:  return mk(a: 262, r: 13.5, tex: 6, ring: true, rot: 0.44401242)
        case .uranus:  return mk(a: 302, r: 9.5,  tex: 7, rot: -0.71833012)
        case .neptune: return mk(a: 336, r: 9,    tex: 8, rot: 0.67125320)
        }
    }

    static let satelliteSpecs: [Satellite: BodySpec] = [
        .moon:      BodySpec(kind: .satellite(.moon, parent: .earth), a: 0, r: 2.0, e: 0, peri: 0, texIndex: 9, atmosphere: false, clouds: false, ring: false, satelliteVisualD: 15, retrograde: false, rotationPeriodDays: 0),
        .phobos:    BodySpec(kind: .satellite(.phobos, parent: .mars), a: 0, r: 0.8, e: 0, peri: 0, texIndex: -1, atmosphere: false, clouds: false, ring: false, satelliteVisualD: 7, retrograde: false, rotationPeriodDays: 0),
        .deimos:    BodySpec(kind: .satellite(.deimos, parent: .mars), a: 0, r: 0.7, e: 0, peri: 0, texIndex: -1, atmosphere: false, clouds: false, ring: false, satelliteVisualD: 11, retrograde: false, rotationPeriodDays: 0),
        .io:        BodySpec(kind: .satellite(.io, parent: .jupiter), a: 0, r: 2.4, e: 0, peri: 0, texIndex: -1, atmosphere: false, clouds: false, ring: false, satelliteVisualD: 21, retrograde: false, rotationPeriodDays: 0),
        .europa:    BodySpec(kind: .satellite(.europa, parent: .jupiter), a: 0, r: 2.1, e: 0, peri: 0, texIndex: -1, atmosphere: false, clouds: false, ring: false, satelliteVisualD: 27, retrograde: false, rotationPeriodDays: 0),
        .ganymede:  BodySpec(kind: .satellite(.ganymede, parent: .jupiter), a: 0, r: 3.3, e: 0, peri: 0, texIndex: -1, atmosphere: false, clouds: false, ring: false, satelliteVisualD: 33, retrograde: false, rotationPeriodDays: 0),
        .callisto:  BodySpec(kind: .satellite(.callisto, parent: .jupiter), a: 0, r: 3.0, e: 0, peri: 0, texIndex: -1, atmosphere: false, clouds: false, ring: false, satelliteVisualD: 38, retrograde: false, rotationPeriodDays: 0),
        .enceladus: BodySpec(kind: .satellite(.enceladus, parent: .saturn), a: 0, r: 1.0, e: 0, peri: 0, texIndex: -1, atmosphere: false, clouds: false, ring: false, satelliteVisualD: 19, retrograde: false, rotationPeriodDays: 0),
        .titan:     BodySpec(kind: .satellite(.titan, parent: .saturn), a: 0, r: 3.2, e: 0, peri: 0, texIndex: -1, atmosphere: true, clouds: false, ring: false, satelliteVisualD: 30, retrograde: false, rotationPeriodDays: 0),
        .titania:   BodySpec(kind: .satellite(.titania, parent: .uranus), a: 0, r: 2.2, e: 0, peri: 0, texIndex: -1, atmosphere: false, clouds: false, ring: false, satelliteVisualD: 18, retrograde: false, rotationPeriodDays: 0),
        .triton:    BodySpec(kind: .satellite(.triton, parent: .neptune), a: 0, r: 2.5, e: 0, peri: 0, texIndex: -1, atmosphere: false, clouds: false, ring: false, satelliteVisualD: 17, retrograde: true, rotationPeriodDays: 0),
    ]
    // 卫星（含月球）不做自转：潮汐锁定下自转周期 = 轨道周期（星面随轨道相位朝向母行星），
    // 但壁纸尺度下卫星仅 0.7–3.3 px，星面朝向不可辨 → 统一 rotationPeriodDays 0。

    // ϖ/e 直接读历算公开根数（单一事实源，避免 ω/ϖ 混淆复发）；a/r 为视觉压缩值
    static let dwarfSpecs: [SmallBody: BodySpec] = {
        var specs: [SmallBody: BodySpec] = [:]
        let radii: [SmallBody: Double] = [.ceres: 2, .pluto: 3, .encke: 2]
        // 冥王星远日点瓣超出画布右缘约 9px：有意接受裁剪（轨道延伸感）；本体百年内不会到达该区域
        let visualA: [SmallBody: Double] = [.ceres: 172, .pluto: 370, .encke: 175]
        for b in SmallBody.allCases {
            let el = SmallBodyEphemeris.elements[b]!
            specs[b] = BodySpec(kind: b == .encke ? .comet(.encke) : .dwarf(b),
                                a: visualA[b]!, r: radii[b]!, e: el.e, peri: el.peri,
                                texIndex: -1, atmosphere: false, clouds: false, ring: false,
                                satelliteVisualD: 0, retrograde: false, rotationPeriodDays: 0)
        }
        return specs
    }()

    static let sunSpec = BodySpec(kind: .sun, a: 0, r: 13, e: 0, peri: 0, texIndex: -1,
                                  atmosphere: false, clouds: false, ring: false, satelliteVisualD: 0, retrograde: false, rotationPeriodDays: 0)
}
