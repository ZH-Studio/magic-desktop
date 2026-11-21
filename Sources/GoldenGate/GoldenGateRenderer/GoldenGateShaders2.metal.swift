// GoldenGate MSL 着色器源 Part 2：3D 海洋（Gerstner 频散 + 深度重建浅滩碎浪）
// + 多级泛光 + ACES 电影合成。与 Part 1 拼接为单一 library。

enum GGShaderSource2 {
    static let part2 = """

// MARK: - 海洋：Gerstner 频散波系

constant float2 GG_WAVE_DIRS[5] = {
    float2(0.83, 0.55), float2(-0.30, 0.95), float2(0.55, -0.50),
    float2(-0.62, -0.78), float2(0.95, 0.30)
};
constant float GG_WAVE_LEN[5]  = { 52.0, 31.0, 17.0, 9.0, 4.6 };
constant float GG_WAVE_AMP[5]  = { 0.85, 0.42, 0.20, 0.10, 0.05 };

float gg_oceanHeight(float2 xz, float t, float detailW) {
    float y = 0.0;
    for (int i = 0; i < 5; i++) {
        float amp = GG_WAVE_AMP[i] * (i >= 3 ? detailW : 1.0);
        float k = 6.28318 / GG_WAVE_LEN[i];
        float w = sqrt(9.81 * k);
        float phase = dot(GG_WAVE_DIRS[i] * k, xz) - w * t + float(i) * 1.7;
        y += amp * sin(phase);
    }
    // 拍岸波群包络（浪成组来去）
    y *= 0.70 + 0.45 * gg_noise(xz * 0.028 + t * 0.05);
    return y;
}

struct OceanVOut {
    float4 pos [[position]];
    float3 worldPos;
    float  detailWeight;
};

vertex OceanVOut gg_ocean_vertex(GGOceanVertexIn in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    OceanVOut o;
    float t = u.timeNightGolden.x;
    float dW = in.detailWeight;
    float2 xz = in.worldXZ;
    // Gerstner 水平位移（主涌浪）：向波谷收拢
    float2 horiz = float2(0.0);
    {
        float k = 6.28318 / GG_WAVE_LEN[0];
        float w = sqrt(9.81 * k);
        float phase = dot(GG_WAVE_DIRS[0] * k, xz) - w * t;
        horiz = GG_WAVE_DIRS[0] * GG_WAVE_AMP[0] * 0.35 * cos(phase);
    }
    float y = gg_oceanHeight(xz, t, dW);
    float3 world = float3(xz.x + horiz.x, y, xz.y + horiz.y);
    o.worldPos = world;
    o.detailWeight = dW;
    o.pos = u.viewProj * float4(world, 1.0);
    return o;
}

fragment float4 gg_ocean_fragment(OceanVOut in [[stage_in]],
                                  constant GGFrameUniforms &u [[buffer(0)]],
                                  texture2d<float> sceneDepth [[texture(0)]],
                                  texture2d<float> foamLace   [[texture(1)]],
                                  sampler smp [[sampler(0)]]) {
    // NDC/纹理 UV 换算：[[position]].y 在纹理行 R 处 = h-R → 纹理 uv.y = 1 - pos.y/h
    float2 uvScr = in.pos.xy / u.resAndTan.xy;
    float2 texUV = float2(uvScr.x, 1.0 - uvScr.y);
    // 1) 重建地形世界坐标（opaque pass 深度）→ 水深与遮挡
    float d = sceneDepth.sample(smp, texUV).r;
    float4 clip = float4(texUV * 2.0 - 1.0, d, 1.0);
    float4 terrainWP4 = u.invViewProj * clip;
    float3 terrainWP = terrainWP4.xyz / max(terrainWP4.w, 1e-5);
    float distTerrain = length(terrainWP - u.camPos.xyz);
    float distWater = length(in.worldPos - u.camPos.xyz);
    if (distTerrain < distWater - 0.35) { discard_fragment(); }   // 地形在水面之前：遮挡（悬崖/礁石/桥）

    float waterDepth = max(in.worldPos.y - terrainWP.y, 0.0);

    // 2) 法线：屏幕空间导数 + 高频涟漪扰动
    float3 n = normalize(cross(dfdy(in.worldPos), dfdx(in.worldPos)));
    if (n.y < 0) { n = -n; }
    float t = u.timeNightGolden.x;
    if (in.detailWeight > 0.01) {
        float2 rp = in.worldPos.xz * 1.4 + float2(t * 0.9, -t * 0.7);
        float r1 = gg_noise(rp) - 0.5;
        float r2 = gg_noise(rp * 1.7 + 5.2) - 0.5;
        n = normalize(n + float3(r1, 0.0, r2) * 0.28 * in.detailWeight);
    }
    float3 v = normalize(u.camPos.xyz - in.worldPos);

    // 3) 菲涅尔天空反射（共享物理天空函数；粗糙海面反射率压至 0.45——实拍平均 0.36）
    float3 reflDir = reflect(-v, n);
    if (reflDir.y < 0.02) { reflDir.y = 0.02; reflDir = normalize(reflDir); }
    float3 skyRefl = gg_skyColor(reflDir, u) * 0.58;
    float fresnel = 0.022 + 0.978 * pow(1.0 - max(dot(-v, n), 0.0), 5.0);

    // 4) 水体吸收：浅滩透见暖沙底 → 深水墨青蓝
    float shallow = exp(-waterDepth * 0.85);
    float3 deepCol = float3(0.014, 0.034, 0.048) + u.ambientSky.xyz * 0.04;
    float3 shallowCol = float3(0.24, 0.20, 0.14) * (0.4 + 0.6 * u.timeNightGolden.z);
    float3 bodyCol = mix(deepCol, shallowCol, shallow * 0.85);

    float3 col = mix(bodyCol, skyRefl, clamp(fresnel * 0.72, 0.0, 1.0));

    // 5) 太阳粼光（距离自适应粗糙度：远处镜面拉宽成金色光路）
    float dist = distWater;
    float specPow = mix(700.0, 90.0, smoothstep(80.0, 1200.0, dist));
    float3 h = normalize(u.sunDirAndEl.xyz + v);
    float nh = max(dot(n, h), 0.0);
    float glitter = pow(nh, specPow) * 1.3 + pow(nh, specPow * 0.22) * 0.30;
    float spark = gg_noise(in.worldPos.xz * 0.55 + t * 0.9) * gg_noise(in.worldPos.xz * 0.23 - t * 0.45);
    col += u.sunColor.xyz * glitter * (0.10 + 1.1 * spark) * (1.0 - u.timeNightGolden.y);

    // 6) 波峰暖金次表面透射
    float crest = smoothstep(0.15, 0.65, in.worldPos.y);
    col += float3(0.10, 0.16, 0.13) * crest * u.timeNightGolden.z * 0.8;

    // 7) 碎浪与退潮网状白沫
    float wavePhase = gg_noise(in.worldPos.xz * 0.028 + t * 0.05);
    float shoreBand = 1.0 - smoothstep(0.25, 2.6, waterDepth);
    float crestFoam = smoothstep(0.42, 0.78, in.worldPos.y * 0.8 + wavePhase * 0.3);
    float foamMask = clamp(shoreBand * (0.55 + 0.45 * wavePhase) + crestFoam * shoreBand * 0.8, 0.0, 1.0);
    if (foamMask > 0.01) {
        float4 lace = foamLace.sample(smp, in.worldPos.xz * 0.055 + float2(t * 0.015, -t * 0.03));
        float laceNet = lace.g * 0.7 + lace.r * 0.5 + lace.b * 0.25;
        float foamTex = laceNet * (0.45 + 0.55 * lace.a);
        // 拍岸脉冲（浪成组推进）
        float pulse = 0.6 + 0.4 * sin(t * 0.55 + in.worldPos.x * 0.02);
        float foamAmt = foamMask * foamTex * (0.55 + 0.45 * pulse);
        float3 foamCol = mix(float3(0.62, 0.60, 0.56), u.sunColor.xyz * 0.5, 0.35 * u.timeNightGolden.z);
        col = mix(col, foamCol, clamp(foamAmt, 0.0, 0.92));
    }

    // 水面透明度：浅滩透见湿沙
    float alpha = mix(1.0, 0.55, shallow * smoothstep(0.1, 1.2, waterDepth) * 0.0 + shallow * 0.0);
    alpha = mix(0.62, 1.0, smoothstep(0.0, 1.8, waterDepth));
    // 夜景压暗
    col *= (1.0 - u.timeNightGolden.y * 0.72);
    return float4(col, alpha);
}

// MARK: - 全屏工具顶点（泛光/合成通道共用）

struct FSOut {
    float4 pos [[position]];
    float2 uv;
};

vertex FSOut gg_fs_vertex(uint vid [[vertex_id]]) {
    float2 quad[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    float2 p = quad[vid];
    FSOut o;
    o.pos = float4(p, 0.0, 1.0);
    o.uv = p * 0.5 + 0.5;
    return o;
}

// MARK: - 泛光链（亮部提取 → 3 级降采样模糊）

fragment float4 gg_bright_fragment(FSOut in [[stage_in]],
                                   texture2d<float> scene [[texture(0)]],
                                   sampler smp [[sampler(0)]]) {
    float3 c = scene.sample(smp, in.uv).rgb;
    float br = max(c.r, max(c.g, c.b));
    float w = smoothstep(1.35, 1.9, br);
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

// MARK: - ACES 电影级合成输出

fragment float4 gg_composite_fragment(FSOut in [[stage_in]],
                                      texture2d<float> scene [[texture(0)]],
                                      texture2d<float> bloom0 [[texture(1)]],
                                      texture2d<float> bloom1 [[texture(2)]],
                                      texture2d<float> bloom2 [[texture(3)]],
                                      sampler smp [[sampler(0)]],
                                      constant GGFrameUniforms &u [[buffer(0)]]) {
    float2 uv = in.uv;
    float3 col = scene.sample(smp, uv).rgb;
    // 热浪折射（地平线带内的时变扰动）
    float band = exp(-abs(uv.y - 0.525) * 70.0);
    uv.x += (gg_noise(uv * float2(180.0, 110.0) + u.timeNightGolden.x * 1.9) - 0.5) * 0.003 * band;
    uv.y += (gg_noise(uv * float2(160.0, 90.0) - u.timeNightGolden.x * 1.5) - 0.5) * 0.0022 * band;
    col = scene.sample(smp, uv).rgb;
    // 径向色差（极轻）
    float2 ca = (uv - 0.5) * 0.0014;
    col.r = scene.sample(smp, uv + ca).r;
    col.b = scene.sample(smp, uv - ca).b;

    // 多级泛光（暖色 halation）——只保留 HDR 高光（太阳核/粼光峰/航标灯）的柔晕
    float3 bl = bloom0.sample(smp, uv).rgb * 0.38
              + bloom1.sample(smp, uv).rgb * 0.30
              + bloom2.sample(smp, uv).rgb * 0.22;
    col += bl * float3(1.0, 0.93, 0.82) * 0.48;

    // 曝光 + ACES
    col *= 0.84;
    col = (col * (2.51 * col + 0.03)) / (col * (2.43 * col + 0.59) + 0.14);
    // 高光柔顺去饱和
    float lum = dot(col, float3(0.299, 0.587, 0.114));
    col = mix(col, float3(lum), smoothstep(0.65, 1.0, lum) * 0.32);
    // 冷阴影提升 + 暖高光（电影调色）
    col = col * float3(1.03, 1.0, 0.97) + float3(0.010, 0.012, 0.018) * (1.0 - lum);

    // 镜头暗角 + 亮度相关颗粒 + 防色带抖动
    float vig = 1.0 - 0.20 * pow(length(uv - 0.5) * 1.38, 2.3);
    col *= vig;
    float g = fract(sin(dot(in.pos.xy + u.timeNightGolden.x, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    col += g * (0.006 + 0.010 * (1.0 - lum));
    col += (fract(sin(dot(in.pos.xy * 1.7, float2(127.1, 311.7))) * 43758.5453) - 0.5) / 255.0 * 2.0;
    return float4(clamp(col, 0.0, 1.0), 1.0);
}
"""
}
