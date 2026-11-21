// GoldenGate MSL 着色器源 Part 1：全天候瑞利/米氏散射天空 + 潮汐联动的海岸礁石/鹅卵石滩/湿沙/精密钢桥 PBR 通道。

enum GGShaderSource {
    static let part1 = """
#include <metal_stdlib>
using namespace metal;

struct GGFrameUniforms {
    float4x4 viewProj;
    float4x4 invViewProj;
    float4 camPos;
    float4 camFwd;
    float4 camRight;
    float4 camUp;
    float4 resAndTan;       // res.x, res.y, tanHalfFovY, aspect
    float4 timeNightGolden; // x=waveTime, y=nightFactor, z=goldenFactor, w=tideHeight
    float4 sunDirAndEl;     // xyz=sunDir, w=tideEnergy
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
                                   sampler smp [[sampler(0)]]) {
    float3 n = normalize(in.normal);
    float3 v = normalize(u.camPos.xyz - in.worldPos);
    float dist = length(u.camPos.xyz - in.worldPos);
    uint mat = uint(in.materialID + 0.5);
    float tideY = u.timeNightGolden.w;
    // 相对当前潮位的高差（驱动真实的涨退潮湿水线、海藻带与湿沙滩镜面区！）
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
        // 潮间带湿润镜面沙滩 → 岸后多色鹅卵石床逐像素平滑自然过渡（彻底消除网格锯齿边界！）
        float sInland = in.uv.x;
        float grain = gg_fbm(in.worldPos.xz * 2.2);
        float pebbleBlendNoise = (gg_fbm(in.worldPos.xz * 0.35) - 0.5) * 1.8;
        float cobbleMix = smoothstep(1.6, 3.8, sInland + pebbleBlendNoise);

        float3 drySand = float3(0.35, 0.27, 0.19) * (0.90 + 0.20 * grain);
        float3 wetSand = float3(0.14, 0.11, 0.085) * (0.92 + 0.16 * grain);
        float wetFilm = (1.0 - smoothstep(0.06, 0.85, heightAboveTide)) * (1.0 - cobbleMix * 0.75);
        float3 sandAlb = mix(drySand, wetSand, wetFilm);

        // 采样鹅卵石床 PBR 贴图（采用自然尺度 0.22/m，每颗卵石清晰圆润）
        float2 cobUV = in.worldPos.xz * 0.22;
        float4 cobAlb = cobbleAlbedo.sample(smp, cobUV);
        float4 cobNrm = cobbleNormal.sample(smp, cobUV);
        albedo = mix(sandAlb, cobAlb.rgb * 1.25, cobbleMix);

        float3 N = normalize(n);
        float3 upRef = abs(N.y) < 0.95 ? float3(0, 1, 0) : float3(1, 0, 0);
        float3 T = normalize(cross(upRef, N));
        float3 B = cross(N, T);
        float3 tn = cobNrm.xyz * 2.0 - 1.0;
        float3 cobWorldN = normalize(T * (tn.x * 0.95) + B * (tn.y * 0.95) + N * max(tn.z, 0.35));
        n = normalize(mix(N, cobWorldN, cobbleMix));
        ao *= mix(1.0, cobNrm.a, cobbleMix * 0.82);
        cavityShadow = mix(1.0, pow(cobNrm.a, 2.0), cobbleMix);

        float3 sunDir = normalize(u.sunDirAndEl.xyz);
        float ndl = max(dot(n, sunDir), 0.0) * cavityShadow;
        float3 direct = albedo * (u.sunColor.xyz * ndl * (1.0 - u.timeNightGolden.y * 0.85) + u.ambientSky.xyz * 0.95 * ao);

        float3 reflDir = reflect(-v, normalize(n + float3((grain - 0.5) * 0.02, 0.0, (grain - 0.5) * 0.02)));
        reflDir.y = max(reflDir.y, 0.03);
        float3 envRefl = gg_skyColor(normalize(reflDir), u);
        float bridgeReflMask = smoothstep(-98.0, -45.0, in.worldPos.x) * (1.0 - smoothstep(-480.0, -350.0, in.worldPos.z));
        envRefl = mix(envRefl, float3(0.76, 0.24, 0.08) * (0.35 + 0.65 * u.timeNightGolden.z), bridgeReflMask * 0.42 * (1.0 - u.timeNightGolden.y));
        float fresnel = 0.02 + 0.98 * pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 4.0);
        float3 outSand = mix(direct, envRefl * 0.76, clamp(wetFilm * fresnel * 0.88, 0.0, 0.82));
        outSand = select(float3(0.15, 0.12, 0.10), clamp(outSand, 0.0, 16.0), isfinite(outSand));
        return float4(outSand, 1.0);
    } else if (mat == 8 || mat == 11) {
        // 天然粗糙风化海岸岩石肌理：叠加高频三维岩石矿物砂砾凹凸与层状风化斑块，彻底消除光滑多边形砖块感！
        float2 warp = float2(gg_fbm(in.worldPos.xz * 0.65), gg_fbm(in.worldPos.yx * 0.65 + 4.3)) - 0.5;
        float2 rockUV = in.uv * 1.65 + warp * 0.38;
        float4 alb = (mat == 11) ? cobbleAlbedo.sample(smp, rockUV) : rockAlbedo.sample(smp, rockUV);
        float4 nrm = (mat == 11) ? cobbleNormal.sample(smp, rockUV) : rockNormal.sample(smp, rockUV);

        // 三尺度真实海岸岩石颗粒与风化色斑（青绿板岩 + 铁质暖褐 + 粗糙石英砂粒）
        float cragMacro = gg_fbm(in.worldPos.xz * 0.95 + in.worldPos.y * 1.2);
        float cragMed   = gg_fbm(in.worldPos.xz * 4.20 - in.worldPos.y * 3.6);
        float cragFine  = gg_noise(in.worldPos.xz * 18.0 + in.worldPos.y * 14.0);

        float3 slateTint = mix(float3(0.16, 0.20, 0.20), float3(0.26, 0.21, 0.15), smoothstep(0.35, 0.75, cragMacro));
        albedo = mix(alb.rgb * 1.25, slateTint * 1.35, 0.48) * (0.78 + 0.44 * cragMed) * (0.88 + 0.24 * cragFine);

        float3 N = normalize(n);
        float3 upRef = abs(N.y) < 0.94 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
        float3 T = normalize(cross(upRef, N));
        float3 B = cross(N, T);
        float3 tn = nrm.xyz * 2.0 - 1.0;

        // 计算高频粗糙岩石颗粒法线梯度，打碎平滑块面感！
        float gx = (gg_fbm((in.worldPos.xz + float2(0.04, 0.0)) * 5.5 + in.worldPos.y * 4.0) - gg_fbm((in.worldPos.xz - float2(0.04, 0.0)) * 5.5 + in.worldPos.y * 4.0)) * 2.6
                 + (gg_noise((in.worldPos.xz + float2(0.015, 0.0)) * 22.0) - 0.5) * 0.65;
        float gy = (gg_fbm((in.worldPos.xz + float2(0.0, 0.04)) * 5.5 + in.worldPos.y * 4.0) - gg_fbm((in.worldPos.xz - float2(0.0, 0.04)) * 5.5 + in.worldPos.y * 4.0)) * 2.6
                 + (gg_noise((in.worldPos.xz + float2(0.0, 0.015)) * 22.0) - 0.5) * 0.65;

        n = normalize(T * (tn.x * 0.22 + gx * 0.48) + B * (tn.y * 0.22 + gy * 0.48) + N);
        ao *= mix(1.0, nrm.a, 0.42) * (0.75 + 0.25 * cragMed);
        cavityShadow = mix(1.0, pow(clamp(nrm.a, 0.1, 1.0), 1.8), 0.65);
        roughness = clamp(0.62 + 0.28 * cragMed - 0.10 * cragFine, 0.35, 0.94);

        float wetZone = 1.0 - smoothstep(0.05, 0.90, heightAboveTide);
        albedo *= mix(float3(1.0), float3(0.50, 0.54, 0.53), wetZone);
        roughness = mix(roughness, 0.16, wetZone * 0.85);
        specStrength = mix(0.06, 0.48, wetZone) * cavityShadow;
    } else if (mat == 9) {
        float blink = 0.50 + 0.50 * sin(u.timeNightGolden.x * 2.5);
        return float4(float3(2.8, 0.16, 0.10) * blink * (0.28 + 0.72 * u.timeNightGolden.y), 1.0);
    } else if (mat == 10) {
        float nightGlow = smoothstep(0.05, 0.60, u.timeNightGolden.y);
        return float4(mix(float3(0.24, 0.22, 0.20), float3(3.6, 2.4, 1.15), nightGlow), 1.0);
    }

    // 立体双光源系统：太阳/月光主方向直射 + 半球清冷天光（赋予岩石顶面/背阴面纯正的青蓝灰质感！）
    float3 sunDir = normalize(u.sunDirAndEl.xyz);
    float rawDot = dot(n, sunDir);
    float ndl = max(rawDot, 0.0) * cavityShadow;
    // 钢桥采用轻包裹(0.05)保留强烈的西亮南暗立体棱面反差！
    float bridgeNdl = clamp((rawDot + 0.05) / 1.05, 0.0, 1.0);
    float3 sunDirect = u.sunColor.xyz * ((mat == 1 || mat == 2) ? bridgeNdl : ndl);

    float skyUp = clamp(n.y * 0.55 + 0.45, 0.0, 1.0);
    float sunSideBounce = clamp(dot(n, normalize(float3(sunDir.x, 0.0, sunDir.z))) * 0.5 + 0.5, 0.0, 1.0) * u.timeNightGolden.z;
    float3 hemiAmbient = u.ambientSky.xyz * (0.48 + 1.05 * skyUp) + u.hazeWarm.xyz * (0.07 * sunSideBounce);

    float3 hVec = normalize(sunDir + v);
    float spec = pow(max(dot(n, hVec), 0.0), mix(14.0, 360.0, 1.0 - roughness)) * specStrength;

    // 岩石与鹅卵石表面的天空菲涅尔微反射（对照 4K 图 2/图 3 青灰色岩面光泽！）
    float3 envSpec = float3(0.0);
    if (mat == 8 || mat == 11) {
        float fres = pow(1.0 - max(dot(n, v), 0.0), 3.8);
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
"""
}
