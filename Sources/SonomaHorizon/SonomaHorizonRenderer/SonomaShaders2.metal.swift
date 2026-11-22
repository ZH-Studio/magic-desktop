import Foundation

/// 索诺玛天际 Metal 着色器源码（第二部分：J2000 恒星场、GPU 实例化红杉与谷橡树林、盘旋红尾鵟、深度感知半体积峡谷流雾、Dual-Kawase Bloom 与 ACES P3 输出）
extension SonomaShaderSource {
    static let part2 = #"""

    // =========================================================================
    // Pass 1C: J2000 实时天球亮星与星座
    // =========================================================================
    struct SHStarIn {
        float4 eqDirAndLum  [[attribute(0)]];
        float4 quadAndColor [[attribute(1)]];
    };

    struct SHStarVaryings {
        float4 position [[position]];
        float2 uv;
        float3 color;
        float  alpha;
    };

    vertex SHStarVaryings sh_star_vertex(
        SHStarIn in [[stage_in]],
        constant SHUniforms& u [[buffer(0)]]
    ) {
        SHStarVaryings out;
        float3 eq = in.eqDirAndLum.xyz;
        float3 worldDir = normalize(
            u.eqAxisX.xyz * eq.x +
            u.eqAxisY.xyz * eq.y +
            u.eqAxisZ.xyz * eq.z
        );

        float night = u.timeAndFactors.z;
        if (worldDir.y < 0.01 || night < 0.04) {
            out.position = float4(2.0, 2.0, 2.0, 1.0);
            out.uv = float2(0.0);
            out.color = float3(0.0);
            out.alpha = 0.0;
            return out;
        }

        float3 starWorld = u.camPos.xyz + worldDir * 7800.0;
        float4 clip = u.viewProj * float4(starWorld, 1.0);
        if (clip.w <= 0.1) {
            out.position = float4(2.0, 2.0, 2.0, 1.0);
            out.uv = float2(0.0);
            out.color = float3(0.0);
            out.alpha = 0.0;
            return out;
        }

        float lum = in.eqDirAndLum.w;
        float pxRadius = clamp(1.35 + lum * 0.85, 1.35, 3.2);
        float2 ndcOffset = in.quadAndColor.xy * pxRadius * 2.0 / max(u.resAndTan.xy, float2(1.0));
        clip.xy += ndcOffset * clip.w;
        clip.z = 0.9997 * clip.w;

        float temp = in.quadAndColor.z;
        float3 warmStar = float3(1.00, 0.78, 0.56);
        float3 whiteStar = float3(0.96, 0.97, 1.00);
        float3 blueStar = float3(0.74, 0.86, 1.00);
        float3 c = (temp < 0.5) ? mix(warmStar, whiteStar, temp * 2.0)
                                : mix(whiteStar, blueStar, (temp - 0.5) * 2.0);

        float twinkle = 0.82 + 0.18 * sin(u.timeAndFactors.x * 2.4 + in.quadAndColor.w);
        float horExtinct = smoothstep(0.01, 0.20, worldDir.y);

        out.position = clip;
        out.uv = in.quadAndColor.xy;
        out.color = c * lum * twinkle * night * u.trueSunAndClarity.w * horExtinct * 0.95;
        out.alpha = 1.0;
        return out;
    }

    fragment float4 sh_star_fragment(SHStarVaryings in [[stage_in]]) {
        float r2 = dot(in.uv, in.uv);
        if (r2 > 1.0) discard_fragment();
        float psf = exp(-r2 * 4.2);
        return float4(in.color * psf, 1.0);
    }

    // =========================================================================
    // Pass 1D: GPU 硬件实例化海岸红杉/道格拉斯冷杉与秋色加州谷橡树
    // =========================================================================
    struct SHTreeVaryings {
        float4 position [[position]];
        float3 worldPos;
        float3 normal;
        float2 uv;
        float  materialID;
        float  ao;
        float  autumnTint;
        float  lumaBias;
        float  localHeight;
    };

