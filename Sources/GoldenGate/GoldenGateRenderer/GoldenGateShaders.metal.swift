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
    float3 normal;
    float  kind;
    float  colorID;
};

vertex SolidActorVOut gg_solid_actor_vertex(GGActorVertexIn in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    SolidActorVOut o;
    float t     = u.timeNightGolden.x;
    float tideY = u.timeNightGolden.w;
    float kind  = in.localPosAndKind.w;
    o.kind = kind;

    if (kind > 2.5) {
        // kind == 3.0: 金门海峡主航道慢速远航集装箱货轮（沿 z=560 从西 -1450m 向东 +950m 驶入旧金山湾）
        float shipX = -1450.0 + fract(t * 5.8 / 2400.0 + 0.44) * 2400.0;
        float pitchRock = sin(t * 0.65) * 0.008;
        float heave = sin(t * 0.82) * 0.25;
        float3 lp = in.localPosAndKind.xyz;
        float3 wp = float3(shipX + lp.x, tideY + heave + lp.y + lp.x * pitchRock, 560.0 + lp.z);
        o.worldPos = wp;
        o.normal = normalize(in.params.xyz);
        o.colorID = in.params.w;
        o.pos = u.viewProj * float4(wp, 1.0);
    } else {
        // kind == 2.0: 贴海迎风滑翔海鸟编队（两段式铰接拍翅 + 间歇展翅滑翔！）
        float seed = in.localPosAndKind.y;
        float uSpan = in.params.w; // -1 .. +1 翼展坐标
        float absU = abs(uSpan);

        // 扇翅步态：约 40% 时间优雅展翅滑翔，60% 时间轻快拍动双翼
        float gaitCycle = fract(t * 0.14 + seed * 3.7);
        float flapAmp = smoothstep(0.0, 0.18, gaitCycle) * (1.0 - smoothstep(0.55, 0.72, gaitCycle));
        float flapPhase = t * 5.6 + seed * 25.0;
        float innerLift = sin(flapPhase) * 0.26 * flapAmp + 0.08 * (1.0 - flapAmp);
        float outerBend = sin(flapPhase - 0.85) * 0.42 * flapAmp - 0.06;
        float wingY = (absU < 0.45)
            ? (absU * innerLift)
            : (0.45 * innerLift + (absU - 0.45) * outerBend);

        // 编队飞行路径：贴近近中景礁石海面上空向西北迎着霞光优雅滑翔掠过（周期 68s）
        float flightT = fract(t / 68.0 + 0.18);
        float3 flockOrigin = float3(
            mix(-72.0, -245.0, flightT) + sin(t * 0.28) * 5.0,
            9.2 + sin(t * 0.35 + seed * 6.0) * 1.6,
            mix(-695.0, -520.0, flightT)
        );
        // 飞行朝向 (-0.75, 0, +0.66)
        float2 fwdXZ = normalize(float2(-0.75, 0.66));
        float2 rgtXZ = float2(fwdXZ.y, -fwdXZ.x);
        float lx = in.localPosAndKind.x;
        float lz = in.localPosAndKind.z;
        float2 rotXZ = rgtXZ * lx + fwdXZ * lz;

        float3 wp = flockOrigin + in.params.xyz + float3(rotXZ.x, wingY + sin(flapPhase + 3.14) * 0.05 * flapAmp, rotXZ.y);
        o.worldPos = wp;
        o.normal = normalize(float3(-uSpan * outerBend * 0.6, 1.0, 0.1));
        o.colorID = absU;
        o.pos = u.viewProj * float4(wp, 1.0);
    }
    return o;
}

fragment float4 gg_solid_actor_fragment(SolidActorVOut in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    float3 sunDir = normalize(u.sunDirAndEl.xyz);
    float3 v = normalize(u.camPos.xyz - in.worldPos);
    float dist = length(u.camPos.xyz - in.worldPos);
    float3 n = normalize(in.normal);

    if (in.kind > 2.5) {
        // 货轮材质着色与夜间航行灯
        if (in.colorID > 3.5) {
            float nightOn = smoothstep(0.05, 0.50, u.timeNightGolden.y + u.timeNightGolden.z * 0.25);
            return float4(mix(float3(0.4), float3(3.2, 2.3, 1.2), nightOn), 1.0);
        }
        float3 alb;
        if (in.colorID < 0.5)      { alb = (in.worldPos.y - u.timeNightGolden.w < 2.2) ? float3(0.28, 0.08, 0.06) : float3(0.08, 0.11, 0.15); }
        else if (in.colorID < 1.5) { alb = float3(0.36, 0.14, 0.09); }
        else if (in.colorID < 2.5) { alb = float3(0.12, 0.20, 0.28); }
        else                       { alb = float3(0.72, 0.70, 0.66); }

        float ndl = max(dot(n, sunDir), 0.0);
        float3 col = alb * (u.sunColor.xyz * ndl * (1.0 - u.timeNightGolden.y * 0.9) + u.ambientSky.xyz * 0.95);
        float fogT = 1.0 - exp(-max(dist - 120.0, 0.0) * 0.00032);
        float sunAlign = max(dot(-v, sunDir), 0.0);
        float3 airHaze = mix(u.hazeCool.xyz * 0.85, u.hazeWarm.xyz * 0.78, pow(sunAlign, 4.0));
        col = mix(col, airHaze, clamp(fogT * 0.65, 0.0, 0.75));
        return float4(clamp(col, 0.0, 12.0), 1.0);
    } else {
        // 海鸟逆光剪影与翼尖暖金透射光泽
        float3 featherAlb = mix(float3(0.14, 0.13, 0.13), float3(0.06, 0.06, 0.07), smoothstep(0.55, 0.95, in.colorID));
        float ndl = max(dot(n, sunDir), 0.0);
        float rim = pow(max(1.0 - abs(dot(n, v)), 1e-4), 2.5) * max(dot(-v, sunDir), 0.0);
        float3 col = featherAlb * (u.sunColor.xyz * ndl * 0.8 + u.ambientSky.xyz * 0.9) + u.sunColor.xyz * (0.28 * rim);
        float fogT = 1.0 - exp(-max(dist - 80.0, 0.0) * 0.0003);
        col = mix(col, u.hazeWarm.xyz * 0.5, clamp(fogT * 0.4, 0.0, 0.5));
        return float4(clamp(col, 0.0, 10.0), 1.0);
    }
}
"""
}
