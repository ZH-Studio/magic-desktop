// GoldenGate MSL 着色器源 Part 1：共享物理天空 + 4x MSAA 不透明 3D PBR 通道（含湿润镜面沙滩、节理海蚀岩、风化钢构与混凝土）。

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
    float4 timeNightGolden; // time, nightFactor, goldenFactor, unused
    float4 sunDirAndEl;     // xyz sunDir, w sunElevationDeg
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

// 物理瑞利 + 米氏前向散射天空（精确对标 Apple 原片：左下炽烈琥珀金 → 中上暖粉灰 → 右上深邃钢蓝）
float3 gg_skyColor(float3 rayDir, constant GGFrameUniforms &u) {
    float el = max(rayDir.y, -0.02);
    float az = atan2(rayDir.x, rayDir.z);
    float sunAz = atan2(u.sunDirAndEl.x, u.sunDirAndEl.z);
    float dAz = abs(az - sunAz);
    dAz = min(dAz, 6.2831853 - dAz);

    // 方位角平滑渐变：西侧暖阳区 → 东侧深暮蓝区
    float westBroad = 1.0 - smoothstep(0.05, 1.55, dAz);
    float westCore  = exp(-dAz * dAz * 2.6);

    float3 zenith  = mix(u.skyZenithEast.xyz, u.skyZenithWest.xyz, pow(westBroad, 1.25));
    float3 horizon = mix(u.skyHorizonEast.xyz, u.skyHorizonWest.xyz, pow(westBroad, 0.90));

    // 垂直大气密度衰减曲线：地平线暖色带厚度适中，向上平滑进入纯净暮蓝天顶
    float hCurve = pow(clamp(el / 0.44, 0.0, 1.0), 0.62);
    float3 col = mix(horizon, zenith, hCurve);

    // 低空大气琥珀色散射光带与米氏太阳光晕（太阳在画面左侧边缘外，金色余晖横向漫入 Marin 山脊上方）
    float horizonBand = exp(-max(el, 0.0) * 16.0);
    col += u.skyHorizonWest.xyz * (0.42 * westCore * horizonBand);

    float cosTheta = max(dot(rayDir, u.sunDirAndEl.xyz), 0.0);
    col += u.sunColor.xyz * (0.20 * pow(cosTheta, 7.0) + 0.65 * pow(cosTheta, 42.0) + 1.8 * pow(cosTheta, 380.0));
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
    // 标准正向 NDC：p.y = +1 为屏幕顶部（向上 +camUp）
    o.rayDir = u.camFwd.xyz + u.camRight.xyz * (p.x * tanHalf * aspect) + u.camUp.xyz * (p.y * tanHalf);
    return o;
}

fragment float4 gg_sky_fragment(SkyVOut in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    float3 rd = normalize(in.rayDir);
    float3 col = gg_skyColor(rd, u);
    // 夜晚模式星空
    if (u.timeNightGolden.y > 0.15 && rd.y > 0.02) {
        float2 sp = rd.xz / (rd.y + 0.35) * 420.0;
        float2 cell = floor(sp);
        float2 f = fract(sp) - 0.5;
        float rnd = gg_hash(cell);
        if (rnd > 0.994) {
            float d = length(f);
            float star = smoothstep(0.32, 0.02, d) * (0.5 + 0.5 * sin(u.timeNightGolden.x * 2.3 + rnd * 40.0));
            col += float3(0.95, 0.97, 1.05) * star * 1.8 * u.timeNightGolden.y * smoothstep(0.02, 0.22, rd.y);
        }
    }
    return float4(col, 1.0);
}