    vertex SHTreeVaryings sh_tree_vertex(
        SHVertexIn in [[stage_in]],
        uint iid [[instance_id]],
        constant SHUniforms& u [[buffer(0)]],
        device const SHTreeInstance* instances [[buffer(2)]]
    ) {
        SHTreeInstance inst = instances[iid];
        float hScale = inst.posAndScale.w;
        float wScale = hScale * inst.rotAndTint.y;
        float yaw = inst.rotAndTint.x;
        float cy = cos(yaw), sy = sin(yaw);

        float3 scaled = float3(in.position.x * wScale, in.position.y * hScale, in.position.z * wScale);
        float3 rotPos = float3(scaled.x * cy + scaled.z * sy, scaled.y, -scaled.x * sy + scaled.z * cy);
        float3 rotNrm = normalize(float3(in.normal.x * cy + in.normal.z * sy, in.normal.y, -in.normal.x * sy + in.normal.z * cy));

        // ★ 世界空间三维细枝簇随机微位移（消除同原型实例化树木的机械克隆感，打碎圆球与折纸直边！）
        uint vMat = uint(in.materialID);
        if (vMat != 12u) {
            float3 sampleSeed = inst.posAndScale.xyz * 0.17 + rotPos * 0.55;
            float3 twigJitter = float3(
                sh_noise3(sampleSeed) - 0.5,
                (sh_noise3(sampleSeed + float3(5.3, 1.7, 9.1)) - 0.5) * 0.75,
                sh_noise3(sampleSeed + float3(11.1, 7.9, 3.3)) - 0.5
            );
            rotPos += twigJitter * (hScale * 0.065);
        }

        // 树根严格锚定不动，树冠随高度二次方柔和迎风摇曳
        float hNorm = clamp(in.position.y, 0.0, 1.0);
        float swayAmp = hNorm * hNorm * inst.windAndOcc.y * 0.32;
        float gust = 0.78 + 0.22 * sin(u.timeAndFactors.x * 0.37 + inst.posAndScale.z * 0.012);
        float wPhase = u.timeAndFactors.x * 1.15 + inst.windAndOcc.x + inst.posAndScale.x * 0.025;
        rotPos.x += sin(wPhase) * swayAmp * gust;
        rotPos.z += cos(wPhase * 0.83) * swayAmp * 0.65 * gust;

        float3 worldPos = inst.posAndScale.xyz + rotPos;

        SHTreeVaryings out;
        out.position = u.viewProj * float4(worldPos, 1.0);
        out.worldPos = worldPos;
        out.normal = rotNrm;
        out.uv = in.uv;
        out.materialID = in.materialID;
        out.ao = in.ao * inst.windAndOcc.z;
        out.autumnTint = inst.rotAndTint.z;
        out.lumaBias = inst.rotAndTint.w;
        out.localHeight = hNorm;
        return out;
    }

