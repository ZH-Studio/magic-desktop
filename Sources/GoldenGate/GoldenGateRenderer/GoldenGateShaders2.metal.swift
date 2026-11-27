// GoldenGate MSL 着色器源 Part 2：天文潮位实时驱动的 3D 海洋、橄榄金绿透光卷浪、礁石飞溅水珠与 4x MSAA 深度重建。

enum GGShaderSource2 {
    static let part2 = """

// MARK: - 海洋：随天文潮位 tideHeight 实时涨落的非对称向岸涌浪与海湾风浪谱

float gg_approxWaterDepth(float2 xz, float tideY) {
    float shoreX = -106.0 + 0.345 * (xz.y + 748.0) + 3.0 * sin((xz.y + 750.0) * 0.022) + 1.2 * sin((xz.y + 700.0) * 0.065);
    float s = (xz.x - shoreX) * 0.94;
    float bedY;
    if (s >= -2.5) {
        bedY = s * 0.045 + smoothstep(2.2, 8.5, s) * 0.48;
    } else {
        bedY = max(-0.11 + (s + 2.5) * 0.048, -2.6) - smoothstep(38.0, 175.0, -s) * 9.8;
    }
    return max(0.0, tideY - bedY);
}

// 非对称前倾卷浪波形：迎岸前坡陡立如墙、背坡平缓（对照 4K 图 2 中景隆起的波浪形态！）
float gg_asymBreakerWave(float phase, float steepness) {
    float s1 = sin(phase);
    float s2 = sin(2.0 * phase - 0.45);
    float s3 = sin(3.0 * phase - 0.90);
    return s1 + steepness * (0.36 * s2 + 0.12 * s3);
}

float4 gg_sampleReefSDF(float2 xz, constant GGFrameUniforms &u, texture2d<float> reefSDF) {
    float2 uv = (xz - u.sdfBounds.xz) / max(u.sdfBounds.yw - u.sdfBounds.xz, float2(1.0));
    if (uv.x <= 0.01 || uv.x >= 0.99 || uv.y <= 0.01 || uv.y >= 0.99) {
        return float4(16.0, 0.0, 0.0, 1.0); // dist=16m, grad=(0,0), waveShadow=1.0
    }
    constexpr sampler sdfSmp(coord::normalized, address::clamp_to_edge, filter::linear);
    float4 s = reefSDF.sample(sdfSmp, uv);
    float dist = s.r * 20.0 - 4.0;
    float2 grad = s.gb * 2.0 - 1.0;
    return float4(dist, grad.x, grad.y, s.a);
}

float4 gg_oceanDisplacementAndSurge(float2 xz, float t, float detailW, float tideY, float tideEnergy, float4 sdfInfo) {
    float depthEst = gg_approxWaterDepth(xz, tideY);
    float shoal = smoothstep(0.05, 0.65, depthEst) * (1.0 - smoothstep(2.2, 7.5, depthEst));
    float shoalRefract = 1.0 - smoothstep(0.4, 6.0, depthEst);
    float vanishAtDry = clamp(depthEst / 0.16, 0.0, 1.0);

    // 礁石水动力学调制：严禁使用 step() 阶跃函数（会在礁石外侧制造 90° 垂直网格断崖与刀切死白块！），全程保持 C1 连续平滑！
    float reefDist   = sdfInfo.x;
    float waveShadow = mix(1.0, sdfInfo.w, 0.84);
    float smoothIn   = smoothstep(-3.0, -0.4, reefDist);
    float wrapDelay  = exp(-max(reefDist, 0.0) * 0.32) * smoothIn * 0.55;
    float runupPile  = exp(-max(reefDist, 0.0) * 0.48) * smoothIn * 0.04 * shoal;

    // 真实波群包络（Wave Sets：几道大浪之后跟随几道平缓小浪，拒绝机械等幅振动！）
    float waveSetEnv = (0.64 + 0.52 * gg_noise(xz * 0.012 - float2(t * 0.055, t * 0.018))) * tideEnergy * waveShadow;

    float y = tideY + runupPile;
    float2 dispXZ = float2(0.0);

    // 浅水波向折射弯曲：外海从西偏南斜向涌入，近岸浅滩因波速 c=sqrt(gh) 减慢自动转向垂直海岸线 (0.945, -0.326)！
    float2 shoreNormal = float2(0.945, -0.326);
    float2 dir1 = normalize(mix(float2(0.85, 0.52), shoreNormal, shoalRefract * 0.58));
    float2 dir2 = normalize(mix(float2(0.72, 0.69), shoreNormal, shoalRefract * 0.42));
    float2 dir3 = normalize(float2(0.94, -0.34)); // 交叉副涌，打断平行长条搓衣板波纹！

    // 浅水非线性相位压缩（近岸波长自动缩短、前坡变陡）
    float shoalPhase = shoalRefract * shoalRefract * 2.4;
    float crestWarp  = (gg_fbm(xz * 0.032 + float2(-t * 0.03, t * 0.035)) - 0.5) * 4.2 - wrapDelay - shoalPhase;

    // 横向短波脊调制（Short-crested modulation：每道波峰横向自然起伏消长，绝不连成死板直线！）
    float segMod1 = 0.38 + 0.82 * gg_noise(float2(dot(float2(-dir1.y, dir1.x), xz) * 0.036, xz.x * 0.016 - t * 0.048));
    float segMod2 = 0.40 + 0.78 * gg_noise(float2(dot(float2(-dir2.y, dir2.x), xz) * 0.048 + 4.1, xz.y * 0.018 - t * 0.055));

    // 1. 太平洋长周期主涌浪（L1 = 26m，沉稳舒展）
    float k1  = 6.2831853 / 26.0;
    float ph1 = dot(dir1, xz) * k1 - 1.68 * t + crestWarp;
    float a1  = (0.14 + 0.28 * shoal) * vanishAtDry * waveSetEnv * segMod1;
    y += a1 * gg_asymBreakerWave(ph1, 0.38 + 0.42 * shoal);
    dispXZ += dir1 * (a1 * (0.55 + 0.35 * shoal) * cos(ph1));

    // 2. 西风交叉次涌（L2 = 15.8m，与主涌交织出灵动波峰鞍部）
    float k2  = 6.2831853 / 15.8;
    float ph2 = dot(dir2, xz) * k2 - 2.18 * t - crestWarp * 0.65 + 2.1;
    float a2  = (0.09 + 0.17 * shoal) * vanishAtDry * waveSetEnv * segMod2 * (0.45 + 0.55 * detailW);
    y += a2 * gg_asymBreakerWave(ph2, 0.32 + 0.28 * shoal);
    dispXZ += dir2 * (a2 * 0.46 * cos(ph2));

    // 3. 海峡斜交风浪（L3 = 10.2m，彻底消除单向平行条纹感）
    float k3   = 6.2831853 / 10.2;
    float ph3w = dot(dir3, xz) * k3 - 2.65 * t + crestWarp * 0.4 + 4.2;
    float a3   = (0.06 + 0.11 * shoal) * vanishAtDry * waveSetEnv * (0.38 + 0.62 * detailW);
    y += a3 * gg_asymBreakerWave(ph3w, 0.28);
    dispXZ += dir3 * (a3 * 0.35 * cos(ph3w));

    // 4. 近岸长周期冲滩涌浪与退浪呼吸（Infragravity Swash Run-up & Backwash，周期 ~9.2s，快冲慢退漫上沙滩再回落！）
    float swashMask  = (1.0 - smoothstep(0.15, 2.8, depthEst));
    float alongCusp  = sin(xz.y * 0.085) * 0.7;
    float swashPhase = dot(shoreNormal, xz) * 0.22 - 0.68 * t + alongCusp;
    float swashSurge = sin(swashPhase) + 0.30 * sin(2.0 * swashPhase - 0.65);
    y += swashSurge * 0.11 * swashMask * tideEnergy * waveShadow;
    float surgeVel   = (cos(swashPhase) + 0.45 * cos(2.0 * swashPhase - 0.65)) * swashMask;

    if (detailW > 0.04) {
        float2 d4 = normalize(float2(0.62, 0.78));
        float2 d5 = normalize(float2(0.88, -0.47));
        float2 d6 = normalize(float2(0.28, -0.96));
        float ph4 = dot(d4, xz) * (6.2831853 / 5.4) - 3.3 * t + 0.8;
        float ph5 = dot(d5, xz) * (6.2831853 / 3.1) - 4.4 * t + 2.5;
        float ph6 = dot(d6, xz) * (6.2831853 / 1.8) - 5.6 * t + 4.1;
        y += (0.042 * sin(ph4) + 0.026 * sin(ph5) + 0.015 * sin(ph6)) * detailW * vanishAtDry * tideEnergy * (0.4 + 0.6 * waveShadow);
    }

    return float4(xz.x + dispXZ.x, y, xz.y + dispXZ.y, surgeVel + dispXZ.x * 1.8);
}

struct OceanVOut {
    float4 pos [[position]];
    float3 worldPos;
    float3 waveNormal;
    float  detailWeight;
    float  breakerCrest;
    float  surgeFlow; // >0 向岸冲刷翻涌，<0 顺坡向海退潮回拉！
};

vertex OceanVOut gg_ocean_vertex(GGOceanVertexIn in [[stage_in]],
                                 constant GGFrameUniforms &u [[buffer(0)]],
                                 texture2d<float> reefSDF [[texture(0)]]) {
    OceanVOut o;
    float t          = u.timeNightGolden.x;
    float tideY      = u.timeNightGolden.w;
    float tideEnergy = u.sunDirAndEl.w;
    float dW         = in.detailWeight;
    float2 xz        = in.worldXZ;

    float eps = mix(1.4, 0.28, dW);
    float4 sdf0 = gg_sampleReefSDF(xz, u, reefSDF);
    float4 sdfX = gg_sampleReefSDF(xz + float2(eps, 0.0), u, reefSDF);
    float4 sdfZ = gg_sampleReefSDF(xz + float2(0.0, eps), u, reefSDF);

    float4 p0 = gg_oceanDisplacementAndSurge(xz, t, dW, tideY, tideEnergy, sdf0);
    float4 px = gg_oceanDisplacementAndSurge(xz + float2(eps, 0.0), t, dW, tideY, tideEnergy, sdfX);
    float4 pz = gg_oceanDisplacementAndSurge(xz + float2(0.0, eps), t, dW, tideY, tideEnergy, sdfZ);
    float3 n  = normalize(cross(pz.xyz - p0.xyz, px.xyz - p0.xyz));
    if (n.y < 0.0) { n = -n; }

    o.worldPos = p0.xyz;
    o.waveNormal = n;
    o.detailWeight = dW;
    o.surgeFlow = p0.w;
    float waveElev = p0.y - tideY;
    // 精确提取三维波浪向岸陡立前坡（n.x < 0 表示面向岸上陡倾的卷浪前脸！）与真实波高
    float frontSteep = clamp(-dot(n.xz, float2(0.945, -0.326)) * 2.2, 0.0, 1.0);
    o.breakerCrest = clamp(waveElev * 2.6 * (0.35 + 0.65 * frontSteep) + frontSteep * 0.45, 0.0, 1.0);
    o.pos = u.viewProj * float4(p0.xyz, 1.0);
    return o;
}

fragment float4 gg_ocean_fragment(OceanVOut in [[stage_in]],
                                  constant GGFrameUniforms &u [[buffer(0)]],
                                  depth2d<float>   sceneDepthCopy [[texture(0)]],
                                  texture2d<float> foamLace       [[texture(1)]],
                                  texture2d<float> opaqueSceneTex [[texture(2)]],
                                  depth2d<float>   shadowMap      [[texture(3)]],
                                  texture2d<float> reefSDF        [[texture(4)]],
                                  sampler smp [[sampler(0)]]) {
    // 1. 直接读取硬件 Tile 解析后的 1x 深度纹理（缓存命中率翻倍，消除跨帧 Blit 带宽瓶颈！）
    uint2 pixCoord = uint2(clamp(in.pos.xy, float2(0.0), u.resAndTan.xy - 1.0));
    float rawDepth = sceneDepthCopy.read(pixCoord);
    float2 texUV   = in.pos.xy / u.resAndTan.xy;

    float waterDepth = 12.0;
    if (rawDepth < 0.9999) {
        float4 clip = float4(texUV.x * 2.0 - 1.0, 1.0 - texUV.y * 2.0, rawDepth, 1.0);
        float4 terrainW4 = u.invViewProj * clip;
        float3 terrainWP = terrainW4.xyz / max(terrainW4.w, 1e-6);
        waterDepth = max(in.worldPos.y - terrainWP.y, 0.0);
    }

    float t = u.timeNightGolden.x;
    float3 v = normalize(u.camPos.xyz - in.worldPos);
    float dist = length(u.camPos.xyz - in.worldPos);

    // 2. 多向交叉色散风浪微法线（两组相反/斜交相速度叠加出真实水波干涉纹理，拒绝贴图平移感！）
    float3 n = normalize(in.waveNormal);
    float farFade  = exp(-dist * 0.0020);
    float midFade  = exp(-dist * 0.0068);
    float nearFade = exp(-dist * 0.018);

    float2 shoreAdv = float2(0.945, -0.326) * (in.surgeFlow * 0.35);
    float2 uv1 = float2(in.worldPos.x * 0.34, in.worldPos.z * 0.24) - shoreAdv * 0.4 + float2(-t * 0.22, -t * 0.09);
    float2 uv2 = float2(in.worldPos.x * 0.95 - in.worldPos.z * 0.45, in.worldPos.z * 0.88 + in.worldPos.x * 0.32) + float2(-t * 0.34, t * 0.26);
    float c1 = gg_noise(uv1);
    float2 g1 = float2(gg_noise(uv1 + float2(0.28, 0.0)) - c1, gg_noise(uv1 + float2(0.0, 0.28)) - c1) * 1.85;
    float c2 = gg_noise(uv2);
    float2 g2 = float2(gg_noise(uv2 + float2(0.34, 0.0)) - c2, gg_noise(uv2 + float2(0.0, 0.34)) - c2) * 1.85;
    float2 rippleSlope = g1 * (0.34 * farFade) + g2 * (0.28 * midFade);

    if (nearFade > 0.04) {
        // 近岸叠加退浪回流斜交细纹（Backwash Cross-Ripples）
        float2 uv3 = in.worldPos.xz * 3.60 - shoreAdv * 1.2 + float2(t * 0.38, -t * 0.42);
        float c3 = gg_noise(uv3);
        float2 g3 = float2(gg_noise(uv3 + float2(0.40, 0.0)) - c3, gg_noise(uv3 + float2(0.0, 0.40)) - c3) * 1.85;
        rippleSlope += g3 * (0.24 * nearFade);
    }
    n = normalize(n + float3(rippleSlope.x, 0.0, rippleSlope.y));

    // 3. 迎背浪冷暖分离物理天空反射 + 6-step SSR 几何倒影：
    float cosV = clamp(dot(n, v), 0.0, 1.0);
    float3 reflDir = reflect(-v, n);
    float3 sunDir  = normalize(u.sunDirAndEl.xyz);
    float slopeTowardCam = clamp(dot(n.xz, normalize(u.camPos.xz - in.worldPos.xz)), -1.0, 1.0);
    float3 skyReflDir = reflDir;
    // 迎相机浪前坡反射天顶与东侧清冷紫蓝灰天光，背相机西坡映出暖杏金霞光
    skyReflDir.x += clamp(slopeTowardCam, 0.0, 1.0) * 0.42 * u.timeNightGolden.z;
    skyReflDir.y  = clamp(abs(reflDir.y) * 0.82 + 0.075 + clamp(slopeTowardCam, 0.0, 1.0) * 0.20, 0.035, 0.92);
    skyReflDir    = normalize(skyReflDir);
    float3 skyRefl = gg_skyAtmosphere(skyReflDir, u);
    // 海面细微毛细波漫散射：且西侧亮霞反射受礁石背阴 waterShadow 适度遮蔽，彻底杜绝黑礁石脚下阴影内出现穿墙亮白反光块！
    float waterShadow = gg_sampleShadow(in.worldPos, float3(0.0, 1.0, 0.0), u, shadowMap);
    skyRefl *= (0.42 + 0.58 * waterShadow);
    float reflLum = dot(skyRefl, float3(0.299, 0.587, 0.114));
    skyRefl = mix(float3(reflLum) * float3(0.94, 1.00, 1.06), skyRefl, mix(0.58, 0.76, u.timeNightGolden.z));
    float3 coolSkyCast = mix(u.skyZenithEast.xyz, u.ambientSky.xyz, 0.55) * 1.25;
    skyRefl = mix(skyRefl, coolSkyCast, clamp(slopeTowardCam * 0.34 + 0.12, 0.0, 0.44) * u.timeNightGolden.z);

    // 屏幕空间射线追踪倒影（SSR）：4-step 二次步长查询场景深度与颜色快照，开阔西海无遮挡区自动跳过
    constexpr sampler clampLinearSmp(coord::normalized, address::clamp_to_edge, filter::linear);
    float3 ssrRayDir = normalize(float3(reflDir.x, abs(reflDir.y) + 0.02, reflDir.z));
    float ssrStepBase = clamp(dist * 0.085, 0.95, 22.0);
    float3 ssrColor = skyRefl;
    float  ssrHitWeight = 0.0;

    if (in.worldPos.x > -320.0 || in.worldPos.z > 120.0) {
        for (int stepIdx = 1; stepIdx <= 4; stepIdx++) {
            float marchDist = ssrStepBase * float(stepIdx) * float(stepIdx) * 0.52;
            float3 sampleWP = in.worldPos + ssrRayDir * marchDist;
            float4 sClip = u.viewProj * float4(sampleWP, 1.0);
            if (sClip.w <= 0.1) { break; }
            float3 sNDC = sClip.xyz / sClip.w;
            float2 sUV  = float2(sNDC.x * 0.5 + 0.5, 0.5 - sNDC.y * 0.5);
            if (sUV.x < 0.01 || sUV.x > 0.99 || sUV.y < 0.02 || sUV.y > 0.98) { break; }

            uint2 sPix = uint2(clamp(sUV * u.resAndTan.xy, float2(0.0), u.resAndTan.xy - 1.0));
            float sceneD = sceneDepthCopy.read(sPix);
            if (sceneD < 0.9995 && sNDC.z >= sceneD - 0.0002 && sNDC.z - sceneD < 0.013) {
                ssrColor = opaqueSceneTex.sample(clampLinearSmp, sUV).rgb;
                float edgeAtten = smoothstep(0.01, 0.12, sUV.x) * (1.0 - smoothstep(0.88, 0.99, sUV.x))
                                * smoothstep(0.02, 0.14, sUV.y);
                ssrHitWeight = 0.72 * edgeAtten;
                break;
            }
        }
    }
    skyRefl = mix(skyRefl, ssrColor, ssrHitWeight);

    // Cox-Munk 真实风浪几何遮蔽菲涅尔：
    // 白昼非逆光下波浪自遮挡抑制过度浅蓝天空镜面反射，让深邃太平洋墨青绿水体占主导；晨昏逆光与夜景下保留天幕与星月反射！
    float maxRefl = mix(0.36, 0.78, max(u.timeNightGolden.z, u.timeNightGolden.y * 0.85));
    float fresnel = clamp(0.025 + maxRefl * pow(1.0 - cosV, 4.5), 0.0, maxRefl);

    // 4. 北加州金门海峡真实海水体积光学（严格对齐 Apple GG_A_DAY [51,78,85] 深海墨青绿 + GG_A_SUNSET 银灰暖琥珀）：
    float2 refractOffset = n.xz * clamp((waterDepth - 0.12) * 0.020, 0.0, 0.014) / max(dist * 0.03, 1.0);
    float2 refractUV = clamp(texUV + refractOffset, float2(0.002), float2(0.998));
    uint2  refPix    = uint2(refractUV * u.resAndTan.xy);
    float  refDepth  = sceneDepthCopy.read(refPix);
    float4 waterClip = u.viewProj * float4(in.worldPos, 1.0);
    float  waterNDCZ = waterClip.z / max(waterClip.w, 1e-5);
    // 严格防止水下折射采样越界拾取到水面上方岩石亮边或无穷远背景！
    if (refDepth <= waterNDCZ + 0.0012 || refDepth >= 0.9995 || waterDepth < 0.15) { refractUV = texUV; }

    float3 seabedScene = opaqueSceneTex.sample(clampLinearSmp, refractUV).rgb;
    float3 extinction  = exp(-float3(2.65, 1.02, 0.96) * waterDepth); // 红光深吸，绿蓝均衡呈现正宗太平洋深碧海青色
    float3 moonDirN    = normalize(u.moonDirAndIllum.xyz);
    float  moonLitFactor = clamp(smoothstep(-0.02, 0.16, moonDirN.y) * u.moonDirAndIllum.w, 0.0, 1.0);
    float  dayLight    = clamp(1.0 - u.timeNightGolden.y * (0.64 - 0.28 * moonLitFactor), 0.36, 1.0);
    float  sunIrradDay    = clamp(dot(float3(0.0, 1.0, 0.0), sunDir) * 0.58 + 0.36, 0.10, 0.95) * dayLight;
    float  moonOceanIrrad = mix(0.22, clamp(dot(float3(0.0, 1.0, 0.0), sunDir) * 0.65 + 0.48, 0.35, 0.95), moonLitFactor) * dayLight;
    float  sunIrrad       = mix(sunIrradDay, moonOceanIrrad, u.timeNightGolden.y);

    // 外海深沉太平洋墨青色 + 近岸海灰青（精准对齐 Apple GG_A_DAY 实拍 RGB [51, 78, 85] 厚重深海质感）
    float  coastalMix   = exp(-waterDepth * 0.35);
    float3 deepPacific  = float3(0.011, 0.041, 0.047) * (0.40 + 0.78 * sunIrrad) + u.ambientSky.xyz * float3(0.020, 0.050, 0.056);
    float3 coastalSlate = float3(0.019, 0.058, 0.059) * (0.42 + 0.80 * sunIrrad) + u.ambientSky.xyz * float3(0.028, 0.064, 0.064);
    float3 intrinsicWater = mix(deepPacific, coastalSlate, coastalMix) * (0.60 + 0.40 * waterShadow);

    // 极浅冲滩（< 0.45m）自然透出湿沙卵石底
    float  bedVis      = clamp(exp(-waterDepth * 2.55), 0.0, 0.84);
    float3 waterBody   = mix(intrinsicWater, seabedScene * extinction, bedVis);

    // 5. 波峰薄水刃真实海玻璃微透光（白昼深翠海绿，夕阳逆光温润琥珀青）
    float backSun   = pow(clamp(dot(-v, sunDir), 0.0, 1.0), 2.2);
    float thinCrest = smoothstep(0.26, 0.88, in.breakerCrest) * (0.36 + 0.64 * exp(-waterDepth * 0.48));
    float3 sssDay    = float3(0.022, 0.080, 0.072);
    float3 sssGolden = mix(float3(0.042, 0.082, 0.076), float3(0.15, 0.130, 0.088), backSun);
    waterBody += mix(sssDay, sssGolden, u.timeNightGolden.z) * thinCrest * (0.34 + 0.76 * backSun) * waterShadow * dayLight;

    float reflGain = mix(mix(0.68, 0.88, u.timeNightGolden.z), 0.90, u.timeNightGolden.y);
    float3 col = mix(waterBody, skyRefl * reflGain, fresnel);

    // 6. 太阳/月光海面碎钻高光波光路（受礁石真阴影遮蔽，且在礁石根部 0..2.8m 破碎紊流区内抑制静态镜面亮斑！）
    float4 sdfNear = gg_sampleReefSDF(in.worldPos.xz, u, reefSDF);
    float  reefSpecSuppress = smoothstep(0.1, 3.0, sdfNear.x) * smoothstep(0.15, 1.2, waterDepth);
    float3 hVec = normalize(sunDir + v + float3(0.0, 0.028, 0.0));
    float nh = max(dot(n, hVec), 0.0);
    float specExpCore = mix(620.0, 140.0, smoothstep(40.0, 900.0, dist));
    float specExpWide = mix(95.0,  38.0,  smoothstep(40.0, 900.0, dist));
    float sparkle = 0.30 + 1.05 * gg_noise(in.worldPos.xz * 2.6 + float2(-t * 1.25, t * 0.90));
    float sunSpec = (pow(nh, specExpCore) * 1.65 * sparkle + pow(nh, specExpWide) * 0.085) * waterShadow * reefSpecSuppress;
    float nightSpecGate = mix(1.0, moonLitFactor * (1.25 + 0.65 * moonLitFactor), smoothstep(0.35, 0.90, u.timeNightGolden.y));
    col += u.sunColor.xyz * sunSpec * nightSpecGate;

    // 7. 实拍级双层连续流体海沫（100% 随三维波峰同速滚向岸边 + 水下乳化柔雾托底！）：
    float totalFoam = 0.0;
    if (waterDepth < 3.6 || (in.worldPos.z > 400.0 && in.worldPos.z < 760.0) || dist < 320.0) {
        float4 sdfFrag = sdfNear;
        float2 shoreDir = float2(0.945, -0.326);
        float2 alongDir = float2(0.326,  0.945);
        float  bedDepthEst = gg_approxWaterDepth(in.worldPos.xz, u.timeNightGolden.w);
        float  waveElevNow = in.worldPos.y - u.timeNightGolden.w;

        // 泡沫纹理坐标严格随波浪相速度向岸推进，叠加退浪回流交织（绝无 step 硬切，全程连续柔和！）
        float2 rockTang = float2(-sdfFrag.z, sdfFrag.y);
        float  nearRock = exp(-max(sdfFrag.x, 0.0) * 0.42) * smoothstep(-2.5, -0.3, sdfFrag.x);
        float2 fwdFlowXZ  = in.worldPos.xz - shoreDir * (t * 2.25) - rockTang * (nearRock * 0.75);
        float2 backFlowXZ = in.worldPos.xz + shoreDir * (t * 0.55) + alongDir * (t * 0.16);

        float2 softWarp = float2(
            gg_fbm(fwdFlowXZ * 0.22 + float2(1.7, -0.9)),
            gg_fbm(backFlowXZ * 0.24 + float2(-3.1, 2.4))
        ) - 0.5;
        float2 plumeCoord = float2(dot(shoreDir, fwdFlowXZ) * 0.34, dot(alongDir, fwdFlowXZ) * 0.24) + softWarp * 0.60;
        float2 trailCoord = float2(dot(shoreDir, backFlowXZ) * 0.28, dot(alongDir, backFlowXZ) * 0.22) - softWarp * 0.50;

        float  cloudFwd  = gg_fbm(plumeCoord * 1.45);
        float  cloudBack = gg_fbm(trailCoord * 1.65 + 4.3);
        float4 laceSample = foamLace.sample(smp, fwdFlowXZ * 0.24 + softWarp * 0.15);
        // 融合柔和流体云与适度细腻的多孔气泡丝缕（既无碎麻子噪点，又有近看真实的海沫纤维质感！）
        float  fluidTex  = clamp(cloudFwd * 0.40 + cloudBack * 0.26 + laceSample.r * 0.22 + laceSample.g * 0.24, 0.0, 1.0);

        // (A) 紧随真实三维几何波峰前坡翻滚推进的参差碎浪白冠（横向分形簇状打断，杜绝连成一条均匀长白带！）
        float alongBreak  = smoothstep(0.32, 0.78, gg_fbm(fwdFlowXZ * 0.45 + float2(7.1, -3.4)) * 0.65 + laceSample.r * 0.45);
        float surfBand    = smoothstep(0.03, 0.20, bedDepthEst) * (1.0 - smoothstep(2.4, 4.4, bedDepthEst));
        float crestDrive  = smoothstep(0.22, 0.68, in.breakerCrest) * alongBreak;
        float crestRoller = surfBand * crestDrive;

        // (B) 波峰滚过后拖在浪背与礁石间的柔和乳白充气水团与细腻气泡丝缕（对齐原片近景温润丰沛的银白海沫层次！）
        float surfBoilZone = (1.0 - smoothstep(0.95, 3.60, bedDepthEst)) * exp(-dist * 0.0075);
        float boilEnvelope = smoothstep(0.20, 0.70, fluidTex * (0.82 + 0.48 * in.breakerCrest));
        float aeratedBoil  = surfBoilZone * boilEnvelope * 0.90;

        // (C) 礁石迎浪漫洗微沫（在水石交界处平滑渐隐）
        float rockContactFade = smoothstep(0.01, 0.18, waterDepth);
        float windward    = clamp(-sdfFrag.y * 0.58 + 0.42, 0.0, 1.0);
        float realWaveHit = clamp((waveElevNow + 0.05) * 2.4, 0.0, 1.0);
        float rockWash    = exp(-max(sdfFrag.x, 0.0) * 0.58) * smoothstep(-2.2, -0.2, sdfFrag.x) * windward;
        float rockBoil    = rockWash * realWaveHit * rockContactFade * smoothstep(0.26, 0.74, fluidTex + 0.14) * 0.68;

        // (D) 沙滩水线柔和漫滩浪舌白沫（宽柔渐变融入湿沙）
        float isBeachSlope = 1.0 - smoothstep(0.25, 0.85, bedDepthEst);
        float swashFeather = smoothstep(0.005, 0.045, waterDepth) * (1.0 - smoothstep(0.12, 0.55, waterDepth)) * isBeachSlope;
        float swashFoam    = swashFeather * smoothstep(0.32, 0.78, cloudBack * 0.55 + laceSample.r * 0.45) * 0.55;

        // (E) 远景货轮柔和航迹尾波
        float shipVis = u.actorMotion.z;
        float kelvinWake = 0.0;
        if (shipVis > 0.01 && in.worldPos.z > 400.0 && in.worldPos.z < 760.0) {
            float shipX = -1500.0 + fract(u.actorMotion.x * 5.4 / 2500.0 + 0.46) * 2500.0;
            float trailDX = shipX - 94.0 - in.worldPos.x;
            float bowDX   = shipX + 94.0 - in.worldPos.x;
            if (bowDX > -6.0 && bowDX < 48.0 && abs(in.worldPos.z - 580.0) < 28.0) {
                float bowArmZ = 2.0 + max(bowDX, 0.0) * 0.34;
                float bowWave = exp(-pow((abs(in.worldPos.z - 580.0) - bowArmZ) / 3.2, 2.0)) * (1.0 - clamp(bowDX / 48.0, 0.0, 1.0));
                kelvinWake = max(kelvinWake, bowWave * 0.85);
            }
            if (trailDX > 0.0 && trailDX < 520.0 && abs(in.worldPos.z - 580.0) < 170.0) {
                float wakeHalfZ = 6.5 + trailDX * 0.23;
                float zOff = abs(in.worldPos.z - 580.0);
                float vArm = exp(-pow((zOff - wakeHalfZ) / 5.5, 2.0));
                float centerProp = exp(-pow(zOff / 6.2, 2.0));
                kelvinWake = max(kelvinWake, (vArm * 0.55 + centerProp * 0.72) * (1.0 - trailDX / 520.0) * (0.5 + 0.5 * cloudFwd));
            }
            kelvinWake *= shipVis;
        }

        float contactSoft = mix(smoothstep(0.0, 0.16, waterDepth), smoothstep(0.0, 0.03, waterDepth), isBeachSlope);
        float surfaceCap  = clamp(max(crestRoller * 0.90, rockBoil) * contactSoft, 0.0, 1.0);
        float milkyUnder  = clamp(max(aeratedBoil * contactSoft, max(swashFoam, kelvinWake * 0.72)), 0.0, 0.82);
        totalFoam = clamp(max(surfaceCap, milkyUnder), 0.0, 0.90);

        if (totalFoam > 0.005) {
            float  foamDayLight     = mix(1.0, 0.16 + 0.24 * moonLitFactor, u.timeNightGolden.y);
            float3 dayShadowFoam    = u.ambientSky.xyz * 1.65 + float3(0.24, 0.30, 0.32);
            float3 goldenShadowFoam = u.ambientSky.xyz * 1.15 + float3(0.16, 0.135, 0.145);
            float3 skyAmbientFoam   = mix(dayShadowFoam, goldenShadowFoam, u.timeNightGolden.z) * foamDayLight;

            col = mix(col, mix(waterBody * 1.30, skyAmbientFoam, 0.72), milkyUnder * 0.68);

            float3 foamN   = normalize(n + float3((cloudFwd - 0.5) * 0.42, 0.34, (cloudBack - 0.5) * 0.42));
            float  sunRim  = pow(clamp(dot(foamN, sunDir) * 0.85 + 0.18 * (1.0 - u.timeNightGolden.z), 0.0, 1.0), 1.15) * waterShadow;
            float3 litWarm = mix(float3(0.86, 0.89, 0.91), float3(0.82, 0.58, 0.40), u.timeNightGolden.z) * foamDayLight
                           + u.sunColor.xyz * mix(0.18, 0.15, u.timeNightGolden.z);
            float3 capCol  = mix(skyAmbientFoam * 1.18, litWarm, sunRim);

            float capAlpha = smoothstep(0.03, 0.80, surfaceCap) * 0.88;
            col = mix(col, capCol, capAlpha);
        }
    }

    float horizonFog = 1.0 - exp(-max(dist - 350.0, 0.0) * 0.00038);
    float3 seaHaze   = gg_skyColor(normalize(float3(-v.x, 0.012, -v.z)), u);
    col = mix(col, seaHaze, clamp(horizonFog * 0.72, 0.0, 0.85));

    // 严禁在礁石水线交界处叠加 + totalFoam 强制不透明（彻底消灭礁石根部刀切白边，仅海滩薄浪舌保留柔和羽化！）
    float isShallowBeach = 1.0 - smoothstep(0.25, 0.85, gg_approxWaterDepth(in.worldPos.xz, u.timeNightGolden.w));
    float edgeAlpha = clamp(smoothstep(0.0, mix(0.09, 0.025, isShallowBeach), waterDepth) + totalFoam * 0.45 * isShallowBeach, 0.0, 1.0);
    col = select(float3(0.05, 0.08, 0.12), clamp(col, 0.0, 16.0), isfinite(col));
    return float4(col, edgeAlpha);
}

// MARK: - 迎浪礁石真 3D 飞溅水花幕与逆光金色水珠通道（对照 4K 原片连续帧 t=1.6s -> 2.8s -> 3.4s！）

struct SplashVOut {
    float4 pos [[position]];
    float2 uv;           // x ∈ [-1, 1], y ∈ [0, 1] (0=根部, 1=飞溅顶端)
    float  lifeProgress; // 0..1 当前拍岸喷溅生命周期进度
    float  intensity;    // 本次浪击强度
    float  seed;
    float3 worldPos;
};

vertex SplashVOut gg_splash_vertex(GGSplashVertexIn in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    SplashVOut o;
    float t          = u.timeNightGolden.x;
    float tideY      = u.timeNightGolden.w;
    float tideEnergy = u.sunDirAndEl.w;

    float3 anchor = in.anchorAndScale.xyz;
    float  scale  = in.anchorAndScale.w;
    float  uCoord = in.uvAndParams.x;
    float  vCoord = in.uvAndParams.y;
    float  az     = in.uvAndParams.z;
    float  seed   = in.uvAndParams.w;

    // 校验该礁石当前潮位下是否处于有效迎浪水深（干滩上不喷水花！）
    float localDepth = gg_approxWaterDepth(anchor.xz, tideY);
    float depthValid = smoothstep(0.06, 0.38, localDepth);

    // 与海洋主涌浪 1 严格同源的浅水折射波峰到达相位（L1=26.0, w1=1.68）：波峰撞上礁石迎浪面瞬间腾空炸起水花！
    float  shoalRefract = 1.0 - smoothstep(0.4, 6.0, localDepth);
    float2 dir1 = normalize(mix(float2(0.85, 0.52), float2(0.945, -0.326), shoalRefract * 0.58));
    float  k1 = 6.2831853 / 26.0;
    float  crestWarp = (gg_fbm(anchor.xz * 0.032 + float2(-t * 0.03, t * 0.035)) - 0.5) * 4.2 - shoalRefract * shoalRefract * 2.4;
    float  groupEnv  = (0.64 + 0.52 * gg_noise(anchor.xz * 0.012 - float2(t * 0.055, t * 0.018))) * tideEnergy;

    float rawPhase  = (1.68 * t - dot(dir1, anchor.xz) * k1 - crestWarp + seed * 0.55) / 6.2831853;
    float waveCycle = fract(rawPhase);

    // 短促灵动的波峰撞击飞沫窗口（仅在波峰撞石瞬间激起轻盈离散水星，绝不长时间驻留成白块！）
    float activeSpan = 0.28;
    float p = clamp(waveCycle / activeSpan, 0.0, 1.0);
    float isImpact = (waveCycle < activeSpan) ? 1.0 : 0.0;

    float riseCurve   = pow(max(p, 1e-4), 0.55) * pow(max(1.0 - p, 1e-4), 0.92) * 2.85;
    float spreadCurve = 0.40 + 0.85 * pow(max(p, 1e-4), 0.72);
    float burstStrength = isImpact * depthValid * clamp((groupEnv - 0.56) * 1.35, 0.0, 1.05);

    float3 toCam = normalize(u.camPos.xyz - float3(anchor.x, tideY, anchor.z));
    float3 billRight = normalize(cross(float3(0.0, 1.0, 0.0), toCam));
    float2 sprayHoriz = normalize(float2(cos(az), sin(az)) * -0.45 + dir1 * 0.85);

    float width  = scale * (0.52 + 0.58 * vCoord) * spreadCurve;
    float height = scale * 0.86 * vCoord * riseCurve * (0.70 + 0.40 * burstStrength);
    float archForward = scale * 0.52 * (vCoord * vCoord) * pow(max(p, 1e-4), 0.85);

    float3 wp = float3(anchor.x, tideY - 0.12, anchor.z)
              + billRight * (uCoord * width)
              + float3(0.0, height, 0.0)
              + float3(sprayHoriz.x, 0.0, sprayHoriz.y) * archForward;

    if (burstStrength <= 0.005) {
        wp = float3(anchor.x, tideY - 5.0, anchor.z); // 潜伏期移至水下裁剪，零像素开销
    }

    o.pos = u.viewProj * float4(wp, 1.0);
    o.uv = float2(uCoord, vCoord);
    o.lifeProgress = p;
    o.intensity = burstStrength;
    o.seed = seed;
    o.worldPos = wp;
    return o;
}

fragment float4 gg_splash_fragment(SplashVOut in [[stage_in]],
                                   constant GGFrameUniforms &u [[buffer(0)]],
                                   texture2d<float> foamLace [[texture(0)]],
                                   sampler smp [[sampler(0)]]) {
    if (in.intensity <= 0.01) { discard_fragment(); }

    float uC = in.uv.x; // -1 .. +1
    float vC = in.uv.y; //  0 ..  1 (根部 -> 飞溅最高端)
    float p  = in.lifeProgress;
    float t  = u.timeNightGolden.x;

    // 100% 纯离散抛射三级尺度晶莹水珠星群（海面浓白块由海面网格自身承载，空中只留飞散水珠雾星，彻底零面片痕迹！）
    float radialEnv = (1.0 - smoothstep(0.15, 0.92, abs(uC)))
                    * smoothstep(0.06, 0.24, vC)
                    * (1.0 - smoothstep(0.55, 0.96, vC));
    float timeFade  = sin(clamp(p, 0.0, 1.0) * 3.1415926);

    float2 g1 = float2(uC * 22.0 + in.seed * 31.0, vC * 30.0 - p * 16.0);
    float2 g2 = float2(uC * 40.0 - in.seed * 19.0, vC * 52.0 - p * 24.0);
    float2 g3 = float2(uC * 66.0 + in.seed * 11.0, vC * 80.0 - p * 32.0);
    float2 c1 = floor(g1), f1 = fract(g1) - 0.5;
    float2 c2 = floor(g2), f2 = fract(g2) - 0.5;
    float2 c3 = floor(g3), f3 = fract(g3) - 0.5;
    float  h1 = gg_hash(c1), h2 = gg_hash(c2 + 7.3), h3 = gg_hash(c3 + 13.9);

    float2 j1 = float2(fract(h1 * 13.7) - 0.5, fract(h1 * 29.3) - 0.5) * 0.58;
    float2 j2 = float2(fract(h2 * 17.1) - 0.5, fract(h2 * 41.9) - 0.5) * 0.58;
    float2 j3 = float2(fract(h3 * 23.3) - 0.5, fract(h3 * 53.7) - 0.5) * 0.58;
    float  d1 = (h1 > 0.78) ? smoothstep(0.15, 0.025, length(f1 - j1)) : 0.0;
    float  d2 = (h2 > 0.82) ? smoothstep(0.13, 0.020, length(f2 - j2)) : 0.0;
    float  d3 = (h3 > 0.85) ? smoothstep(0.12, 0.020, length(f3 - j3)) : 0.0;
    float  droplets = clamp(d1 + d2 * 0.85 + d3 * 0.70, 0.0, 1.0) * radialEnv;

    // 严格限制单颗水珠透明度与 HDR 峰值，保持晶莹剔透绝不糊成实心白斑！
    float alpha = clamp(droplets * 0.36 * timeFade * min(in.intensity, 1.0), 0.0, 0.36);
    if (alpha < 0.02) { discard_fragment(); }

    float3 v = normalize(u.camPos.xyz - in.worldPos);
    float3 sunDir = normalize(u.sunDirAndEl.xyz);
    float3 moonDirN = normalize(u.moonDirAndIllum.xyz);
    float  moonLitFactor = clamp(smoothstep(-0.02, 0.16, moonDirN.y) * u.moonDirAndIllum.w, 0.0, 1.0);
    float  foamDayLight  = mix(1.0, 0.16 + 0.24 * moonLitFactor, u.timeNightGolden.y);
    float  backLit = pow(max(clamp(dot(-v, sunDir) * 0.65 + 0.35, 0.0, 1.0), 1e-4), 2.0);

    float3 baseWhite = mix(float3(0.75, 0.80, 0.84), float3(0.82, 0.64, 0.48), u.timeNightGolden.z) * foamDayLight;
    float3 col = baseWhite + u.sunColor.xyz * ((0.10 + 0.18 * backLit) * foamDayLight);
    col = clamp(col, 0.0, 1.65);

    return float4(col, alpha);
}

// MARK: - 半透明动态生机与气象通道：① 桥面双向微车流灯光(kind=1) ② 太平洋平流海雾 Karl the Fog(kind=4)

struct TransActorVOut {
    float4 pos [[position]];
    float2 uv;
    float  kind;
    float  dirOrLayer;
    float  seed;
    float3 worldPos;
};

vertex TransActorVOut gg_trans_actor_vertex(GGActorVertexIn in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    TransActorVOut o;
    float t     = u.timeNightGolden.x;
    float tShip = u.actorMotion.x;
    float trail = u.actorMotion.w; // 0=真实单车灯点, 0.65=1s/1h流光拖尾, 1.0=1s/1d延时摄影连续红白光河
    float kind  = in.localPosAndKind.w;
    o.kind = kind;

    if (kind < 2.0) {
        // kind == 1.0: 金门桥面双向车流灯光（真实时间下为独立双车灯微光；快进延时摄影下自动沿桥轴 Z 拉伸为红白长曝光车流光带！）
        float laneX   = in.localPosAndKind.x;
        float baseY   = in.localPosAndKind.y;
        float phase0  = in.localPosAndKind.z;
        float2 qUV    = in.params.xy;
        float dirSpd  = in.params.z; // > 0 向北(红尾灯), < 0 向南(暖白前大灯)
        float seed    = in.params.w;

        float spanLen = 2460.0;
        float tCar    = mix(t, tShip, clamp(trail * 1.15, 0.0, 1.0));
        float prog    = fract(phase0 + tCar * (dirSpd * 21.5 / spanLen));
        float zCar    = -580.0 + prog * spanLen;

        float3 center = float3(laneX, baseY, zCar);
        float3 toCam  = normalize(u.camPos.xyz - center);
        float3 rgt    = normalize(cross(float3(0.0, 1.0, 0.0), toCam));
        float3 upV    = cross(toCam, rgt);
        float  sz     = 1.15 + 0.55 * u.timeNightGolden.y;

        // 真实态：面向相机的点状光晕；延时态：沿桥轴 (0,0,1) 拉伸至 42m..68m 长曝光流光丝带，横截面始终面向相机！
        float3 ribbonAxis = float3(0.0, 0.0, 1.0);
        float3 ribbonCross = normalize(cross(toCam, ribbonAxis));
        float  halfLenZ = trail * trail * 68.0; // trail=0.65 -> ~29m 流光彗尾；trail=1.0 -> 68m 首尾交叠连续光河！
        float3 posPoint  = center + rgt * (qUV.x * sz * 1.35) + upV * (qUV.y * sz * 0.85);
        float3 posRibbon = center + ribbonAxis * (qUV.x * halfLenZ) + ribbonCross * (qUV.y * sz * 1.05);
        float3 wp = mix(posPoint, posRibbon, smoothstep(0.05, 0.45, trail));

        o.pos = u.viewProj * float4(wp, 1.0);
        o.uv = qUV;
        o.dirOrLayer = dirSpd;
        o.seed = seed;
        o.worldPos = wp;
    } else {
        // kind == 4.0: “Karl the Fog” 太平洋低空平流薄雾层（随西风向东飘入海峡，延时模式下轻盈流淌）
        float tFog = mix(t, tShip, 0.65);
        float3 wp = in.localPosAndKind.xyz;
        wp.x += sin(tFog * 0.025 + in.params.z * 6.0) * 45.0;
        wp.y += u.timeNightGolden.w;
        o.pos = u.viewProj * float4(wp, 1.0);
        o.uv = in.params.xy;
        o.dirOrLayer = in.params.w;
        o.seed = in.params.z;
        o.worldPos = wp;
    }
    return o;
}

fragment float4 gg_trans_actor_fragment(TransActorVOut in [[stage_in]],
                                        constant GGFrameUniforms &u [[buffer(0)]],
                                        depth2d<float> sceneDepthCopy [[texture(0)]]) {
    float t     = u.timeNightGolden.x;
    float tFog  = mix(t, u.actorMotion.x, 0.65);
    float trail = u.actorMotion.w;

    if (in.kind < 2.0) {
        // 桥面车流：真实态为双车灯核，延时摄影态平滑演变为首尾羽化的连续红白长曝光光丝带！
        float2 pL = in.uv - float2(-0.32, 0.0);
        float2 pR = in.uv - float2( 0.32, 0.0);
        float pointGlow  = exp(-dot(pL, pL) * 9.5) + exp(-dot(pR, pR) * 9.5) + 0.35 * exp(-dot(in.uv, in.uv) * 3.2);
        // 长曝光丝带截面：纵向 (uv.x) 柔和渐变首尾交融，横向 (uv.y) 紧致明亮光芯
        float dirSign    = (in.dirOrLayer >= 0.0) ? 1.0 : -1.0;
        float headBias   = clamp(0.5 + 0.5 * in.uv.x * dirSign, 0.0, 1.0);
        float alongFade  = sin(clamp(in.uv.x * 0.5 + 0.5, 0.0, 1.0) * 3.1415926) * mix(0.45 + 0.75 * headBias, 1.0, trail);
        float ribbonGlow = exp(-in.uv.y * in.uv.y * 7.5) * alongFade * (0.85 + 0.20 * sin(u.actorMotion.x * 1.4 + in.seed * 12.0));

        float glow = mix(pointGlow, ribbonGlow, smoothstep(0.08, 0.55, trail));
        float visWeight = clamp(0.18 + u.timeNightGolden.z * 0.72 + u.timeNightGolden.y * 1.15 + trail * 0.22, 0.0, 1.35);
        float alpha = clamp(glow * mix(0.55, 0.42, trail) * visWeight, 0.0, 0.92);
        if (alpha < 0.008) { discard_fragment(); }

        // 南行面向相机为暖白前照灯，北行远离相机为宝石红尾灯！
        float3 headCol = float3(3.2, 2.6, 1.85);
        float3 tailCol = float3(2.8, 0.28, 0.14);
        float3 col = (in.dirOrLayer < 0.0) ? headCol : tailCol;
        return float4(col * visWeight, alpha);
    } else {
        // “Karl the Fog” 软深度体积感平流薄雾：绝不产生任何几何硬切边！
        uint2 pix = uint2(clamp(in.pos.xy, float2(0.0), u.resAndTan.xy - 1.0));
        float rawD = sceneDepthCopy.read(pix);
        float2 texUV = in.pos.xy / u.resAndTan.xy;
        float softDepthFade = 1.0;
        if (rawD < 0.9999) {
            float4 clip = float4(texUV.x * 2.0 - 1.0, 1.0 - texUV.y * 2.0, rawD, 1.0);
            float4 scW4 = u.invViewProj * clip;
            float3 scWP = scW4.xyz / max(scW4.w, 1e-6);
            float distScene = length(scWP - u.camPos.xyz);
            float distFog   = length(in.worldPos - u.camPos.xyz);
            if (distScene < distFog) { discard_fragment(); }
            softDepthFade = clamp((distScene - distFog) / 45.0, 0.0, 1.0);
        }

        // 多尺度向东平流飘动的丝缕状海雾密度场
        float2 fogCoord = float2(in.worldPos.x * 0.0022 - tFog * 0.0085 + in.seed, in.worldPos.y * 0.024 + in.seed * 3.1);
        float f1 = gg_fbm(fogCoord);
        float f2 = gg_fbm(fogCoord * 2.6 + float2(-tFog * 0.012, 0.4));
        float density = smoothstep(0.42, 0.84, f1 * 0.65 + f2 * 0.45);

        // 水平两端与上下边缘柔滑羽化
        float edgeMask = sin(clamp(in.uv.x, 0.0, 1.0) * 3.1415926)
                       * smoothstep(0.0, 0.25, in.uv.y)
                       * (1.0 - smoothstep(0.45, 1.0, in.uv.y));
        float alpha = clamp(density * edgeMask * softDepthFade * 0.065 * (1.0 - u.timeNightGolden.y * 0.55), 0.0, 0.14);
        if (alpha < 0.002) { discard_fragment(); }

        float3 v = normalize(u.camPos.xyz - in.worldPos);
        float3 sunDir = normalize(u.sunDirAndEl.xyz);
        float mie = pow(max(dot(-v, sunDir), 0.0), 3.2);
        float3 fogLit = mix(u.hazeCool.xyz * 1.15 + u.ambientSky.xyz * 0.8,
                            u.hazeWarm.xyz * 1.10 + u.sunColor.xyz * 0.16,
                            clamp(mie * 1.2 + u.timeNightGolden.z * 0.35, 0.0, 1.0));
        return float4(clamp(fogLit, 0.0, 6.0), alpha);
    }
}

// MARK: - 全屏后处理与 ACES 电影合成

struct FSOut {
    float4 pos [[position]];
    float2 uv;
};

vertex FSOut gg_fs_vertex(uint vid [[vertex_id]]) {
    float2 quad[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    float2 p = quad[vid];
    FSOut o;
    o.pos = float4(p, 0.0, 1.0);
    o.uv  = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
    return o;
}

fragment float4 gg_bright_fragment(FSOut in [[stage_in]],
                                   texture2d<float> scene [[texture(0)]],
                                   sampler smp [[sampler(0)]]) {
    float3 c = scene.sample(smp, in.uv).rgb;
    c = select(float3(0.0), clamp(c, 0.0, 14.0), isfinite(c));
    float br = max(c.r, max(c.g, c.b));
    float w = smoothstep(1.15, 2.25, br);
    return float4(c * w, 1.0);
}

fragment float4 gg_blur_fragment(FSOut in [[stage_in]],
                                 texture2d<float> src [[texture(0)]],
                                 sampler smp [[sampler(0)]],
                                 constant float2 &texel [[buffer(0)]]) {
    float3 s = src.sample(smp, in.uv).rgb * 4.0;
    s += src.sample(smp, in.uv + float2(texel.x, 0)).rgb * 2.0;
    s += src.sample(smp, in.uv - float2(texel.x, 0)).rgb * 2.0;
    s += src.sample(smp, in.uv + float2(0, texel.y)).rgb * 2.0;
    s += src.sample(smp, in.uv - float2(0, texel.y)).rgb * 2.0;
    s += src.sample(smp, in.uv + texel).rgb;
    s += src.sample(smp, in.uv - texel).rgb;
    s += src.sample(smp, in.uv + float2(texel.x, -texel.y)).rgb;
    s += src.sample(smp, in.uv + float2(-texel.x, texel.y)).rgb;
    return float4(s / 16.0, 1.0);
}

fragment float4 gg_composite_fragment(FSOut in [[stage_in]],
                                      texture2d<float> scene [[texture(0)]],
                                      texture2d<float> bloom0 [[texture(1)]],
                                      texture2d<float> bloom1 [[texture(2)]],
                                      texture2d<float> bloom2 [[texture(3)]],
                                      sampler smp [[sampler(0)]],
                                      constant GGFrameUniforms &u [[buffer(0)]]) {
    float2 uv = in.uv;
    float3 col = scene.sample(smp, uv).rgb;

    float3 bl = bloom0.sample(smp, uv).rgb * 0.28
              + bloom1.sample(smp, uv).rgb * 0.25
              + bloom2.sample(smp, uv).rgb * 0.20;
    col += bl * float3(1.05, 0.88, 0.72) * 0.40;

    float expScale = mix(0.86, 1.48, u.timeNightGolden.y);
    col *= expScale;
    float3 aces = clamp((col * (2.51 * col + 0.03)) / (col * (2.43 * col + 0.59) + 0.14), 0.0, 1.0);
    if (u.timeNightGolden.y > 0.001) {
        float3 toeCurve = aces / (aces + float3(0.06));
        aces = mix(aces, max(aces, toeCurve * 0.18), u.timeNightGolden.y * 0.45);
    }

    float3 srgb = pow(max(aces, 0.0), float3(1.0 / 1.75));
    float lum = dot(srgb, float3(0.299, 0.587, 0.114));
    srgb = mix(float3(lum), srgb, 1.14);
    srgb += float3(-0.005, 0.002, 0.012) * (1.0 - lum) * 0.75;

    float vig = 1.0 - 0.13 * pow(length((uv - 0.5) * float2(1.25, 1.15)), 2.4);
    srgb *= vig;
    float dither = (fract(sin(dot(in.pos.xy, float2(12.9898, 78.233))) * 43758.5453) - 0.5) / 255.0;
    srgb = clamp(srgb + dither, 0.0, 1.0);

    return float4(srgb, 1.0);
}
"""
}
