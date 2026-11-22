import Foundation
import simd

/// 索诺玛山谷五重起伏地形与远景群青海岸山脉三维网格构建器（实拍级连续曲面与峰峦天际线）
public enum SonomaTerrainBuilder {

    /// 右下鞍部蜿蜒木栅栏与农庄草径中心线 X(z)
    @inline(__always)
    public static func fencePathX(z: Float) -> Float {
        60.0 + 0.40 * z + 7.2 * sin((z + 108.0) * 0.021)
    }

    /// 近中景索诺玛山谷连续解析地形高度场（单位：米，覆盖 x ∈ [-680, +780], z ∈ [-260, +1380]）
    public static func terrainHeight(x: Float, z: Float) -> Float {
        var h: Float = 18.5

        // 1. 第 1 主葡萄园宽拱山丘（画面核心中下视觉：脊顶位于 x≈-10, z≈+28，最高海拔 ~82m）
        let mainArch = SonomaNoise.gaussian2D(x, z, cx: -10.0, cz: 26.0, rx: 142.0, rz: 108.0, angle: -0.08)
        let mainWestWing = SonomaNoise.gaussian2D(x, z, cx: -118.0, cz: 2.0, rx: 88.0, rz: 90.0, angle: 0.14)
        h += 58.0 * mainArch + 15.5 * mainWestWing

        // 2. 前景左下红土针叶脊（画面左下与中下密林托底）
        let fgLeftSpur = SonomaNoise.gaussian2D(x, z, cx: -78.0, cz: -162.0, rx: 88.0, rz: 62.0, angle: -0.20)
        h += 43.0 * fgLeftSpur

        // 3. 前景右下牧草斜坡圆丘（木栅栏右侧自然起伏草坡，不再是死板圆球，叠加斜坡脊线细节）
        let fgRightPasture = SonomaNoise.gaussian2D(x, z, cx: 104.0, cz: -62.0, rx: 84.0, rz: 92.0, angle: 0.28)
        let fgRightLower   = SonomaNoise.gaussian2D(x, z, cx: 148.0, cz: -145.0, rx: 72.0, rz: 68.0, angle: -0.15)
        h += 45.5 * fgRightPasture + 14.0 * fgRightLower

        // 沿木栅栏小径微压出自然鞍部浅沟
        if z > -210.0 && z < 85.0 {
            let fx = fencePathX(z: z)
            let dFence = (x - fx) / 14.0
            if abs(dFence) < 3.2 {
                let zMask = SonomaNoise.smoothstep(-205.0, -165.0, z) * (1.0 - SonomaNoise.smoothstep(45.0, 82.0, z))
                h -= 2.4 * exp(-dFence * dFence) * zMask
            }
        }

        // 4. 第 2 叠中景葡萄园圆丘（承接主丘后上方，顶端生长自然聚落谷橡树与酒庄小屋）
        let secondHill = SonomaNoise.gaussian2D(x, z, cx: 14.0, cz: 252.0, rx: 128.0, rz: 92.0, angle: 0.11)
        h += 64.0 * secondHill

        // 5. 左中景海岸红杉高脊
        let leftRedwoodRidge = SonomaNoise.gaussian2D(x, z, cx: -164.0, cz: 225.0, rx: 136.0, rz: 126.0, angle: -0.24)
        let farLeftShoulder = SonomaNoise.gaussian2D(x, z, cx: -320.0, cz: 470.0, rx: 220.0, rz: 230.0, angle: -0.10)
        h += 74.0 * leftRedwoodRidge + 82.0 * farLeftShoulder

        // 6. 远中景第 3 翠绿草甸圆丘（森林环抱中的明亮修剪草丘）
        let thirdMeadowHill = SonomaNoise.gaussian2D(x, z, cx: 4.0, cz: 645.0, rx: 150.0, rz: 152.0, angle: 0.08)
        let fourthBackRidge = SonomaNoise.gaussian2D(x, z, cx: -150.0, cz: 990.0, rx: 330.0, rz: 240.0, angle: -0.06)
        h += 95.0 * thirdMeadowHill + 102.0 * fourthBackRidge

        // 7. 右侧深切针叶林幽谷与远右冷杉大山坡
        let valleyCut = SonomaNoise.gaussian2D(x, z, cx: 170.0, cz: 350.0, rx: 92.0, rz: 185.0, angle: 0.18)
        h -= 15.0 * valleyCut

        let rightFirSlope = SonomaNoise.gaussian2D(x, z, cx: 465.0, cz: 470.0, rx: 255.0, rz: 345.0, angle: 0.12)
        let farRightMtn = SonomaNoise.gaussian2D(x, z, cx: 520.0, cz: 1020.0, rx: 350.0, rz: 360.0, angle: -0.08)
        h += 138.0 * rightFirSlope + 150.0 * farRightMtn

        // 8. 地面微地形（葡萄园人工平整微柔，右草坡与林地保留自然草甸沟垄起伏）
        let vineyardSmooth = max(mainArch, secondHill * 0.85)
        let microAmp = 1.0 - 0.80 * vineyardSmooth
        let undulation = (SonomaNoise.fbm2D(x * 0.011, z * 0.011, octaves: 4, seed: 701) - 0.5) * 8.2 * microAmp
        let fineBump = (SonomaNoise.fbm2D(x * 0.042, z * 0.042, octaves: 3, seed: 733) - 0.5) * 1.9 * microAmp

        return h + undulation + fineBump
    }