    fragment float4 sh_tree_fragment(
        SHTreeVaryings in [[stage_in]],
        constant SHUniforms& u [[buffer(0)]],
        texture2d<float> foliageTex [[texture(0)]],
        texture2d<float> cloudTex   [[texture(1)]],
        texture2d<float> barkTex    [[texture(2)]],
        depth2d<float>   shadowTex  [[texture(3)]],
        sampler smp [[sampler(0)]]
    ) {
        uint mat = uint(in.materialID);
        float3 geomN = normalize(in.normal);
        float3 V = normalize(u.camPos.xyz - in.worldPos);
        float3 L = normalize(u.sunDirAndFog.xyz);

        if (mat == 12u) {
            // 深褐纵向裂纹树干
            float4 bark = barkTex.sample(smp, in.uv * 1.6);
            float3 trunkCol = bark.rgb * 0.50 * in.ao;
            float ndotl = max(dot(geomN, L), 0.0);
            float shadow = sh_sampleShadow(in.worldPos, geomN, u, shadowTex);
            float gobo = sh_cloudGobo(in.worldPos, u, cloudTex, smp);
            float3 lit = trunkCol * (u.ambientSky.xyz * 0.50 + u.sunColor.xyz * ndotl * shadow * gobo);
            return float4(max(sh_applyAerialPerspective(lit, in.worldPos, u), 0.0), 1.0);
        }

        // ★ 实心浓密内冠核 (variant > 0.89) + 外围植物学分叉松针/碎橡叶卡片真镂空双层混合架构：
        // 树心浓密厚重不透风，树冠外缘 100% 根根分明的真实松针羽枝与波裂碎叶片！
        bool isSolidCore = (fract(in.materialID) > 0.89);
        float2 cardUV = clamp(in.uv, float2(0.02), float2(0.98));
        float4 cardSample = foliageTex.sample(smp, cardUV);
        float4 folMicro   = foliageTex.sample(smp, in.worldPos.xz * 0.42 + float2(in.worldPos.y * 0.31));

        float3 N = geomN;
        float3 albedo;
        float cavityAO = pow(clamp(in.ao, 0.04, 1.0), 1.30);
        float crownTranslucency = 0.0;
        float foliageCoverage = 1.0;

        if (mat == 10u) {
            // 双频松针叠加碎化：将大枝进一步打碎为成千上万根毫米级细碎红杉松针尖，彻底消除大扇叶感！
            float2 subNeedleUV = clamp(fract(in.uv * float2(2.2, 1.8)), float2(0.05), float2(0.95));
            float subNeedle = foliageTex.sample(smp, subNeedleUV).r;
            float needleVal = isSolidCore ? (0.45 + 0.45 * folMicro.a) : (cardSample.r * (0.58 + 0.68 * subNeedle));
            if (!isSolidCore) {
                float needleAlpha = smoothstep(0.14, 0.44, needleVal);
                if (needleAlpha < 0.04) {
                    return float4(0.0, 0.0, 0.0, 0.0);
                }
                foliageCoverage = needleAlpha;
            }

            float3 deepConifer = float3(0.016, 0.040, 0.016);
            float3 midRedwood  = float3(0.048, 0.096, 0.025);
            float3 warmSunTip  = float3(0.125, 0.172, 0.038);
            float tipBlend = smoothstep(0.28, 0.96, in.localHeight) * (0.35 + 0.65 * in.autumnTint);
            float3 baseHue = mix(deepConifer, mix(midRedwood, warmSunTip, tipBlend), smoothstep(0.18, 0.88, needleVal));
            float microVar = 0.55 + 0.72 * folMicro.a;
            albedo = baseHue * microVar * in.lumaBias * (isSolidCore ? 0.72 : 1.0);
            cavityAO *= (0.25 + 0.75 * needleVal);
            crownTranslucency = isSolidCore ? 0.12 : ((0.30 + 0.70 * in.localHeight) * (1.0 - needleVal * 0.42));
        } else {
            float leafVal = isSolidCore ? (0.45 + 0.45 * folMicro.a) : cardSample.g;
            if (!isSolidCore) {
                float leafAlpha = smoothstep(0.10, 0.42, leafVal);
                if (leafAlpha < 0.04) {
                    return float4(0.0, 0.0, 0.0, 0.0);
                }
                foliageCoverage = leafAlpha;
            }

            float3 cFreshClover = float3(0.088, 0.215, 0.034); // 0.00: 鲜翠草灌丛
            float3 cSilverSage  = float3(0.088, 0.128, 0.076); // 0.25: 灰蓝绿海岸鼠尾草/艾蒿
            float3 cBayOlive    = float3(0.058, 0.108, 0.025); // 0.50: 深橄榄加州月桂/常绿栎
            float3 cGoldenOak   = float3(0.225, 0.155, 0.034); // 0.75: 琥珀金秋谷橡树/野燕麦
            float3 cRustScrub   = float3(0.255, 0.088, 0.026); // 1.00: 铁锈酒红漆树/秋红栎

            float sp = clamp(in.autumnTint + (folMicro.b - 0.5) * 0.16, 0.0, 1.0);
            if (sp < 0.25) {
                albedo = mix(cFreshClover, cSilverSage, sp / 0.25);
            } else if (sp < 0.50) {
                albedo = mix(cSilverSage, cBayOlive, (sp - 0.25) / 0.25);
            } else if (sp < 0.75) {
                albedo = mix(cBayOlive, cGoldenOak, (sp - 0.50) / 0.25);
            } else {
                albedo = mix(cGoldenOak, cRustScrub, (sp - 0.75) / 0.25);
            }

            float leafRelief = smoothstep(0.18, 0.90, leafVal);
            albedo *= (0.42 + 0.85 * leafRelief) * (0.75 + 0.45 * folMicro.a) * in.lumaBias * (isSolidCore ? 0.74 : 1.0);
            cavityAO *= (0.30 + 0.70 * leafRelief);
            crownTranslucency = isSolidCore ? 0.15 : (0.65 * (1.0 - leafRelief * 0.40) * smoothstep(0.20, 0.95, in.ao));
        }

        // 世界空间三维细枝叶法线微扰，赋予成片林冠与灌草丛自然碎点光影！
        float3 wpLeaf = in.worldPos * 1.85;
        float cl1 = sh_noise3(wpLeaf);
        float leafMicroShade = smoothstep(0.15, 0.85, cl1 * 0.58 + folMicro.a * 0.42);
        float3 dCluster = (float3(folMicro.b, folMicro.a, cardSample.b) - 0.5) * 1.45;

        albedo *= (0.58 + 0.68 * leafMicroShade);
        cavityAO *= (0.52 + 0.48 * leafMicroShade);
        N = normalize(geomN + dCluster * 0.72);

        float ndotl = max(dot(N, L), 0.0);
        float shadow = sh_sampleShadow(in.worldPos, N, u, shadowTex);
        float gobo = sh_cloudGobo(in.worldPos, u, cloudTex, smp);
        float directMask = shadow * gobo;

        // 半球天光漫射严格乘以树冠腹腔遮蔽 cavityAO，彻底杜绝塑料绿球感！
        float hemi = 0.42 + 0.58 * N.y;
        float westSkyGI = max(-N.x, 0.0) * 0.18 * (1.0 - u.timeAndFactors.z);
        float3 ambient = (u.ambientSky.xyz * hemi + u.skyHorizonWest.xyz * westSkyGI) * cavityAO;

        // 斜阳穿透树梢叶片边缘的金琥珀次表面透射（原片左侧红杉金尖与右下秋橡树发光的核心物理来源！）
        float forwardSSS = pow(clamp(dot(V, -L + N * 0.42), 0.0, 1.0), 2.6);
        float rimSun = pow(1.0 - max(dot(N, V), 0.0), 2.4) * smoothstep(-0.15, 0.65, dot(N, L));
        float3 sssGlow = albedo * float3(1.55, 1.28, 0.58) * u.sunColor.xyz
                       * (forwardSSS * 0.65 + rimSun * 0.55) * crownTranslucency * (0.25 + 0.75 * shadow) * gobo;

        float3 lit = albedo * (ambient + u.sunColor.xyz * ndotl * directMask * mix(0.55, 1.0, cavityAO))
                   + sssGlow;

        lit = sh_applyAerialPerspective(lit, in.worldPos, u);
        return float4(max(lit, 0.0), foliageCoverage);
    }

