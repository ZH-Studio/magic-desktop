// GoldenGate MSL 着色器源 Part 1：全天候瑞利/米氏散射天空 + 潮汐联动的海岸礁石/鹅卵石滩/湿沙/精密钢桥 PBR 通道。

enum GGShaderSource {
    static let part1 = """
#include <metal_stdlib>
using namespace metal;

struct GGFrameUniforms {
    float4x4 viewProj;
    float4x4 invViewProj;
    float4x4 lightViewProj; // 2048² 太阳平行光正交阴影投影矩阵
    float4 camPos;
    float4 camFwd;
    float4 camRight;
    float4 camUp;
    float4 resAndTan;       // res.x, res.y, tanHalfFovY, aspect
    float4 timeNightGolden; // x=waveTime, y=nightFactor, z=goldenFactor, w=tideHeight
    float4 sunDirAndEl;     // xyz=sunDir, w=tideEnergy
    float4 sdfBounds;       // minX, maxX, minZ, maxZ（海岸礁石 2D SDF 范围）
    float4 sunColor;
    float4 skyZenithWest;
    float4 skyZenithEast;
    float4 skyHorizonWest;
    float4 skyHorizonEast;
    float4 hazeWarm;
    float4 hazeCool;
    float4 ambientSky;
};

struct GGVertexIn {
    float3 position   [[attribute(0)]];
    float3 normal     [[attribute(1)]];
    float2 uv         [[attribute(2)]];
    float  materialID [[attribute(3)]];
    float  ao         [[attribute(4)]];
};

struct GGOceanVertexIn {
    float2 worldXZ      [[attribute(0)]];
    float  detailWeight [[attribute(1)]];
    float  pad          [[attribute(2)]];
};

struct GGSplashVertexIn {
    float4 anchorAndScale [[attribute(0)]]; // xyz=anchor, w=scale
    float4 uvAndParams    [[attribute(1)]]; // x=u(-1..1), y=v(0..1), z=azimuth, w=seed
};

struct GGActorVertexIn {
    float4 localPosAndKind [[attribute(0)]]; // xyz=localPos, w=actorKind
    float4 params          [[attribute(1)]]; // custom params
};

// 5-tap 柔和太阳平行光阴影贴图采样（近中景 2048² 高精度投影，边界处平滑淡出无硬切！）
float gg_sampleShadow(float3 worldPos, float3 normal, constant GGFrameUniforms &u, depth2d<float> shadowMap) {
    float3 sunDir = normalize(u.sunDirAndEl.xyz);
    // 沿表面法线与光线微偏移消除低角度自阴影条纹（Shadow Acne）
    float ndl = clamp(dot(normal, sunDir), 0.0, 1.0);
    float3 biasedPos = worldPos + normal * (0.14 + 0.22 * (1.0 - ndl)) + sunDir * 0.08;
    float4 lClip = u.lightViewProj * float4(biasedPos, 1.0);
    float3 lNDC  = lClip.xyz / max(lClip.w, 1e-5);
    float2 suv   = float2(lNDC.x * 0.5 + 0.5, 0.5 - lNDC.y * 0.5);

    // 超出阴影正交盒边界时平滑过渡到 1.0
    float edgeFade = smoothstep(0.0, 0.08, suv.x) * (1.0 - smoothstep(0.92, 1.0, suv.x))
                   * smoothstep(0.0, 0.08, suv.y) * (1.0 - smoothstep(0.92, 1.0, suv.y))
                   * step(0.001, lNDC.z) * step(lNDC.z, 0.999);
    if (edgeFade <= 0.001) { return 1.0; }

    constexpr sampler shSmp(coord::normalized, address::clamp_to_edge, filter::nearest);
    float texel = 1.0 / 2048.0;
    float2 offsets[5] = {
        float2(0.0, 0.0),
        float2(-0.85, -0.35) * texel,
        float2( 0.85,  0.35) * texel,
        float2(-0.35,  0.85) * texel,
        float2( 0.35, -0.85) * texel
    };
    float lit = 0.0;
    for (int i = 0; i < 5; i++) {
        float sd = shadowMap.sample(shSmp, suv + offsets[i]);
        lit += (lNDC.z <= sd + 0.0008) ? 1.0 : 0.0;
    }
    lit *= 0.2;
    return mix(1.0, lit, edgeFade * (1.0 - u.timeNightGolden.y * 0.65));
}

vertex float4 gg_shadow_vertex(GGVertexIn in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    return u.lightViewProj * float4(in.position, 1.0);
}

float gg_hash(float2 p) {
    return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453123);
}

float gg_noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(gg_hash(i), gg_hash(i + float2(1, 0)), f.x),
               mix(gg_hash(i + float2(0, 1)), gg_hash(i + float2(1, 1)), f.x), f.y);
}

float gg_fbm(float2 p) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) {
        v += a * gg_noise(p);
        p = p * 2.03 + float2(7.7, 13.1);
        a *= 0.5;
    }
    return v;
}

// 全天候物理大气散射：自动适配西侧日落、东侧日出、正午晴空与繁星月夜
float3 gg_skyColor(float3 rayDir, constant GGFrameUniforms &u) {
    float el = max(rayDir.y, -0.02);
    // 东西插值权重：westWeight = 1 对应正西 (-X)，0 对应正东 (+X)
    float westWeight = clamp(0.5 - 0.5 * rayDir.x, 0.0, 1.0);

    float3 zenith  = mix(u.skyZenithEast.xyz,  u.skyZenithWest.xyz,  smoothstep(0.15, 0.85, westWeight));
    float3 horizon = mix(u.skyHorizonEast.xyz, u.skyHorizonWest.xyz, smoothstep(0.08, 0.92, westWeight));

    float hCurve = pow(clamp(el / 0.45, 0.0, 1.0), 0.60);
    float3 col = mix(horizon, zenith, hCurve);

    // 太阳（或夜晚月亮）周围的米氏前向散射光晕与太阳圆盘
    float3 sunDir = normalize(u.sunDirAndEl.xyz);
    float cosTheta = max(dot(rayDir, sunDir), 0.0);
    float horizonGlow = exp(-max(el, 0.0) * 15.0) * pow(cosTheta, 3.2);
    col += u.sunColor.xyz * (0.14 * horizonGlow * u.timeNightGolden.z);
    col += u.sunColor.xyz * (0.16 * pow(cosTheta, 8.0) + 0.55 * pow(cosTheta, 48.0) + 2.2 * pow(cosTheta, 520.0));

    // 太阳圆盘本体（当太阳进入视场内如日出或下午时清晰呈现！）
    if (u.timeNightGolden.y < 0.5) {
        float sunDisc = smoothstep(0.99965, 0.99988, cosTheta);
        col += u.sunColor.xyz * 6.0 * sunDisc;
    }
    return col;
}

// MARK: - 天空穹顶通道

struct SkyVOut {
    float4 pos [[position]];
    float3 rayDir;
};

vertex SkyVOut gg_sky_vertex(uint vid [[vertex_id]], constant GGFrameUniforms &u [[buffer(0)]]) {
    float2 quad[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    float2 p = quad[vid];
    SkyVOut o;
    o.pos = float4(p, 0.9999, 1.0);
    float tanHalf = u.resAndTan.z;
    float aspect  = u.resAndTan.w;
    o.rayDir = u.camFwd.xyz + u.camRight.xyz * (p.x * tanHalf * aspect) + u.camUp.xyz * (p.y * tanHalf);
    return o;
}

fragment float4 gg_sky_fragment(SkyVOut in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    float3 rd = normalize(in.rayDir);
    float3 col = gg_skyColor(rd, u);
    // 夜晚模式星空与微弱银河
    if (u.timeNightGolden.y > 0.12 && rd.y > 0.02) {
        float2 sp = rd.xz / (rd.y + 0.35) * 440.0;
        float2 cell = floor(sp);
        float2 f = fract(sp) - 0.5;
        float rnd = gg_hash(cell);
        if (rnd > 0.9935) {
            float d = length(f);
            float star = smoothstep(0.34, 0.02, d) * (0.55 + 0.45 * sin(u.timeNightGolden.x * 2.1 + rnd * 40.0));
            col += float3(0.92, 0.96, 1.08) * star * 2.2 * u.timeNightGolden.y * smoothstep(0.02, 0.20, rd.y);
        }
    }
    return float4(col, 1.0);
}

// MARK: - 不透明 3D PBR 通道（含潮汐水位实时浸湿效果）

struct GGVOut {
    float4 pos [[position]];
    float3 normal;
    float2 uv;
    float  materialID;
    float  ao;
    float3 worldPos;
};

vertex GGVOut gg_opaque_vertex(GGVertexIn in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    GGVOut o;
    o.pos = u.viewProj * float4(in.position, 1.0);
    o.normal = in.normal;
    o.uv = in.uv;
    o.materialID = in.materialID;
    o.ao = in.ao;
    o.worldPos = in.position;
    return o;
}

fragment float4 gg_opaque_fragment(GGVOut in [[stage_in]],
                                   constant GGFrameUniforms &u [[buffer(0)]],
                                   texture2d<float> rockAlbedo   [[texture(0)]],
                                   texture2d<float> rockNormal   [[texture(1)]],
                                   texture2d<float> cobbleAlbedo [[texture(2)]],
                                   texture2d<float> cobbleNormal [[texture(3)]],
                                   texture2d<float> concreteAlb  [[texture(4)]],
                                   depth2d<float>   shadowMap    [[texture(5)]],
                                   sampler smp [[sampler(0)]]) {
    float3 n = in.normal * rsqrt(max(dot(in.normal, in.normal), 1e-8));
    float3 toCamVec = u.camPos.xyz - in.worldPos;
    float dist = sqrt(max(dot(toCamVec, toCamVec), 1e-6));
    float3 v = toCamVec / dist;
    uint mat = uint(floor(in.materialID + 1e-4));
    float rockVar = fract(in.materialID);
    float tideY = u.timeNightGolden.w;
    float t = u.timeNightGolden.x;
    float heightAboveTide = in.worldPos.y - tideY;

    float3 albedo = float3(0.5);
    float roughness = 0.80;
    float specStrength = 0.08;
    float ao = in.ao;

    float cavityShadow = 1.0;

    if (mat == 1) {
        // 金门大桥国际橘风化钢构（对照 4K 图 1：西受光面浓郁鲜橙红，南背光面深沉砖红阴影）
        float weather = gg_fbm(in.uv * 5.5);
        float rivet = 0.94 + 0.10 * sin(in.uv.x * 95.0) * sin(in.uv.y * 95.0);
        float3 ioLit  = float3(0.78, 0.175, 0.050);
        float3 ioAged = float3(0.52, 0.125, 0.040);
        albedo = mix(ioLit, ioAged, weather * 0.42) * rivet;
        roughness = 0.44 + 0.20 * weather;
        specStrength = 0.28;
    } else if (mat == 2) {
        // Art Deco 竖槽混凝土塔墩与大锚碇挡墙
        float4 tex = concreteAlb.sample(smp, in.uv);
        albedo = tex.rgb * float3(1.05, 0.97, 0.87);
        roughness = mix(0.68, 0.94, tex.a);
        // 墩底潮间带盐水浸湿暗带
        float pierWet = 1.0 - smoothstep(0.1, 1.8, heightAboveTide);
        albedo *= mix(1.0, 0.58, pierWet);
        specStrength = mix(0.08, 0.35, pierWet);
    } else if (mat == 3) {
        albedo = float3(0.075, 0.070, 0.072);
        roughness = 0.92;
    } else if (mat == 4) {
        albedo = float3(0.76, 0.20, 0.065);
        roughness = 0.32;
        specStrength = 0.45;
    } else if (mat == 5) {
        float row = floor(in.uv.y * 38.0);
        float colPhase = fract(in.uv.x * 16.0 + row * 0.5);
        float mortar = (colPhase < 0.06 || fract(in.uv.y * 38.0) < 0.08) ? 1.0 : 0.0;
        float3 brick = float3(0.38, 0.135, 0.075) * (0.86 + 0.28 * gg_noise(in.uv * 64.0));
        albedo = mix(brick, float3(0.25, 0.20, 0.16), mortar * 0.68);
        roughness = 0.88;
    } else if (mat == 6) {
        float veg = gg_fbm(in.worldPos.xz * 0.0045);
        albedo = mix(float3(0.055, 0.048, 0.035), float3(0.11, 0.085, 0.052), veg);
        roughness = 0.98;
        specStrength = 0.01;
    } else if (mat == 7) {
        // 4K 实拍级加州金褐细沙滩 + 动态冲滩湿水痕（Swash Run-up）+ 潮汐镜面小水洼（Tide Pools）+ 岸后多色鹅卵石床：
        float sInland = in.uv.x;
        float grainMacro = gg_fbm(in.worldPos.xz * 2.4);
        float grainMed   = gg_fbm(in.worldPos.xz * 9.5);
        float grainMicro = gg_noise(in.worldPos.xz * 55.0);
        // 斑块状鹅卵石簇从水线附近 (0.6m) 即开始与金沙交错穿插（对照 4K 图 6 石沙交织质感！）
        float pebblePatch = (gg_fbm(in.worldPos.xz * 0.45) - 0.46) * 2.6;
        float cobbleMix = smoothstep(0.65, 3.2, sInland + pebblePatch);

        float swashWave = 0.5 + 0.5 * sin(t * 1.85 - in.worldPos.z * 0.14 + gg_fbm(in.worldPos.xz * 0.25) * 2.5);
        float dynamicWetLimit = 0.34 + 0.44 * swashWave;
        float wetFilm = (1.0 - smoothstep(0.04, dynamicWetLimit, heightAboveTide)) * (1.0 - cobbleMix * 0.72);

        float puddleNoise = gg_fbm(in.worldPos.xz * 0.55 + 3.1);
        float tidePool = smoothstep(0.56, 0.72, puddleNoise) * (1.0 - smoothstep(0.02, 0.22, heightAboveTide)) * (1.0 - cobbleMix);
        wetFilm = max(wetFilm, tidePool * 0.96);

        // 真实海滩退潮水痕波纹与砂砾肌理（消除平滑塑料感！）
        float swashRipples = sin(sInland * 18.0 + grainMacro * 5.0) * 0.5 + 0.5;
        float3 drySand = float3(0.43, 0.32, 0.20) * (0.84 + 0.24 * grainMacro) * (0.90 + 0.16 * grainMed) * (0.92 + 0.16 * grainMicro);
        float3 wetSand = float3(0.17, 0.13, 0.09) * (0.86 + 0.20 * grainMacro) * (0.92 + 0.12 * swashRipples);
        float3 sandAlb = mix(drySand, wetSand, clamp(wetFilm * 1.15, 0.0, 1.0));

        float swashLip = exp(-pow((heightAboveTide - dynamicWetLimit * 0.65) / 0.035, 2.0)) * smoothstep(0.35, 0.75, grainMacro) * (1.0 - cobbleMix);
        sandAlb = mix(sandAlb, float3(0.76, 0.71, 0.65), swashLip * 0.55);

        float2 cobUV = in.worldPos.xz * 0.25;
        float4 cobAlb = cobbleAlbedo.sample(smp, cobUV);
        float4 cobNrm = cobbleNormal.sample(smp, cobUV);
        albedo = mix(sandAlb, cobAlb.rgb * 1.28, cobbleMix);

        float3 N = n;
        // 沙面真实细沙波痕凹凸法线
        float sandRipX = ((gg_noise(in.worldPos.xz * 48.0 + float2(0.1, 0.0)) - 0.5) * 0.11 + (swashRipples - 0.5) * 0.07) * (1.0 - tidePool);
        float sandRipZ = (gg_noise(in.worldPos.xz * 48.0 + float2(0.0, 0.1)) - 0.5) * 0.11 * (1.0 - tidePool);
        float3 sandN = normalize(N + float3(sandRipX, 0.0, sandRipZ));

        float3 upRef = abs(N.y) < 0.92 ? float3(0, 1, 0) : float3(1, 0, 0);
        float3 TPre = cross(upRef, N);
        float3 T = TPre * rsqrt(max(dot(TPre, TPre), 1e-8));
        float3 B = cross(N, T);
        float3 tn = cobNrm.xyz * 2.0 - 1.0;
        float3 cobWorldN = normalize(T * (tn.x * 0.95) + B * (tn.y * 0.95) + N * max(tn.z, 0.35));
        n = normalize(mix(sandN, cobWorldN, cobbleMix));
        float safeCobAO = clamp(cobNrm.a, 0.1, 1.0);
        ao *= mix(1.0, safeCobAO, cobbleMix * 0.85);
        cavityShadow = mix(1.0, safeCobAO * safeCobAO, cobbleMix);

        float3 sunDir = normalize(u.sunDirAndEl.xyz);
        float shSand = gg_sampleShadow(in.worldPos, N, u, shadowMap);
        float ndl = max(dot(n, sunDir), 0.0) * cavityShadow * shSand;
        float3 hSand = normalize(sunDir + v + float3(0, 1e-4, 0));
        float sandSparkle = pow(max(dot(n, hSand), 1e-4), mix(28.0, 160.0, wetFilm)) * (0.05 + 0.28 * wetFilm) * (0.5 + 0.7 * grainMicro);
        float3 direct = albedo * (u.sunColor.xyz * ndl * (1.0 - u.timeNightGolden.y * 0.85) + u.ambientSky.xyz * 0.98 * ao)
                      + u.sunColor.xyz * sandSparkle * ndl;

        float3 reflN = normalize(mix(n, float3(0, 1, 0), tidePool * 0.92));
        float3 reflDir = reflect(-v, reflN);
        reflDir.y = max(reflDir.y, 0.04);
        float3 envRefl = gg_skyColor(normalize(reflDir), u);
        float bridgeReflMask = smoothstep(-98.0, -45.0, in.worldPos.x) * (1.0 - smoothstep(-480.0, -350.0, in.worldPos.z));
        envRefl = mix(envRefl, float3(0.76, 0.24, 0.08) * (0.35 + 0.65 * u.timeNightGolden.z), bridgeReflMask * 0.42 * (1.0 - u.timeNightGolden.y));
        float fresnel = 0.03 + 0.97 * pow(max(1.0 - clamp(dot(reflN, v), 0.0, 1.0), 1e-4), 3.8);
        float reflWeight = clamp(max(wetFilm * fresnel * 0.88, tidePool * 0.82), 0.0, 0.88);
        return float4(clamp(mix(direct, envRefl * 0.82, reflWeight), 0.0, 12.0), 1.0);
    } else if (mat == 8 || mat == 11) {
        // 4K 1:1 真实海岸岩石与五彩石英脉鹅卵石细节：
        // 每块石头由 rockVar 决定独特岩性（青绿蛇纹石 / 深炭玄武岩 / 暖赭砂岩 / 浅灰花岗岩 + 锐利纯白石英细脉）！
        float2 warp = float2(gg_fbm(in.worldPos.xz * 0.55), gg_fbm(in.worldPos.yx * 0.55 + 4.3)) - 0.5;
        float2 rockUV = in.uv * 1.35 + warp * 0.28;
        float4 alb = (mat == 11) ? cobbleAlbedo.sample(smp, rockUV) : rockAlbedo.sample(smp, rockUV);
        float4 nrm = (mat == 11) ? cobbleNormal.sample(smp, rockUV) : rockNormal.sample(smp, rockUV);

        float cragMacro = gg_fbm(in.worldPos.xz * 0.85 + in.worldPos.y * 1.1 + rockVar * 13.0);
        float cragMed   = gg_fbm(in.worldPos.xz * 3.80 - in.worldPos.y * 3.2);
        float cragFine  = gg_noise(in.worldPos.xz * 24.0 + in.worldPos.y * 19.0);

        // 按 rockVar 为不同石头赋予鲜明自然的地质岩性色彩差异（对照 4K 图 6 右下角五彩石滩！）
        float3 lithoColor;
        if (rockVar < 0.34) {
            lithoColor = float3(0.16, 0.23, 0.22); // Franciscan 青灰绿蛇纹岩/绿岩
        } else if (rockVar < 0.62) {
            lithoColor = float3(0.11, 0.12, 0.135); // 深炭黑海蚀玄武岩
        } else if (rockVar < 0.84) {
            lithoColor = float3(0.26, 0.185, 0.13); // 铁锈暖褐杂砂岩
        } else {
            lithoColor = float3(0.30, 0.29, 0.27);  // 浅灰花岗岩卵石
        }

        albedo = mix(alb.rgb * 1.18, lithoColor * (0.85 + 0.35 * cragMacro), 0.58)
               * (0.80 + 0.38 * cragMed) * (0.88 + 0.24 * cragFine);

        // 约 38% 的石头表面贯穿 1~2 道锐利纯白石英地质细脉（对照 4K 图 6 鹅卵石上的白细纹！）
        if (rockVar > 0.58) {
            float veinCoord = in.worldPos.x * (2.6 + rockVar) + in.worldPos.y * 1.9 - in.worldPos.z * 1.4 + cragMed * 0.85;
            float veinLine = exp(-abs(sin(veinCoord * 3.14159)) * 42.0);
            albedo = mix(albedo, float3(0.62, 0.60, 0.56), veinLine * 0.78);
        }

        // 潮间带水线根部暗橄榄绿海藻/藤壶附着带（heightAboveTide ∈ [-0.2, +0.42m]）
        float algaeBand = (1.0 - smoothstep(0.05, 0.45, heightAboveTide)) * smoothstep(-0.35, -0.05, heightAboveTide);
        albedo = mix(albedo, float3(0.08, 0.105, 0.065) * (0.7 + 0.6 * cragFine), algaeBand * 0.55);

        float3 N = n;
        float3 upRef = abs(N.y) < 0.92 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
        float3 TPre = cross(upRef, N);
        float3 T = TPre * rsqrt(max(dot(TPre, TPre), 1e-8));
        float3 B = cross(N, T);
        float3 tn = nrm.xyz * 2.0 - 1.0;

        float gx = (gg_fbm((in.worldPos.xz + float2(0.035, 0.0)) * 4.8 + in.worldPos.y * 3.5) - cragMed) * 2.1
                 + (gg_noise((in.worldPos.xz + float2(0.012, 0.0)) * 28.0) - 0.5) * 0.55;
        float gy = (gg_fbm((in.worldPos.xz + float2(0.0, 0.035)) * 4.8 + in.worldPos.y * 3.5) - cragMed) * 2.1
                 + (gg_noise((in.worldPos.xz + float2(0.0, 0.012)) * 28.0) - 0.5) * 0.55;

        n = normalize(T * (tn.x * 0.18 + gx * 0.42) + B * (tn.y * 0.18 + gy * 0.42) + N);
        float safeRockAO = clamp(nrm.a, 0.12, 1.0);
        ao *= mix(1.0, safeRockAO, 0.36) * (0.78 + 0.22 * cragMed);
        cavityShadow = mix(1.0, pow(safeRockAO, 1.8), 0.55);
        roughness = clamp(0.58 + 0.28 * cragMed - 0.10 * cragFine, 0.30, 0.92);

        float wetZone = 1.0 - smoothstep(0.10, 1.35, heightAboveTide);
        albedo *= mix(float3(1.0), float3(0.48, 0.52, 0.52), wetZone);
        roughness = mix(roughness, 0.14, wetZone * 0.86);
        specStrength = mix(0.07, 0.58, wetZone) * cavityShadow;

        // 针尖级细腻湿岩面微闪点（频率 150/m，避免大圆斑！）
        float dropSpark = smoothstep(0.84, 0.98, gg_noise(in.worldPos.xz * 150.0 + in.worldPos.y * 130.0));
        specStrength += wetZone * dropSpark * 0.32;
    } else if (mat == 9) {
        float blink = 0.50 + 0.50 * sin(u.timeNightGolden.x * 2.5);
        return float4(float3(2.8, 0.16, 0.10) * blink * (0.28 + 0.72 * u.timeNightGolden.y), 1.0);
    } else if (mat == 10) {
        float nightGlow = smoothstep(0.05, 0.60, u.timeNightGolden.y);
        return float4(mix(float3(0.24, 0.22, 0.20), float3(3.6, 2.4, 1.15), nightGlow), 1.0);
    }

    // 立体双光源系统：太阳/月光主方向直射 + 半球清冷天光（赋予岩石顶面/背阴面纯正的青蓝灰质感！）
    float3 sunDir = normalize(u.sunDirAndEl.xyz);
    float shadowVis = (mat == 6) ? 1.0 : gg_sampleShadow(in.worldPos, n, u, shadowMap);
    float rawDot = dot(n, sunDir);
    float ndl = max(rawDot, 0.0) * cavityShadow * shadowVis;
    float bridgeNdl = clamp((rawDot + 0.05) / 1.05, 0.0, 1.0) * (0.25 + 0.75 * shadowVis);
    float3 sunDirect = u.sunColor.xyz * ((mat == 1 || mat == 2) ? bridgeNdl : ndl);

    float skyUp = clamp(n.y * 0.55 + 0.45, 0.0, 1.0);
    float sunSideBounce = clamp(dot(n, normalize(float3(sunDir.x, 0.0, sunDir.z))) * 0.5 + 0.5, 0.0, 1.0) * u.timeNightGolden.z;
    float3 hemiAmbient = u.ambientSky.xyz * (0.48 + 1.05 * skyUp) + u.hazeWarm.xyz * (0.07 * sunSideBounce);

    float3 hPre = sunDir + v;
    float3 hVec = hPre * rsqrt(max(dot(hPre, hPre), 1e-8));
    float spec = pow(max(dot(n, hVec), 1e-5), mix(14.0, 320.0, 1.0 - roughness)) * specStrength;

    float3 envSpec = float3(0.0);
    if (mat == 8 || mat == 11) {
        float fres = pow(max(1.0 - clamp(dot(n, v), 0.0, 1.0), 1e-5), 3.8);
        float3 rDir = reflect(-v, n);
        rDir.y = max(rDir.y, 0.08);
        envSpec = gg_skyColor(normalize(rDir), u) * fres * (1.0 - roughness) * 0.48;
    }

    float3 col = albedo * (sunDirect + hemiAmbient) * ao + u.sunColor.xyz * spec * ndl + envSpec;

    // 夜晚模式金门大桥结构景观照明（塔身暖金投光灯 + 桥面灯光漫射）
    if (u.timeNightGolden.y > 0.08 && (mat == 1 || mat == 2 || mat == 4)) {
        float flood = exp(-abs(in.worldPos.y - 67.0) * 0.012) * 0.42 + exp(-in.worldPos.y * 0.018) * 0.25;
        col += albedo * float3(1.85, 1.05, 0.48) * flood * u.timeNightGolden.y;
    }

    // 大气透视散射
    float3 viewRay = normalize(in.worldPos - u.camPos.xyz);
    float sunAlign = max(dot(viewRay, sunDir), 0.0);
    float mieScatter = pow(sunAlign, 4.2);

    if (mat == 6) {
        float distKm = dist * 0.001;
        float layerDepth = smoothstep(2.45, 4.10, distKm);
        float fogFactor = mix(0.50, 0.85, layerDepth);
        float lowMist = exp(-max(in.worldPos.y, 0.0) * 0.0075);
        float warmWeight = clamp(mieScatter * 1.50 + pow(sunAlign, 2.0) * 0.42, 0.0, 1.0);
        float3 hillHaze = mix(u.hazeCool.xyz * 0.45, u.hazeWarm.xyz * 0.86, warmWeight);
        col = mix(col, hillHaze, clamp(fogFactor + 0.16 * lowMist, 0.0, 0.90));
    } else {
        float fogFactor = 1.0 - exp(-max(dist - 110.0, 0.0) * 0.00020);
        float3 airHaze = mix(u.hazeCool.xyz * 0.85, u.hazeWarm.xyz * 0.72, mieScatter);
        col = mix(col, airHaze, clamp(fogFactor * 0.44, 0.0, 0.52));
    }

    col = select(float3(0.12, 0.12, 0.14), clamp(col, 0.0, 16.0), isfinite(col));
    return float4(col, 1.0);
}

// MARK: - 实体动态演员通道：海峡远航货轮（kind=3）与贴海振翅滑翔海鸟编队（kind=2）

struct SolidActorVOut {
    float4 pos [[position]];
    float3 worldPos;
    float3 localPos;
    float3 normal;
    float  kind;
    float  colorID;
    float  tierID;
};

// 计算第 birdID 只海鸥在时刻 t 的三维空间轨迹（分近景低空掠浪 0..1、中景巡航 2..6、远景山前逆光群 7..16 三层独立生态！）
float3 gg_birdWorldCenter(float birdID, float t, float tideY) {
    float h1 = fract(sin(birdID * 91.7 + 3.1) * 43758.5453);
    float h2 = fract(sin(birdID * 47.3 + 8.9) * 28461.7123);

    if (birdID < 2.5) {
        // 近景层（3 只独立低空掠浪海鸥，距相机 26m~55m，贴着近景礁石与碎浪上空优雅弧线滑翔，立体白腹灰背黑翼尖清晰可辨！）
        float cyc = fract(t / (36.0 + birdID * 7.5) + birdID * 0.34 + 0.12);
        float x = mix(-88.0, -148.0, cyc) + sin(cyc * 6.28318 + birdID * 2.1) * 9.5;
        float z = mix(-732.0, -682.0, cyc) + cos(cyc * 6.28318 + birdID * 1.4) * 8.0;
        float y = tideY + 5.0 + birdID * 1.35 + sin(t * 0.62 + birdID * 2.7) * 0.85;
        return float3(x, y, z);
    } else if (birdID < 7.5) {
        // 中景层（距相机 125m~230m，海湾上空舒缓大半径盘旋）
        float idx = birdID - 2.0;
        float cyc = fract(t / (68.0 + h1 * 22.0) + h2);
        float baseZ = -635.0 + idx * 28.0;
        float x = mix(-68.0, -295.0, cyc) + sin(t * 0.24 + idx * 1.7) * 18.0;
        float z = baseZ + cos(t * 0.21 + idx * 2.1) * 16.0;
        float y = tideY + 11.5 + idx * 2.6 + sin(t * 0.42 + h1 * 6.28) * 1.8;
        return float3(x, y, z);
    } else {
        // 远景层（距相机 340m~620m，Marin 暗山前与海峡远空逆光飘移的小海鸥群！）
        float idx = birdID - 7.0;
        float cyc = fract(t / (115.0 + h1 * 35.0) + h2);
        float x = mix(-140.0, -620.0, cyc) + sin(t * 0.15 + idx) * 24.0;
        float z = -390.0 + idx * 26.0 + cos(t * 0.13 + idx * 1.4) * 20.0;
        float y = tideY + 22.0 + h1 * 24.0 + sin(t * 0.30 + idx) * 2.4;
        return float3(x, y, z);
    }
}

vertex SolidActorVOut gg_solid_actor_vertex(GGActorVertexIn in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    SolidActorVOut o;
    float t     = u.timeNightGolden.x;
    float tideY = u.timeNightGolden.w;
    float kind  = in.localPosAndKind.w;
    o.kind = kind;
    o.tierID = 0.0;

    if (abs(kind - 3.0) < 0.2) {
        // kind == 3.0: 196m 工业级流线远洋集装箱巨轮（沿 z=580 从西 -1500m 稳健驶入海湾 +1000m）
        float shipX = -1500.0 + fract(t * 5.4 / 2500.0 + 0.46) * 2500.0;
        float pitchRock = sin(t * 0.42) * 0.0045;
        float rollRock  = cos(t * 0.35) * 0.008;
        float heave     = sin(t * 0.55) * 0.18;
        float3 lp = in.localPosAndKind.xyz;
        float3 tilted = float3(
            lp.x,
            lp.y + lp.x * pitchRock - lp.z * rollRock,
            lp.z + lp.y * rollRock
        );
        float3 wp = float3(shipX + tilted.x, tideY + heave + tilted.y, 580.0 + tilted.z);
        o.worldPos = wp;
        o.localPos = lp;
        o.normal = normalize(in.params.xyz);
        o.colorID = in.params.w;
        o.pos = u.viewProj * float4(wp, 1.0);
    } else if (kind > 4.5) {
        // kind == 5.0: 旧金山湾迎风倾斜白帆游艇（错开航道与相位，一艘在主跨桥下 880m，一艘在湾区外侧 340m，绝不与货轮重叠！）
        float yID = floor(in.params.w);
        float part = fract(in.params.w);
        float laneZ = (yID < 0.5) ? 340.0 : 880.0;
        float dirSign = (yID < 0.5) ? -1.0 : 1.0;
        float prog = fract(t * (2.4 / 1600.0) + (yID < 0.5 ? 0.18 : 0.68));
        float yachtX = (dirSign < 0.0) ? mix(180.0, -780.0, prog) : mix(-650.0, 260.0, prog);

        float3 lp = in.localPosAndKind.xyz;
        lp.x *= dirSign;
        float bob = sin(t * 1.15 + yID * 3.1) * 0.16;
        float3 wp = float3(yachtX + lp.x, tideY + bob + lp.y, laneZ + lp.z * dirSign);
        o.worldPos = wp;
        o.localPos = lp;
        o.normal = normalize(float3(in.params.x * dirSign, in.params.y, in.params.z * dirSign));
        o.colorID = part;
        o.pos = u.viewProj * float4(wp, 1.0);
    } else {
        // kind == 2.0: 远、中、近三层解剖级真 3D 海鸥（轨迹切线自动对齐 + 转弯侧倾 Banking + 非对称双关节扇翅！）
        float birdID = in.params.x;
        float uSpan  = in.params.y; // 躯干为 0，双翼为 -1..+1
        float sideY  = in.params.z;
        float zone   = in.params.w;
        float absU   = abs(uSpan);
        float seed   = fract(sin(birdID * 73.1 + 1.9) * 43758.5453);

        // 差分求真实飞行速度切线与水平转弯加速度 -> 自动计算自然机身侧倾角（Banking Roll）！
        float3 c0 = gg_birdWorldCenter(birdID, t, tideY);
        float3 c1 = gg_birdWorldCenter(birdID, t + 0.15, tideY);
        float3 c2 = gg_birdWorldCenter(birdID, t + 0.30, tideY);
        float3 v1 = normalize(c1 - c0 + float3(1e-4, 0, 1e-4));
        float3 v2 = normalize(c2 - c1 + float3(1e-4, 0, 1e-4));
        float turnRate = clamp(cross(v1, v2).y * 18.0, -0.48, 0.48);

        // 非对称真实鸟类振翅运动学：近景掠浪鸥滑翔占比更高（65% 展翅滑翔），远中景间歇轻快扇动
        float glidePref = (birdID < 1.5) ? 0.42 : 0.62;
        float gaitCycle = fract(t * (0.11 + seed * 0.05) + seed * 5.1);
        float flapAmp   = smoothstep(0.0, 0.14, gaitCycle) * (1.0 - smoothstep(glidePref - 0.14, glidePref, gaitCycle));

        // 下压快而有力、上抬腕部微折（滞后相位 -0.95 rad 形成真实海鸥 M 形柔韧翼波！）
        float flapFreq = 4.6 + seed * 1.1;
        float ph = t * flapFreq + birdID * 4.3;
        float stroke = sin(ph) + 0.22 * sin(2.0 * ph - 0.6);

        float3 lp = in.localPosAndKind.xyz;
        float wingSlope = 0.0;
        if (absU > 0.01) {
            // 滑翔基准上反角（Gull Dihedral：内翼微上扬 +0.11m，腕部外翼优雅微垂 -0.05m，正宗海鸥 M 形剪影！）
            float glideInner = 0.11 * min(absU / 0.40, 1.0);
            float glideOuter = -0.06 * max((absU - 0.40) / 0.60, 0.0);
            float flapInner  = stroke * 0.19 * flapAmp * min(absU / 0.40, 1.0);
            float flapOuter  = sin(ph - 0.95) * 0.32 * flapAmp * max((absU - 0.40) / 0.60, 0.0);
            float dy = glideInner + glideOuter + flapInner + flapOuter;
            lp.y += dy;
            // 拍翅时翼尖圆弧收拢微缩 X 宽度，保持翼展弧长守恒！
            lp.x *= (1.0 - 0.12 * dy * dy * 4.0);
            wingSlope = (flapInner + flapOuter) * (uSpan >= 0.0 ? 1.0 : -1.0);
        } else {
            // 躯干随下扑产生微弱反冲起伏
            lp.y -= stroke * 0.025 * flapAmp;
        }

        // 施加机身转弯侧倾旋转（Roll around local Z）并变换到世界飞行切线坐标系
        float cr = cos(turnRate), sr = sin(turnRate);
        float3 rolled = float3(lp.x * cr - lp.y * sr, lp.x * sr + lp.y * cr, lp.z);

        float3 fwd = v1;
        float3 rgt = normalize(cross(float3(0.0, 1.0, 0.0), fwd));
        float3 upB = cross(fwd, rgt);

        float3 wp = c0 + rgt * rolled.x + upB * rolled.y + fwd * rolled.z;
        float3 localN = normalize(float3(-wingSlope * 0.8, sideY, 0.08));
        float3 worldN = normalize(rgt * (localN.x * cr - localN.y * sr) + upB * (localN.x * sr + localN.y * cr) + fwd * localN.z);

        o.worldPos = wp;
        o.localPos = lp;
        o.normal = worldN;
        o.colorID = zone;
        o.tierID = (birdID < 2.5) ? 0.0 : ((birdID < 7.5) ? 1.0 : 2.0);
        o.pos = u.viewProj * float4(wp, 1.0);
    }
    return o;
}

fragment float4 gg_solid_actor_fragment(SolidActorVOut in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    float3 sunDir = normalize(u.sunDirAndEl.xyz);
    float3 toCam = u.camPos.xyz - in.worldPos;
    float  dist  = sqrt(max(dot(toCam, toCam), 1e-4));
    float3 v     = toCam / dist;
    float3 n     = normalize(in.normal);
    float  sunAlign = max(dot(-v, sunDir), 0.0);

    if (abs(in.kind - 3.0) < 0.2) {
        // ==================== 远洋集装箱巨轮精细材质系统 ====================
        float3 lp = in.localPos;
        float cid = in.colorID;

        if (cid > 5.5) {
            // 航海桅灯与夜航灯
            float nightOn = smoothstep(0.02, 0.45, u.timeNightGolden.y + u.timeNightGolden.z * 0.25);
            return float4(mix(float3(0.45), float3(3.6, 2.5, 1.25), nightOn), 1.0);
        }

        float3 alb = float3(0.2);
        float  ao  = 1.0;
        float  specPow = 36.0;
        float  specAmt = 0.14;
        float3 emissive = float3(0.0);

        if (cid < 0.5) {
            // 0: 曲面放样钢船壳 —— 水下暗红防污漆 + 白色吃水载重线 + 深海蓝灰干舷钢板 + 焊缝肋骨凹凸 + 船首白锚标！
            float hWater = in.worldPos.y - u.timeNightGolden.w;
            float3 antiFoulingRed = float3(0.32, 0.075, 0.055);
            float3 bootTopWhite   = float3(0.76, 0.75, 0.72);
            float3 hullNavySteel  = float3(0.065, 0.095, 0.135);

            float redMask   = 1.0 - smoothstep(1.95, 2.25, hWater);
            float whiteLine = smoothstep(2.05, 2.22, hWater) * (1.0 - smoothstep(2.45, 2.62, hWater));
            alb = mix(hullNavySteel, antiFoulingRed, redMask);
            alb = mix(alb, bootTopWhite, whiteLine * 0.88);

            // 钢壳板水平焊缝与海水锈水垂痕
            float plateSeam = 0.92 + 0.12 * sin(lp.y * 5.2);
            float streak    = 0.88 + 0.20 * gg_noise(float2(lp.x * 0.65, lp.y * 0.18));
            alb *= plateSeam * streak;

            // 船首锚链孔暗穴与白色球鼻首吃水标
            if (lp.x > 79.0 && lp.x < 84.5 && lp.y > 6.8 && lp.y < 9.2) {
                float hawse = exp(-pow((lp.x - 81.8) / 1.1, 2.0) - pow((lp.y - 8.0) / 0.7, 2.0));
                ao *= (1.0 - 0.75 * hawse);
            }
            specAmt = 0.24;
        } else if (cid < 1.5) {
            // 1: 主甲板防滑钢面、绑扎桥钢架与烟囱黑烟罩
            alb = (lp.y > 30.5) ? float3(0.05, 0.05, 0.055) : float3(0.18, 0.19, 0.20);
            ao  = 0.82;
        } else if (cid < 2.5) {
            // 2: 几百个独立 40 英尺标准集装箱（12.2m × 2.59m × 2.44m）多色船运涂装 + 竖向波纹钢肋法线 + 箱缝深 AO！
            float3 cellIdx = floor(float3((lp.x + 120.0) / 12.2, (lp.y - 8.8) / 2.59, (lp.z + 24.0) / 2.44));
            float3 cellF   = fract(float3((lp.x + 120.0) / 12.2, (lp.y - 8.8) / 2.59, (lp.z + 24.0) / 2.44));

            float hBox = fract(sin(dot(cellIdx, float3(12.9898, 78.233, 37.719))) * 43758.5453);
            if (hBox < 0.22)      { alb = float3(0.16, 0.38, 0.52); } // 马士基天蓝
            else if (hBox < 0.42) { alb = float3(0.42, 0.13, 0.08); } // 铁锈砖红柜
            else if (hBox < 0.58) { alb = float3(0.08, 0.26, 0.18); } // 长荣深翠绿
            else if (hBox < 0.74) { alb = float3(0.09, 0.16, 0.32); } // 中远深海蓝
            else if (hBox < 0.88) { alb = float3(0.54, 0.36, 0.12); } // 风化赭黄柜
            else                  { alb = float3(0.58, 0.57, 0.55); } // 冷灰白冷藏柜

            // 集装箱工业风化压沉色调（逆光海面上呈现真实厚重的远洋钢铁质感，不过饱和！）
            alb *= (0.64 + 0.28 * fract(hBox * 19.7));

            // 竖向波纹钢板凹凸（Corrugated Ribs：每 0.32m 一道棱线调制法线 X 分量！）
            float corrug = sin(lp.x * 20.0);
            if (abs(n.y) < 0.5) {
                n = normalize(n + float3(corrug * 0.26, 0.0, 0.0));
            }
            // 独立箱体四周边框凹槽暗缝（使远看也能清晰分辨一层层一列列集装箱！）
            float seamY = smoothstep(0.0, 0.09, cellF.y) * (1.0 - smoothstep(0.91, 1.0, cellF.y));
            float seamX = smoothstep(0.0, 0.04, cellF.x) * (1.0 - smoothstep(0.96, 1.0, cellF.x));
            float seamZ = smoothstep(0.0, 0.08, cellF.z) * (1.0 - smoothstep(0.92, 1.0, cellF.z));
            ao = 0.38 + 0.62 * seamY * seamX * seamZ;
        } else if (cid < 3.5) {
            // 3: 5 层白色舰桥上层建筑 —— 暖白船漆 + 每层深蓝反光驾驶室横向舷窗带 + 外挑甲板下檐阴影！
            alb = float3(0.78, 0.76, 0.72);
            float floorFrac = fract((lp.y - 9.2) / 4.8);
            // 每层上部 0.52..0.76 为深墨蓝舷窗玻璃带（驾驶台层 25.4..28.6 为全宽全景落地驾驶窗！）
            bool isBridgeDeck = (lp.y > 26.2 && lp.y < 28.1);
            bool isCabinWin   = (floorFrac > 0.52 && floorFrac < 0.74) && (fract(lp.x * 0.55 + lp.z * 0.55) > 0.22);
            if ((isBridgeDeck || isCabinWin) && abs(n.y) < 0.4) {
                alb = float3(0.05, 0.08, 0.13);
                specAmt = 0.65;
                specPow = 120.0;
                // 黄昏与夜晚点亮温暖的船舱灯与海图室微光
                float cabinGlow = smoothstep(0.15, 0.65, u.timeNightGolden.y + u.timeNightGolden.z * 0.22);
                emissive = float3(1.6, 1.1, 0.55) * cabinGlow * (isBridgeDeck ? 0.45 : 0.85);
            }
            // 层间挑檐下阴影线
            ao = 0.62 + 0.38 * smoothstep(0.0, 0.16, floorFrac);
        } else if (cid < 4.5) {
            // 4: 斜削流线烟囱（国际航运朱红橙企业色带）
            alb = float3(0.68, 0.20, 0.08);
        } else {
            // 5: 雷达桅杆钢架
            alb = float3(0.65, 0.64, 0.62);
        }

        float ndl = max(dot(n, sunDir), 0.0);
        float3 hVec = normalize(sunDir + v);
        float spec = pow(max(dot(n, hVec), 1e-4), specPow) * specAmt;
        float3 col = alb * (u.sunColor.xyz * ndl * (1.0 - u.timeNightGolden.y * 0.88) + u.ambientSky.xyz * 1.05) * ao
                   + u.sunColor.xyz * spec * ndl + emissive;

        // 真实海面大气霞雾融合（船在 1.3km 外，必须裹上一层柔和的金橙/暮蓝海雾才能完全融入远海不突兀！）
        float fogT = 1.0 - exp(-max(dist - 140.0, 0.0) * 0.00038);
        float3 airHaze = mix(u.hazeCool.xyz * 0.82, u.hazeWarm.xyz * 0.80, pow(sunAlign, 3.6));
        col = mix(col, airHaze, clamp(fogT * 0.72, 0.0, 0.82));
        return float4(clamp(col, 0.0, 12.0), 1.0);

    } else if (in.kind > 4.5) {
        // ==================== 旧金山湾迎风白帆游艇（帆面夕阳半透明逆光透射！）====================
        bool isSail = (in.colorID > 0.25);
        float3 alb  = isSail ? float3(0.86, 0.83, 0.78) : float3(0.75, 0.74, 0.72);
        float ndl   = abs(dot(n, sunDir)); // 帆布双面受光与透射
        float sailTrans = isSail ? (pow(sunAlign, 2.2) * 0.55) : 0.0;
        float3 col = alb * (u.sunColor.xyz * (ndl * 0.75 + sailTrans) * (1.0 - u.timeNightGolden.y * 0.88) + u.ambientSky.xyz * 1.0);
        float fogT = 1.0 - exp(-max(dist - 120.0, 0.0) * 0.00036);
        float3 airHaze = mix(u.hazeCool.xyz * 0.82, u.hazeWarm.xyz * 0.80, pow(sunAlign, 3.6));
        col = mix(col, airHaze, clamp(fogT * 0.68, 0.0, 0.80));
        return float4(clamp(col, 0.0, 12.0), 1.0);

    } else {
        // ==================== 解剖级真 3D 远、中、近三层海鸥真实羽毛光学 ====================
        // zone: 0.0=雪白头颈胸腹, 0.25=橙黄鸟喙, 0.55=银灰蓝背翼(Western Gull 标志性石板灰蓝背羽！), 1.0=炭黑翼尖飞羽
        float zone = in.colorID;
        float3 featherAlb;
        if (zone < 0.18) {
            featherAlb = float3(0.84, 0.83, 0.80); // 洁白胸腹与头尾
        } else if (zone < 0.35) {
            featherAlb = float3(0.78, 0.52, 0.14); // 橙黄色海鸥喙
        } else if (zone < 0.75) {
            featherAlb = float3(0.32, 0.36, 0.41); // 加州西鸥银石板灰背翼
        } else {
            featherAlb = float3(0.055, 0.055, 0.065); // 黑色初级飞羽翼尖
        }

        // 近景海鸥展现细腻立体明暗：上方天光 + 太阳直射 + 下方金色海面漫反射照亮洁白鸟腹（Under-wing Sea Bounce）！
        float ndl = max(dot(n, sunDir), 0.0);
        float skyLight = clamp(n.y * 0.5 + 0.5, 0.0, 1.0);
        float seaBounce = clamp(-n.y * 0.6 + 0.4, 0.0, 1.0) * (0.35 + 0.65 * u.timeNightGolden.z);
        // 羽毛边缘逆光半透明银金镶边（Subsurface Feather Translucency）
        float featherTrans = pow(max(1.0 - abs(dot(n, v)), 1e-4), 1.8) * (0.35 + 0.85 * sunAlign);

        float3 direct = featherAlb * (
            u.sunColor.xyz * ndl * 0.85 * (1.0 - u.timeNightGolden.y * 0.9)
            + u.ambientSky.xyz * (0.75 + 0.85 * skyLight)
            + u.hazeWarm.xyz * (0.28 * seaBounce)
        );
        float3 rimGlow = u.sunColor.xyz * (0.32 * featherTrans) * (1.0 - zone * 0.55);
        float3 col = direct + rimGlow;

        // 远近飞鸟的关键光学差异：
        // - 近景鸟 (tierID=0, dist 40~75m)：清晰锐利，白腹、灰背、黑翼尖分明；
        // - 中景鸟 (tierID=1, dist 130~220m)：柔和融入海面空气感；
        // - 远景山前鸟 (tierID=2, dist 350~620m)：在 Marin 暗山前受夕阳散射照亮，呈现原片中晶莹灵动的暖白反光微影！
        if (in.tierID > 1.5) {
            float3 farBacklit = mix(float3(0.65, 0.64, 0.66), float3(1.15, 0.92, 0.72), clamp(sunAlign * 1.2 + u.timeNightGolden.z * 0.4, 0.0, 1.0));
            col = mix(col, farBacklit * (1.0 - u.timeNightGolden.y * 0.8), 0.62);
        } else {
            float fogT = 1.0 - exp(-max(dist - 65.0, 0.0) * 0.00045);
            float3 airHaze = mix(u.hazeCool.xyz * 0.85, u.hazeWarm.xyz * 0.78, pow(sunAlign, 3.5));
            col = mix(col, airHaze, clamp(fogT * 0.58, 0.0, 0.68));
        }

        return float4(clamp(col, 0.0, 10.0), 1.0);
    }
}
"""
}
