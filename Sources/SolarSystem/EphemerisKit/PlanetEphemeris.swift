import Foundation

public enum Planet: String, CaseIterable, Sendable {
    case mercury, venus, earth, mars, jupiter, saturn, uranus, neptune
}

public struct HelioVector: Sendable, Equatable {
    public var x: Double, y: Double, z: Double  // AU，黄道日心坐标
    public var distance: Double { (x * x + y * y + z * z).squareRoot() }
    public var eclipticLongitude: Double { atan2(y, x) }
    public init(x: Double, y: Double, z: Double) { (self.x, self.y, self.z) = (x, y, z) }
}

/// JPL/Standish《Approximate Positions of the Major Planets》表 1（1800–2050）
public enum PlanetEphemeris {
    // [a(AU), e, i°, L°, ϖ°(long.peri), Ω°(long.node)] + 每儒略世纪变化率
    public static let elements: [Planet: (
        a: (Double, Double), e: (Double, Double), i: (Double, Double),
        L: (Double, Double), peri: (Double, Double), node: (Double, Double))] = [
        .mercury: ((0.38709927, 0.00000037), (0.20563593, 0.00001906), (7.00497902, -0.00594749),
                   (252.25032350, 149472.67411175), (77.45779628, 0.16047689), (48.33076593, -0.12534081)),
        .venus:   ((0.72333566, 0.00000390), (0.00677672, -0.00004107), (3.39467605, -0.00078890),
                   (181.97909950, 58517.81538729), (131.60246718, 0.00268329), (76.67984255, -0.27769418)),
        .earth:   ((1.00000261, 0.00000562), (0.01671123, -0.00004392), (-0.00001531, -0.01294668),
                   (100.46457166, 35999.37244981), (102.93768193, 0.32327364), (0.0, 0.0)),
        .mars:    ((1.52371034, 0.00001847), (0.09339410, 0.00007882), (1.84969142, -0.00813131),
                   (-4.55343205, 19140.30268499), (-23.94362959, 0.44441088), (49.55953891, -0.29257343)),
        .jupiter: ((5.20288700, -0.00011607), (0.04838624, -0.00013253), (1.30439695, -0.00183714),
                   (34.39644051, 3034.74612775), (14.72847983, 0.21252668), (100.47390909, 0.20469106)),
        .saturn:  ((9.53667594, -0.00125060), (0.05386179, -0.00050991), (2.48599187, 0.00193609),
                   (49.95424423, 1222.49362201), (92.59887831, -0.41897216), (113.66242448, -0.28867794)),
        .uranus:  ((19.18916464, -0.00196176), (0.04725744, -0.00004397), (0.77263783, -0.00242939),
                   (313.23810451, 428.48202785), (170.95427630, 0.40805281), (74.01692503, 0.04240589)),
        .neptune: ((30.06992276, 0.00026291), (0.00859048, 0.00005105), (1.77004347, 0.00035372),
                   (-55.12002969, 218.45945325), (44.96476227, -0.32241464), (131.78422574, -0.00508664)),
    ]

    public static func position(planet: Planet, date: Date) -> HelioVector {
        let T = Ephemeris.centuriesSinceJ2000(date)
        let el = elements[planet]!
        let a = el.a.0 + el.a.1 * T
        let e = el.e.0 + el.e.1 * T
        let i = (el.i.0 + el.i.1 * T) * .pi / 180
        let L = (el.L.0 + el.L.1 * T) * .pi / 180
        let peri = (el.peri.0 + el.peri.1 * T) * .pi / 180
        let node = (el.node.0 + el.node.1 * T) * .pi / 180

        var M = L - peri
        while M > .pi { M -= 2 * .pi }
        while M < -.pi { M += 2 * .pi }
        let E = Ephemeris.solveKepler(meanAnomaly: M, eccentricity: e)
        let w = peri - node  // 近日点幅角

        let xp = a * (cos(E) - e)
        let yp = a * sqrt(1 - e * e) * sin(E)

        let cw = cos(w), sw = sin(w), cn = cos(node), sn = sin(node), ci = cos(i), si = sin(i)
        let x = (cw * cn - sw * sn * ci) * xp + (-sw * cn - cw * sn * ci) * yp
        let y = (cw * sn + sw * cn * ci) * xp + (-sw * sn + cw * cn * ci) * yp
        let z = (sw * si) * xp + (cw * si) * yp
        return HelioVector(x: x, y: y, z: z)
    }
}
