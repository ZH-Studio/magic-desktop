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

float3 gg_oceanDisplacement(float2 xz, float t, float detailW, float tideY, float tideEnergy, float4 sdfInfo) {
    float depthEst = gg_approxWaterDepth(xz, tideY);
    float shoal = smoothstep(0.04, 0.55, depthEst) * (1.0 - smoothstep(1.9, 6.2, depthEst));
    float vanishAtDry = clamp(depthEst / 0.22, 0.0, 1.0);

    // 礁石水动力学调制：靠近礁石前方 0..7m 时波峰相位向后滞后形成包抄绕流弧线，背浪侧波幅受 waveShadow 衰减！
    float reefDist   = sdfInfo.x;
    float waveShadow = mix(1.0, sdfInfo.w, 0.82);
    float wrapDelay  = exp(-max(reefDist, 0.0) * 0.36) * step(-1.2, reefDist) * 1.65;

    float groupEnv = (0.72 + 0.42 * gg_noise(xz * 0.018 - float2(t * 0.08, t * 0.03))) * tideEnergy * waveShadow;

    float y = tideY;
    float2 dispXZ = float2(0.0);

    float2 dir1 = normalize(float2(0.90, 0.43));
    float2 dir2 = normalize(float2(0.76, 0.65));
    float2 dir3 = normalize(float2(0.97, 0.22));
    float crestWarp = (gg_fbm(xz * 0.045 + float2(0.0, t * 0.04)) - 0.5) * 3.6 - wrapDelay;
    float segMod1 = 0.45 + 0.75 * gg_noise(float2(dot(float2(-dir1.y, dir1.x), xz) * 0.045, xz.x * 0.02 - t * 0.06));
    float segMod2 = 0.45 + 0.75 * gg_noise(float2(dot(float2(-dir2.y, dir2.x), xz) * 0.055 + 4.1, xz.y * 0.02 - t * 0.07));

    float k1 = 6.2831853 / 15.5;
    float ph1 = dot(dir1, xz) * k1 - 2.15 * t + crestWarp;
    float a1  = (0.11 + 0.24 * shoal) * vanishAtDry * groupEnv * segMod1;
    y += a1 * gg_asymBreakerWave(ph1, 0.42 + 0.36 * shoal);
    dispXZ += dir1 * (a1 * 0.42 * cos(ph1));

    float k2 = 6.2831853 / 9.4;
    float ph2 = dot(dir2, xz) * k2 - 2.80 * t - crestWarp * 0.75 + 2.1;
    float a2  = (0.075 + 0.16 * shoal) * vanishAtDry * groupEnv * segMod2 * (0.45 + 0.55 * detailW);
    y += a2 * gg_asymBreakerWave(ph2, 0.36 + 0.24 * shoal);
    dispXZ += dir2 * (a2 * 0.34 * cos(ph2));

    float k3 = 6.2831853 / 6.8;
    float ph3w = dot(dir3, xz) * k3 - 3.35 * t + crestWarp * 0.5 + 4.2;
    float a3  = (0.05 + 0.10 * shoal) * vanishAtDry * groupEnv * (0.35 + 0.65 * detailW);
    y += a3 * gg_asymBreakerWave(ph3w, 0.30);

    if (detailW > 0.04) {
        float2 d3 = normalize(float2(0.55, 0.83));
        float2 d4 = normalize(float2(0.95, -0.31));
        float2 d5 = normalize(float2(0.32, -0.95));
        float ph3 = dot(d3, xz) * (6.2831853 / 4.3) - 3.9 * t + 0.8;
        float ph4 = dot(d4, xz) * (6.2831853 / 2.6) - 5.1 * t + 2.5;
        float ph5 = dot(d5, xz) * (6.2831853 / 1.6) - 6.4 * t + 4.1;
        y += (0.046 * sin(ph3) + 0.028 * sin(ph4) + 0.016 * sin(ph5)) * detailW * vanishAtDry * tideEnergy * (0.4 + 0.6 * waveShadow);
    }

    return float3(xz.x + dispXZ.x, y, xz.y + dispXZ.y);
}