    @inline(__always)
    public static func terrainNormal(x: Float, z: Float, eps: Float = 1.1) -> SIMD3<Float> {
        let hxP = terrainHeight(x: x + eps, z: z)
        let hxN = terrainHeight(x: x - eps, z: z)
        let hzP = terrainHeight(x: x, z: z + eps)
        let hzN = terrainHeight(x: x, z: z - eps)
        let dx = (hxP - hxN) / (2.0 * eps)
        let dz = (hzP - hzN) / (2.0 * eps)
        return simd_normalize(SIMD3<Float>(-dx, 1.0, -dz))
    }

    /// 第 1 主葡萄园山丘掩码
    public static func mainVineyardMask(x: Float, z: Float) -> Float {
        let zIn = SonomaNoise.smoothstep(-104.0, -76.0, z) * (1.0 - SonomaNoise.smoothstep(98.0, 124.0, z))
        let fx = fencePathX(z: z) - 3.6
        let rightIn = 1.0 - SonomaNoise.smoothstep(fx - 4.5, fx, x)
        let leftEdge = -132.0 - 0.14 * z
        let leftIn = SonomaNoise.smoothstep(leftEdge, leftEdge + 16.0, x)
        return zIn * rightIn * leftIn
    }

    /// 第 2 叠葡萄园山丘掩码
    public static func upperVineyardMask(x: Float, z: Float) -> Float {
        let ell = SonomaNoise.gaussian2D(x, z, cx: 8.0, cz: 220.0, rx: 94.0, rz: 66.0, angle: 0.08)
        let topCut = 1.0 - SonomaNoise.smoothstep(246.0, 264.0, z)
        return SonomaNoise.smoothstep(0.24, 0.42, ell) * topCut
    }

