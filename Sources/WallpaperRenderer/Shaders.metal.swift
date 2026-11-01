/// Metal Shading Language 源码（运行时经 `device.makeLibrary(source:options:)` 编译，
/// throws 版本抛出的 NSError 携带 MSL 诊断行号）。
///
/// 布局双向锁定：MSL 侧 `static_assert`/`__builtin_offsetof` 在 makeLibrary 时校验，
/// Swift 侧 `MSLayout.verify()` 断言镜像结构偏移一致。
enum ShaderSource {
    static let main = """
#include <metal_stdlib>
using namespace metal;

// ===== 顶点着色器：全屏三角形带 =====
struct VertexOut {
    float4 position [[position]];
};

vertex VertexOut wallpaper_vertex(uint vid [[vertex_id]]) {
    float2 pos[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
    VertexOut o;
    o.position = float4(pos[vid], 0, 1);
    return o;
}

// ===== Uniform 布局（与 Swift 侧 MSLayout 常量严格镜像）=====
// PlanetUniform 32 字节：center 0..8, radius 8..12, texIndex 12..16,
// flags 16..20, rotation 20..24, lightDir 24..32
struct PlanetUniform {
    float2 center;      // 逻辑坐标（y 向下）
    float radius;       // 逻辑像素
    float texIndex;     // 纹理数组层（-1 = 无贴图，灰球）
    float flags;        // bit0 大气 bit1 云 bit2 环（转 int 位测试）
    float rotation;     // 自转经度偏移（弧度；非自转天体 0。原 _pad 补齐位，lightDir 8 字节对齐保持）
    float2 lightDir;    // 指向太阳（屏幕平面单位向量）
};

// Uniforms 896 字节：res 0..8, planetCount 8..12, _pad 12..16,
// planets[26] 16..848, comet 848..864, cometDir 864..872,
// sunRadius 872..876, _pad2 876..880, sunCenter 880..888,
// milkyAngle 888..892, _pad3 892..896
struct Uniforms {
    float2 res;         // 渲染目标像素
    uint planetCount;
    uint _pad;
    PlanetUniform planets[26];
    float4 comet;       // xy 中心（逻辑）, z 彗尾长, w 未用
    float2 cometDir;    // 彗尾方向（反太阳）
    float sunRadius;    // 逻辑
    float _pad2;
    float2 sunCenter;   // 逻辑
    float milkyAngle;   // 弧度
    float _pad3;
};

static_assert(sizeof(float2) == 8, "float2 size 8");
static_assert(alignof(float2) == 8, "float2 align 8");
static_assert(sizeof(PlanetUniform) == 32, "PlanetUniform 32 字节（Swift 镜像断言）");
static_assert(sizeof(Uniforms) == 896, "Uniforms 896 字节（Swift 打包断言）");
static_assert(__builtin_offsetof(Uniforms, planets) == 16, "planets 偏移 16");
static_assert(__builtin_offsetof(Uniforms, comet) == 848, "comet 偏移 848");
static_assert(__builtin_offsetof(Uniforms, cometDir) == 864, "cometDir 偏移 864");
static_assert(__builtin_offsetof(Uniforms, sunRadius) == 872, "sunRadius 偏移 872");
static_assert(__builtin_offsetof(Uniforms, sunCenter) == 880, "sunCenter 偏移 880");
static_assert(__builtin_offsetof(Uniforms, milkyAngle) == 888, "milkyAngle 偏移 888");

static float hash21(float2 p) {
    p = fract(p * float2(233.34, 851.73));
    p += dot(p, p + 23.45);
    return fract(p.x * p.y);
}

static float vnoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash21(i), b = hash21(i + float2(1, 0));
    float c = hash21(i + float2(0, 1)), d = hash21(i + float2(1, 1));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

static float3 background(float2 uv, float aspect, float milkyAngle, float2 sunC) {
    float2 p = uv; p.x *= aspect;
    // 深空渐变（2026-11-01 视觉调优：整体提亮、压平暗角——过黑的边缘让外太阳系天体
    //（海王星/柯伊伯带）辨识度下降；中心亮域保留太阳主导的视觉锚点）
    float d = length(p);
    float g = smoothstep(0.1, 0.85, d);
    float3 col = g < 0.5 ? mix(float3(0.055, 0.075, 0.145), float3(0.039, 0.055, 0.112), g * 2.0)
                         : mix(float3(0.039, 0.055, 0.112), float3(0.026, 0.037, 0.078), g * 2.0 - 1.0);
    // 三层星野（2026-11-01 调优：整体减淡 ×0.55、近层大星再压——白点抢行星视线）
    for (int L = 0; L < 3; L++) {
        float grid = 26.0 * (L + 1.5);
        float2 id = floor(p * grid);
        float2 gv = fract(p * grid) - 0.5;
        float h = hash21(id + float2(L * 13.7, L * 7.1));
        if (h > 0.953 + 0.013 * L) {   // 密度减半：~800 颗 ≈ 标准暗郊夜空
            float2 off = float2(hash21(id + 3.1), hash21(id + 9.7)) - 0.5;
            float star = smoothstep(0.5, 0.0, length(gv - off * 0.7));
            float bright = (h - 0.9) * 10.0;
            float temp = hash21(id + 5.5);
            float3 sc = temp < 0.5 ? float3(0.87, 0.90, 1.0) : (temp < 0.8 ? float3(1) : float3(1.0, 0.91, 0.80));
            // L=0 最亮层 ×0.4、L=1 ×0.55、L=2 ×0.7：近层亮星是"抢视线"主因
            float layerGain = (L == 0) ? 0.4 : ((L == 1) ? 0.55 : 0.7);
            col += sc * star * bright * (0.35 + 0.4 * (1.0 - float(L) / 3.0)) * layerGain;
        }
    }
    // 银河带
    float ca = cos(milkyAngle), sa = sin(milkyAngle);
    float2 q = float2(p.x * ca - p.y * sa, p.x * sa + p.y * ca);
    float band = exp(-pow(q.y / 0.115, 2.0));   // 带宽 0.09→0.115：真实暗夜的银河相当醒目
    float glow = vnoise(q * float2(3.0, 9.0)) * 0.7 + vnoise(q * float2(9.0, 27.0)) * 0.3;
    col += float3(0.58, 0.65, 0.84) * band * (0.11 + 0.21 * glow) * 0.8;   // 光雾提亮：暗夜银河应有的存在感
    // 银河密集微星（×0.4 减淡）
    float mgrid = 220.0;
    float2 mid = floor(p * mgrid);
    float mh = hash21(mid);
    if (mh > 0.85) {   // 可辨微星砍到 1/3：真实的银河恒星大多不可分辨
        float2 mgv = fract(p * mgrid) - 0.5;
        float2 moff = (float2(hash21(mid + 1.3), hash21(mid + 2.7)) - 0.5) * 0.8;
        float mstar = smoothstep(0.35, 0.0, length(mgv - moff));
        col += float3(0.81, 0.85, 0.95) * mstar * band * 0.35;
    }
    // 尘埃暗带
    float dust = vnoise(q * float2(5.0, 15.0) + 7.7);
    col *= 1.0 - band * smoothstep(0.5, 0.9, dust) * 0.6;   // 尘埃暗带稍强：给银河结构感
    // 太阳辉光（p.x 已乘 aspect，sunC 传入的是 uv 空间值需同样换算；太阳恒在 (0,0)，此修正为非中心预留）
    float2 sc = float2(sunC.x * aspect, sunC.y);
    float sd = length(p - sc);
    col += float3(1.0, 0.72, 0.35) * exp(-pow(sd / 0.16, 2.0)) * 0.9;
    col += float3(1.0, 0.84, 0.43) * exp(-pow(sd / 0.09, 2.0));
    return col;
}

// ===== 趟 A′：背景（渐变/星野/银河 + 太阳核心 + 彗尾），无混合 =====
// 整趟不透明（alpha 1 全屏），作为轨道线/带点/行星混合的目标底。
fragment float4 background_fragment(
    VertexOut in [[stage_in]],
    constant Uniforms &u [[buffer(0)]])
{
    float2 fragPx = in.position.xy;
    float2 uv = (fragPx - 0.5 * u.res) / u.res.y;   // y ∈ ±0.5
    float aspect = u.res.x / u.res.y;
    // 逻辑坐标（720×450 基准）
    float2 logical = uv * 450.0;
    float3 col = background(uv, aspect, u.milkyAngle, u.sunCenter * (1.0 / 450.0));

    // 太阳核心
    float sd = length(logical - u.sunCenter);
    if (sd < u.sunRadius) {
        float2 lc = (u.sunCenter - logical) / max(u.sunRadius, 0.001);
        float t = clamp(length(lc), 0.0, 1.0);
        col = mix(float3(1.0, 0.97, 0.90), mix(float3(1.0, 0.91, 0.64), float3(1.0, 0.62, 0.18), t), t);
    }

    // 彗尾
    if (u.comet.z > 0.0) {
        float2 rel = logical - u.comet.xy;
        float along = dot(rel, u.cometDir);
        float across = length(rel - u.cometDir * along);
        if (along > 0 && along < u.comet.z) {
            float fall = 1.0 - along / u.comet.z;
            float wide = 2.0 + 5.0 * (1.0 - fall);
            float a = smoothstep(wide, 0.0, across) * fall * 0.8;
            col += float3(0.55, 0.75, 1.0) * a;
        }
    }
    return float4(col, 1.0);
}

// ===== 趟 A″：行星循环（行星 + 贴图卫星 + 灰球天体；含环/云/大气）=====
// 与背景分趟后以"预乘 over 累加"合成：输出直通色 = accP/accA、覆盖 alpha = accA，
// 硬件混合 sourceAlpha/oneMinusSourceAlpha 完成与背景/轨道线/带点的叠放。
// 行星间遮挡由绘制顺序保证：uniforms 数组经 CPU 按 center.y 升序（远→近）排序，
// 球盘 alpha=1 直接替换先累加者 → 近侧（屏幕 y 大）压在远侧之上。
fragment float4 planets_fragment(
    VertexOut in [[stage_in]],
    constant Uniforms &u [[buffer(0)]],
    texture2d_array<float, access::sample> texArray [[texture(0)]],
    texture2d<float, access::sample> ringTex [[texture(1)]],
    sampler smp [[sampler(0)]])
{
    float2 fragPx = in.position.xy;
    float2 uv = (fragPx - 0.5 * u.res) / u.res.y;   // y ∈ ±0.5
    // 逻辑坐标（720×450 基准）
    float2 logical = uv * 450.0;

    float3 accP = float3(0.0);   // 预乘 RGB 累加
    float accA = 0.0;            // 覆盖 alpha 累加
    // over 合成：层 (c, a) 压在累加结果上 → accP' = c·a + accP·(1−a)，accA' = a + accA·(1−a)
    //（与单趟版的顺序 mix(col, c, a) 逐层等价）

    for (uint i = 0; i < u.planetCount; i++) {
        PlanetUniform pl = u.planets[i];
        int fl = int(pl.flags);   // float 不能按位与 → int 位测试
        float2 rel = logical - pl.center;
        float dd = length(rel);

        // 土星环采样（一次）。环面掠射压扁（sin 12°）；屏幕上 rp.y < 0 = 远侧（行星背后），
        // rp.y > 0 = 近侧（屏幕下半，物理在行星前方）。
        // 环贴图以 premultipliedLast 上传（RGB 已乘 alpha）→ 逆预乘恢复直通色，
        // 否则混合再按 alpha 乘一次会得有效亮度 ≈ α²
        float3 ringRGB = float3(0.0);
        float ringA = 0.0;
        bool ringFar = false, ringNear = false;
        if ((fl & 4) != 0) {
            float2 rp = rel; rp.y /= 0.2079;
            float rn = length(rp) / pl.radius;
            if (rn > 1.24 && rn < 2.30) {
                float4 ringS = ringTex.sample(smp, float2((rn - 1.24) / 1.06, 0.5));
                ringRGB = ringS.rgb / max(ringS.a, 1e-4);   // 逆预乘，恢复直通色
                float shade = 0.55 + 0.45 * clamp(dot(normalize(rel), pl.lightDir) * 0.5 + 0.5, 0.0, 1.0);
                ringRGB *= shade;
                ringA = ringS.a * 0.9;
                if (rp.y < 0.0) ringFar = true; else ringNear = true;
            }
        }

        // 远侧环：画在球盘之前 → 随后被球盘（alpha 1 替换）遮挡，物理正确（环在行星背后）
        if (ringFar) {
            accP = ringRGB * ringA + accP * (1.0 - ringA);
            accA = ringA + accA * (1.0 - ringA);
        }

        if (dd < pl.radius) {
            // 正射投影重建球面法线
            float2 n2 = rel / max(pl.radius, 0.001);
            float nz = sqrt(max(0.0, 1.0 - dot(n2, n2)));
            float3 n = float3(n2, -nz);   // 屏幕坐标 y 向下 → 球面朝观察者
            // 光照方向：光来自太阳一侧（lightDir 指向太阳），略偏观察者
            float3 L = normalize(float3(pl.lightDir, -0.35));
            float ndl = max(dot(n, L), 0.0);
            // 等距柱状 UV：贴图 v=0（上行）= 北极，屏幕盘顶（n.y<0）须采样 v<0.5。
            // 探针校正（Task 11）：原公式 asin(-n.y)/π+0.5 上下颠倒（盘顶采到了南半球贴图）。
            // 自转（恒星日）：rotation 是弧度经度偏移，折算贴图 u 单位须 /2π（一圈 = 1.0 u）。
            // 先 fmod 回绕再修负值：rotation 不取模、随天数累积（一年后地球 ≈ 2300 rad），
            // 采样器 sAddressMode=.repeat 虽可溢出采样，但大数直接进采样坐标有 float 精度损失。
            // 云层采样与本体的 lon 相同 → 云随本体同转（地球）。环/大气/光照不随自转动。
            float lon = fmod(atan2(n.x, nz) / (2.0 * 3.14159265) + 0.5
                             + pl.rotation / (2.0 * 3.14159265), 1.0);
            if (lon < 0.0) lon += 1.0;
            float lat = asin(clamp(n.y, -1.0, 1.0)) / 3.14159265 + 0.5;
            float3 albedo = float3(0.7);
            if (pl.texIndex >= 0.0) {
                albedo = texArray.sample(smp, float2(lon, lat), uint(pl.texIndex)).rgb;
            }
            // spec §2.4 颜色修正：按纹理层分支
            if (pl.texIndex == 0.0) {
                // 水星 ×1.38 微暖（真实反照率偏暗，按经典影像观感提亮）
                albedo *= float3(1.449, 1.38, 1.325);
            } else if (pl.texIndex == 2.0) {
                // 地球：海洋提亮为通透天蓝 (1.25,1.32,1.42)，陆地 +10%，云/冰 +5%
                if (albedo.b > albedo.r * 1.2) albedo *= float3(1.25, 1.32, 1.42);
                else if (albedo.r > 0.78 && albedo.g > 0.78) albedo *= 1.05;
                else albedo *= 1.10;
            } else if (pl.texIndex == 9.0) {
                albedo *= 1.15;  // 月球
            } else {
                albedo *= 1.05;  // 其余行星微提亮
            }
            // 晨昏线 + 受光
            float lambert = pow(ndl, 0.75);
            float terminator = smoothstep(0.0, 0.35, ndl);
            float3 lit = albedo * (0.06 + 0.94 * lambert);
            lit = mix(albedo * 0.05, lit, terminator);
            // 高光
            lit += albedo * pow(ndl, 6.0) * 0.18;
            // 云层（地球）：spec §2.4 screen 语义 α0.75（保留晨昏线衰减）
            if ((fl & 2) != 0 && pl.texIndex == 2.0) {
                float3 cloud = texArray.sample(smp, float2(lon, lat), 3u).rgb;
                lit = 1.0 - (1.0 - lit) * (1.0 - cloud * terminator * 0.75);
            }
            float3 col = lit;
            // 大气边缘（地球/土卫六）
            if ((fl & 1) != 0) {
                float rim = smoothstep(0.72, 1.0, dd / pl.radius) * (0.25 + 0.75 * ndl);
                col = mix(col, float3(0.35, 0.55, 1.0), rim * 0.45);
            }
            // 球盘全覆盖（alpha 1 的 over = 直接替换，等价于单趟版的 col = lit）
            accP = col;
            accA = 1.0;
        } else if ((fl & 1) != 0 && dd < pl.radius * 1.45) {
            // 大气晕（球外，半透明压在下方内容上）
            float rim = smoothstep(1.45, 1.0, dd / pl.radius);
            float a = rim * 0.30;
            accP = float3(0.30, 0.50, 1.0) * a + accP * (1.0 - a);
            accA = a + accA * (1.0 - a);
        }

        // 近侧环：画在球盘之后 → 压在盘上，物理正确（环在行星前方，屏幕下半侧）
        if (ringNear) {
            accP = ringRGB * ringA + accP * (1.0 - ringA);
            accA = ringA + accA * (1.0 - ringA);
        }
    }

    return float4(accP / max(accA, 1e-4), accA);
}

// ===== 趟 B：轨道线 =====
struct LineOut {
    float4 position [[position]];
    float4 color [[user(locn0)]];
};

// 坐标链与全屏趟一致：logical/450 → uv（y ∈ ±0.5，y 向下）→ ndc = (uv.x·2/aspect, −uv.y·2)
// buffer(2) 复用背景/行星趟的同一 Uniforms（只用 res）。
vertex LineOut orbit_vertex(const device packed_float2 *pos [[buffer(0)]],
                            const device packed_float4 *col [[buffer(1)]],
                            constant Uniforms &u [[buffer(2)]],
                            uint vid [[vertex_id]]) {
    LineOut o;
    float2 uv = pos[vid] / 450.0;
    float aspect = u.res.x / u.res.y;
    o.position = float4(uv.x * 2.0 / aspect, -uv.y * 2.0, 0, 1);
    o.color = col[vid];
    return o;
}

fragment float4 orbit_fragment(LineOut in [[stage_in]]) {
    return in.color;   // 直通色，硬件按 sourceAlpha 混合
}

// ===== 趟 C：带点（点精灵） =====
struct PointOut {
    float4 position [[position]];
    float size [[point_size]];
    float4 color [[user(locn0)]];
};

// pts: (x, y, size, alpha)，逻辑坐标（720×450 基准）
vertex PointOut belt_vertex(const device packed_float4 *pts [[buffer(0)]],
                            constant Uniforms &u [[buffer(1)]],
                            uint vid [[vertex_id]]) {
    PointOut o;
    float2 uv = pts[vid].xy / 450.0;
    float aspect = u.res.x / u.res.y;
    float ppu = u.res.y / 450.0;   // 像素/逻辑单位
    o.position = float4(uv.x * 2.0 / aspect, -uv.y * 2.0, 0, 1);
    o.size = max(pts[vid].z * ppu, 1.0);
    o.color = float4(0.78, 0.80, 0.84, pts[vid].w);
    return o;
}

fragment float4 belt_fragment(PointOut in [[stage_in]],
                              float2 pc [[point_coord]]) {
    // 圆形衰减：中心满 alpha，r > 0.5 渐隐（point_coord ∈ [0,1]²）
    float d = length(pc - 0.5);
    return float4(in.color.rgb, in.color.a * smoothstep(0.5, 0.2, d));
}
"""
}