struct OceanVOut {
    float4 pos [[position]];
    float3 worldPos;
    float3 waveNormal;
    float  detailWeight;
    float  breakerCrest;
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

    float eps = mix(1.3, 0.24, dW);
    float4 sdf0 = gg_sampleReefSDF(xz, u, reefSDF);
    float4 sdfX = gg_sampleReefSDF(xz + float2(eps, 0.0), u, reefSDF);
    float4 sdfZ = gg_sampleReefSDF(xz + float2(0.0, eps), u, reefSDF);

    float3 p0 = gg_oceanDisplacement(xz, t, dW, tideY, tideEnergy, sdf0);
    float3 px = gg_oceanDisplacement(xz + float2(eps, 0.0), t, dW, tideY, tideEnergy, sdfX);
    float3 pz = gg_oceanDisplacement(xz + float2(0.0, eps), t, dW, tideY, tideEnergy, sdfZ);
    float3 n  = normalize(cross(pz - p0, px - p0));
    if (n.y < 0.0) { n = -n; }

    o.worldPos = p0;
    o.waveNormal = n;
    o.detailWeight = dW;
    float waveElev = p0.y - tideY;
    o.breakerCrest = clamp((waveElev - 0.05) * 2.5 + max(-n.x, 0.0) * 0.95, 0.0, 1.0);
    o.pos = u.viewProj * float4(p0, 1.0);
    return o;
}

