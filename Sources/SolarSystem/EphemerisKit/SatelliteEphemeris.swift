import Foundation

public enum Satellite: String, CaseIterable, Sendable {
    case moon, phobos, deimos, io, europa, ganymede, callisto
    case enceladus, titan, titania, triton

    var epochPhaseRad: Double {  // J2000 平相位（近似 ±30°，壁纸尺度不可辨）
        switch self {
        case .moon: return 3.85
        case .phobos: return 0.9
        case .deimos: return 2.4
        case .io: return 1.2
        case .europa: return 3.8
        case .ganymede: return 0.4
        case .callisto: return 5.1
        case .enceladus: return 2.2
        case .titan: return 4.6
        case .titania: return 1.7
        case .triton: return 5.5
        }
    }
}

public enum SatelliteEphemeris {
    static let periods: [Satellite: Double] = [
        .moon: 27.321661, .phobos: 0.31891, .deimos: 1.26244,
        .io: 1.769138, .europa: 3.551181, .ganymede: 7.154553, .callisto: 16.689017,
        .enceladus: 1.370218, .titan: 15.945421, .titania: 8.705872, .triton: 5.876854,
    ]

    public static func period(_ sat: Satellite) -> Double { periods[sat]! }

    /// 绕行星相位角（弧度）。地球的月球用真实地心黄经，其余用固定历元相位推进
    public static func phaseAngle(_ sat: Satellite, date: Date) -> Double {
        if sat == .moon { return MoonEphemeris.geocentricLongitude(date: date) }
        let d = Ephemeris.julianDay(date) - 2451545.0
        let dir: Double = (sat == .triton) ? -1 : 1
        let a = sat.epochPhaseRad + dir * 2 * .pi * d / periods[sat]!
        return a.truncatingRemainder(dividingBy: 2 * .pi)
    }
}