    // 远景 (>295m) 密林专用 Early-Z HSR 极速片元：省去微松针子采样掩码，100% 触发 Apple GPU 隐藏面硬件剔除！
    fragment float4 sh_far_tree_fragment(
        SHTreeVaryings in [[stage_in]],
        constant SHUniforms& u [[buffer(0)]],
        texture2d<float> foliageTex [[texture(0)]],
        texture2d<float> cloudTex   [[texture(1)]],
        texture2d<float> barkTex    [[texture(2)]],
        depth2d<float>   shadowTex  [[texture(3)]],
        sampler smp [[sampler(0)]]
    ) {
        uint mat = uint(in.materialID);
        float3 N = normalize(in.normal);
        float3 V = normalize(u.camPos.xyz - in.worldPos);
        float3 L = normalize(u.sunDirAndFog.xyz);
        if (mat == 12u) {
            float3 trunkCol = barkTex.sample(smp, in.uv).rgb * 0.45 * in.ao;
            float3 lit = trunkCol * (u.ambientSky.xyz * 0.5 + u.sunColor.xyz * max(dot(N, L), 0.0));
            return float4(max(sh_applyAerialPerspective(lit, in.worldPos, u), 0.0), 1.0);
        }
        float2 cardUV = clamp(in.uv, float2(0.04), float2(0.96));
        float needleVal = foliageTex.sample(smp, cardUV).r;
        float3 deepConifer = float3(0.016, 0.040, 0.016);
        float3 warmSunTip  = float3(0.115, 0.162, 0.036);
        float tipBlend = smoothstep(0.32, 0.96, in.localHeight) * (0.35 + 0.65 * in.autumnTint);
        float3 albedo = mix(deepConifer, warmSunTip, tipBlend * needleVal) * (0.55 + 0.65 * needleVal) * in.lumaBias;
        float cavityAO = pow(clamp(in.ao, 0.05, 1.0), 1.25) * (0.32 + 0.68 * needleVal);
        float ndotl = max(dot(N, L), 0.0);
        float gobo = sh_cloudGobo(in.worldPos, u, cloudTex, smp);
        float3 ambient = u.ambientSky.xyz * (0.42 + 0.58 * N.y) * cavityAO;
        float forwardSSS = pow(clamp(dot(V, -L + N * 0.40), 0.0, 1.0), 2.8);
        float3 lit = albedo * (ambient + u.sunColor.xyz * ndotl * gobo * mix(0.55, 1.0, cavityAO))
                   + albedo * float3(1.4, 1.2, 0.55) * u.sunColor.xyz * forwardSSS * 0.35 * in.localHeight * gobo;
        return float4(max(sh_applyAerialPerspective(lit, in.worldPos, u), 0.0), 1.0);
    }