    /// 远景四重蓝色海岸山脉（Coast Ranges：雕刻出原片标志性的多峰层叠山脊剪影，告别平直线！）
    public static func distantMountainHeight(x: Float, z: Float) -> Float {
        let tZ = SonomaNoise.smoothstep(1320.0, 5400.0, z)
        let baseRise: Float = 115.0 + 205.0 * tZ

        // 4 道前后错落的层叠山梁（z≈1750, 2550, 3550, 4750），产生清晰的群青远山层次！
        let ridge1 = exp(-pow((z - 1780.0) / 260.0, 2.0)) * (48.0 + 38.0 * SonomaNoise.fbm2D(x * 0.0022 + 1.3, 1.7, octaves: 4, seed: 809, ridged: true))
        let ridge2 = exp(-pow((z - 2620.0) / 340.0, 2.0)) * (68.0 + 52.0 * SonomaNoise.fbm2D(x * 0.0017 - 2.4, 3.1, octaves: 4, seed: 823, ridged: true))
        let ridge3 = exp(-pow((z - 3650.0) / 420.0, 2.0)) * (84.0 + 64.0 * SonomaNoise.fbm2D(x * 0.0013 + 4.2, 5.3, octaves: 4, seed: 839, ridged: true))
        let ridge4 = exp(-pow((z - 4850.0) / 550.0, 2.0)) * (95.0 + 72.0 * SonomaNoise.fbm2D(x * 0.0010 - 1.9, 7.9, octaves: 4, seed: 857, ridged: true))

        // 原片左低中凹、右侧 Mayacamas 主峰微隆的天际走势
        let saddleDip = -28.0 * exp(-pow((x + 180.0) / 520.0, 2.0))
        let eastPeak  = 56.0 * SonomaNoise.smoothstep(-400.0, 1100.0, x)
        let fineCanyon = (SonomaNoise.fbm2D(x * 0.0032, z * 0.0028, octaves: 3, seed: 877) - 0.5) * 26.0

        return baseRise + ridge1 + ridge2 + ridge3 + ridge4 + saddleDip + eastPeak + fineCanyon
    }

    public static func appendTerrainAndMountains(into acc: inout SonomaMeshAccumulator) {
        appendNearMidTerrain(into: &acc)
        appendDistantCoastRanges(into: &acc)
    }

    private static func appendNearMidTerrain(into acc: inout SonomaMeshAccumulator) {
        let nx = 160
        let nz = 164

        func mapX(_ i: Int) -> Float {
            let u = Float(i) / Float(nx) * 2.0 - 1.0
            let nonLin = u * (0.46 + 0.54 * u * u)
            return nonLin * 660.0 + 40.0
        }

        func mapZ(_ j: Int) -> Float {
            let v = Float(j) / Float(nz)
            let curved = 0.32 * v + 0.68 * v * v
            return -245.0 + curved * 1625.0
        }

        let baseIndex = UInt32(acc.vertices.count)
        let stride = UInt32(nx + 1)

        // ★ 近中景地形统一采用连续混合地面材质 (.vineyardSoil = 1)，在片元着色器中按连续世界坐标平滑混合红壤/草甸/林底，100% 根除网格锯齿折线！
        for j in 0...nz {
            let z = mapZ(j)
            for i in 0...nx {
                let x = mapX(i)
                let y = terrainHeight(x: x, z: z)
                let n = terrainNormal(x: x, z: z)
                let valleyAO = SonomaNoise.smoothstep(28.0, 88.0, y) * 0.36 + 0.64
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
        let nx = 128
        let nz = 64
        let baseIndex = UInt32(acc.vertices.count)
        let stride = UInt32(nx + 1)

        for j in 0...nz {
            let tz = Float(j) / Float(nz)
            let z: Float = 1320.0 + pow(tz, 1.22) * 4380.0
            let halfSpan: Float = 1250.0 + tz * 2400.0
            for i in 0...nx {
                let u = Float(i) / Float(nx) * 2.0 - 1.0
                let x = u * halfSpan
                let rawY = distantMountainHeight(x: x, z: z)
                let blendNear = SonomaNoise.smoothstep(1320.0, 1620.0, z)
                let nearY = terrainHeight(x: max(-620, min(700, x)), z: 1360.0)
                let y = nearY * (1.0 - blendNear) + rawY * blendNear

                let eps: Float = 16.0
                let hxP = distantMountainHeight(x: x + eps, z: z)
                let hxN = distantMountainHeight(x: x - eps, z: z)
                let hzP = distantMountainHeight(x: x, z: z + eps)
                let hzN = distantMountainHeight(x: x, z: z - eps)
                let n = simd_normalize(SIMD3<Float>(-(hxP - hxN) / (2.0 * eps), 1.0, -(hzP - hzN) / (2.0 * eps)))

                let layerVariant = min(0.95, tz * 0.92)
                let ridgeAO = SonomaNoise.smoothstep(125.0, 310.0, y) * 0.42 + 0.58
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
