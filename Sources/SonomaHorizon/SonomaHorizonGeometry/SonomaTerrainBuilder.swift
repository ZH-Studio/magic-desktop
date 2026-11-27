import Foundation
import simd

/// 索诺玛山谷辽阔航拍地貌构建器：
/// 消解“独立鼓包小山头”的沙盘形状感，采用宽展连绵的大尺度缓脊 + 多频自然褶皱，还原真实高空航拍的大地尺度。
public enum SonomaTerrainBuilder {

    /// 右下自然山坳篱笆轨迹：从画面中下 (z=-145 -> x≈-13, u≈0.54) 呈 42° 黄金斜线向右上弯角 (z=+30 -> x≈+85, u≈0.86) 延伸！
    @inline(__always)
    public static func fencePathX(z: Float) -> Float {
        66.0 + 0.56 * z
            + 8.5 * sin((z + 115.0) * 0.021)
            + 3.8 * cos((z + 35.0) * 0.054)
    }

    public static func terrainHeight(x: Float, z: Float) -> Float {
        var h: Float = 8.5

        // 1. 第 1 主葡萄园「双峰浅马鞍波浪山脊」（mainCrest 精准落在 ~83m ∈ [74, 92]，且显著高于深谷 >28m！）
        let leftCrest   = SonomaNoise.gaussian2D(x, z, cx: -64.0, cz: 32.0, rx: 92.0,  rz: 88.0,  angle: -0.12)
        let rightCrest  = SonomaNoise.gaussian2D(x, z, cx:  26.0, cz: 26.0, rx: 98.0,  rz: 92.0,  angle:  0.10)
        let centerBody  = SonomaNoise.gaussian2D(x, z, cx: -16.0, cz: 18.0, rx: 152.0, rz: 106.0, angle: -0.05)
        let saddleDip   = SonomaNoise.gaussian2D(x, z, cx: -16.0, cz: 34.0, rx: 32.0,  rz: 38.0,  angle:  0.00)
        let westWing    = SonomaNoise.gaussian2D(x, z, cx: -158.0, cz: -8.0, rx: 120.0, rz: 105.0, angle:  0.14)
        let eastTurnout = SonomaNoise.gaussian2D(x, z, cx:  88.0, cz: 16.0, rx: 34.0,  rz: 32.0,  angle: -0.20)
        h += 21.0 * leftCrest + 21.5 * rightCrest + 30.5 * centerBody - 7.8 * saddleDip + 15.0 * westWing + 8.0 * eastTurnout

        // 2. 前景左下与中下森林山梁
        let fgLeftSlope = SonomaNoise.gaussian2D(x, z, cx: -72.0, cz: -156.0, rx: 122.0, rz: 74.0, angle: -0.15)
        h += 42.0 * fgLeftSlope

        // 3. 前景右下宽阔荒草山坡（占据右下大幅三角区域，承载大橙红橡树与斑驳灌草）
        let fgRightSlope = SonomaNoise.gaussian2D(x, z, cx: 88.0,  cz: -58.0, rx: 118.0, rz: 112.0, angle: 0.32)
        let fgRightLower = SonomaNoise.gaussian2D(x, z, cx: 138.0, cz: -148.0, rx: 110.0, rz: 95.0,  angle: -0.12)
        let gully = SonomaNoise.fbm2D(x * 0.024 + 2.3, z * 0.019 - 1.4, octaves: 4, seed: 719, ridged: true)
        let rightZone = SonomaNoise.smoothstep(12.0, 72.0, x) * (1.0 - SonomaNoise.smoothstep(40.0, 95.0, z))
        h += 48.0 * fgRightSlope + 18.0 * fgRightLower - (1.0 - gully) * 6.5 * rightZone

        // 沿篱笆压出清晰山坳折线
        if z > -210.0 && z < 85.0 {
            let fx = fencePathX(z: z)
            let dFence = (x - fx) / 14.0
            if abs(dFence) < 3.0 {
                let zMask = SonomaNoise.smoothstep(-205.0, -160.0, z) * (1.0 - SonomaNoise.smoothstep(42.0, 82.0, z))
                h -= 3.2 * exp(-dFence * dFence) * zMask
            }
        }

        // 4. ★ 第 2 叠中景圆丘：脊顶右移至 cx=+36（使左坡迎向夕阳泛金绿暖光，右顶稳稳托起巨型百年谷橡树群！）
        let secondSlope = SonomaNoise.gaussian2D(x, z, cx: 36.0, cz: 238.0, rx: 158.0, rz: 98.0, angle: 0.12)
        h += 63.5 * secondSlope

        // 5. 左中景高耸尖塔红杉山岭（向西延展至左外翼防高空广角视野露底边）
        let leftForestRidge = SonomaNoise.gaussian2D(x, z, cx: -168.0, cz: 222.0, rx: 168.0, rz: 145.0, angle: -0.20)
        let farLeftRidge    = SonomaNoise.gaussian2D(x, z, cx: -330.0, cz: 485.0, rx: 255.0, rz: 255.0, angle: -0.08)
        let outerWestRange  = SonomaNoise.gaussian2D(x, z, cx: -760.0, cz: 820.0, rx: 460.0, rz: 480.0, angle: -0.10)
        h += 76.0 * leftForestRidge + 84.0 * farLeftRidge + 118.0 * outerWestRange

        // 6. 远中景第 3 片三叠平缓草甸（高度 +64m 完整露出三道柔和翠绿草浪，且低于后方蓝色海岸山脉！）
        let meadowWave1 = SonomaNoise.gaussian2D(x, z, cx: -6.0,  cz: 560.0, rx: 195.0, rz: 76.0,  angle: 0.12)
        let meadowWave2 = SonomaNoise.gaussian2D(x, z, cx: -22.0, cz: 655.0, rx: 215.0, rz: 82.0,  angle: -0.08)
        let meadowWave3 = SonomaNoise.gaussian2D(x, z, cx:  4.0,  cz: 750.0, rx: 225.0, rz: 88.0,  angle: 0.05)
        let fourthBack  = SonomaNoise.gaussian2D(x, z, cx: -165.0, cz: 1020.0, rx: 380.0, rz: 260.0, angle: -0.05)
        h += 63.0 * meadowWave1 + 66.0 * meadowWave2 + 60.0 * meadowWave3 + 94.0 * fourthBack

        // 7. ★ 右侧深切雾谷与中右墨绿冷杉山壁（最高停在屏幕 v≈0.28，上方完整留给翻涌浓白谷雾！）
        let valleyCut = SonomaNoise.gaussian2D(x, z, cx: 165.0, cz: 335.0, rx: 88.0, rz: 175.0, angle: 0.16)
        h -= 26.0 * valleyCut

        let rightFirSlope = SonomaNoise.gaussian2D(x, z, cx: 418.0, cz: 425.0, rx: 192.0, rz: 265.0, angle: 0.15)
        let farRightMtn   = SonomaNoise.gaussian2D(x, z, cx: 545.0, cz: 990.0, rx: 340.0, rz: 360.0, angle: -0.07)
        h += 110.0 * rightFirSlope + 124.0 * farRightMtn

        // 8. 全域多尺度自然分形地貌细节（酒庄开垦葡萄园坡面经农业平地精整，平滑滤除高频折皱，让藤垄呈丝滑大弧线！）
        let vSmooth = max(mainVineyardMask(x: x, z: z), upperVineyardMask(x: x, z: z))
        let roughScale: Float = 1.0 - 0.84 * vSmooth
        let medFold  = (SonomaNoise.fbm2D(x * 0.0085, z * 0.0085, octaves: 4, seed: 701) - 0.5) * (11.5 * (1.0 - 0.45 * vSmooth))
        let fineFold = (SonomaNoise.fbm2D(x * 0.028,  z * 0.028,  octaves: 3, seed: 733) - 0.5) * (2.8 * roughScale)
        let microRough = (SonomaNoise.fbm2D(x * 0.095, z * 0.095, octaves: 2, seed: 757) - 0.5) * (0.65 * roughScale)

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

    /// 第 1 主葡萄园掩码（左翼北界收回到左肩脊顶 z≈48m，让高大红杉林直接站上山脊无缝咬合藤垄，彻底消灭左后棕泥沟！）
    public static func mainVineyardMask(x: Float, z: Float) -> Float {
        let edgeWarp = (SonomaNoise.valueNoise2D(x * 0.04, z * 0.04, seed: 773) - 0.5) * 7.5
        let northLimit: Float = 98.0 + min(0.0, x + 18.0) * 0.44
        let zIn = SonomaNoise.smoothstep(-132.0, -96.0, z + edgeWarp) * (1.0 - SonomaNoise.smoothstep(northLimit - 16.0, northLimit + 8.0, z + edgeWarp))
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

    /// 远景四重海岸山脉（适配 -2.85° 平视角，精确对齐原片 v_skyline ≈ 0.17 天际线高度！）
    public static func distantMountainHeight(x: Float, z: Float) -> Float {
        let tZ = SonomaNoise.smoothstep(1320.0, 5400.0, z)
        let baseRise: Float = 165.0 + 310.0 * tZ

        let ridge1 = exp(-pow((z - 1780.0) / 280.0, 2.0)) * (48.0 + 44.0 * SonomaNoise.fbm2D(x * 0.0020 + 1.3, z * 0.0012, octaves: 4, seed: 809, ridged: true))
        let ridge2 = exp(-pow((z - 2620.0) / 360.0, 2.0)) * (68.0 + 58.0 * SonomaNoise.fbm2D(x * 0.0016 - 2.4, z * 0.0010, octaves: 4, seed: 823, ridged: true))
        let ridge3 = exp(-pow((z - 3650.0) / 440.0, 2.0)) * (86.0 + 70.0 * SonomaNoise.fbm2D(x * 0.0012 + 4.2, z * 0.0009, octaves: 4, seed: 839, ridged: true))
        let ridge4 = exp(-pow((z - 4850.0) / 560.0, 2.0)) * (98.0 + 78.0 * SonomaNoise.fbm2D(x * 0.0009 - 1.9, z * 0.0008, octaves: 4, seed: 857, ridged: true))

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
        let nx = 210
        let nz = 196

        func mapX(_ i: Int) -> Float {
            let u = Float(i) / Float(nx) * 2.0 - 1.0
            let nonLin = u * (0.28 + 0.72 * u * u)
            return nonLin * 1160.0 + 40.0
        }

        func mapZ(_ j: Int) -> Float {
            let v = Float(j) / Float(nz)
            let curved = 0.30 * v + 0.70 * v * v
            return -480.0 + curved * 1860.0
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
                let nearY = terrainHeight(x: max(-1120, min(1200, x)), z: 1360.0)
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
