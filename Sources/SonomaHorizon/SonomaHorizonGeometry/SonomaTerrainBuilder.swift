import Foundation
import simd

/// 索诺玛山谷辽阔航拍地貌构建器：
/// 消解“独立鼓包小山头”的沙盘形状感，采用宽展连绵的大尺度缓脊 + 多频自然褶皱，还原真实高空航拍的大地尺度。
public enum SonomaTerrainBuilder {

    /// 右下自然山坳篱笆微痕轨迹（大幅蜿蜒起伏，仅作为植被自然过渡参考线，绝不画成生硬路带）
    @inline(__always)
    public static func fencePathX(z: Float) -> Float {
        56.0 + 0.42 * z
            + 12.5 * sin((z + 115.0) * 0.021)
            + 5.2 * cos((z + 35.0) * 0.054)
    }

    public static func terrainHeight(x: Float, z: Float) -> Float {
        var h: Float = 16.2

        // 1. 第 1 主葡萄园宽阔缓山梁（横向大幅拉宽 rx=195，消除孤立圆蛋包感，与左右山脊自然连成一体）
        let mainRidge = SonomaNoise.gaussian2D(x, z, cx: -16.0, cz: 24.0, rx: 195.0, rz: 122.0, angle: -0.10)
        let mainWestExtension = SonomaNoise.gaussian2D(x, z, cx: -155.0, cz: -10.0, rx: 135.0, rz: 115.0, angle: 0.12)
        h += 51.0 * mainRidge + 22.0 * mainWestExtension

        // 2. 前景左下连绵林坡（与主山梁平顺过渡）
        let fgLeftSlope = SonomaNoise.gaussian2D(x, z, cx: -92.0, cz: -162.0, rx: 128.0, rz: 86.0, angle: -0.18)
        h += 38.0 * fgLeftSlope

        // 3. 前景右下宽展崎岖荒草斜坡（拉宽 rx=135 消除鼓包球感，叠加多道自然横向坡折与冲沟）
        let fgRightSlope = SonomaNoise.gaussian2D(x, z, cx: 128.0, cz: -68.0, rx: 136.0, rz: 124.0, angle: 0.24)
        let fgRightLower = SonomaNoise.gaussian2D(x, z, cx: 185.0, cz: -155.0, rx: 115.0, rz: 98.0, angle: -0.12)
        let gully = SonomaNoise.fbm2D(x * 0.024 + 2.3, z * 0.019 - 1.4, octaves: 4, seed: 719, ridged: true)
        let rightZone = SonomaNoise.smoothstep(38.0, 96.0, x) * (1.0 - SonomaNoise.smoothstep(45.0, 105.0, z))
        h += 41.0 * fgRightSlope + 16.0 * fgRightLower - (1.0 - gully) * 6.8 * rightZone

        // 4. 第 2 叠中景宽缓坡背（紧承主山梁后方柔和起伏，绝不突兀耸立）
        let secondSlope = SonomaNoise.gaussian2D(x, z, cx: 12.0, cz: 246.0, rx: 175.0, rz: 112.0, angle: 0.09)
        h += 56.0 * secondSlope

        // 5. 左中景绵延红杉混交林山岭
        let leftForestRidge = SonomaNoise.gaussian2D(x, z, cx: -178.0, cz: 225.0, rx: 178.0, rz: 152.0, angle: -0.20)
        let farLeftRidge    = SonomaNoise.gaussian2D(x, z, cx: -340.0, cz: 490.0, rx: 260.0, rz: 260.0, angle: -0.08)
        h += 68.0 * leftForestRidge + 78.0 * farLeftRidge

        // 6. ★ 远中景第 3 片森林环抱草甸：彻底铲平“圆锥窝窝头”，改为原片同款极宽缓、分三道柔和横浪起伏的嵌入式低缓草坡！
        let meadowWave1 = SonomaNoise.gaussian2D(x, z, cx: 8.0,   cz: 565.0, rx: 215.0, rz: 95.0,  angle: 0.10)
        let meadowWave2 = SonomaNoise.gaussian2D(x, z, cx: -18.0, cz: 665.0, rx: 235.0, rz: 105.0, angle: -0.06)
        let meadowWave3 = SonomaNoise.gaussian2D(x, z, cx: 14.0,  cz: 765.0, rx: 245.0, rz: 115.0, angle: 0.05)
        let fourthBack  = SonomaNoise.gaussian2D(x, z, cx: -165.0, cz: 1020.0, rx: 380.0, rz: 260.0, angle: -0.05)
        h += 42.0 * meadowWave1 + 46.0 * meadowWave2 + 44.0 * meadowWave3 + 88.0 * fourthBack

        // 7. 右侧深谷与远右连绵林海山坡
        let valleyCut = SonomaNoise.gaussian2D(x, z, cx: 175.0, cz: 350.0, rx: 105.0, rz: 195.0, angle: 0.16)
        h -= 18.0 * valleyCut

        let rightFirSlope = SonomaNoise.gaussian2D(x, z, cx: 485.0, cz: 480.0, rx: 290.0, rz: 360.0, angle: 0.10)
        let farRightMtn   = SonomaNoise.gaussian2D(x, z, cx: 540.0, cz: 1040.0, rx: 380.0, rz: 380.0, angle: -0.07)
        h += 134.0 * rightFirSlope + 146.0 * farRightMtn

        // 8. 全域多尺度自然分形地貌细节（打破一切数学光滑曲面感！）
        let medFold  = (SonomaNoise.fbm2D(x * 0.0085, z * 0.0085, octaves: 4, seed: 701) - 0.5) * 11.5
        let fineFold = (SonomaNoise.fbm2D(x * 0.028,  z * 0.028,  octaves: 3, seed: 733) - 0.5) * 2.8
        let microRough = (SonomaNoise.fbm2D(x * 0.095, z * 0.095, octaves: 2, seed: 757) - 0.5) * 0.65

        return h + medFold + fineFold + microRough
    }

