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
        float  lum;
        float  trail;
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

        float lum = in.eqDirAndLum.w;
        float isCatalog = step(0.55, lum);
        float starVis = mix(u.starMotion.y, u.starMotion.x, isCatalog);
        float night = u.timeAndFactors.z;
        float3 moonDir = normalize(u.moonDirAndIllum.xyz);
        bool occludedByMoon = (moonDir.y > -0.018 && u.moonDirAndIllum.w > 0.008 && dot(worldDir, moonDir) > 0.99984);
        if (worldDir.y < 0.02 || night < 0.04 || occludedByMoon || starVis <= 0.005) {
            out.position = float4(2.0, 2.0, 2.0, 1.0);
            out.uv = float2(0.0);
            out.color = float3(0.0);
            out.alpha = 0.0;
            out.lum = 0.0;
            out.trail = 0.0;
            return out;
        }

        float3 starWorld = u.camPos.xyz + worldDir * 7800.0;
        float4 clip = u.viewProj * float4(starWorld, 1.0);
        if (clip.w <= 0.1) {
            out.position = float4(2.0, 2.0, 2.0, 1.0);
            out.uv = float2(0.0);
            out.color = float3(0.0);
            out.alpha = 0.0;
            out.lum = 0.0;
            out.trail = 0.0;
            return out;
        }

        float3 tangentWorld = cross(u.eqAxisZ.xyz, worldDir);
        float  tanLen = length(tangentWorld);
        float3 aheadDir = (tanLen > 1e-4) ? normalize(worldDir + tangentWorld * 0.015) : worldDir;
        float4 clipAhead = u.viewProj * float4(u.camPos.xyz + aheadDir * 7800.0, 1.0);
        float2 ndcCur = clip.xy / clip.w;
        float2 ndcAhead = (clipAhead.w > 0.1) ? (clipAhead.xy / clipAhead.w) : (ndcCur + float2(1e-4, 0.0));
        float2 trailDirPx = (ndcAhead - ndcCur) * (u.resAndTan.xy * 0.5);
        float  trailPxLen = length(trailDirPx);
        float2 pxAxisX = (trailPxLen > 1e-4) ? (trailDirPx / trailPxLen) : float2(1.0, 0.0);
        float2 pxAxisY = float2(-pxAxisX.y, pxAxisX.x);

        float resScale = clamp(u.resAndTan.y / 1200.0, 0.78, 1.6);
        float pxRadius = (1.50 + max(0.0, lum - 0.90) * 0.75) * resScale;
        float trail = u.starMotion.z * smoothstep(0.15, 0.9, tanLen) * isCatalog;
        float stretch = 1.0 + trail * min(trailPxLen * 0.95, 6.2);
        float yRadius = mix(pxRadius, min(pxRadius, 1.75 * resScale), clamp(trail * 2.2, 0.0, 1.0));
        float2 pxOffset = pxAxisX * (in.quadAndColor.x * pxRadius * stretch) + pxAxisY * (in.quadAndColor.y * yRadius);
        float2 ndcOffset = pxOffset * 2.0 / max(u.resAndTan.xy, float2(1.0));
        clip.xy += ndcOffset * clip.w;
        clip.z = 0.9997 * clip.w;

        float temp = in.quadAndColor.z;
        float3 warmStar = float3(1.22, 0.72, 0.45);
        float3 whiteStar = float3(0.98, 0.99, 1.02);
        float3 blueStar = float3(0.74, 0.86, 1.22);
        float3 c = (temp < 0.5) ? mix(warmStar, whiteStar, temp * 2.0)
                                : mix(whiteStar, blueStar, (temp - 0.5) * 2.0);

        float brightWeight = smoothstep(1.30, 1.85, lum);
        float starMotionFade = pow(max(starVis, 0.0), 1.0 + 3.0 * (1.0 - brightWeight));
        float twinkleMix = min(1.0 - smoothstep(0.05, 0.3, u.starMotion.z), smoothstep(0.2, 0.8, u.starMotion.y));
        float twinkleAmp = mix(0.28, 0.10, smoothstep(0.05, 0.45, worldDir.y)) * twinkleMix * 0.45;
        float twinkle = (1.0 - twinkleAmp * 0.5) + twinkleAmp * (0.5 + 0.5 * sin(u.timeAndFactors.x * 2.4 + in.quadAndColor.w));
        float horExtinct = smoothstep(0.025, 0.13, worldDir.y);
        float nightVis = smoothstep(0.05, 0.65, night);
        float clarityMod = 0.68 + 0.32 * u.trueSunAndClarity.w;

        out.position = clip;
        out.uv = in.quadAndColor.xy;
        out.color = c * lum * twinkle * nightVis * clarityMod * horExtinct * starMotionFade * 1.28;
        out.alpha = 1.0;
        out.lum = lum;
        out.trail = trail;
        return out;
    }

    fragment float4 sh_star_fragment(SHStarVaryings in [[stage_in]]) {
        if (in.alpha <= 0.0) discard_fragment();
        float r = length(in.uv);
        if (r > 1.0) discard_fragment();
        float tNorm = clamp(in.trail, 0.0, 1.0);
        float xExp = mix(2.0, 4.0, tNorm);
        float xScale = mix(7.5, 2.4, tNorm);
        float core = exp(-in.uv.y * in.uv.y * 8.5 - pow(abs(in.uv.x), xExp) * xScale);
        float spike = (exp(-abs(in.uv.x) * 14.0) * exp(-abs(in.uv.y) * 2.8)
                     + exp(-abs(in.uv.y) * 14.0) * exp(-abs(in.uv.x) * 2.8))
                    * smoothstep(1.65, 2.40, in.lum) * 0.24 * smoothstep(1.0, 0.72, r)
                    * (1.0 - clamp(in.trail * 1.8, 0.0, 1.0));
        return float4(clamp(in.color * (core + spike) / (1.0 + in.trail * 0.40), 0.0, 8.0), 1.0);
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

        // 树根严格锚定不动，树梢微风幅度收敛至远距航拍自然尺度 (0.065m)
        float hNorm = clamp(in.position.y, 0.0, 1.0);
        float swayAmp = hNorm * hNorm * inst.windAndOcc.y * 0.065;
        float gust = 0.84 + 0.16 * sin(u.timeAndFactors.x * 0.35 + inst.posAndScale.z * 0.012);
        float wPhase = u.timeAndFactors.x * 0.95 + inst.windAndOcc.x + inst.posAndScale.x * 0.025;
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

    // ★ 时域绝对稳定（Zero Temporal Shimmer）植被片元着色器：
    // 1. 严禁使用无 Mipmap 的 3D 空间噪声或 fract() 折返 UV（全部走硬件三线性 Mipmap 自动低通滤波！）
    // 2. 严禁使用依赖视线转角的 rimSun (1 - dot(N,V)) 假边缘光（确保相机运镜平移时每棵树物理亮度恒定不乱跳！）
    // 3. 树冠明暗由平滑树冠法线、深腔 AO 与柔和流云 Gobo 决定（不采样粗糙地面阴影格避免树冠自阴影游移！）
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
        float3 toCam = u.camPos.xyz - in.worldPos;
        float distCam = length(toCam);
        float3 L = normalize(u.sunDirAndFog.xyz);

        if (mat == 12u) {
            float4 bark = barkTex.sample(smp, in.uv * 1.4);
            float3 trunkCol = sh_nightScotopicAlbedo(bark.rgb * 0.46, u.timeAndFactors.z, 0.028, 0.40) * in.ao;
            float ndotl = max(dot(geomN, L), 0.0);
            float gobo = sh_cloudGobo(in.worldPos, u, cloudTex, smp);
            float3 lit = trunkCol * (u.ambientSky.xyz * 0.50 + u.sunColor.xyz * ndotl * gobo * 0.65);
            return float4(max(sh_applyAerialPerspective(lit, in.worldPos, u), 0.0), 1.0);
        }

        // ★ 点彩千针 (.r) / 满天星碎叶云 (.g) 采样 + fwidth 屏幕空间导数解析柔边抗锯齿：
        // 既有原片般毛茸茸细碎透空的真针叶与碎橡叶轮廓，又通过 2.0 像素宽解析平滑窗口 + Mip 覆盖率守恒彻底消除运镜闪烁！
        bool isSolidCore = (fract(in.materialID) > 0.94);
        float detailAtten = 1.0 / (1.0 + distCam * 0.0065);
        float2 cardUV = clamp(in.uv, float2(0.03), float2(0.97));
        float4 cardSample = foliageTex.sample(smp, cardUV);
        float4 folWorld   = foliageTex.sample(smp, in.worldPos.xz * 0.085 + float2(in.worldPos.y * 0.055));

        float rawAlpha = isSolidCore ? 1.0 : ((mat == 10u) ? cardSample.r : cardSample.g);
        float aaWindow = max(fwidth(rawAlpha) * 1.8, 0.16);
        // 调高橡树边缘碎叶镂空阈值 (0.24)，把卡片外圈平滑过渡裁成毛茸茸的透空真碎叶轮廓，彻底消灭圆土豆边缘！
        float cutoff = (mat == 10u) ? 0.15 : 0.24;
        float foliageCoverage = isSolidCore ? 1.0 : clamp((rawAlpha - cutoff) / aaWindow + 0.5, 0.0, 1.0);
        if (foliageCoverage < 0.02) {
            return float4(0.0, 0.0, 0.0, 0.0);
        }

        float leafDetail = isSolidCore ? (0.35 + 0.45 * folWorld.a) : smoothstep(0.14, 0.86, rawAlpha * 0.65 + folWorld.a * 0.35);
        float3 albedo;
        float cavityAO = pow(clamp(in.ao, 0.06, 1.0), 1.22);
        float crownTranslucency = 0.0;

        float4 subTex = foliageTex.sample(smp, clamp(in.uv * 1.65 + float2(in.autumnTint * 0.12, 0.0), float2(0.04), float2(0.96)));
        float fineSpeckle = 0.52 + 0.78 * ((mat == 10u) ? subTex.r : subTex.g);

        if (mat == 10u) {
            // ★ 深化海岸红杉阴阳面高对比：背阴侧沉入浓郁深墨松绿，向阳左侧树冠与尖梢闪耀原片同款醇厚夕阳金琥珀火彩（入夜自然收敛防树尖挂霜感）！
            float3 deepConifer = float3(0.008, 0.022, 0.008);
            float3 midRedwood  = float3(0.038, 0.072, 0.013);
            float3 warmSunTip  = float3(0.185, 0.168, 0.024);
            float tipBlend = smoothstep(0.14, 0.92, in.localHeight) * (0.42 + 0.58 * in.autumnTint) * mix(1.0, 0.32, u.timeAndFactors.z);
            float3 baseHue = mix(deepConifer, mix(midRedwood, warmSunTip, tipBlend), leafDetail);
            albedo = baseHue * fineSpeckle * in.lumaBias;
            cavityAO *= mix(0.26, 1.0, leafDetail);
            crownTranslucency = (0.28 + 0.68 * in.localHeight) * leafDetail;
        } else {
            // 沉稳温润的加州原生阔叶色板（严禁高饱和荧光柠檬黄！对标原片深橄榄绿、暖金赭秋叶与铁锈褐老橡树！）
            float3 cFreshClover = float3(0.042, 0.088, 0.015);
            float3 cSilverSage  = float3(0.048, 0.072, 0.032);
            float3 cGoldenAlder = float3(0.086, 0.112, 0.016); // 沉稳暖橄榄金（告别荧光绿球！）
            float3 cGoldenOak   = float3(0.118, 0.082, 0.016); // 醇厚深秋金褐谷橡树
            float3 cRustScrub   = float3(0.145, 0.052, 0.014); // 铁锈棕红秋橡叶

            float sp = clamp(in.autumnTint + (folWorld.b - 0.5) * 0.14, 0.0, 1.0);
            if (sp < 0.24) {
                albedo = mix(cFreshClover, cSilverSage, sp / 0.24);
            } else if (sp < 0.52) {
                albedo = mix(cSilverSage, cGoldenAlder, (sp - 0.24) / 0.28);
            } else if (sp < 0.76) {
                albedo = mix(cGoldenAlder, cGoldenOak, (sp - 0.52) / 0.24);
            } else {
                albedo = mix(cGoldenOak, cRustScrub, (sp - 0.76) / 0.24);
            }

            float fineLeafGrain = 0.58 + 0.66 * smoothstep(0.14, 0.88, subTex.g * 0.52 + cardSample.g * 0.48);
            albedo *= fineLeafGrain * in.lumaBias;
            cavityAO *= mix(0.38, 1.0, smoothstep(0.12, 0.85, cardSample.g));
            crownTranslucency = 0.52 * leafDetail * smoothstep(0.18, 0.95, in.ao);
        }
        albedo = sh_nightScotopicAlbedo(albedo, u.timeAndFactors.z, 0.056, 0.58);

        float nStrength = (mat == 11u ? 0.44 : 0.50) * detailAtten;
        float3 nPerturb = (float3(cardSample.b, folWorld.a, subTex.g) - 0.5) * nStrength;
        float3 N = normalize(geomN + nPerturb);

        float ndotl = max(dot(N, L), 0.0);
        float gobo = sh_cloudGobo(in.worldPos, u, cloudTex, smp);

        // ★ 森林漫天霞光双半球间接补光：黄昏背阴林冠浸润温润琥珀霞光与清透暮蓝天光，入夜保留柔和松翠天顶漫射层次！
        float hemi = 0.48 + 0.52 * geomN.y;
        float sunHemi = smoothstep(-0.60, 0.85, dot(geomN, L));
        float3 warmBounce = u.skyHorizonWest.xyz * sunHemi * (0.18 + 0.32 * u.timeAndFactors.w) * (1.0 - u.timeAndFactors.z);
        float3 coolFill   = u.skyHorizonEast.xyz * (1.0 - sunHemi) * (0.12 + 0.16 * u.timeAndFactors.w) * (1.0 - u.timeAndFactors.z);
        float3 nightCanopyFill = float3(0.028, 0.045, 0.064) * (0.52 + 0.48 * hemi) * u.timeAndFactors.z;
        float treeAO = mix(mix(0.30, 0.60, u.timeAndFactors.z), 1.0, cavityAO);
        float3 ambient = (u.ambientSky.xyz * mix(hemi, 0.68 + 0.46 * hemi, u.timeAndFactors.z) + warmBounce + coolFill + nightCanopyFill) * treeAO;

        // 100% 视角无关的太阳冠层包裹透射光（入夜收拢透射倍率消除红杉尖端挂霜泛白感！）
        float sunCanopyWrap = smoothstep(-0.28, 0.72, dot(geomN, L));
        float3 sssTint = mix(float3(1.45, 1.22, 0.56), float3(0.68, 1.04, 0.92), u.timeAndFactors.z);
        float sssScale = mix(0.48, 0.16, u.timeAndFactors.z);
        float3 sssGlow = albedo * sssTint * u.sunColor.xyz
                       * (sunCanopyWrap * sssScale) * crownTranslucency * gobo;

        float3 lit = albedo * (ambient + u.sunColor.xyz * ndotl * gobo * mix(0.52, 1.0, cavityAO))
                   + sssGlow;

        lit = sh_applyAerialPerspective(lit, in.worldPos, u);
        return float4(max(lit, 0.0), foliageCoverage);
    }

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
        float3 geomN = normalize(in.normal);
        float3 L = normalize(u.sunDirAndFog.xyz);
        if (mat == 12u) {
            float3 trunkCol = sh_nightScotopicAlbedo(barkTex.sample(smp, in.uv).rgb * 0.45, u.timeAndFactors.z, 0.028, 0.40) * in.ao;
            float3 lit = trunkCol * (u.ambientSky.xyz * 0.5 + u.sunColor.xyz * max(dot(geomN, L), 0.0) * 0.65);
            return float4(max(sh_applyAerialPerspective(lit, in.worldPos, u), 0.0), 1.0);
        }
        float2 cardUV = clamp(in.uv, float2(0.04), float2(0.96));
        float4 cs = foliageTex.sample(smp, cardUV);
        float leafVal = smoothstep(0.12, 0.85, (mat == 10u) ? cs.r : cs.g);
        float3 albedo;
        if (mat == 10u) {
            float3 deepC = float3(0.010, 0.024, 0.009);
            float3 sunC  = float3(0.155, 0.145, 0.022);
            float tb = smoothstep(0.20, 0.94, in.localHeight) * (0.42 + 0.58 * in.autumnTint) * mix(1.0, 0.32, u.timeAndFactors.z);
            albedo = mix(deepC, sunC, tb * leafVal) * (0.52 + 0.68 * leafVal) * in.lumaBias;
        } else {
            float3 olive = float3(0.036, 0.068, 0.014);
            float3 gold  = float3(0.115, 0.080, 0.018);
            albedo = mix(olive, gold, in.autumnTint) * (0.48 + 0.68 * leafVal) * in.lumaBias;
        }
        albedo = sh_nightScotopicAlbedo(albedo, u.timeAndFactors.z, 0.056, 0.58);
        float cavityAO = mix(mix(0.32, 0.60, u.timeAndFactors.z), 1.0, pow(clamp(in.ao, 0.06, 1.0), 1.2) * (0.38 + 0.62 * leafVal));
        float gobo = sh_cloudGobo(in.worldPos, u, cloudTex, smp);
        float hemi = 0.48 + 0.52 * geomN.y;
        float sunHemi = smoothstep(-0.60, 0.85, dot(geomN, L));
        float3 nightCanopyFill = float3(0.028, 0.045, 0.064) * (0.52 + 0.48 * hemi) * u.timeAndFactors.z;
        float3 ambient = (u.ambientSky.xyz * mix(hemi, 0.68 + 0.46 * hemi, u.timeAndFactors.z)
                        + u.skyHorizonWest.xyz * sunHemi * (0.18 + 0.32 * u.timeAndFactors.w) * (1.0 - u.timeAndFactors.z)
                        + nightCanopyFill) * cavityAO;
        float sunWrap = smoothstep(-0.28, 0.72, dot(geomN, L));
        float3 sssTint = mix(float3(1.4, 1.2, 0.55), float3(0.68, 1.04, 0.92), u.timeAndFactors.z);
        float sssScale = mix(0.35, 0.14, u.timeAndFactors.z);
        float3 lit = albedo * (ambient + u.sunColor.xyz * max(dot(geomN, L), 0.0) * gobo * cavityAO)
                   + albedo * sssTint * u.sunColor.xyz * (sunWrap * sssScale) * in.localHeight * gobo;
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
    // Pass 1F: 草原放牧牛羊群（3D 分体关节变形 + 荷斯坦/海福特/安格斯/绵羊毛色 + 太阳阴影）
    // =========================================================================
    struct SHLivestockIn {
        float3 position  [[attribute(0)]];
        float3 normal    [[attribute(1)]];
        float4 uvAndPart [[attribute(2)]]; // xy=uv, z=part(0躯干,1/2腿,3颈头,4尾), w=coatMask
    };

    struct SHLivestockInstance {
        float4 posAndScale; // xyz=贴地世界坐标, w=体型缩放
        float4 dirAndGait;  // x=cos(yaw), y=slopePitch, z=sin(yaw), w=gaitPhase
        float4 animAndCoat; // x=grazeAmount, y=moveSpeedNorm, z=coatVariant, w=species+(1-opacity)*0.9
    };

    struct SHLivestockVaryings {
        float4 position [[position]];
        float3 worldPos;
        float3 normal;
        float2 uv;
        float  coatMask;
        float  coatVariant;
        float  species;
        float  instOpacity;
    };

    inline void sh_deformLivestock(
        SHLivestockIn in,
        SHLivestockInstance inst,
        float windTime,
        thread float3& outWorldPos,
        thread float3& outWorldNrm
    ) {
        float3 p = in.position;
        float3 n = in.normal;
        int part = int(round(in.uvAndPart.z));
        float species = (inst.animAndCoat.w >= 0.95) ? 1.0 : 0.0;
        float graze = inst.animAndCoat.x;
        float moveAmp = inst.animAndCoat.y;
        float gait = inst.dirAndGait.w;

        if (part == 1 || part == 2) {
            float pivotY = mix(0.78, 0.44, species);
            float legSgn = (part == 1) ? 1.0 : -1.0;
            float ang = sin(gait) * legSgn * moveAmp * 0.28;
            float c = cos(ang), s = sin(ang);
            float dy = p.y - pivotY;
            float zOff = (p.z > 0.0) ? mix(0.42, 0.20, species) : mix(-0.62, -0.28, species);
            float dz = p.z - zOff;
            p.y = pivotY + dy * c - dz * s;
            p.z = zOff   + dy * s + dz * c;
            float ny = n.y * c - n.z * s;
            float nz = n.y * s + n.z * c;
            n.y = ny; n.z = nz;
        } else if (part == 3) {
            float3 neckPivot = (species < 0.5) ? float3(0.0, 1.04, 0.64) : float3(0.0, 0.58, 0.32);
            float nibble = sin(windTime * 2.6 + inst.posAndScale.x * 1.3) * 0.045 * graze;
            float headPitch = graze * 0.72 + nibble; // 正值绕 X 轴向下俯仰低头吃草
            float c = cos(headPitch), s = sin(headPitch);
            float3 rel = p - neckPivot;
            p.y = neckPivot.y + rel.y * c - rel.z * s;
            p.z = neckPivot.z + rel.y * s + rel.z * c;
            float ny = n.y * c - n.z * s;
            float nz = n.y * s + n.z * c;
            n.y = ny; n.z = nz;
        } else if (part == 4) {
            float swish = sin(windTime * 2.1 + inst.animAndCoat.z * 17.0) * 0.05;
            p.x += swish * max(0.0, mix(1.10, 0.58, species) - p.y);
        }

        // 缩放并施加沿体纵轴坡度俯仰 (slopePitch: +Z 抬高对应 -X 旋转)
        p *= inst.posAndScale.w;
        float pitch = inst.dirAndGait.y;
        float cp = cos(pitch), sp = sin(pitch);
        float py = p.y * cp + p.z * sp;
        float pz = -p.y * sp + p.z * cp;
        p.y = py; p.z = pz;
        float ny = n.y * cp + n.z * sp;
        float nz = -n.y * sp + n.z * cp;
        n.y = ny; n.z = nz;

        // 偏航旋转至世界朝向 (sinY, 0, cosY) = (dir.z, 0, dir.x)
        float cy = inst.dirAndGait.x;
        float sy = inst.dirAndGait.z;
        outWorldPos = inst.posAndScale.xyz + float3(p.x * cy + p.z * sy, p.y, -p.x * sy + p.z * cy);
        outWorldNrm = normalize(float3(n.x * cy + n.z * sy, n.y, -n.x * sy + n.z * cy));
    }

    vertex float4 sh_shadow_livestock_vertex(
        SHLivestockIn in [[stage_in]],
        uint iid [[instance_id]],
        constant SHUniforms& u [[buffer(0)]],
        device const SHLivestockInstance* instances [[buffer(2)]]
    ) {
        SHLivestockInstance inst = instances[iid];
        float species = (inst.animAndCoat.w >= 0.95) ? 1.0 : 0.0;
        float instOpacity = clamp(1.0 - (inst.animAndCoat.w - species) / 0.90, 0.0, 1.0);
        if (instOpacity < 0.25) {
            return float4(2.0, 2.0, 2.0, 1.0);
        }
        float3 wp, wn;
        sh_deformLivestock(in, inst, u.timeAndFactors.x, wp, wn);
        return u.lightViewProj * float4(wp, 1.0);
    }

    vertex SHLivestockVaryings sh_livestock_vertex(
        SHLivestockIn in [[stage_in]],
        uint iid [[instance_id]],
        constant SHUniforms& u [[buffer(0)]],
        device const SHLivestockInstance* instances [[buffer(2)]]
    ) {
        SHLivestockInstance inst = instances[iid];
        float3 wp, wn;
        sh_deformLivestock(in, inst, u.timeAndFactors.x, wp, wn);
        float species = (inst.animAndCoat.w >= 0.95) ? 1.0 : 0.0;
        float instOpacity = clamp(1.0 - (inst.animAndCoat.w - species) / 0.90, 0.0, 1.0);
        SHLivestockVaryings out;
        out.position = u.viewProj * float4(wp, 1.0);
        out.worldPos = wp;
        out.normal = wn;
        out.uv = in.uvAndPart.xy;
        out.coatMask = in.uvAndPart.w;
        out.coatVariant = inst.animAndCoat.z;
        out.species = species;
        out.instOpacity = instOpacity;
        return out;
    }

    fragment float4 sh_livestock_fragment(
        SHLivestockVaryings in [[stage_in]],
        constant SHUniforms& u [[buffer(0)]],
        texture2d<float> cloudTex  [[texture(1)]],
        depth2d<float>   shadowTex [[texture(3)]],
        sampler smp [[sampler(0)]]
    ) {
        float3 N = normalize(in.normal);
        float3 L = normalize(u.sunDirAndFog.xyz);
        float mask = in.coatMask;
        float v = in.coatVariant;
        float3 albedo;

        if (in.species < 0.5) {
            if (mask > 0.24) {
                albedo = float3(0.035, 0.030, 0.028); // 深色角、蹄、鼻
            } else if (mask > 0.08) {
                albedo = (v < 0.72) ? float3(0.74, 0.72, 0.67) : float3(0.042, 0.035, 0.030);
            } else if (v < 0.38) {
                float patchNoise = sh_fbm3(float3(in.uv * 2.2, v * 17.0 + 1.3));
                float spot = smoothstep(0.46, 0.54, patchNoise);
                albedo = mix(float3(0.028, 0.028, 0.032), float3(0.76, 0.74, 0.70), spot); // 荷斯坦黑白花奶牛
            } else if (v < 0.72) {
                albedo = float3(0.24, 0.085, 0.032); // 海福特栗棕红牛
            } else {
                albedo = float3(0.042, 0.034, 0.028); // 安格斯深褐黑牛
            }
        } else {
            if (mask > 0.62) {
                albedo = float3(0.062, 0.058, 0.055); // 绵羊深炭灰头耳蹄
            } else {
                float wool = 0.90 + 0.16 * sh_noise3(float3(in.uv * 6.5, v * 11.0));
                float3 creamWool = float3(0.72, 0.69, 0.63);
                float3 greyWool  = float3(0.48, 0.46, 0.44);
                albedo = mix(creamWool, greyWool, smoothstep(0.75, 0.95, v)) * wool;
            }
        }

        float ndotl = max(dot(N, L), 0.0);
        float shadow = sh_sampleShadow(in.worldPos, N, u, shadowTex);
        float gobo = sh_cloudGobo(in.worldPos, u, cloudTex, smp);
        float hemi = 0.55 + 0.45 * N.y;
        float3 ambient = u.ambientSky.xyz * hemi;
        float wrap = smoothstep(-0.35, 0.85, dot(N, L)) * 0.18;
        float3 lit = albedo * (ambient + u.sunColor.xyz * (ndotl * shadow + wrap * mix(0.35, 1.0, shadow)) * gobo);
        lit = sh_applyAerialPerspective(lit, in.worldPos, u);
        float rawAlpha = clamp(in.instOpacity * u.starMotion.w, 0.0, 1.0);
        float finalAlpha = rawAlpha;
        if (rawAlpha > 0.004 && rawAlpha < 0.996) {
            float ign = fract(52.9829189 * fract(dot(floor(in.position.xy), float2(0.06711056, 0.00583715))));
            finalAlpha = clamp(rawAlpha + (ign - 0.5) * 0.22, 0.0, 1.0);
        }
        return float4(max(lit, 0.0), finalAlpha);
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

        // 塑造右侧饱满绵密、带夕阳暖奶油顶光的翻涌山谷云雾（复刻原片右上极具分量的棉花糖浓雾！）
        float wispy = smoothstep(0.24, 0.72, puffShape * (0.66 + 0.56 * radialEnvelope));
        float alpha = clamp(radialEnvelope * wispy * softIntersect * u.sunDirAndFog.w * 0.44, 0.0, 0.56);
        if (alpha < 0.002) {
            discard_fragment();
        }

        float3 V = normalize(in.worldPos - u.camPos.xyz);
        float3 sDir = normalize(u.sunDirAndFog.xyz);
        float night = u.timeAndFactors.z;

        float localLit = clamp(0.42 + 0.38 * (-in.quadCorner.x * 0.55 + in.quadCorner.y * 0.85) + 0.38 * in.sunWeight, 0.0, 1.0);
        float mieGlow  = pow(max(dot(V, sDir), 0.0), 3.0) * 0.38 + 0.24;

        float nightMoon = clamp(smoothstep(-0.02, 0.16, normalize(u.moonDirAndIllum.xyz).y) * u.moonDirAndIllum.w, 0.0, 1.0);
        float3 shadowFog = mix(
            float3(0.38, 0.45, 0.60),
            mix(float3(0.018, 0.028, 0.052), float3(0.048, 0.066, 0.106), nightMoon),
            night
        );
        float3 sunlitFog = mix(
            float3(1.06, 0.98, 0.88) + u.sunColor.xyz * 0.14 * mieGlow,
            mix(float3(0.026, 0.038, 0.068), float3(0.078, 0.102, 0.158), nightMoon),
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
        constant SHUniforms& u [[buffer(0)]],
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

        // 极轻微航拍镜头自然渐晕（不压暗四角树林细节）
        float2 centered = in.uv - 0.5;
        float vig = 1.0 - dot(centered, centered) * 0.10;
        combined *= vig;

        // 宽动态单反 HDR 胶片曲线 + 夜间适中暗适应曝光/暗部趾保护 + 原片温暖奶油金分色调色
        float night = u.timeAndFactors.z;
        float expScale = mix(1.14, 1.18, night);
        float3 mapped = sh_acesFilm(combined * expScale);
        if (night > 0.001) {
            float3 toeCurve = mapped / (mapped + float3(0.055));
            mapped = mix(mapped, max(mapped, toeCurve * 0.09), night * 0.16);
        }
        float luma = dot(mapped, float3(0.2126, 0.7152, 0.0722));
        float3 warmHighlightTint = float3(1.045, 0.995, 0.915);
        mapped *= mix(float3(1.0), warmHighlightTint, smoothstep(0.15, 0.75, luma) * (1.0 - night));
        mapped = mix(float3(luma), mapped, 0.97);

        float3 gammaCol = pow(max(mapped, 1e-6), float3(1.0 / 2.2));
        float dither = (fract(sin(dot(in.position.xy, float2(12.9898, 78.233))) * 43758.5453) - 0.5) / 255.0;
        return float4(clamp(gammaCol + dither, 0.0, 1.0), 1.0);
    }
    """#

    static var fullSource: String { part1 + "\n" + part2 }
}