    // =========================================================================
    // Pass 1E: 昼行盘旋红尾鵟（Red-tailed Hawks）
    // =========================================================================
    struct SHHawkIn {
        float3 localPos             [[attribute(0)]];
        float3 localNormal          [[attribute(1)]];
        float4 orbitCenterAndRadius [[attribute(2)]];
        float4 flightParams         [[attribute(3)]];
    };

    struct SHHawkVaryings {
        float4 position [[position]];
        float3 worldPos;
        float3 normal;
        float  featherTone;
    };

    vertex SHHawkVaryings sh_hawk_vertex(
        SHHawkIn in [[stage_in]],
        constant SHUniforms& u [[buffer(0)]]
    ) {
        SHHawkVaryings out;
        float vis = u.cloudHawkHome.y;
        if (vis <= 0.01) {
            out.position = float4(2.0, 2.0, 2.0, 1.0);
            out.worldPos = float3(0.0);
            out.normal = float3(0, 1, 0);
            out.featherTone = 0.0;
            return out;
        }

        float t = u.timeAndFactors.x;
        float omega = in.flightParams.x;
        float phase = in.flightParams.y;
        float ang = t * omega + phase;
        float rad = in.orbitCenterAndRadius.w;

        float3 center = in.orbitCenterAndRadius.xyz;
        float thermalBob = sin(t * 0.28 + phase * 1.7) * 5.5;
        float3 birdPos = center + float3(cos(ang) * rad, thermalBob, sin(ang) * rad * 0.82);

        // 切线飞行方向与盘旋内倾坡度角 (Bank Angle ~18°)
        float sgn = (omega >= 0.0) ? 1.0 : -1.0;
        float3 fwd = normalize(float3(-sin(ang) * sgn, 0.0, cos(ang) * 0.82 * sgn));
        float3 flatRight = normalize(cross(float3(0, 1, 0), fwd));
        float bankRad = 0.30 * sgn;
        float cb = cos(bankRad), sb = sin(bankRad);
        float3 right = flatRight * cb + float3(0, 1, 0) * sb;
        float3 up    = normalize(cross(fwd, right));

        // 滑翔为主，每 ~9 秒轻柔鼓翼 2 次
        float flapWindow = pow(max(sin(t * 0.35 + phase), 0.0), 8.0);
        float wingSpanCoord = abs(in.flightParams.z);
        float flapY = sin(t * 6.8 + phase) * 0.18 * wingSpanCoord * wingSpanCoord * flapWindow;

        float3 lp = in.localPos * vis;
        lp.y += flapY;

        float3 worldPos = birdPos + right * lp.x + up * lp.y + fwd * lp.z;
        float3 worldNrm = normalize(right * in.localNormal.x + up * in.localNormal.y + fwd * in.localNormal.z);

        out.position = u.viewProj * float4(worldPos, 1.0);
        out.worldPos = worldPos;
        out.normal = worldNrm;
        out.featherTone = in.flightParams.w;
        return out;
    }

