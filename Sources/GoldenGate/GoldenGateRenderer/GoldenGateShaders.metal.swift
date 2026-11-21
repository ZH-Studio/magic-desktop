// GoldenGate MSL 着色器源 Part 1：共享 uniform/工具 + 天空通道 + 不透明 3D PBR 通道。
// 与 Part 2（海洋 + 泛光 + 合成）拼接为单一 library 编译。

enum GGShaderSource {
    static let part1 = """
#include <metal_stdlib>
using namespace metal;

// MARK: - 帧级 Uniform（Swift 侧 GGFrameUniforms 镜像）

struct GGFrameUniforms {
    float4x4 viewProj;
    float4x4 invViewProj;
    float4 camPos;
    float4 camFwd;
    float4 camRight;
    float4 camUp;
    float4 resAndTan;       // res.x, res.y, tanHalfFovY, aspect
    float4 timeNightGolden; // time, nightFactor, goldenFactor, waveAmp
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

// MARK: - 顶点结构

struct GGVertexIn {
    float3 position   [[attribute(0)]];
    float3 normal     [[attribute(1)]];
    float2 uv         [[attribute(2)]];
    float  materialID [[attribute(3)]];
    float  ao         [[attribute(4)]];
};

struct GGOceanVertexIn {
    float2 worldXZ     [[attribute(0)]];
    float  detailWeight [[attribute(1)]];
    float  pad         [[attribute(2)]];
};

// MARK: - 共享工具

float3 gg_skyColor(float3 rayDir, constant GGFrameUniforms &u) {
    float el = rayDir.y;
    float az = atan2(rayDir.x, rayDir.z);
    // 暖光以太阳方位角为中心的紧凑光晕（±60° 衰减）——北/东向天空保持冷暮色
    float sunAz = atan2(u.sunDirAndEl.x, u.sunDirAndEl.z);
    float dAz = abs(az - sunAz);
    dAz = min(dAz, 6.28318 - dAz);   // 环角最短差
    float west = 1.0 - smoothstep(0.0, 1.05, dAz);
    float3 zenith = mix(u.skyZenithEast.xyz, u.skyZenithWest.xyz, west);
    float3 horizon = mix(u.skyHorizonEast.xyz, u.skyHorizonWest.xyz, west);
    float3 col = mix(horizon, zenith, smoothstep(0.0, 0.35, max(el, 0.0)));
    // 地平线海面辉光带
    col += u.skyHorizonWest.xyz * 0.55 * exp(-max(el, 0.0) * 26.0) * west;
    // 太阳圆盘 + 光晕（off-frame 左，只见 spill）
    float d = max(dot(rayDir, u.sunDirAndEl.xyz), 0.0);
    col += u.sunColor.xyz * 0.28 * pow(d, 12.0);
    col += u.sunColor.xyz * 1.4 * pow(d, 90.0);
    col += float3(1.3, 1.05, 0.8) * 2.4 * pow(d, 600.0);
    // 高层暮云条带（fbm 拉伸）
    float cl = fract(sin(dot(rayDir.xz * 8.0, float2(12.9898, 78.233))) * 43758.5453);
    cl = cl * 0.6 + fract(sin(dot(rayDir.xz * 23.0, float2(39.346, 74.236))) * 43758.5453) * 0.4;
    float cloudMask = smoothstep(0.48, 0.62, cl) * smoothstep(0.02, 0.09, el) * (1.0 - smoothstep(0.24, 0.5, el));
    float3 cloudCol = mix(u.hazeCool.xyz, u.skyHorizonWest.xyz * 0.85, west);
    col = mix(col, cloudCol, cloudMask * 0.32);
    return col;
}

float gg_hash(float2 p) {
    return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
}

float gg_noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(gg_hash(i), gg_hash(i + float2(1, 0)), f.x),
               mix(gg_hash(i + float2(0, 1)), gg_hash(i + float2(1, 1)), f.x), f.y);
}

float gg_fbm(float2 p) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) { v += a * gg_noise(p); p = p * 2.03 + 7.7; a *= 0.5; }
    return v;
}

// MARK: - 天空通道（全屏三角形，先于几何绘制，不写深度）

struct SkyVOut {
    float4 pos [[position]];
    float3 rayDir;
};

vertex SkyVOut gg_sky_vertex(uint vid [[vertex_id]], constant GGFrameUniforms &u [[buffer(0)]]) {
    float2 quad[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    float2 p = quad[vid];
    SkyVOut o;
    o.pos = float4(p, 0.9999, 1.0);
    float2 ndc = p;
    float tanHalf = u.resAndTan.z;
    float aspect = u.resAndTan.w;
    // 纹理行 0（屏幕顶）对应 NDC y=-1：up 项取 -ndc.y 使屏幕顶射线朝上
    o.rayDir = normalize(u.camFwd.xyz + u.camRight.xyz * (ndc.x * tanHalf * aspect) + u.camUp.xyz * (-ndc.y * tanHalf));
    return o;
}

fragment float4 gg_sky_fragment(SkyVOut in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    float3 col = gg_skyColor(normalize(in.rayDir), u);
    // 夜景星海（nightFactor 权重）
    if (u.timeNightGolden.y > 0.15) {
        float2 sPos = in.rayDir.xz / max(length(in.rayDir.xz), 1e-4) * 1.9;
        float star = pow(gg_hash(floor(sPos * 680.0)), 82.0);
        float twinkle = 0.6 + 0.4 * sin(u.timeNightGolden.x * 2.1 + gg_hash(floor(sPos * 680.0) + 3.1) * 6.28);
        col += float3(0.9, 0.95, 1.1) * star * 2.8 * twinkle * u.timeNightGolden.y * smoothstep(0.06, 0.25, in.rayDir.y);
    }
    return float4(col, 1.0);
}

// MARK: - 不透明 3D 通道（天空之后绘制，深度测试开启）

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
    float4 wp = float4(in.position, 1.0);
    o.pos = u.viewProj * wp;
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

    float3 albedo;
    float roughness = 0.85;
    float specStrength = 0.06;

    if (mat == 1) { // steelOrange：国际橘风化钢板
        float weather = gg_fbm(in.uv * 6.0);
        float flute = 0.5 + 0.5 * sin(in.uv.x * 110.0);
        float3 fresh = float3(0.82, 0.32, 0.10);
        float3 worn  = float3(0.48, 0.20, 0.10);
        albedo = mix(fresh, worn, weather * 0.55) * (0.94 + 0.10 * flute);
        roughness = 0.42 + 0.25 * weather;
        specStrength = 0.22;
    } else if (mat == 2) { // concretePylon：风化混凝土（Art Deco 塔墩/挡墙）
        float4 tex = concreteAlb.sample(smp, in.uv * 0.85);
        albedo = tex.rgb;
        roughness = mix(0.75, 1.0, tex.a);
    } else if (mat == 3) { // roadwayDeck
        albedo = float3(0.13, 0.125, 0.12);
        roughness = 0.9;
    } else if (mat == 4) { // cableSteel
        albedo = float3(0.72, 0.42, 0.22);
        roughness = 0.35;
        specStrength = 0.5;
    } else if (mat == 5) { // brickFort
        float brickRow = floor(in.uv.y * 42.0);
        float brickPhase = fract(in.uv.x * 14.0 + brickRow * 0.5);
        float mortar = (brickPhase < 0.06 || fract(in.uv.y * 42.0) < 0.09) ? 1.0 : 0.0;
        float3 brick = float3(0.34, 0.15, 0.10) * (0.85 + 0.3 * gg_noise(in.uv * 80.0));
        albedo = mix(brick, float3(0.24, 0.21, 0.18), mortar * 0.85);
        roughness = 0.95;
    } else if (mat == 6) { // distantHills：远山（强大气透视）
        float veg = gg_fbm(in.worldPos.xz * 0.006);
        albedo = mix(float3(0.075, 0.07, 0.055), float3(0.14, 0.115, 0.075), veg);
        roughness = 1.0;
    } else if (mat == 7) { // wetBeachSand：退潮湿润镜面沙滩
        float rip = gg_fbm(float2(in.uv.x * 240.0, in.uv.y * 40.0));
        albedo = mix(float3(0.28, 0.24, 0.18), float3(0.38, 0.33, 0.25), rip);
        float wetness = 1.0 - smoothstep(0.3, 3.5, in.worldPos.y);
        roughness = mix(0.95, 0.10, wetness);
        specStrength = mix(0.02, 0.55, wetness);
    } else if (mat == 8) { // coastalRock：Franciscan 礁石（PBR 贴图）
        float4 alb = rockAlbedo.sample(smp, in.uv);
        albedo = alb.rgb;
        float4 nrmTex = rockNormal.sample(smp, in.uv);
        // 屏幕空间 TBN（无切线属性的近似）
        float3 dpx = dfdx(in.worldPos);
        float3 dpy = dfdy(in.worldPos);
        float3 N = normalize(n);
        float3 T = normalize(dpx - N * dot(N, dpx));
        float3 B = normalize(dpy - N * dot(N, dpy));
        float3 tn = nrmTex.xyz * 2.0 - 1.0;
        n = normalize(T * tn.x + B * tn.y + N * tn.z);
        in.ao = in.ao * mix(1.0, nrmTex.a, 0.65);
        roughness = mix(0.75, 1.0, alb.a);
        // 水线湿润：入水段变暗带光泽
        float wetness = 1.0 - smoothstep(-0.8, 1.6, in.worldPos.y);
        albedo *= mix(1.0, 0.55, wetness * 0.8);
        roughness = mix(roughness, 0.18, wetness * 0.85);
        specStrength = mix(0.05, 0.4, wetness);
    } else if (mat == 9) { // beaconRed：塔顶航标灯（HDR 发光，驱动泛光）
        float blink = 0.55 + 0.45 * sin(u.timeNightGolden.x * 2.4);
        return float4(float3(2.8, 0.22, 0.15) * blink, 1.0);
    } else if (mat == 10) { // bridgeLampWarm：桥面暖钠灯
        return float4(float3(2.6, 1.9, 1.05) * (0.25 + 0.75 * u.timeNightGolden.y + 0.15), 1.0);
    } else {
        albedo = float3(0.5, 0.5, 0.5);
    }

    // 双光源：低角暖阳直射 + 上方冷天光
    float3 sunN = max(dot(n, u.sunDirAndEl.xyz), 0.0);
    float3 sunLit = u.sunColor.xyz * sunN * (1.0 - u.timeNightGolden.y * 0.96);
    // 逆光透射增亮（薄结构被落日穿透）
    float backLight = pow(max(dot(-v, u.sunDirAndEl.xyz), 0.0), 3.0) * 0.28;
    float3 ambient = u.ambientSky.xyz * (0.55 + 0.45 * n.y);

    float3 h = normalize(u.sunDirAndEl.xyz + v);
    float spec = pow(max(dot(n, h), 0.0), mix(6.0, 600.0, 1.0 - roughness)) * specStrength;
    float3 col = albedo * (sunLit + ambient) * in.ao + u.sunColor.xyz * spec * sunN + albedo * backLight * u.sunColor.xyz * 0.3;

    // 大气透视（体积霞雾）：距离 + 山体高度混合暖/冷雾（远山浓暖逆光雾）
    float fogT = 1.0 - exp(-dist * 0.00035);
    float hazeMix = fogT * (0.75 + 0.25 * u.timeNightGolden.z);
    float3 hazeCol = mix(u.hazeCool.xyz, u.hazeWarm.xyz, 0.5 + 0.5 * dot(normalize(in.worldPos - u.camPos.xyz), u.sunDirAndEl.xyz));
    col = mix(col, hazeCol * (1.0 - u.timeNightGolden.y * 0.55), hazeMix * (mat == 6 ? 0.78 : 0.35));

    return float4(col, 1.0);
}
"""
}