    @inline(__always)
    public static func terrainNormal(x: Float, z: Float, eps: Float = 0.85) -> SIMD3<Float> {
        let hxP = terrainHeight(x: x + eps, z: z)
        let hxN = terrainHeight(x: x - eps, z: z)
        let hzP = terrainHeight(x: x, z: z + eps)
        let hzN = terrainHeight(x: x, z: z - eps)
        let dx = (hxP - hxN) / (2.0 * eps)
        let dz = (hzP - hzN) / (2.0 * eps)
        return simd_normalize(SIMD3<Float>(-dx, 1.0, -dz))
    }

    /// 第 1 主葡萄园掩码（边缘加入分形噪声扰动，避免尺规切边）
    public static func mainVineyardMask(x: Float, z: Float) -> Float {
        let edgeWarp = (SonomaNoise.valueNoise2D(x * 0.04, z * 0.04, seed: 773) - 0.5) * 8.5
        let zIn = SonomaNoise.smoothstep(-132.0, -96.0, z + edgeWarp) * (1.0 - SonomaNoise.smoothstep(102.0, 132.0, z + edgeWarp))
        let fx = fencePathX(z: z) - 1.5
        let rightIn = 1.0 - SonomaNoise.smoothstep(fx - 4.5, fx + 0.5, x + edgeWarp * 0.35)
        let leftEdge = -156.0 - 0.14 * z
        let leftIn = SonomaNoise.smoothstep(leftEdge, leftEdge + 22.0, x + edgeWarp)
        return zIn * rightIn * leftIn
    }

    /// 第 2 叠葡萄园掩码
    public static func upperVineyardMask(x: Float, z: Float) -> Float {
        let ell = SonomaNoise.gaussian2D(x, z, cx: 8.0, cz: 216.0, rx: 108.0, rz: 74.0, angle: 0.08)
        let topCut = 1.0 - SonomaNoise.smoothstep(246.0, 266.0, z)
        return SonomaNoise.smoothstep(0.18, 0.38, ell) * topCut
    }

    /// 远景四重海岸山脉
    public static func distantMountainHeight(x: Float, z: Float) -> Float {
        let tZ = SonomaNoise.smoothstep(1320.0, 5400.0, z)
        let baseRise: Float = 108.0 + 198.0 * tZ

        let ridge1 = exp(-pow((z - 1780.0) / 280.0, 2.0)) * (44.0 + 42.0 * SonomaNoise.fbm2D(x * 0.0020 + 1.3, z * 0.0012, octaves: 4, seed: 809, ridged: true))
        let ridge2 = exp(-pow((z - 2620.0) / 360.0, 2.0)) * (64.0 + 54.0 * SonomaNoise.fbm2D(x * 0.0016 - 2.4, z * 0.0010, octaves: 4, seed: 823, ridged: true))
        let ridge3 = exp(-pow((z - 3650.0) / 440.0, 2.0)) * (80.0 + 66.0 * SonomaNoise.fbm2D(x * 0.0012 + 4.2, z * 0.0009, octaves: 4, seed: 839, ridged: true))
        let ridge4 = exp(-pow((z - 4850.0) / 560.0, 2.0)) * (92.0 + 72.0 * SonomaNoise.fbm2D(x * 0.0009 - 1.9, z * 0.0008, octaves: 4, seed: 857, ridged: true))

        let spurs = (SonomaNoise.fbm2D(x * 0.0046, z * 0.0032, octaves: 4, seed: 887, ridged: true) - 0.45) * 46.0
        let saddleDip = -26.0 * exp(-pow((x + 180.0) / 540.0, 2.0))
        let eastPeak  = 56.0 * SonomaNoise.smoothstep(-400.0, 1100.0, x)

        return baseRise + ridge1 + ridge2 + ridge3 + ridge4 + spurs + saddleDip + eastPeak
    }