    fragment float4 sh_hawk_fragment(
        SHHawkVaryings in [[stage_in]],
        constant SHUniforms& u [[buffer(0)]]
    ) {
        float3 N = normalize(in.normal);
        float3 L = normalize(u.sunDirAndFog.xyz);
        float3 V = normalize(u.camPos.xyz - in.worldPos);

        // 深褐飞羽背、浅暖米白腹、标志性铁锈砖红扇形尾羽 (featherTone > 0.8)
        float3 darkWing = float3(0.11, 0.08, 0.06);
        float3 creamBelly = float3(0.46, 0.40, 0.32);
        float3 redTail = float3(0.44, 0.16, 0.07);
        float3 baseCol = (in.featherTone > 0.80) ? redTail : mix(darkWing, creamBelly, clamp((in.featherTone - 0.22) * 1.8, 0.0, 1.0));

        float ndotl = max(dot(N, L), 0.0);
        float trans = pow(clamp(dot(V, -L), 0.0, 1.0), 3.0) * 0.35;
        float3 lit = baseCol * (u.ambientSky.xyz * 0.85 + u.sunColor.xyz * (ndotl + trans));
        lit = sh_applyAerialPerspective(lit, in.worldPos, u);
        return float4(max(lit, 0.0), 1.0);
    }

    // =========================================================================
    // Pass 2: 面向相机的 365 团三维蓬松体积云雾簇（径向归零零拉丝 + 真实深度软交界！）
    // =========================================================================
    struct SHFogIn {
        float3 position    [[attribute(0)]]; // 雾团中心世界坐标
        float2 uv          [[attribute(1)]]; // 广告牌局部角点 (-1..+1)
        float  layerWeight [[attribute(2)]]; // 顶部迎光权重 (0..1)
        float  edgeFade    [[attribute(3)]]; // 雾团半径尺度 (米)
    };

    struct SHFogVaryings {
        float4 position [[position]];
        float3 worldPos;
        float2 quadCorner;
        float2 noiseSeed;
        float  sunWeight;
    };

    inline float sh_linearEyeDepth(float zNDC) {
        const float near = 1.5;
        const float far  = 8500.0;
        return (near * far) / max(far - zNDC * (far - near), 1e-4);
    }

    vertex SHFogVaryings sh_fog_vertex(
        SHFogIn in [[stage_in]],
        constant SHUniforms& u [[buffer(0)]]
    ) {
        SHFogVaryings out;
        float cfTime = u.timeAndFactors.y;
        float3 center = in.position;
        float radius  = in.edgeFade;

        // 雾团沿索诺玛山谷向右上方缓慢平流升腾（无缝周期回绕）
        float driftPhase = fract(cfTime * 0.0045 + fract(sin(dot(center.xz, float2(0.013, 0.017))) * 437.58));
        float cycleFade  = sin(driftPhase * 3.14159265); // 生灭呼吸零跳变
        center.x += (driftPhase - 0.5) * 95.0;
        center.y += (driftPhase - 0.5) * 32.0 + sin(cfTime * 0.11 + center.x * 0.01) * 4.0;

        float3 billboardPos = center
            + u.camRight.xyz * (in.uv.x * radius * 1.48)
            + u.camUp.xyz    * (in.uv.y * radius * 0.78);

        out.position   = u.viewProj * float4(billboardPos, 1.0);
        out.worldPos   = billboardPos;
        out.quadCorner = in.uv;
        out.noiseSeed  = center.xz * 0.0019 + float2(in.layerWeight * 0.37, -in.layerWeight * 0.23);
        out.sunWeight  = in.layerWeight * (0.65 + 0.35 * cycleFade);
        return out;
    }

