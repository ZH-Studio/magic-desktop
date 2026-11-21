import Foundation
import simd

/// 索诺玛山谷五重起伏地形与远景海岸山脉三维网格构建器
public enum SonomaTerrainBuilder {

    /// 右下鞍部蜿蜒木栅栏与农庄草径中心线 X(z)（左侧为主葡萄园，右侧为陡倾鲜绿牧草坡）
    @inline(__always)
    public static func fencePathX(z: Float) -> Float {
        60.0 + 0.40 * z + 7.2 * sin((z + 108.0) * 0.021)
    }

    /// 近中景索诺玛山谷连续解析地形高度场（单位：米，覆盖 x ∈ [-680, +780], z ∈ [-260, +1380]）
    public static func terrainHeight(x: Float, z: Float) -> Float {
        var h: Float = 18.5

        // 1. 第 1 主葡萄园宽拱山丘（画面核心中下视觉：脊顶位于 x≈-8, z≈+28，最高海拔精准标定 ~82m）
        let mainArch = SonomaNoise.gaussian2D(x, z, cx: -10.0, cz: 26.0, rx: 136.0, rz: 108.0, angle: -0.09)
        let mainWestWing = SonomaNoise.gaussian2D(x, z, cx: -116.0, cz: 2.0, rx: 86.0, rz: 88.0, angle: 0.14)
        h += 58.0 * mainArch + 15.0 * mainWestWing

        // 2. 前景左下红土针叶脊（画面左下与中下树冠托底：x≈-68, z≈-168）
        let fgLeftSpur = SonomaNoise.gaussian2D(x, z, cx: -72.0, cz: -168.0, rx: 82.0, rz: 58.0, angle: -0.22)
        h += 44.0 * fgLeftSpur

        // 3. 前景右下牧草斜坡圆丘（木栅栏右侧隆起，承载橙红秋色大橡树：x≈+94, z≈-58）
        let fgRightPasture = SonomaNoise.gaussian2D(x, z, cx: 98.0, cz: -56.0, rx: 74.0, rz: 82.0, angle: 0.26)
        h += 48.0 * fgRightPasture

        // 沿木栅栏小径微压出 1.8m 自然鞍部沟槽，强化原片葡萄园与右草坡的交界立体转折
        if z > -210.0 && z < 85.0 {
            let fx = fencePathX(z: z)
            let dFence = (x - fx) / 15.0
            if abs(dFence) < 3.2 {
                let zMask = SonomaNoise.smoothstep(-205.0, -165.0, z) * (1.0 - SonomaNoise.smoothstep(45.0, 82.0, z))
                h -= 2.8 * exp(-dFence * dFence) * zMask
            }
        }

        // 4. 第 2 叠中景葡萄园圆丘（承接主丘后上方，顶端簇拥谷橡树与酒庄小屋：x≈+14, z≈+248，海拔 ~85m）
        let secondHill = SonomaNoise.gaussian2D(x, z, cx: 14.0, cz: 252.0, rx: 126.0, rz: 92.0, angle: 0.11)
        h += 64.0 * secondHill

        // 5. 左中景海岸红杉高脊（从左侧向中央斜伸的针叶林山梁：x≈-162, z≈+225，海拔 ~98m）
        let leftRedwoodRidge = SonomaNoise.gaussian2D(x, z, cx: -164.0, cz: 225.0, rx: 132.0, rz: 124.0, angle: -0.24)
        let farLeftShoulder = SonomaNoise.gaussian2D(x, z, cx: -320.0, cz: 470.0, rx: 210.0, rz: 220.0, angle: -0.10)
        h += 74.0 * leftRedwoodRidge + 80.0 * farLeftShoulder

        // 6. 远中景第 3 翠绿草甸圆丘（森林环抱中的明亮绿丘：x≈+4, z≈+645，海拔 ~118m）
        let thirdMeadowHill = SonomaNoise.gaussian2D(x, z, cx: 4.0, cz: 645.0, rx: 152.0, rz: 155.0, angle: 0.08)
        let fourthBackRidge = SonomaNoise.gaussian2D(x, z, cx: -140.0, cz: 980.0, rx: 320.0, rz: 230.0, angle: -0.06)
        h += 95.0 * thirdMeadowHill + 102.0 * fourthBackRidge

        // 7. 右侧深切幽谷与远右冷杉大山坡（谷底在 x≈+175, z≈+360 沉降至 ~42m；更右侧陡升至 ~168m 形成墨绿林壁）
        let valleyCut = SonomaNoise.gaussian2D(x, z, cx: 170.0, cz: 350.0, rx: 92.0, rz: 185.0, angle: 0.18)
        h -= 14.0 * valleyCut

        let rightFirSlope = SonomaNoise.gaussian2D(x, z, cx: 470.0, cz: 480.0, rx: 250.0, rz: 340.0, angle: 0.12)
        let farRightMtn = SonomaNoise.gaussian2D(x, z, cx: 520.0, cz: 1020.0, rx: 340.0, rz: 360.0, angle: -0.08)
        h += 136.0 * rightFirSlope + 148.0 * farRightMtn

        // 8. 叠加柔和地貌微起伏（主葡萄园区域主动抑制高频颠簸，保持人工开垦的丝滑圆拱坡面）
        let vineyardSmooth = max(mainArch, secondHill * 0.85)
        let microAmp = (1.0 - 0.78 * vineyardSmooth)
        let undulation = (SonomaNoise.fbm2D(x * 0.0085, z * 0.0085, octaves: 3, seed: 701) - 0.5) * 7.5 * microAmp
        let fineBump = (SonomaNoise.fbm2D(x * 0.032, z * 0.032, octaves: 2, seed: 733) - 0.5) * 1.4 * microAmp

        return h + undulation + fineBump
    }

