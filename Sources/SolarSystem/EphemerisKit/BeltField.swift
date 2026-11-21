import Foundation

public struct BeltObject: Sendable {
    public let a: Double            // 视觉轨道半径（逻辑 px，720×450 基准）
    public let theta0: Double       // J2000 初始角
    public let periodDays: Double
    public let yFactor: Double      // 轨道面压扁（小倾角近似）
    public let zOffset: Double      // 视觉 z 散布
    public let size: Double         // 点尺寸
}

public struct BeltField {
    public let objects: [BeltObject]

    public static let asteroidBelt = BeltField(count: 220, aRange: 168...202,
        periodRange: 1600...3600, ySpread: 0.06, zSpread: 4.5, seed: 11)
    public static let kuiperBelt = BeltField(count: 260, aRange: 342...390,
        periodRange: 60000...120000, ySpread: 0.12, zSpread: 13, seed: 23)

    init(count: Int, aRange: ClosedRange<Double>, periodRange: ClosedRange<Double>,
         ySpread: Double, zSpread: Double, seed: UInt64) {
        var rng = SeededGenerator(seed: seed)
        var objs: [BeltObject] = []
        objs.reserveCapacity(count)
        for _ in 0..<count {
            objs.append(BeltObject(
                a: Double.random(in: aRange, using: &rng),
                theta0: Double.random(in: 0..<(2 * .pi), using: &rng),
                periodDays: Double.random(in: periodRange, using: &rng),
                yFactor: 1 + Double.random(in: -ySpread...ySpread, using: &rng),
                zOffset: Double.random(in: -zSpread...zSpread, using: &rng),
                size: Double.random(in: 0.5...1.2, using: &rng)))
        }
        self.objects = objs
    }
}

/// SplitMix64：跨平台确定性强
public struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