// MARK: - 不透明 3D PBR 通道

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
                                   texture2d<float> rockAlbedo  [[texture(0)]],
                                   texture2d<float> rockNormal  [[texture(1)]],
                                   texture2d<float> concreteAlb [[texture(2)]],
                                   sampler smp [[sampler(0)]]) {
    float3 n = normalize(in.normal);
    float3 v = normalize(u.camPos.xyz - in.worldPos);
    float dist = length(u.camPos.xyz - in.worldPos);
    uint mat = uint(in.materialID + 0.5);

    float3 albedo = float3(0.5);
    float roughness = 0.80;
    float specStrength = 0.08;
    float ao = in.ao;

    if (mat == 1) {
        // 金门大桥国际橘钢材（International Orange：西立面受落日照射呈浓郁朱红暖橙，背光东面呈深暗红褐）
        float weather = gg_fbm(in.uv * 5.0);
        float panelSeam = 0.92 + 0.12 * sin(in.uv.x * 85.0);
        float3 ioLit  = float3(0.76, 0.185, 0.055);
        float3 ioAged = float3(0.54, 0.135, 0.045);
        albedo = mix(ioLit, ioAged, weather * 0.45) * panelSeam;
        roughness = 0.46 + 0.20 * weather;
        specStrength = 0.26;
    } else if (mat == 2) {
        // Art Deco 风化灰白暖光混凝土（Pylon S1/S2 与右侧大型锚碇挡墙）
        float4 tex = concreteAlb.sample(smp, in.uv);
        albedo = tex.rgb * float3(1.06, 0.98, 0.88);
        roughness = mix(0.68, 0.94, tex.a);
        specStrength = 0.10;
    } else if (mat == 3) {
        // 桥面暗部与堡垒窗洞深影
        albedo = float3(0.08, 0.075, 0.075);
        roughness = 0.92;
    } else if (mat == 4) {
        // 悬链主缆与吊索（圆管国际橘钢索，带各向异性高光）
        albedo = float3(0.74, 0.21, 0.07);
        roughness = 0.34;
        specStrength = 0.42;
    } else if (mat == 5) {
        // Fort Point 历史红砖要塞
        float row = floor(in.uv.y * 36.0);
        float colPhase = fract(in.uv.x * 16.0 + row * 0.5);
        float mortar = (colPhase < 0.06 || fract(in.uv.y * 36.0) < 0.08) ? 1.0 : 0.0;
        float3 brick = float3(0.36, 0.13, 0.075) * (0.86 + 0.28 * gg_noise(in.uv * 64.0));
        albedo = mix(brick, float3(0.24, 0.19, 0.15), mortar * 0.7);
        roughness = 0.90;
    } else if (mat == 6) {
        // Marin Headlands 远山（深橄榄褐山体基色 + 山坡草甸微纹理，主要由下方米氏散射体积霞雾塑造层次）
        float veg = gg_fbm(in.worldPos.xz * 0.0045);
        albedo = mix(float3(0.055, 0.048, 0.036), float3(0.105, 0.082, 0.052), veg);
        roughness = 0.98;
        specStrength = 0.01;
    } else if (mat == 7) {
        // Marshall's Beach 退潮湿润镜面沙滩（核心写实细节：低潮湿沙像镜子一样倒映橙红天空与桥影！）
        float grain = gg_fbm(in.worldPos.xz * 1.8);
        float3 drySand = float3(0.34, 0.27, 0.20) * (0.90 + 0.20 * grain);
        float3 wetSand = float3(0.13, 0.10, 0.08) * (0.92 + 0.16 * grain);
        // 海拔 -0.4..+1.05m 之间为退潮水膜镜面区
        float wetFilm = 1.0 - smoothstep(0.15, 1.15, in.worldPos.y);
        albedo = mix(drySand, wetSand, wetFilm);
        roughness = mix(0.88, 0.07, wetFilm);
        specStrength = mix(0.03, 0.65, wetFilm);

        float3 sunDir = u.sunDirAndEl.xyz;
        float ndl = max(dot(n, sunDir), 0.0);
        float3 direct = albedo * (u.sunColor.xyz * ndl * (1.0 - u.timeNightGolden.y) + u.ambientSky.xyz * 0.85);

        // 湿沙水膜菲涅尔天空与暖霞反射
        float3 reflDir = reflect(-v, normalize(n + float3((grain - 0.5) * 0.03, 0.0, (grain - 0.5) * 0.03)));
        reflDir.y = max(reflDir.y, 0.02);
        float3 envRefl = gg_skyColor(normalize(reflDir), u);
        // 右侧桥体下方沙滩叠加一抹国际橘桥影反射暖调
        float bridgeReflMask = smoothstep(-95.0, -45.0, in.worldPos.x) * (1.0 - smoothstep(-480.0, -350.0, in.worldPos.z));
        envRefl = mix(envRefl, float3(0.75, 0.26, 0.09) * (0.4 + 0.6 * u.timeNightGolden.z), bridgeReflMask * 0.45);
        float fresnel = 0.02 + 0.98 * pow(1.0 - max(dot(n, v), 0.0), 4.2);
        float3 sandCol = mix(direct, envRefl * 0.78, clamp(wetFilm * fresnel * 0.92, 0.0, 0.85));
        return float4(sandCol, 1.0);
    } else if (mat == 8) {
        // Franciscan 海岸海蚀礁石与岸滩卵石（展现真实硅质岩/玄武岩裂面肌理、左侧暖金受光面与顶面冷蓝天光，绝不死黑！）
        float4 alb = rockAlbedo.sample(smp, in.uv);
        float4 nrmTex = rockNormal.sample(smp, in.uv);
        albedo = alb.rgb * 1.18 + float3(0.025, 0.022, 0.020);

        float3 dpx = dfdx(in.worldPos);
        float3 dpy = dfdy(in.worldPos);
        float3 N = normalize(n);
        float3 T = normalize(dpx - N * dot(N, dpx) + float3(1e-5, 0, 0));
        float3 B = normalize(cross(N, T));
        float3 tn = nrmTex.xyz * 2.0 - 1.0;
        n = normalize(T * tn.x * 0.75 + B * tn.y * 0.75 + N * max(tn.z, 0.35));
        ao *= mix(1.0, nrmTex.a, 0.55);
        roughness = mix(0.48, 0.86, alb.a);

        // 潮间带浪花浸湿区（y < 0.95m）：湿润深沉并泛起水膜冷蓝反光
        float wetZone = 1.0 - smoothstep(0.15, 1.05, in.worldPos.y);
        albedo *= mix(1.0, 0.62, wetZone);
        roughness = mix(roughness, 0.12, wetZone * 0.88);
        specStrength = mix(0.10, 0.60, wetZone);
    } else if (mat == 9) {
        float blink = 0.55 + 0.45 * sin(u.timeNightGolden.x * 2.4);
        return float4(float3(2.4, 0.18, 0.12) * blink * (0.25 + 0.75 * u.timeNightGolden.y), 1.0);
    } else if (mat == 10) {
        float nightGlow = smoothstep(0.05, 0.65, u.timeNightGolden.y);
        return float4(mix(float3(0.25, 0.22, 0.20), float3(3.2, 2.2, 1.1), nightGlow), 1.0);
    }

    // 物理光照：左侧低角暖阳直射 + 上方半球天光漫射 + 湿岩菲涅尔天光高光
    float3 sunDir = u.sunDirAndEl.xyz;
    float ndl = max(dot(n, sunDir), 0.0);
    // 软包裹漫反射使钢结构与岩石暗部过渡层次丰富不死黑
    float wrapNdl = clamp((dot(n, sunDir) + 0.12) / 1.12, 0.0, 1.0);
    float3 sunDirect = u.sunColor.xyz * ((mat == 1 || mat == 2) ? wrapNdl : ndl) * (1.0 - u.timeNightGolden.y * 0.95);

    // 半球环境光：朝上法线接收冷蓝天顶光（原片礁石顶面标志性的冷蓝灰光泽！），朝西法线接收暖霞漫射光
    float skyUp = clamp(n.y * 0.5 + 0.5, 0.0, 1.0);
    float westBounce = clamp(-n.x * 0.5 + 0.5, 0.0, 1.0) * u.timeNightGolden.z;
    float3 hemiAmbient = u.ambientSky.xyz * (0.45 + 0.95 * skyUp) + u.hazeWarm.xyz * (0.09 * westBounce);

    float3 hVec = normalize(sunDir + v);
    float spec = pow(max(dot(n, hVec), 0.0), mix(12.0, 320.0, 1.0 - roughness)) * specStrength;

    // 湿润岩石表面的冷蓝天空菲涅尔光泽（赋予近景礁石湿漉漉的电影实拍质感！）
    float3 envSpec = float3(0.0);
    if (mat == 8) {
        float fres = pow(1.0 - max(dot(n, v), 0.0), 4.0);
        float3 rDir = reflect(-v, n);
        rDir.y = max(rDir.y, 0.05);
        envSpec = gg_skyColor(normalize(rDir), u) * fres * (1.0 - roughness) * 0.52;
    }

    float3 col = albedo * (sunDirect + hemiAmbient) * ao + u.sunColor.xyz * spec * ndl + envSpec;

    // 夜晚模式金门大桥结构景观照明（塔身暖光洗墙灯）
    if (u.timeNightGolden.y > 0.1 && (mat == 1 || mat == 2)) {
        float towerLight = exp(-abs(in.worldPos.y - 67.0) * 0.015) * 0.35;
        col += albedo * float3(1.6, 0.95, 0.45) * towerLight * u.timeNightGolden.y;
    }

    // 真实体积大气散射（Aerial Perspective）：
    // 近景礁石（<150m）几乎零雾化保持极高微对比度；中景大桥轻柔空气感；远景 Marin 山脉左浓金霞雾、右柔暮雾！
    float3 viewRay = normalize(in.worldPos - u.camPos.xyz);
    float sunAlign = max(dot(viewRay, sunDir), 0.0);
    float mieScatter = pow(sunAlign, 4.5);

    if (mat == 6) {
        // 远山专属多层大气霞雾：前山（2.6km）偏深褐剪影、后山（3.8km）金橙霞雾浓厚，还原原片叠嶂山峦层次！
        float distKm = dist * 0.001;
        float layerDepth = smoothstep(2.45, 4.10, distKm);
        float fogFactor = mix(0.54, 0.86, layerDepth);
        float lowMist = exp(-max(in.worldPos.y, 0.0) * 0.0075);
        float warmWeight = clamp(mieScatter * 1.55 + pow(sunAlign, 2.0) * 0.42, 0.0, 1.0);
        float3 hillHaze = mix(u.hazeCool.xyz * 0.42, u.hazeWarm.xyz * 0.85, warmWeight);
        col = mix(col, hillHaze * (1.0 - u.timeNightGolden.y * 0.8), clamp(fogFactor + 0.16 * lowMist, 0.0, 0.90));
    } else {
        float fogFactor = 1.0 - exp(-max(dist - 90.0, 0.0) * 0.00022);
        float3 airHaze = mix(u.hazeCool.xyz * 0.85, u.hazeWarm.xyz * 0.75, mieScatter);
        col = mix(col, airHaze, clamp(fogFactor * 0.48, 0.0, 0.55));
    }

    return float4(col, 1.0);
}
"""
}
