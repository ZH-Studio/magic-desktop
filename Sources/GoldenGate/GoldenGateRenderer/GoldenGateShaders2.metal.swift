// GoldenGate MSL 着色器源 Part 2：真实海湾细密风浪 + 浅滩变陡卷浪 + 深度驱动礁石飞沫/退潮气泡网纹 + 正向 HDR 泛光与 ACES 电影合成。

enum GGShaderSource2 {
    static let part2 = """

// MARK: - 海洋：太平洋向岸涌浪 + 金门海湾细密风浪谱

// 解析近似岸距，用于顶点阶段的浅水浪高抬升（Shoaling）
float gg_approxWaterDepth(float2 xz) {
    float shoreX = -106.2 + 0.345 * (xz.y + 748.0) + 3.2 * sin((xz.y + 750.0) * 0.022);
    float s = (xz.x - shoreX) * 0.94;
    if (s >= 0.0) { return max(0.0, -s * 0.042); }
    return min(12.0, -s * 0.048 + smoothstep(45.0, 180.0, -s) * 9.5);
}

// 非对称破浪波形（波峰尖峭前倾、波谷平缓宽阔）
float gg_trochoidWave(float phase, float sharpness) {
    float s = sin(phase);
    float c = cos(phase);
    return s + sharpness * (c * s);
}

float3 gg_oceanDisplacement(float2 xz, float t, float detailW) {
    float depthEst = gg_approxWaterDepth(xz);
    // 浅滩涌浪放大系数（水深 0.4m..3.0m 处波浪隆起成拍岸卷浪，外海平缓细腻）
    float shoal = smoothstep(0.05, 0.65, depthEst) * (1.0 - smoothstep(1.8, 6.5, depthEst));
    float deepAtten = clamp(depthEst / 0.35, 0.0, 1.0);

    float y = 0.0;
    float2 dispXZ = float2(0.0);

    // 1. 主向岸拍滩涌浪系（朝向东北偏东 Marshall's Beach 海岸，波长 18m / 11m，驱动层层推进的近景碎浪！）
    float2 dirSwell1 = normalize(float2(0.91, 0.41));
    float2 dirSwell2 = normalize(float2(0.82, 0.57));
    // 加入沿波峰线的自然弯曲相位扰动，消除生硬直线感
    float warp = gg_fbm(xz * 0.035 + float2(0.0, t * 0.04)) * 2.2;

    float k1 = 6.2831853 / 17.5;
    float w1 = 2.15;
    float ph1 = dot(dirSwell1, xz) * k1 - w1 * t + warp;
    float a1  = (0.14 + 0.28 * shoal) * deepAtten;
    y += a1 * gg_trochoidWave(ph1, 0.38 + 0.25 * shoal);
    dispXZ += dirSwell1 * (a1 * 0.42 * cos(ph1));

    float k2 = 6.2831853 / 10.5;
    float w2 = 2.75;
    float ph2 = dot(dirSwell2, xz) * k2 - w2 * t - warp * 0.7 + 1.9;
    float a2  = (0.08 + 0.16 * shoal) * deepAtten * (0.4 + 0.6 * detailW);
    y += a2 * gg_trochoidWave(ph2, 0.32);
    dispXZ += dirSwell2 * (a2 * 0.35 * cos(ph2));

    // 2. 中尺度海湾交叉风浪（波长 5.8m / 3.4m）
    if (detailW > 0.05) {
        float2 d3 = normalize(float2(0.58, 0.81));
        float2 d4 = normalize(float2(0.95, -0.31));
        float ph3 = dot(d3, xz) * (6.2831853 / 5.8) - 3.6 * t + 0.7;
        float ph4 = dot(d4, xz) * (6.2831853 / 3.4) - 4.7 * t + 2.4;
        y += (0.045 * sin(ph3) + 0.026 * sin(ph4)) * detailW * deepAtten;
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

vertex OceanVOut gg_ocean_vertex(GGOceanVertexIn in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    OceanVOut o;
    float t = u.timeNightGolden.x;
    float dW = in.detailWeight;
    float2 xz = in.worldXZ;

    // 有限差分求精确几何波浪法线与波峰陡度（消除片元 dfdx 方块感，曲面丝滑！）
    float eps = mix(1.4, 0.28, dW);
    float3 p0 = gg_oceanDisplacement(xz, t, dW);
    float3 px = gg_oceanDisplacement(xz + float2(eps, 0.0), t, dW);
    float3 pz = gg_oceanDisplacement(xz + float2(0.0, eps), t, dW);
    float3 n  = normalize(cross(pz - p0, px - p0));
    if (n.y < 0.0) { n = -n; }

    o.worldPos = p0;
    o.waveNormal = n;
    o.detailWeight = dW;
    // 波峰卷浪判据：高度高且迎岸前坡陡峭
    o.breakerCrest = clamp((p0.y - 0.06) * 2.6 + max(-n.x, 0.0) * 0.85, 0.0, 1.0);
    o.pos = u.viewProj * float4(p0, 1.0);
    return o;
}

fragment float4 gg_ocean_fragment(OceanVOut in [[stage_in]],
                                  constant GGFrameUniforms &u [[buffer(0)]],
                                  depth2d<float> sceneDepthCopy [[texture(0)]],
                                  texture2d<float> foamLace     [[texture(1)]],
                                  sampler smp [[sampler(0)]]) {
    // 1. 从只读深度快照精确重建海底/水下礁石世界坐标（Metal 窗口坐标原点在左上角，texUV = pos.xy / res）
    float2 texUV = in.pos.xy / u.resAndTan.xy;
    constexpr sampler depthSmp(coord::normalized, address::clamp_to_edge, filter::nearest);
    float rawDepth = sceneDepthCopy.sample(depthSmp, texUV);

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

    // 2. 多频细密海面波纹法线（决定远中景真实绵密的太平洋海面质感！）
    float3 n = normalize(in.waveNormal);
    // 距离自适应法线滤波（近处保留高频细碎涟漪，远处自动收敛为细腻微粗糙度，杜绝噪点与塑料大波！）
    float midFade  = exp(-dist * 0.0022);
    float nearFade = exp(-dist * 0.010);

    float2 uv1 = in.worldPos.xz * 0.42 + float2(-t * 0.28, -t * 0.16);
    float2 uv2 = in.worldPos.xz * 1.35 + float2(-t * 0.45,  t * 0.24);
    float2 uv3 = in.worldPos.xz * 3.80 + float2( t * 0.32, -t * 0.52);

    float h1x = gg_noise(uv1 + float2(0.15, 0.0)) - gg_noise(uv1 - float2(0.15, 0.0));
    float h1z = gg_noise(uv1 + float2(0.0, 0.15)) - gg_noise(uv1 - float2(0.0, 0.15));
    float h2x = gg_noise(uv2 + float2(0.20, 0.0)) - gg_noise(uv2 - float2(0.20, 0.0));
    float h2z = gg_noise(uv2 + float2(0.0, 0.20)) - gg_noise(uv2 - float2(0.0, 0.20));
    float h3x = gg_noise(uv3 + float2(0.25, 0.0)) - gg_noise(uv3 - float2(0.25, 0.0));
    float h3z = gg_noise(uv3 + float2(0.0, 0.25)) - gg_noise(uv3 - float2(0.0, 0.25));

    float2 rippleSlope = float2(h1x, h1z) * (0.26 * midFade)
                       + float2(h2x, h2z) * (0.19 * midFade)
                       + float2(h3x, h3z) * (0.14 * nearFade);
    n = normalize(n + float3(rippleSlope.x, 0.0, rippleSlope.y));

    // 3. 物理粗糙微面元菲涅尔反射：向上偏移有效反射仰角，使中右部海面真实映出上方深邃钢蓝天顶，左侧映出琥珀夕阳！
    float cosV = clamp(dot(n, v), 0.0, 1.0);
    float3 reflDir = reflect(-v, n);
    float azView = atan2(-v.x, -v.z);
    float eastCoolBoost = smoothstep(-0.32, 0.12, azView);
    reflDir.y = clamp(abs(reflDir.y) * 0.75 + 0.06 + 0.22 * eastCoolBoost * (1.0 - cosV * 0.5), 0.03, 0.92);
    reflDir = normalize(reflDir);
    float3 skyRefl = gg_skyColor(reflDir, u);

    // Marin 远山与金门大桥在水面上的柔和真实倒影
    float azRefl = atan2(reflDir.x, reflDir.z);
    if (azRefl > -0.78 && azRefl < 0.04 && dist > 160.0) {
        float hillMask = smoothstep(160.0, 520.0, dist) * smoothstep(-0.78, -0.52, azRefl) * (1.0 - smoothstep(-0.08, 0.05, azRefl));
        float3 darkHillRefl = mix(u.hazeCool.xyz * 0.30, u.hazeWarm.xyz * 0.36, smoothstep(-0.08, -0.62, azRefl));
        skyRefl = mix(skyRefl, darkHillRefl, hillMask * 0.48);
    }
    if (in.worldPos.x > -108.0 && in.worldPos.z > -720.0 && in.worldPos.z < -340.0) {
        float towerRefl = exp(-pow((azView - 0.09) / 0.10, 2.0)) * smoothstep(25.0, 120.0, dist);
        skyRefl = mix(skyRefl, float3(0.65, 0.19, 0.06) * (0.3 + 0.7 * u.timeNightGolden.z), towerRefl * 0.42);
    }

    float fresnel = 0.03 + 0.97 * pow(1.0 - cosV, 4.2);

    // 4. 水体固有色：清冽深邃的太平洋青蓝水体（杜绝浑黄泥沙感！）+ 浪尖琥珀金透光（SSS）
    float shallowFactor = exp(-waterDepth * 1.45);
    float3 deepWater    = float3(0.010, 0.032, 0.056) + u.ambientSky.xyz * 0.05;
    float3 shoalTurq    = float3(0.022, 0.072, 0.095) + u.ambientSky.xyz * 0.08;
    float3 sandBed      = float3(0.14, 0.11, 0.09) * (0.4 + 0.6 * u.timeNightGolden.z);
    float3 waterBody    = mix(mix(deepWater, shoalTurq, exp(-waterDepth * 0.45)), sandBed, shallowFactor * 0.22);

    // 夕阳穿透薄浪尖的琥珀金-翠绿次表面散射
    float backSun = pow(clamp(dot(-v, u.sunDirAndEl.xyz), 0.0, 1.0), 2.2);
    float waveThin = clamp(in.breakerCrest * (0.45 + 0.55 * exp(-waterDepth * 0.7)), 0.0, 1.0);
    waterBody += float3(0.36, 0.22, 0.08) * waveThin * (0.35 + 0.65 * backSun) * u.timeNightGolden.z;

    float3 col = mix(waterBody, skyRefl * 0.80, clamp(fresnel * 0.86, 0.0, 0.93));

    // 5. 夕阳海面碎钻高光路（左侧金橙粼光，随距离做各向异性粗糙度展宽）
    float3 sunDir = u.sunDirAndEl.xyz;
    float3 hVec = normalize(sunDir + v + float3(0.0, 0.035, 0.0));
    float nh = max(dot(n, hVec), 0.0);
    float specExpCore = mix(520.0, 110.0, smoothstep(40.0, 900.0, dist));
    float specExpWide = mix(55.0,  22.0,  smoothstep(40.0, 900.0, dist));
    float sparkle = 0.35 + 0.95 * gg_noise(in.worldPos.xz * 1.9 + float2(-t * 1.1, t * 0.8));
    float sunSpec = pow(nh, specExpCore) * 1.45 * sparkle + pow(nh, specExpWide) * 0.16;
    col += u.sunColor.xyz * sunSpec * (1.0 - u.timeNightGolden.y * 0.92);

    // 6. 丰沛生动的近景翻滚白浪与退潮气泡丝网（精准还原 Apple 原片近景礁石间层层涌动的白沫网纹！）：
    float2 foamUV1 = in.worldPos.xz * 0.26 + float2(-t * 0.055, -t * 0.025);
    float2 foamUV2 = in.worldPos.xz * 0.78 + float2( t * 0.032, -t * 0.042);
    float4 lace1 = foamLace.sample(smp, foamUV1);
    float4 lace2 = foamLace.sample(smp, foamUV2);
    float breakup = gg_fbm(in.worldPos.xz * 0.45 + float2(-t * 0.14, t * 0.07));

    // 清晰锐利的 Voronoi 气泡丝网与浓密翻滚浪花核
    float rawWeb     = lace1.g * 0.78 + lace2.g * 0.62;
    float crispLace  = smoothstep(0.24, 0.74, rawWeb) * (0.55 + 0.45 * lace2.b);
    float billowCore = smoothstep(0.32, 0.78, lace1.r * 0.68 + breakup * 0.58);

    // (a) 礁石根部与海岸水线激浪泡沫（水深 < 0.45m 处海水撞击礁石泛起雪白浪沫！）
    float contactWave = 0.62 + 0.38 * sin(t * 2.3 - in.worldPos.x * 0.42 + breakup * 4.5);
    float contactFoam = (1.0 - smoothstep(0.02, 0.46, waterDepth)) * contactWave * (crispLace * 0.70 + billowCore * 0.75);

    // (b) 浅滩层层推进的破碎白浪脊（水深 0.06..2.2m 处波峰前坡翻起立体白浪头！）
    float surfZone    = smoothstep(0.04, 0.22, waterDepth) * (1.0 - smoothstep(1.35, 2.55, waterDepth));
    float crestLip    = smoothstep(0.26, 0.68, in.breakerCrest + (breakup - 0.46) * 0.42);
    float breakerFoam = surfZone * crestLip * (0.45 * crispLace + 0.88 * billowCore);

    // (c) 近景礁石间宽幅退潮气泡网纹（dist < 75m 浅滩水面上铺开层次丰富的网状泡沫丝缕！）
    float swashZone   = (1.0 - smoothstep(0.45, 2.35, waterDepth)) * exp(-dist * 0.013);
    float boreBands   = 0.52 + 0.48 * sin(in.worldPos.x * 0.46 + in.worldPos.z * 0.18 - t * 1.55 + breakup * 4.2);
    float swashLace   = swashZone * (crispLace * 0.85 + billowCore * 0.35) * boreBands * smoothstep(0.14, 0.54, breakup + 0.35 * in.breakerCrest);

    float totalFoam = clamp(max(max(contactFoam * 1.05, breakerFoam * 1.15), swashLace * 0.95), 0.0, 0.96);

    if (totalFoam > 0.01) {
        // 浪花立体阴阳双色照明：迎向左侧夕阳的泡沫受光面呈温暖香槟金白，背阴凹陷处呈清冷天光冰蓝灰！
        float2 fGrad = float2(lace2.r - lace1.g, lace2.g - lace1.r);
        float3 foamN = normalize(n + float3(fGrad.x * 0.90, 0.26, fGrad.y * 0.90));
        float foamSun = clamp(dot(foamN, sunDir) * 0.80 + 0.24, 0.0, 1.0);
        float3 foamShadowCol = u.ambientSky.xyz * 2.15 + float3(0.18, 0.23, 0.32);
        float3 foamLitCol    = float3(1.05, 0.82, 0.58) * (0.45 + 0.55 * u.timeNightGolden.z) + u.sunColor.xyz * 0.16;
        float3 foamColor     = mix(foamShadowCol, foamLitCol, pow(foamSun, 1.15)) * (1.0 - u.timeNightGolden.y * 0.82);
        col = mix(col, foamColor, totalFoam);
    }

    // 远海平线轻雾融合
    float horizonFog = 1.0 - exp(-max(dist - 350.0, 0.0) * 0.00038);
    float3 seaHaze   = gg_skyColor(normalize(float3(-v.x, 0.012, -v.z)), u);
    col = mix(col, seaHaze, clamp(horizonFog * 0.72, 0.0, 0.85));

    // 水岸极浅边缘平滑羽化到湿润镜面沙滩（0..8cm 柔滑过渡，无硬切线）
    float edgeAlpha = clamp(waterDepth / 0.07 + totalFoam * 0.85, 0.0, 1.0);
    return float4(col, edgeAlpha);
}

// MARK: - 全屏后处理顶点（严格遵循 Metal 纹理顶左原点：ndc.y=+1 对应 uv.y=0！）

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

// MARK: - HDR 泛光链

fragment float4 gg_bright_fragment(FSOut in [[stage_in]],
                                   texture2d<float> scene [[texture(0)]],
                                   sampler smp [[sampler(0)]]) {
    float3 c = scene.sample(smp, in.uv).rgb;
    float br = max(c.r, max(c.g, c.b));
    float w = smoothstep(1.15, 2.20, br);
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

// MARK: - ACES Filmic 电影级色调映射与最终 sRGB 伽马校正输出

fragment float4 gg_composite_fragment(FSOut in [[stage_in]],
                                      texture2d<float> scene [[texture(0)]],
                                      texture2d<float> bloom0 [[texture(1)]],
                                      texture2d<float> bloom1 [[texture(2)]],
                                      texture2d<float> bloom2 [[texture(3)]],
                                      sampler smp [[sampler(0)]],
                                      constant GGFrameUniforms &u [[buffer(0)]]) {
    float2 uv = in.uv;
    float3 col = scene.sample(smp, uv).rgb;

    // 柔和暖色电影镜头泛光（Halation）
    float3 bl = bloom0.sample(smp, uv).rgb * 0.30
              + bloom1.sample(smp, uv).rgb * 0.26
              + bloom2.sample(smp, uv).rgb * 0.22;
    col += bl * float3(1.05, 0.88, 0.72) * 0.42;

    // 曝光与 ACES Filmic 电影级浓色调响应（精确校准 Apple 原片黑位、暖金高光与深蓝天顶对比度！）
    col *= 0.86;
    float3 aces = clamp((col * (2.51 * col + 0.03)) / (col * (2.43 * col + 0.59) + 0.14), 0.0, 1.0);

    // 胶片对比度伽马与冷暖分离调色（1/1.75 赋予通透暗部同时保住深邃暮蓝饱和度，避免 1/2.4 泛白发灰！）
    float3 srgb = pow(max(aces, 0.0), float3(1.0 / 1.75));
    float lum = dot(srgb, float3(0.299, 0.587, 0.114));
    // 适度提升色彩饱和度与暗部冷调电影感
    srgb = mix(float3(lum), srgb, 1.14);
    srgb += float3(-0.006, 0.002, 0.014) * (1.0 - lum) * 0.8;

    // 极轻光学暗角与 8-bit 防色带抖动
    float vig = 1.0 - 0.14 * pow(length((uv - 0.5) * float2(1.25, 1.15)), 2.4);
    srgb *= vig;
    float dither = (fract(sin(dot(in.pos.xy, float2(12.9898, 78.233))) * 43758.5453) - 0.5) / 255.0;
    srgb = clamp(srgb + dither, 0.0, 1.0);

    return float4(srgb, 1.0);
}
"""
}