    /// 中心差分计算地形精确单位法线
    @inline(__always)
    public static func terrainNormal(x: Float, z: Float, eps: Float = 1.2) -> SIMD3<Float> {
        let hxP = terrainHeight(x: x + eps, z: z)
        let hxN = terrainHeight(x: x - eps, z: z)
        let hzP = terrainHeight(x: x, z: z + eps)
        let hzN = terrainHeight(x: x, z: z - eps)
        let dx = (hxP - hxN) / (2.0 * eps)
        let dz = (hzP - hzN) / (2.0 * eps)
        return simd_normalize(SIMD3<Float>(-dx, 1.0, -dz))
    }

    /// 判定给定 `(x, z)` 是否位于第 1 主葡萄园山丘范围（返回 `0..1` 内部权重）
    public static func mainVineyardMask(x: Float, z: Float) -> Float {
        let zIn = SonomaNoise.smoothstep(-105.0, -78.0, z) * (1.0 - SonomaNoise.smoothstep(106.0, 132.0, z))
        let fx = fencePathX(z: z) - 3.2
        let rightIn = 1.0 - SonomaNoise.smoothstep(fx - 4.0, fx, x)
        let leftEdge = -132.0 - 0.12 * z
        let leftIn = SonomaNoise.smoothstep(leftEdge, leftEdge + 14.0, x)
        return zIn * rightIn * leftIn
    }

    /// 判定给定 `(x, z)` 是否位于第 2 叠葡萄园山丘范围（返回 `0..1` 内部权重）
    public static func upperVineyardMask(x: Float, z: Float) -> Float {
        let ell = SonomaNoise.gaussian2D(x, z, cx: 8.0, cz: 222.0, rx: 92.0, rz: 66.0, angle: 0.08)
        // 丘顶偏北 (z > 258) 留给蓬松谷橡树群与酒庄小屋
        let topCut = 1.0 - SonomaNoise.smoothstep(248.0, 266.0, z)
        return SonomaNoise.smoothstep(0.24, 0.42, ell) * topCut
    }

    /// 远景四重蓝色海岸山脉（Coast Ranges，z ∈ [1400, 5600]）高度场
    public static func distantMountainHeight(x: Float, z: Float) -> Float {
        let tZ = SonomaNoise.smoothstep(1350.0, 5200.0, z)
        let baseRise: Float = 135.0 + 235.0 * tZ
        // 原片天际线左低平缓、中右绵延微升
        let eastTilt = SonomaNoise.smoothstep(-1200.0, 1400.0, x) * (58.0 + 42.0 * tZ)
        let macroRidge = SonomaNoise.fbm2D(x * 0.00075 + 2.1, z * 0.00095, octaves: 4, seed: 811, ridged: true)
        let subValley = SonomaNoise.fbm2D(x * 0.0021 - 4.3, z * 0.0024, octaves: 3, seed: 853)
        let bandWave = sin((z - 1500.0) * 0.0052 + macroRidge * 1.8) * 34.0
        return baseRise + eastTilt + macroRidge * 82.0 + subValley * 28.0 + bandWave
    }

    /// 构建近中景精细地形 + 远景四重海岸山脉网格
    public static func appendTerrainAndMountains(into acc: inout SonomaMeshAccumulator) {
        appendNearMidTerrain(into: &acc)
        appendDistantCoastRanges(into: &acc)
    }