fragment float4 gg_ocean_fragment(OceanVOut in [[stage_in]],
                                  constant GGFrameUniforms &u [[buffer(0)]],
                                  depth2d_ms<float> sceneDepthCopy [[texture(0)]],
                                  texture2d<float>  foamLace       [[texture(1)]],
                                  texture2d<float>  opaqueSceneTex [[texture(2)]],
                                  depth2d<float>    shadowMap      [[texture(3)]],
                                  texture2d<float>  reefSDF        [[texture(4)]],
                                  sampler smp [[sampler(0)]]) {
    // 1. 直接读取 4x MSAA 只读深度样本重建精确水下地形与礁石高程！
    uint2 pixCoord = uint2(clamp(in.pos.xy, float2(0.0), u.resAndTan.xy - 1.0));
    float rawDepth = sceneDepthCopy.read(pixCoord, 0);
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

    // 2. 四级频谱海面细微毛细波法线（对照 4K 图 2 海面真实细碎丝绸纹理！）
    float3 n = normalize(in.waveNormal);
    float farFade  = exp(-dist * 0.0018);
    float midFade  = exp(-dist * 0.0065);
    float nearFade = exp(-dist * 0.018);

    float2 uv1 = in.worldPos.xz * 0.36 + float2(-t * 0.26, -t * 0.14);
    float2 uv2 = in.worldPos.xz * 1.15 + float2(-t * 0.42,  t * 0.22);
    float2 uv3 = in.worldPos.xz * 3.40 + float2( t * 0.30, -t * 0.48);
    float2 uv4 = in.worldPos.xz * 8.20 + float2(-t * 0.55, -t * 0.35);

    float2 g1 = float2(gg_noise(uv1 + float2(0.16, 0)) - gg_noise(uv1 - float2(0.16, 0)),
                       gg_noise(uv1 + float2(0, 0.16)) - gg_noise(uv1 - float2(0, 0.16)));
    float2 g2 = float2(gg_noise(uv2 + float2(0.20, 0)) - gg_noise(uv2 - float2(0.20, 0)),
                       gg_noise(uv2 + float2(0, 0.20)) - gg_noise(uv2 - float2(0, 0.20)));
    float2 g3 = float2(gg_noise(uv3 + float2(0.24, 0)) - gg_noise(uv3 - float2(0.24, 0)),
                       gg_noise(uv3 + float2(0, 0.24)) - gg_noise(uv3 - float2(0, 0.24)));
    float2 g4 = float2(gg_noise(uv4 + float2(0.28, 0)) - gg_noise(uv4 - float2(0.28, 0)),
                       gg_noise(uv4 + float2(0, 0.28)) - gg_noise(uv4 - float2(0, 0.28)));

    float2 rippleSlope = g1 * (0.28 * farFade) + g2 * (0.22 * midFade) + g3 * (0.16 * nearFade) + g4 * (0.10 * nearFade);
    n = normalize(n + float3(rippleSlope.x, 0.0, rippleSlope.y));

    // 3. 物理天空反射 + 6-step 屏幕空间真实几何倒影（SSR：倒映近景礁石、镂空红桥与混凝土塔墩！）
    float cosV = clamp(dot(n, v), 0.0, 1.0);
    float3 reflDir = reflect(-v, n);
    float azView = atan2(-v.x, -v.z);
    float eastCoolBoost = smoothstep(-0.32, 0.12, azView);
    float3 skyReflDir = reflDir;
    skyReflDir.y = clamp(abs(skyReflDir.y) * 0.78 + 0.065 + 0.20 * eastCoolBoost * (1.0 - cosV * 0.5), 0.03, 0.92);
    skyReflDir = normalize(skyReflDir);
    float3 skyRefl = gg_skyColor(skyReflDir, u);

    // 屏幕空间射线追踪倒影（SSR）：沿真实反射光线步进 6 步查询场景深度与颜色快照 opaqueSceneTex！
    constexpr sampler clampLinearSmp(coord::normalized, address::clamp_to_edge, filter::linear);
    float3 ssrRayDir = normalize(float3(reflDir.x, abs(reflDir.y) + 0.02, reflDir.z));
    float ssrStepBase = clamp(dist * 0.055, 0.65, 16.0);
    float3 ssrColor = skyRefl;
    float  ssrHitWeight = 0.0;

    for (int stepIdx = 1; stepIdx <= 6; stepIdx++) {
        float marchDist = ssrStepBase * float(stepIdx) * float(stepIdx) * 0.35;
        float3 sampleWP = in.worldPos + ssrRayDir * marchDist;
        float4 sClip = u.viewProj * float4(sampleWP, 1.0);
        if (sClip.w <= 0.1) { break; }
        float3 sNDC = sClip.xyz / sClip.w;
        float2 sUV  = float2(sNDC.x * 0.5 + 0.5, 0.5 - sNDC.y * 0.5);
        if (sUV.x < 0.01 || sUV.x > 0.99 || sUV.y < 0.02 || sUV.y > 0.98) { break; }

        uint2 sPix = uint2(clamp(sUV * u.resAndTan.xy, float2(0.0), u.resAndTan.xy - 1.0));
        float sceneD = sceneDepthCopy.read(sPix, 0);
        // 命中上方不透明几何体（礁石、大桥、远山）且不过度穿透背面
        if (sceneD < 0.9995 && sNDC.z >= sceneD - 0.0002 && sNDC.z - sceneD < 0.012) {
            ssrColor = opaqueSceneTex.sample(clampLinearSmp, sUV).rgb;
            float edgeAtten = smoothstep(0.01, 0.12, sUV.x) * (1.0 - smoothstep(0.88, 0.99, sUV.x))
                            * smoothstep(0.02, 0.14, sUV.y);
            ssrHitWeight = 0.72 * edgeAtten;
            break;
        }
    }
    skyRefl = mix(skyRefl, ssrColor, ssrHitWeight);

    float fresnel = 0.028 + 0.972 * pow(1.0 - cosV, 4.3);
    float waterShadow = gg_sampleShadow(in.worldPos, float3(0.0, 1.0, 0.0), u, shadowMap);

    // 4. Beer-Lambert 水下真实沙石折射（采样水下鹅卵石与沙滩并随水深按红/绿/蓝不同消光系数吸收！）
    float2 refractOffset = n.xz * clamp(waterDepth * 0.025, 0.0, 0.018) / max(dist * 0.03, 1.0);
    float2 refractUV = clamp(texUV + refractOffset, float2(0.002), float2(0.998));
    uint2  refPix    = uint2(refractUV * u.resAndTan.xy);
    float  refDepth  = sceneDepthCopy.read(refPix, 0);
    // 若偏移采样到了水面上方的石头，回退原像素 UV 防止边缘鬼影
    float4 waterClip = u.viewProj * float4(in.worldPos, 1.0);
    float  waterNDCZ = waterClip.z / max(waterClip.w, 1e-5);
    if (refDepth < waterNDCZ) { refractUV = texUV; }

    float3 seabedScene = opaqueSceneTex.sample(clampLinearSmp, refractUV).rgb;
    // 太平洋近岸海水 Beer-Lambert 消光系数（红光快速吸收，蓝绿保留，水深 > 2.2m 自然过渡为深海青蓝！）
    float3 extinction  = exp(-float3(1.55, 0.58, 0.36) * waterDepth);
    float3 deepScatter = (float3(0.009, 0.032, 0.056) + u.ambientSky.xyz * 0.055) * (0.55 + 0.45 * waterShadow);
    float3 waterBody   = mix(deepScatter, seabedScene * extinction, clamp(exp(-waterDepth * 0.52), 0.0, 0.92));

    float3 sunDir = normalize(u.sunDirAndEl.xyz);
    float backSun = pow(clamp(dot(-v, sunDir), 0.0, 1.0), 1.8);
    float crestTranslucency = smoothstep(0.22, 0.85, in.breakerCrest) * (0.45 + 0.55 * exp(-waterDepth * 0.55));
    float3 sssTint = mix(float3(0.08, 0.28, 0.22), float3(0.62, 0.42, 0.11), u.timeNightGolden.z);
    waterBody += sssTint * crestTranslucency * (0.45 + 0.85 * backSun) * waterShadow * (1.0 - u.timeNightGolden.y * 0.85);

    float3 col = mix(waterBody, skyRefl * 0.82, clamp(fresnel * 0.86, 0.0, 0.93));

    // 5. 太阳/月光海面碎钻高光波光路（受礁石与桥体真阴影遮蔽！）
    float3 hVec = normalize(sunDir + v + float3(0.0, 0.032, 0.0));
    float nh = max(dot(n, hVec), 0.0);
    float specExpCore = mix(540.0, 115.0, smoothstep(40.0, 900.0, dist));
    float specExpWide = mix(58.0,  24.0,  smoothstep(40.0, 900.0, dist));
    float sparkle = 0.35 + 0.95 * gg_noise(in.worldPos.xz * 2.1 + float2(-t * 1.15, t * 0.85));
    float sunSpec = (pow(nh, specExpCore) * 1.50 * sparkle + pow(nh, specExpWide) * 0.16) * waterShadow;
    col += u.sunColor.xyz * sunSpec;

    // 6. 叠瓦状破碎卷浪 + 撞石飞溅金色水珠冠 + 退潮 Voronoi 气泡丝网（对照 4K 图 2 & 图 3 近景！）
    // 6. 自然有机湍流蓬松雪浪与拉伸流线泡沫（用 Domain-Warped 分形云团打散几何网格感，还原照片级真实白沫！）：
    float2 flowWarp = float2(
        gg_fbm(in.worldPos.xz * 0.38 + float2(-t * 0.12, t * 0.05)),
        gg_fbm(in.worldPos.xz * 0.38 + float2(3.7, -t * 0.10))
    ) - 0.5;
    float2 warpedXZ = in.worldPos.xz + flowWarp * 2.6;
    float2 foamUV1 = float2(warpedXZ.x * 0.22, warpedXZ.y * 0.32) + float2(-t * 0.06, -t * 0.02);
    float2 foamUV2 = float2(warpedXZ.x * 0.65, warpedXZ.y * 0.95) + float2( t * 0.03, -t * 0.04);
    float4 lace1 = foamLace.sample(smp, foamUV1);
    float4 lace2 = foamLace.sample(smp, foamUV2);

    float turbCoarse = gg_fbm(warpedXZ * 0.35 + float2(-t * 0.14, 0.0));
    float turbFine   = gg_fbm(warpedXZ * 1.45 + float2(-t * 0.25, t * 0.12));

    float fluffyFoam  = smoothstep(0.32, 0.74, turbCoarse * 0.55 + turbFine * 0.35 + lace1.r * 0.35);
    float organicWeb  = smoothstep(0.38, 0.82, turbFine * 0.62 + lace1.g * 0.28 + lace2.b * 0.25) * smoothstep(0.28, 0.68, turbCoarse);
    float sprayDrops  = smoothstep(0.35, 0.82, lace1.b * 0.55 + lace2.b * 0.65) * turbFine;

    float impactPulse = pow(0.5 + 0.5 * sin(t * 2.1 - in.worldPos.x * 0.38 + turbCoarse * 4.5), 1.3);
    float rockRing    = 1.0 - smoothstep(0.02, 0.55, waterDepth);
    float splashCrown = rockRing * impactPulse * (fluffyFoam * 0.85 + sprayDrops * 0.80);

    float surfZone    = smoothstep(0.04, 0.22, waterDepth) * (1.0 - smoothstep(1.45, 2.75, waterDepth));
    float crestLip    = smoothstep(0.28, 0.68, in.breakerCrest + (turbCoarse - 0.48) * 0.52);
    float breakerFoam = surfZone * crestLip * (fluffyFoam * 0.92 + organicWeb * 0.35);

    float swashZone   = (1.0 - smoothstep(0.40, 2.35, waterDepth)) * exp(-dist * 0.013);
    float boreBands   = smoothstep(0.22, 0.82, 0.5 + 0.5 * sin(warpedXZ.x * 0.52 + warpedXZ.y * 0.16 - t * 1.55 + turbCoarse * 3.5));
    float swashLace   = swashZone * (organicWeb * 0.72 + fluffyFoam * 0.48) * boreBands;

    // (d) 礁石背浪剪切带回流涡旋泡沫尾迹（SDF 驱动）+ 海峡远航货轮 V 形 Kelvin 尾波！
    float4 sdfFrag = gg_sampleReefSDF(in.worldPos.xz, u, reefSDF);
    float wakeShear = exp(-pow((sdfFrag.w - 0.68) / 0.18, 2.0)) * smoothstep(-0.5, 1.5, sdfFrag.x) * (1.0 - smoothstep(4.0, 12.0, sdfFrag.x));
    float wakeEddyFoam = wakeShear * organicWeb * 0.72;

    // 货轮船首破浪白沫（Bow Wave）+ 船尾螺旋桨 V 形 Kelvin 航迹波（与 shipX 轨迹严格同步！）
    float shipX = -1500.0 + fract(t * 5.4 / 2500.0 + 0.46) * 2500.0;
    float trailDX = shipX - 94.0 - in.worldPos.x;
    float bowDX   = shipX + 94.0 - in.worldPos.x;
    float kelvinWake = 0.0;
    if (bowDX > -6.0 && bowDX < 48.0 && abs(in.worldPos.z - 580.0) < 28.0) {
        // 船首劈开海水激起的两翼雪白首波！
        float bowArmZ = 2.0 + max(bowDX, 0.0) * 0.34;
        float bowWave = exp(-pow((abs(in.worldPos.z - 580.0) - bowArmZ) / 3.2, 2.0)) * (1.0 - clamp(bowDX / 48.0, 0.0, 1.0));
        kelvinWake = max(kelvinWake, bowWave * 0.92);
    }
    if (trailDX > 0.0 && trailDX < 520.0 && abs(in.worldPos.z - 580.0) < 170.0) {
        float wakeHalfZ = 6.5 + trailDX * 0.23;
        float zOff = abs(in.worldPos.z - 580.0);
        float vArm = exp(-pow((zOff - wakeHalfZ) / 5.5, 2.0));
        float centerProp = exp(-pow(zOff / 6.2, 2.0));
        kelvinWake = max(kelvinWake, (vArm * 0.60 + centerProp * 0.78) * (1.0 - trailDX / 520.0) * (0.5 + 0.5 * turbFine));
    }

    float totalFoam = clamp(max(max(max(splashCrown * 1.15, breakerFoam * 1.12), swashLace * 0.92), max(wakeEddyFoam, kelvinWake * 0.78)), 0.0, 0.96);

    if (totalFoam > 0.01) {
        float2 fGrad = float2(lace2.r - lace1.g, lace2.g - lace1.r);
        float3 foamN = normalize(n + float3(fGrad.x * 0.90, 0.28, fGrad.y * 0.90));
        float foamSun = clamp(dot(foamN, sunDir) * 0.80 + 0.24, 0.0, 1.0) * (0.22 + 0.78 * waterShadow);
        float3 foamShadowCol = u.ambientSky.xyz * 2.10 + float3(0.16, 0.21, 0.30) * (1.0 - u.timeNightGolden.y * 0.75);
        float3 foamLitCol    = float3(0.96, 0.82, 0.64) * (1.0 - u.timeNightGolden.y * 0.78) + u.sunColor.xyz * 0.18;
        float sprayGlow = rockRing * impactPulse * sprayDrops * u.timeNightGolden.z * waterShadow;
        float3 foamColor = mix(foamShadowCol, foamLitCol, pow(max(foamSun, 1e-4), 1.15)) + u.sunColor.xyz * (0.22 * sprayGlow);
        col = mix(col, foamColor, totalFoam);
    }

    float horizonFog = 1.0 - exp(-max(dist - 350.0, 0.0) * 0.00038);
    float3 seaHaze   = gg_skyColor(normalize(float3(-v.x, 0.012, -v.z)), u);
    col = mix(col, seaHaze, clamp(horizonFog * 0.72, 0.0, 0.85));

    float edgeAlpha = clamp(waterDepth / 0.08 + totalFoam * 0.88, 0.0, 1.0);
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

    // 与海洋主涌浪 1 完全同源的波峰到达相位：dir1=(0.90, 0.43), k1=2π/15.5, w1=2.15
    float2 dir1 = normalize(float2(0.90, 0.43));
    float k1 = 6.2831853 / 15.5;
    float crestWarp = (gg_fbm(anchor.xz * 0.045 + float2(0.0, t * 0.04)) - 0.5) * 3.6;
    float groupEnv  = (0.68 + 0.46 * gg_noise(anchor.xz * 0.018 - float2(t * 0.08, t * 0.03))) * tideEnergy;

    // waveCycle ∈ [0, 1)：0 对应波峰前沿撞上礁石迎浪面的瞬间！
    float rawPhase  = (2.15 * t - dot(dir1, anchor.xz) * k1 - crestWarp + seed * 0.55) / 6.2831853;
    float waveCycle = fract(rawPhase);

    // 精巧克制的飞溅周期与尺度（避免整片遮天白雾，还原 4K 原片灵动通透的金色水舌与细碎水珠星群！）
    float activeSpan = 0.46;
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

    // 扇形外轮廓羽化（底部收束在撞击点，向上呈皇冠状分叉绽放！）
    float radialMask = (1.0 - smoothstep(0.35, 1.0, abs(uC))) * (1.0 - smoothstep(0.72, 1.0, vC));
    // 皇冠分叉指状水柱（Crown Fingers，对照 4K 图 2 / 图 5 向上窜起的几股尖锐水舌！）
    float fingers = 0.55 + 0.45 * sin(uC * 9.5 + in.seed * 17.0 + gg_noise(float2(uC * 4.0, vC * 3.0 - t * 2.5)) * 2.6);
    float timeFade = sin(clamp(p, 0.0, 1.0) * 3.1415926);

    // 1. 底层蓬松水雾浪幕（主要集中在下半部 vC < 0.68）
    float2 mistUV = float2(uC * 0.55 + in.seed, vC * 0.85 - p * 0.65);
    float4 lace = foamLace.sample(smp, mistUV * 1.4);
    float mistTurb = gg_fbm(mistUV * 5.2 + float2(0.0, -t * 1.8));
    float mistAlpha = radialMask * (1.0 - smoothstep(0.22, 0.82, vC))
                    * smoothstep(0.28, 0.76, mistTurb * 0.65 + lace.r * 0.55)
                    * (0.65 + 0.35 * fingers);

    // 2. 顶层凌空飞散的细密针尖级晶莹水珠星群（高密度小半径，温暖金橙逆光折射，绝不过曝发白！）
    float2 dropGrid1 = float2(uC * 28.0 + in.seed * 31.0, vC * 38.0 - p * 18.0);
    float2 dropGrid2 = float2(uC * 46.0 - in.seed * 19.0, vC * 58.0 - p * 26.0);
    float2 cell1 = floor(dropGrid1), f1 = fract(dropGrid1) - 0.5;
    float2 cell2 = floor(dropGrid2), f2 = fract(dropGrid2) - 0.5;
    float h1 = gg_hash(cell1), h2 = gg_hash(cell2 + 7.3);

    float2 j1 = float2(fract(h1 * 13.7) - 0.5, fract(h1 * 29.3) - 0.5) * 0.58;
    float2 j2 = float2(fract(h2 * 17.1) - 0.5, fract(h2 * 41.9) - 0.5) * 0.58;
    float d1 = (h1 > 0.68) ? smoothstep(0.19, 0.03, length(f1 - j1)) : 0.0;
    float d2 = (h2 > 0.76) ? smoothstep(0.16, 0.02, length(f2 - j2)) : 0.0;
    float droplets = clamp(d1 + d2 * 0.85, 0.0, 1.0) * radialMask * smoothstep(0.10, 0.42, vC);

    float alpha = clamp((mistAlpha * 0.56 + droplets * 0.88) * timeFade * min(in.intensity, 1.0), 0.0, 0.78);
    if (alpha < 0.015) { discard_fragment(); }

    float3 v = normalize(u.camPos.xyz - in.worldPos);
    float3 sunDir = normalize(u.sunDirAndEl.xyz);
    float backLit = pow(max(clamp(dot(-v, sunDir) * 0.65 + 0.35, 0.0, 1.0), 1e-4), 2.0);
    float sideSun = clamp(-uC * sunDir.x * 0.5 + 0.55, 0.0, 1.0);

    float3 mistShadow = u.ambientSky.xyz * 2.0 + float3(0.18, 0.23, 0.32) * (1.0 - u.timeNightGolden.y * 0.75);
    float3 mistLit    = float3(0.88, 0.72, 0.52) * (1.0 - u.timeNightGolden.y * 0.80) + u.sunColor.xyz * (0.18 + 0.24 * backLit);
    float3 col = mix(mistShadow, mistLit, clamp(sideSun * 0.65 + backLit * 0.55, 0.0, 1.0));

    col += u.sunColor.xyz * (droplets * (0.32 + 0.58 * backLit) * (1.0 - u.timeNightGolden.y * 0.85));
    col = clamp(col, 0.0, 8.0);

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
    float t    = u.timeNightGolden.x;
    float kind = in.localPosAndKind.w;
    o.kind = kind;

    if (kind < 2.0) {
        // kind == 1.0: 金门桥面双向行驶微车流光点（z ∈ [-580, +1880]，车速约 22 m/s ≈ 80 km/h）
        float laneX   = in.localPosAndKind.x;
        float baseY   = in.localPosAndKind.y;
        float phase0  = in.localPosAndKind.z;
        float2 qUV    = in.params.xy;
        float dirSpd  = in.params.z; // > 0 向北(红尾灯), < 0 向南(暖白前大灯)
        float seed    = in.params.w;

        float spanLen = 2460.0;
        float prog    = fract(phase0 + t * (dirSpd * 21.5 / spanLen));
        float zCar    = -580.0 + prog * spanLen;

        // 面向相机的微光晕 Billboard
        float3 center = float3(laneX, baseY, zCar);
        float3 toCam  = normalize(u.camPos.xyz - center);
        float3 rgt    = normalize(cross(float3(0.0, 1.0, 0.0), toCam));
        float3 upV    = cross(toCam, rgt);
        float  sz     = 1.15 + 0.55 * u.timeNightGolden.y;
        float3 wp     = center + rgt * (qUV.x * sz * 1.35) + upV * (qUV.y * sz * 0.85);

        o.pos = u.viewProj * float4(wp, 1.0);
        o.uv = qUV;
        o.dirOrLayer = dirSpd;
        o.seed = seed;
        o.worldPos = wp;
    } else {
        // kind == 4.0: “Karl the Fog” 太平洋低空平流薄雾层（随西风向东缓缓飘入海峡）
        float3 wp = in.localPosAndKind.xyz;
        wp.x += sin(t * 0.025 + in.params.z * 6.0) * 45.0;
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
                                        depth2d_ms<float> sceneDepthCopy [[texture(0)]]) {
    float t = u.timeNightGolden.x;

    if (in.kind < 2.0) {
        // 桥面微车流：双车灯核 + 柔和光晕（晨昏与夜晚璀璨动人，正午收敛为微弱车窗反光）
        float2 pL = in.uv - float2(-0.32, 0.0);
        float2 pR = in.uv - float2( 0.32, 0.0);
        float glow = exp(-dot(pL, pL) * 9.5) + exp(-dot(pR, pR) * 9.5) + 0.35 * exp(-dot(in.uv, in.uv) * 3.2);
        float visWeight = clamp(0.18 + u.timeNightGolden.z * 0.72 + u.timeNightGolden.y * 1.10, 0.0, 1.2);
        float alpha = clamp(glow * 0.55 * visWeight, 0.0, 0.92);
        if (alpha < 0.01) { discard_fragment(); }

        // 南行面向相机为暖白前照灯，北行远离相机为宝石红尾灯！
        float3 headCol = float3(3.2, 2.6, 1.85);
        float3 tailCol = float3(2.8, 0.28, 0.14);
        float3 col = (in.dirOrLayer < 0.0) ? headCol : tailCol;
        return float4(col * visWeight, alpha);
    } else {
        // “Karl the Fog” 软深度体积感平流薄雾：绝不产生任何几何硬切边！
        uint2 pix = uint2(clamp(in.pos.xy, float2(0.0), u.resAndTan.xy - 1.0));
        float rawD = sceneDepthCopy.read(pix, 0);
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
        float2 fogCoord = float2(in.worldPos.x * 0.0022 - t * 0.0085 + in.seed, in.worldPos.y * 0.024 + in.seed * 3.1);
        float f1 = gg_fbm(fogCoord);
        float f2 = gg_fbm(fogCoord * 2.6 + float2(-t * 0.012, 0.4));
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

    col *= 0.86;
    float3 aces = clamp((col * (2.51 * col + 0.03)) / (col * (2.43 * col + 0.59) + 0.14), 0.0, 1.0);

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