    fragment float4 sh_fog_fragment(
        SHFogVaryings in [[stage_in]],
        constant SHUniforms& u [[buffer(0)]],
        texture2d<float> cloudTex [[texture(0)]],
        depth2d<float>   sceneDepthTex [[texture(1)]],
        sampler smp [[sampler(0)]]
    ) {
        float r2 = dot(in.quadCorner, in.quadCorner);
        if (r2 >= 1.0) {
            discard_fragment();
        }

        float2 screenUV = in.position.xy / max(u.resAndTan.xy, float2(1.0));
        constexpr sampler depSmp(coord::normalized, filter::nearest, address::clamp_to_edge);
        float rawSceneZ = sceneDepthTex.sample(depSmp, screenUV);

        float sceneLinear = sh_linearEyeDepth(rawSceneZ);
        float fogLinear   = sh_linearEyeDepth(in.position.z);
        float depthDelta  = sceneLinear - fogLinear;
        if (depthDelta <= 0.1) {
            discard_fragment();
        }

        // ★ 42m 真实线性深度软消隐 + 二次方高斯径向归零：团团蓬松如真实棉花糖山谷水汽，绝无任何几何硬边！
        float softIntersect = smoothstep(0.0, 42.0, depthDelta);
        float radialEnvelope = pow(max(1.0 - r2, 0.0), 2.15);

        float cfTime = u.timeAndFactors.y;
        float2 uv1 = in.noiseSeed + in.quadCorner * 0.34 + float2(-cfTime * 0.0028, -cfTime * 0.0014);
        float2 uv2 = in.noiseSeed * 2.1 + in.quadCorner * 0.72 + float2(-cfTime * 0.0052 + 0.19, cfTime * 0.0016);

        float4 s1 = cloudTex.sample(smp, uv1);
        float4 s2 = cloudTex.sample(smp, uv2);
        float puffShape = s1.g * 0.58 + s2.a * 0.26 + s2.b * 0.16;

        // 塑造一缕缕浓淡交错的山谷蒸腾流雾（透出背后深蓝远山与墨绿冷杉层次，不糊成死白墙！）
        float wispy = smoothstep(0.32, 0.78, puffShape * (0.62 + 0.58 * radialEnvelope));
        float alpha = clamp(radialEnvelope * wispy * softIntersect * u.sunDirAndFog.w * 0.34, 0.0, 0.46);
        if (alpha < 0.002) {
            discard_fragment();
        }

        float3 V = normalize(in.worldPos - u.camPos.xyz);
        float3 sDir = normalize(u.sunDirAndFog.xyz);
        float night = u.timeAndFactors.z;

        // 每个云团自身左上迎阳面洁白温暖、右下雾腹带清冷天蓝阴影，立体团簇感十足！
        float localLit = clamp(0.45 + 0.35 * (-in.quadCorner.x * 0.6 + in.quadCorner.y * 0.8) + 0.35 * in.sunWeight, 0.0, 1.0);
        float mieGlow  = pow(max(dot(V, sDir), 0.0), 3.5) * 0.35 + 0.20;

        float3 shadowFog = mix(
            float3(0.42, 0.50, 0.66),
            float3(0.018, 0.028, 0.054) * (0.45 + u.moonDirAndIllum.w),
            night
        );
        float3 sunlitFog = mix(
            float3(1.02, 0.99, 0.95) + u.sunColor.xyz * 0.11 * mieGlow,
            float3(0.065, 0.092, 0.155) * (0.35 + u.moonDirAndIllum.w),
            night
        );
        float3 fogCol = mix(shadowFog, sunlitFog, localLit * smoothstep(0.20, 0.85, puffShape + 0.22));

        return float4(fogCol, alpha);
    }

    // =========================================================================
    // Pass 3-5: Dual-Kawase HDR Bloom 与 ACES Filmic Display P3 色调映射输出
    // =========================================================================
    struct SHPostVaryings {
        float4 position [[position]];
        float2 uv;
    };