    private static func appendNearMidTerrain(into acc: inout SonomaMeshAccumulator) {
        // 非均匀自适应网格：近中景核心区 (-240..+260, -220..+360) 高密采样，外侧林谷平滑外扩
        let nx = 148
        let nz = 156

        func mapX(_ i: Int) -> Float {
            let u = Float(i) / Float(nx) * 2.0 - 1.0 // -1..+1
            let nonLin = u * (0.48 + 0.52 * u * u)
            return nonLin * 660.0 + 40.0 // [-620, +700]
        }

        func mapZ(_ j: Int) -> Float {
            let v = Float(j) / Float(nz) // 0..1
            let curved = 0.34 * v + 0.66 * v * v
            return -245.0 + curved * 1625.0 // [-245, +1380]
        }

        let baseIndex = UInt32(acc.vertices.count)
        let stride = UInt32(nx + 1)

        for j in 0...nz {
            let z = mapZ(j)
            for i in 0...nx {
                let x = mapX(i)
                let y = terrainHeight(x: x, z: z)
                let n = terrainNormal(x: x, z: z)
                let (mat, variant, ao) = classifyGroundMaterial(x: x, y: y, z: z, normal: n)
                let uv = SIMD2<Float>(x * 0.045, z * 0.045)
                acc.vertices.append(SonomaVertex(
                    position: SIMD3<Float>(x, y, z),
                    normal: n,
                    uv: uv,
                    material: mat,
                    variant: variant,
                    ao: ao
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

    private static func classifyGroundMaterial(
        x: Float, y: Float, z: Float, normal: SIMD3<Float>
    ) -> (SonomaMaterial, Float, Float) {
        let vMain = mainVineyardMask(x: x, z: z)
        let vUpper = upperVineyardMask(x: x, z: z)

        // 1. 鞍部蜿蜒农庄碎石红土小径 + 左中脊林缘裸露索诺玛红土坡
        let fx = fencePathX(z: z)
        let onFenceTrack = (z > -205.0 && z < 85.0) ? exp(-pow((x - fx) / 2.6, 2.0)) : 0.0
        let leftLoamPatch = SonomaNoise.gaussian2D(x, z, cx: -86.0, cz: -142.0, rx: 48.0, rz: 36.0, angle: -0.25)
        let midTrailPatch = SonomaNoise.gaussian2D(x, z, cx: -38.0, cz: 158.0, rx: 16.0, rz: 28.0, angle: 0.35)
        let loamStrength = max(onFenceTrack * 0.92, max(leftLoamPatch, midTrailPatch * 0.85))
        if loamStrength > 0.45 {
            return (.redVolcanicLoam, min(0.95, loamStrength * 0.85), 0.88)
        }

        // 2. 第 1 主丘与第 2 叠丘葡萄园平整垄间地面
        if max(vMain, vUpper) > 0.35 {
            let patch = SonomaNoise.fbm2D(x * 0.02, z * 0.02, octaves: 2, seed: 911)
            return (.vineyardSoil, patch * 0.75, 0.82)
        }

        // 3. 右前景陡倾牧草坡 (x > fx, z < 95) 与远中景第 3 翠绿草甸圆丘 (x ∈ [-95, +115], z ∈ [510, 810])
        let isRightPasture = (z < 95.0 && x > fx)
        let meadowMask = SonomaNoise.gaussian2D(x, z, cx: 4.0, cz: 645.0, rx: 112.0, rz: 115.0, angle: 0.08)
        if isRightPasture || meadowMask > 0.36 {
            let lush = SonomaNoise.fbm2D(x * 0.018, z * 0.018, octaves: 3, seed: 947)
            let meadowBoost: Float = meadowMask > 0.36 ? 0.55 : 0.15
            return (.pastureGrass, min(0.95, lush * 0.45 + meadowBoost), 0.94)
        }

        // 4. 其余山谷与林脊均为针叶/阔叶林下深色松针腐殖质地面（带山谷地形凹陷 AO）
        let valleyAO = SonomaNoise.smoothstep(32.0, 95.0, y) * 0.45 + 0.45
        let tone = SonomaNoise.fbm2D(x * 0.015, z * 0.015, octaves: 2, seed: 977) * 0.7
        return (.forestFloor, tone, valleyAO)
    }

    private static func appendDistantCoastRanges(into acc: inout SonomaMeshAccumulator) {
        let nx = 96
        let nz = 48
        let baseIndex = UInt32(acc.vertices.count)
        let stride = UInt32(nx + 1)

        for j in 0...nz {
            let tz = Float(j) / Float(nz)
            let z: Float = 1320.0 + pow(tz, 1.28) * 4380.0 // [1320, 5700]
            let halfSpan: Float = 1150.0 + tz * 2250.0
            for i in 0...nx {
                let u = Float(i) / Float(nx) * 2.0 - 1.0
                let x = u * halfSpan
                let rawY = distantMountainHeight(x: x, z: z)
                // 近边界 (z=1320) 与近中景地形无缝拼接
                let blendNear = SonomaNoise.smoothstep(1320.0, 1580.0, z)
                let nearY = terrainHeight(x: max(-620, min(700, x)), z: 1360.0)
                let y = nearY * (1.0 - blendNear) + rawY * blendNear

                let eps: Float = 18.0
                let hxP = distantMountainHeight(x: x + eps, z: z)
                let hxN = distantMountainHeight(x: x - eps, z: z)
                let hzP = distantMountainHeight(x: x, z: z + eps)
                let hzN = distantMountainHeight(x: x, z: z - eps)
                let n = simd_normalize(SIMD3<Float>(-(hxP - hxN) / (2.0 * eps), 1.0, -(hzP - hzN) / (2.0 * eps)))

                let layerVariant = min(0.95, tz * 0.92)
                let ridgeAO = SonomaNoise.smoothstep(140.0, 320.0, y) * 0.35 + 0.65
                acc.vertices.append(SonomaVertex(
                    position: SIMD3<Float>(x, y, z),
                    normal: n,
                    uv: SIMD2<Float>(x * 0.004, z * 0.004),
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