    public static func appendTerrainAndMountains(into acc: inout SonomaMeshAccumulator) {
        appendNearMidTerrain(into: &acc)
        appendDistantCoastRanges(into: &acc)
    }

    private static func appendNearMidTerrain(into acc: inout SonomaMeshAccumulator) {
        let nx = 180
        let nz = 180

        func mapX(_ i: Int) -> Float {
            let u = Float(i) / Float(nx) * 2.0 - 1.0
            let nonLin = u * (0.44 + 0.56 * u * u)
            return nonLin * 660.0 + 40.0
        }

        func mapZ(_ j: Int) -> Float {
            let v = Float(j) / Float(nz)
            let curved = 0.30 * v + 0.70 * v * v
            return -245.0 + curved * 1625.0
        }

        let baseIndex = UInt32(acc.vertices.count)
        let stride = UInt32(nx + 1)

        for j in 0...nz {
            let z = mapZ(j)
            for i in 0...nx {
                let x = mapX(i)
                let y = terrainHeight(x: x, z: z)
                let n = terrainNormal(x: x, z: z)
                let valleyAO = SonomaNoise.smoothstep(24.0, 86.0, y) * 0.42 + 0.58
                let uv = SIMD2<Float>(x * 0.055, z * 0.055)
                acc.vertices.append(SonomaVertex(
                    position: SIMD3<Float>(x, y, z),
                    normal: n,
                    uv: uv,
                    material: .vineyardSoil,
                    variant: 0.0,
                    ao: valleyAO
                ))
            }
        }

        for j in 0..<nz {
            for i in 0..<nx {
                let r0 = baseIndex + UInt32(j) * stride + UInt32(i)
                let r1 = r0 + stride
                acc.indices.append(contentsOf: [r0, r0 + 1, r1 + 1, r0, r1 + 1, r1])
            }
        }
    }

    private static func appendDistantCoastRanges(into acc: inout SonomaMeshAccumulator) {
        let nx = 140
        let nz = 72
        let baseIndex = UInt32(acc.vertices.count)
        let stride = UInt32(nx + 1)

        for j in 0...nz {
            let tz = Float(j) / Float(nz)
            let z: Float = 1320.0 + pow(tz, 1.20) * 4380.0
            let halfSpan: Float = 1250.0 + tz * 2400.0
            for i in 0...nx {
                let u = Float(i) / Float(nx) * 2.0 - 1.0
                let x = u * halfSpan
                let rawY = distantMountainHeight(x: x, z: z)
                let blendNear = SonomaNoise.smoothstep(1320.0, 1620.0, z)
                let nearY = terrainHeight(x: max(-620, min(700, x)), z: 1360.0)
                let y = nearY * (1.0 - blendNear) + rawY * blendNear

                let eps: Float = 14.0
                let hxP = distantMountainHeight(x: x + eps, z: z)
                let hxN = distantMountainHeight(x: x - eps, z: z)
                let hzP = distantMountainHeight(x: x, z: z + eps)
                let hzN = distantMountainHeight(x: x, z: z - eps)
                let n = simd_normalize(SIMD3<Float>(-(hxP - hxN) / (2.0 * eps), 1.0, -(hzP - hzN) / (2.0 * eps)))

                let layerVariant = min(0.95, tz * 0.92)
                let ridgeAO = SonomaNoise.smoothstep(125.0, 310.0, y) * 0.44 + 0.56
                acc.vertices.append(SonomaVertex(
                    position: SIMD3<Float>(x, y, z),
                    normal: n,
                    uv: SIMD2<Float>(x * 0.008, z * 0.008),
                    material: .distantRanges,
                    variant: layerVariant,
                    ao: ridgeAO
                ))
            }
        }

        for j in 0..<nz {
            for i in 0..<nx {
                let r0 = baseIndex + UInt32(j) * stride + UInt32(i)
                let r1 = r0 + stride
                acc.indices.append(contentsOf: [r0, r0 + 1, r1 + 1, r0, r1 + 1, r1])
            }
        }
    }
}