    vertex SHPostVaryings sh_fs_vertex(uint vid [[vertex_id]]) {
        float2 pos[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
        SHPostVaryings out;
        out.position = float4(pos[vid], 0.0, 1.0);
        out.uv = float2(pos[vid].x * 0.5 + 0.5, 0.5 - pos[vid].y * 0.5);
        return out;
    }

    fragment float4 sh_bright_fragment(
        SHPostVaryings in [[stage_in]],
        texture2d<float> hdrTex [[texture(0)]]
    ) {
        constexpr sampler lsmp(coord::normalized, filter::linear, address::clamp_to_edge);
        float3 c = hdrTex.sample(lsmp, in.uv).rgb;
        float lum = dot(c, float3(0.2126, 0.7152, 0.0722));
        float soft = clamp((lum - 0.82) / 1.15, 0.0, 1.0);
        return float4(c * (soft * soft * 0.55), 1.0);
    }

    fragment float4 sh_blur_fragment(
        SHPostVaryings in [[stage_in]],
        constant float2& texelStep [[buffer(0)]],
        texture2d<float> srcTex [[texture(0)]]
    ) {
        constexpr sampler lsmp(coord::normalized, filter::linear, address::clamp_to_edge);
        float2 d = texelStep;
        float3 sum = srcTex.sample(lsmp, in.uv).rgb * 4.0;
        sum += srcTex.sample(lsmp, in.uv + float2(-d.x, -d.y)).rgb;
        sum += srcTex.sample(lsmp, in.uv + float2( d.x, -d.y)).rgb;
        sum += srcTex.sample(lsmp, in.uv + float2(-d.x,  d.y)).rgb;
        sum += srcTex.sample(lsmp, in.uv + float2( d.x,  d.y)).rgb;
        return float4(sum * (1.0 / 8.0), 1.0);
    }

    inline float3 sh_acesFilm(float3 x) {
        const float a = 2.51, b = 0.03, c = 2.43, d = 0.59, e = 0.14;
        return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
    }

    fragment float4 sh_composite_fragment(
        SHPostVaryings in [[stage_in]],
        texture2d<float> hdrTex   [[texture(0)]],
        texture2d<float> bloom0   [[texture(1)]],
        texture2d<float> bloom1   [[texture(2)]],
        texture2d<float> bloom2   [[texture(3)]]
    ) {
        constexpr sampler lsmp(coord::normalized, filter::linear, address::clamp_to_edge);
        float3 hdr = hdrTex.sample(lsmp, in.uv).rgb;
        float3 bloom = bloom0.sample(lsmp, in.uv).rgb * 0.42
                     + bloom1.sample(lsmp, in.uv).rgb * 0.34
                     + bloom2.sample(lsmp, in.uv).rgb * 0.26;
        float3 combined = max(hdr + bloom * 0.52, 0.0);

        // 极轻柔航拍光学镜头暗角（凸显中心温暖葡萄园光斑）
        float2 centered = in.uv - 0.5;
        float vig = 1.0 - dot(centered, centered) * 0.22;
        combined *= vig;

        // 大画幅风光胶片色调映射：ACES 高光柔顺滚降 + 胶片暗部沉稳压实（Film Toe）+ 叶绿素自然去荧光校准
        float3 mapped = sh_acesFilm(combined * 1.10);
        mapped = pow(max(mapped, 1e-6), float3(1.08)); // 压实暗部薄雾灰，拉出单反实拍深邃反差
        float luma = dot(mapped, float3(0.2126, 0.7152, 0.0722));
        // 轻微收束高饱和数码黄绿向温暖电影胶片色调靠拢
        mapped = mix(float3(luma), mapped, 0.94);

        float3 gammaCol = pow(max(mapped, 1e-6), float3(1.0 / 2.2));
        float dither = (fract(sin(dot(in.position.xy, float2(12.9898, 78.233))) * 43758.5453) - 0.5) / 255.0;
        return float4(clamp(gammaCol + dither, 0.0, 1.0), 1.0);
    }
    """#

    static var fullSource: String { part1 + "\n" + part2 }
}
