import Foundation

/// 索诺玛天际 Metal 着色器源码（第一部分：Uniforms、天空层积云与三维银河月相、太阳阴影、五重地形与真三维葡萄藤垄 PBR）
enum SonomaShaderSource {
    static let part1 = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct SHUniforms {
        float4x4 viewProj;
        float4x4 invViewProj;
        float4x4 lightViewProj;
        float4   camPos;
        float4   camFwd;
        float4   camRight;
        float4   camUp;
        float4   resAndTan;        // x=W, y=H, z=tanHalfFovY, w=aspect
        float4   timeAndFactors;   // x=windTime, y=cloudFogTime, z=nightFactor, w=goldenFactor
        float4   sunDirAndFog;     // xyz=sunDir, w=fogDensity
        float4   cloudHawkHome;    // x=cloudDeckCoverage, y=hawkVisibility, z=homesteadWarmth, w=sunElevationDeg
        float4   eqAxisX;
        float4   eqAxisY;
        float4   eqAxisZ;
        float4   moonDirAndIllum;  // xyz=moonDir, w=moonIllumination
        float4   trueSunAndClarity;// xyz=trueSunDir, w=nightSkyClarity
        float4   sunColor;
        float4   skyZenithWest;
        float4   skyZenithEast;
        float4   skyHorizonWest;
        float4   skyHorizonEast;
        float4   hazeWarm;
        float4   hazeCool;
        float4   ambientSky;
    };

    struct SHVertexIn {
        float3 position   [[attribute(0)]];
        float3 normal     [[attribute(1)]];
        float2 uv         [[attribute(2)]];
        float  materialID [[attribute(3)]];
        float  ao         [[attribute(4)]];
    };

    struct SHTreeInstance {
        float4 posAndScale; // xyz=pos, w=heightScale
        float4 rotAndTint;  // x=yaw, y=widthRatio, z=autumnTint, w=lumaBias
        float4 windAndOcc;  // x=windPhase, y=windFlex, z=groundOcclusion, w=pad
    };

    // ---- 连续无奇点 3D 哈希噪声（用于夜空三维银河尘埃带，彻底杜绝 atan2 割线拉丝） ----
    inline float sh_hash3(float3 p) {
        p = fract(p * float3(0.1031, 0.1030, 0.0973));
        p += dot(p, p.yxz + 33.33);
        return fract((p.x + p.y) * p.z);
    }

    inline float sh_noise3(float3 p) {
        float3 i = floor(p);
        float3 f = fract(p);
        float3 u = f * f * (3.0 - 2.0 * f);
        float n000 = sh_hash3(i + float3(0,0,0)), n100 = sh_hash3(i + float3(1,0,0));
        float n010 = sh_hash3(i + float3(0,1,0)), n110 = sh_hash3(i + float3(1,1,0));
        float n001 = sh_hash3(i + float3(0,0,1)), n101 = sh_hash3(i + float3(1,0,1));
        float n011 = sh_hash3(i + float3(0,1,1)), n111 = sh_hash3(i + float3(1,1,1));
        float x00 = mix(n000, n100, u.x), x10 = mix(n010, n110, u.x);
        float x01 = mix(n001, n101, u.x), x11 = mix(n011, n111, u.x);
        return mix(mix(x00, x10, u.y), mix(x01, x11, u.y), u.z);
    }

    inline float sh_fbm3(float3 p) {
        float v = 0.0, a = 0.5;
        for (int k = 0; k < 4; ++k) {
            v += a * sh_noise3(p);
            p = p * 2.04 + float3(7.1, -5.3, 11.7);
            a *= 0.5;
        }
        return v;
    }

    // ---- 物理瑞利 + 米氏大气基底色（不含太阳硬圆盘，供远山空透散射与谷雾复用） ----
    inline float3 sh_skyAtmosphere(float3 dir, constant SHUniforms& u) {
        float westWeight = smoothstep(-0.85, 0.85, -dir.x);
        float3 zen = mix(u.skyZenithEast.xyz, u.skyZenithWest.xyz, westWeight);
        float3 hor = mix(u.skyHorizonEast.xyz, u.skyHorizonWest.xyz, westWeight);

        float elev = clamp(dir.y, -0.15, 1.0);
        float tHor = pow(1.0 - clamp(elev, 0.0, 1.0), 3.1);
        float3 base = mix(zen, hor, tHor);

        // 左上方低空暖金米氏前向霞光
        float3 sDir = normalize(u.sunDirAndFog.xyz);
        float mu = max(dot(dir, sDir), 0.0);
        float dayMask = 1.0 - u.timeAndFactors.z;
        float mieBroad = pow(mu, 4.5) * (0.28 + 0.52 * u.timeAndFactors.w) * dayMask;
        float mieTight = pow(mu, 24.0) * (0.35 + 0.45 * u.timeAndFactors.w) * dayMask;
        base += u.sunColor.xyz * (mieBroad * 0.24 + mieTight * 0.22) * smoothstep(-0.08, 0.35, dir.y + 0.12);
        return base;
    }

    // ---- 地面游走云隙光斑投影掩码（Cloud Gobo Projection：中心聚光斑 + 动态游走流云影！） ----
    inline float sh_cloudGobo(float3 worldPos, constant SHUniforms& u, texture2d<float> cloudTex, sampler smp) {
        float cfTime = u.timeAndFactors.y;
        float3 sDir = normalize(u.sunDirAndFog.xyz);
        float projScale = 1.0 / max(sDir.y, 0.16);
        float2 cloudPlane = worldPos.xz - sDir.xz * (max(260.0 - worldPos.y, 0.0) * min(projScale, 3.8));

        float2 uvMain = cloudPlane * 0.00095 + float2(cfTime * 0.0046, -cfTime * 0.0020);
        float2 uvSub  = cloudPlane * 0.00215 + float2(cfTime * 0.0068 + 0.31, cfTime * 0.0014 - 0.17);

        float g1 = cloudTex.sample(smp, uvMain).r;
        float g2 = cloudTex.sample(smp, uvSub).r;
        float movingCloud = g1 * 0.68 + g2 * 0.32;

        // 原片构图美学：主葡萄园上半圆拱、第 2 叠葡萄园受光肩、左红杉脊尖与远中第 3 绿丘沐浴在醇厚金色云隙光下，四角沉入柔和深邃云影！
        float spotMain  = exp(-dot((worldPos.xz - float2(-14.0, 36.0)) / float2(118.0, 66.0),
                                   (worldPos.xz - float2(-14.0, 36.0)) / float2(118.0, 66.0)));
        float spotUpper = exp(-dot((worldPos.xz - float2(12.0, 228.0)) / float2(92.0, 58.0),
                                   (worldPos.xz - float2(12.0, 228.0)) / float2(92.0, 58.0)));
        float spotLeft  = exp(-dot((worldPos.xz - float2(-115.0, 185.0)) / float2(92.0, 98.0),
                                   (worldPos.xz - float2(-115.0, 185.0)) / float2(92.0, 98.0)));
        float spotFar   = exp(-dot((worldPos.xz - float2(6.0, 645.0)) / float2(118.0, 112.0),
                                   (worldPos.xz - float2(6.0, 645.0)) / float2(118.0, 112.0)));
        float heroClear = max(max(spotMain * 1.08, spotUpper * 0.96), max(spotLeft * 0.90, spotFar * 0.96));

        float coverage = u.cloudHawkHome.x;
        float cloudField = movingCloud * (1.04 - 0.62 * clamp(heroClear, 0.0, 1.0) * u.timeAndFactors.w);
        float shadowMask = smoothstep(1.0 - coverage - 0.18, 1.0 - coverage + 0.20, cloudField);
        float minTrans = mix(0.18, 0.55, u.timeAndFactors.z);
        return mix(1.0, minTrans, shadowMask * 0.85);
    }

    // ---- 4-Tap Rotated Poisson 柔和太阳阴影采样（节省 56% 纹理带宽，边缘同样丝滑） ----
    inline float sh_sampleShadow(float3 worldPos, float3 normal, constant SHUniforms& u, depth2d<float> shadowTex) {
        float4 lClip = u.lightViewProj * float4(worldPos + normal * 0.65, 1.0);
        float3 ndc = lClip.xyz / max(lClip.w, 1e-5);
        float2 suv = float2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5);
        if (suv.x <= 0.01 || suv.x >= 0.99 || suv.y <= 0.01 || suv.y >= 0.99 || ndc.z <= 0.0 || ndc.z >= 1.0) {
            return 1.0;
        }
        constexpr sampler shSmp(coord::normalized, filter::linear, address::clamp_to_edge);
        float texel = 1.25 / 2048.0;
        const float2 poisson[4] = {
            float2(-0.94201624, -0.39906216),
            float2( 0.94558609, -0.76890725),
            float2(-0.09418410, -0.92938870),
            float2( 0.34495938,  0.29387760)
        };
        float lit = 0.0;
        for (int k = 0; k < 4; ++k) {
            float d = shadowTex.sample(shSmp, suv + poisson[k] * texel);
            lit += (ndc.z - 0.0016 <= d) ? 0.25 : 0.0;
        }
        float edgeFade = smoothstep(0.01, 0.09, min(min(suv.x, 1.0 - suv.x), min(suv.y, 1.0 - suv.y)));
        return mix(1.0, lit, edgeFade);
    }

    // ---- 远景浓郁瑞利群青大气透视与山谷底层晨霭融合 ----
    inline float3 sh_applyAerialPerspective(float3 baseCol, float3 worldPos, constant SHUniforms& u) {
        float3 toPt = worldPos - u.camPos.xyz;
        float dist = length(toPt);
        float3 vDir = toPt * rsqrt(max(dot(toPt, toPt), 1e-6));

        float hazeAmount = 1.0 - exp(-max(dist - 220.0, 0.0) * 0.00042);
        hazeAmount = clamp(hazeAmount, 0.0, 0.88);

        // 原片远山呈现清透饱和的群青钴蓝色（左缘微带暖霞，中右为纯净普鲁士蓝）
        float3 sDir = normalize(u.sunDirAndFog.xyz);
        float sunAlign = pow(max(dot(vDir, sDir), 0.0), 3.0);
        float3 hazeCol = mix(u.hazeCool.xyz, u.hazeWarm.xyz, sunAlign * 0.55);

        // 索诺玛右侧深谷低洼处积聚乳白晨霭底雾（仅限于右侧雾谷，不污染远山左翼蓝调）
        float valleyPool = smoothstep(145.0, 58.0, worldPos.y)
                         * smoothstep(260.0, 580.0, worldPos.z)
                         * smoothstep(25.0, 220.0, worldPos.x)
                         * (1.0 - smoothstep(1250.0, 1850.0, worldPos.z));
        float poolAmt = clamp(valleyPool * u.sunDirAndFog.w * 0.62, 0.0, 0.78);
        float3 mistTint = mix(float3(0.68, 0.73, 0.82), float3(0.03, 0.05, 0.09), u.timeAndFactors.z);

        float3 col = mix(baseCol, hazeCol, hazeAmount);
        col = mix(col, mistTint, poolAmt);
        return col;
    }

    // =========================================================================
    // Pass 0: 太阳阴影顶点着色器（地形/藤垄静态网格 + 实例化森林共用）
    // =========================================================================
    vertex float4 sh_shadow_vertex(
        SHVertexIn in [[stage_in]],
        constant SHUniforms& u [[buffer(0)]]
    ) {
        return u.lightViewProj * float4(in.position, 1.0);
    }

    vertex float4 sh_shadow_tree_vertex(
        SHVertexIn in [[stage_in]],
        uint iid [[instance_id]],
        constant SHUniforms& u [[buffer(0)]],
        device const SHTreeInstance* instances [[buffer(2)]]
    ) {
        SHTreeInstance inst = instances[iid];
        float hScale = inst.posAndScale.w;
        float wScale = hScale * inst.rotAndTint.y;
        float yaw = inst.rotAndTint.x;
        float cy = cos(yaw), sy = sin(yaw);

        float3 scaled = float3(in.position.x * wScale, in.position.y * hScale, in.position.z * wScale);
        float3 rot = float3(scaled.x * cy + scaled.z * sy, scaled.y, -scaled.x * sy + scaled.z * cy);

        float swayAmp = max(in.position.y, 0.0) * max(in.position.y, 0.0) * inst.windAndOcc.y * 0.32;
        float wPhase = u.timeAndFactors.x * 1.15 + inst.windAndOcc.x + inst.posAndScale.x * 0.025;
        rot.x += sin(wPhase) * swayAmp;
        rot.z += cos(wPhase * 0.83) * swayAmp * 0.65;

        float3 worldPos = inst.posAndScale.xyz + rot;
        return u.lightViewProj * float4(worldPos, 1.0);
    }

    // =========================================================================
    // Pass 1A: 大气天空、原片标志性层积云带、无奇点三维银河与 Meeus 3D 月相
    // =========================================================================
    struct SHSkyVaryings {
        float4 position [[position]];
        float2 ndc;
    };

    vertex SHSkyVaryings sh_sky_vertex(uint vid [[vertex_id]]) {
        float2 pos[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
        SHSkyVaryings out;
        out.position = float4(pos[vid], 0.9999, 1.0);
        out.ndc = pos[vid];
        return out;
    }

    fragment float4 sh_sky_fragment(
        SHSkyVaryings in [[stage_in]],
        constant SHUniforms& u [[buffer(0)]],
        texture2d<float> cloudTex [[texture(0)]],
        sampler smp [[sampler(0)]]
    ) {
        float3 ray = normalize(
            u.camFwd.xyz
            + u.camRight.xyz * (in.ndc.x * u.resAndTan.z * u.resAndTan.w)
            + u.camUp.xyz    * (in.ndc.y * u.resAndTan.z)
        );
        float3 col = sh_skyAtmosphere(ray, u);
        float night = u.timeAndFactors.z;

        // 1. 夜间真实 J2000 银道三维采样银河系、仙女座星系 M31 与 Meeus 3D 月相
        if (night > 0.04 && ray.y > -0.02) {
            float3 eqDir = normalize(float3(
                dot(ray, u.eqAxisX.xyz),
                dot(ray, u.eqAxisY.xyz),
                dot(ray, u.eqAxisZ.xyz)
            ));
            // 银道北极 NGP (RA=192.86°, Dec=+27.13°) 与银心 GC (RA=266.40°, Dec=-28.94°)
            const float3 galZ = float3(-0.867666, -0.198076,  0.455984);
            const float3 galX = float3(-0.054876, -0.873437, -0.483835);
            const float3 galY = cross(galZ, galX);
            float3 gDir = float3(dot(eqDir, galX), dot(eqDir, galY), dot(eqDir, galZ));

            float galBand = exp(-gDir.z * gDir.z * 26.0);
            float coreBoost = 1.0 + 1.45 * pow(max(gDir.x, 0.0), 3.0) * exp(-gDir.y * gDir.y * 3.5);
            float starCloud = sh_fbm3(gDir * 7.5 + float3(1.3, -2.1, 0.7));
            float darkRift  = smoothstep(0.40, 0.68, sh_fbm3(gDir * 14.0 + float3(-4.2, 3.1, 2.4)))
                            * exp(-gDir.z * gDir.z * 95.0);
            float milky = max(galBand * coreBoost * (0.45 + 0.95 * starCloud) * (1.0 - 0.72 * darkRift), 0.0);
            float horizonFade = smoothstep(0.0, 0.22, ray.y);
            col += float3(0.048, 0.058, 0.088) * milky * night * u.trueSunAndClarity.w * horizonFade;

            // M31 仙女座星系椭圆银晕 (RA=0.712h, Dec=+41.27°)
            const float3 m31Center = normalize(float3(0.7385, 0.1396, 0.6596));
            float m31Ang = max(dot(eqDir, m31Center), 0.0);
            if (m31Ang > 0.9985) {
                float r2 = (1.0 - m31Ang) * 3200.0;
                col += float3(0.09, 0.085, 0.11) * exp(-r2) * night * u.trueSunAndClarity.w * horizonFade;
            }
        }

        // 2. Meeus 3D 球面月相（正面中心法线严格为 -moonDir * mz，亮面精确朝向 trueSunDir！）
        float3 mDir = normalize(u.moonDirAndIllum.xyz);
        if (mDir.y > -0.02) {
            const float moonRadiusRad = 0.0145;
            float cosM = dot(ray, mDir);
            if (cosM > cos(moonRadiusRad * 3.5)) {
                float3 mUp = abs(mDir.y) < 0.95 ? float3(0, 1, 0) : float3(1, 0, 0);
                float3 mRight = normalize(cross(mUp, mDir));
                float3 mOrthoUp = cross(mDir, mRight);
                float2 disk = float2(dot(ray - mDir * cosM, mRight), dot(ray - mDir * cosM, mOrthoUp)) / moonRadiusRad;
                float r2 = dot(disk, disk);
                if (r2 < 1.0) {
                    float mz = sqrt(max(1.0 - r2, 0.0));
                    float3 worldN = normalize(mRight * disk.x + mOrthoUp * disk.y - mDir * mz);
                    float3 sunTrue = normalize(u.trueSunAndClarity.xyz);
                    float lambert = smoothstep(-0.04, 0.08, dot(worldN, sunTrue));
                    float maria = 0.78 + 0.22 * sh_fbm3(float3(disk * 3.4, mz * 2.0));
                    float earthshine = 0.028 * (1.0 - u.moonDirAndIllum.w);
                    float3 moonSurf = float3(1.35, 1.30, 1.18) * maria * (lambert + earthshine);
                    float edgeAA = smoothstep(1.0, 0.90, r2);
                    col = mix(col, moonSurf, edgeAA * smoothstep(-0.08, 0.65, night + 0.25));
                } else {
                    float halo = exp(-(r2 - 1.0) * 1.1) * u.moonDirAndIllum.w * night * 0.14;
                    col += float3(0.22, 0.26, 0.36) * halo;
                }
            }
        }

        // 3. 原片标志性低空层积云带（Stratocumulus Deck：左上明亮暖白金云隙 + 中上天青蓝缝隙 + 右上浓郁紫灰蓝暗云底）
        if (ray.y > -0.01) {
            float cfTime = u.timeAndFactors.y;
            float planeDist = 1.0 / (max(ray.y, 0.035) + 0.085);
            float2 cuv1 = ray.xz * planeDist * 0.22 + float2(cfTime * 0.0024, -cfTime * 0.0010);
            float2 cuv2 = ray.xz * planeDist * 0.54 + float2(cfTime * 0.0042 + 0.37, cfTime * 0.0016);

            float4 cSample1 = cloudTex.sample(smp, cuv1);
            float4 cSample2 = cloudTex.sample(smp, cuv2);
            float rawDeck = cSample1.a * 0.65 + cSample2.b * 0.35;

            // 中上方与远山上方留出清透天青色晴空裂隙，左上塑造层次分明的立体暖白与灰蓝叠云卷！
            float horizonBlueGap = smoothstep(0.09, 0.015, ray.y) * smoothstep(0.42, -0.45, ray.x) * 0.36;
            float eastOvercast = smoothstep(-0.18, 0.62, ray.x) * 0.28;
            float bandRipples = 0.72 + 0.28 * sin(ray.y * 46.0 + cSample1.g * 5.4);

            float cloudThresh = 1.0 - u.cloudHawkHome.x - eastOvercast + horizonBlueGap;
            float cloudAlpha = smoothstep(cloudThresh - 0.14, cloudThresh + 0.20, rawDeck * bandRipples);
            cloudAlpha *= smoothstep(-0.005, 0.055, ray.y);

            float3 sDir = normalize(u.sunDirAndFog.xyz);
            float sunDot = max(dot(ray, sDir), 0.0);
            float westSunMask = smoothstep(-0.35, 0.60, -ray.x);
            float cloudRelief = smoothstep(0.28, 0.76, cSample1.a * 0.55 + (1.0 - cSample2.g) * 0.45);
            float silverLining = (pow(sunDot, 3.5) * 0.32 + pow(sunDot, 14.0) * 0.38) * westSunMask;

            float3 cloudShadowBelly = mix(
                mix(float3(0.28, 0.35, 0.48), float3(0.15, 0.20, 0.32), smoothstep(-0.3, 0.6, ray.x)),
                float3(0.012, 0.018, 0.036),
                night
            );
            float3 westCreamLit = mix(
                float3(1.02, 0.93, 0.78) + u.sunColor.xyz * 0.14,
                float3(0.045, 0.065, 0.115) * (0.3 + u.moonDirAndIllum.w),
                night
            );
            float litFactor = clamp(westSunMask * (0.25 + 0.75 * cloudRelief), 0.0, 1.0);
            float3 cloudCol = mix(cloudShadowBelly, westCreamLit, litFactor);
            cloudCol += u.sunColor.xyz * silverLining * 0.24 * (1.0 - night);

            col = mix(col, cloudCol, cloudAlpha * 0.92);
        }

        return float4(max(col, 0.0), 1.0);
    }

    // =========================================================================
    // Pass 1B: 五重起伏地形、78+ 真三维葡萄藤垄、木栅栏与酒庄小屋 PBR 着色器
    // =========================================================================
    struct SHOpaqueVaryings {
        float4 position [[position]];
        float3 worldPos;
        float3 normal;
        float2 uv;
        float  materialID;
        float  ao;
    };

    vertex SHOpaqueVaryings sh_opaque_vertex(
        SHVertexIn in [[stage_in]],
        constant SHUniforms& u [[buffer(0)]]
    ) {
        SHOpaqueVaryings out;
        float3 pos = in.position;
        uint mat = uint(in.materialID);

        // 三维葡萄藤垄顶梢随索诺玛山谷微风轻柔起伏（垄根 AO<0.35 严格锁死在地面不脱节！）
        if (mat == 6u && in.ao > 0.45) {
            float flex = smoothstep(0.45, 1.0, in.ao);
            float w = sin(u.timeAndFactors.x * 1.45 + pos.x * 0.18 + pos.z * 0.12) * 0.055 * flex;
            pos.x += w;
        }

        out.position = u.viewProj * float4(pos, 1.0);
        out.worldPos = pos;
        out.normal = in.normal;
        out.uv = in.uv;
        out.materialID = in.materialID;
        out.ao = in.ao;
        return out;
    }

    fragment float4 sh_opaque_fragment(
        SHOpaqueVaryings in [[stage_in]],
        constant SHUniforms& u [[buffer(0)]],
        texture2d<float> soilAlbTex [[texture(0)]],
        texture2d<float> soilNrmTex [[texture(1)]],
        texture2d<float> foliageTex [[texture(2)]],
        texture2d<float> cloudTex   [[texture(3)]],
        texture2d<float> barkTex    [[texture(4)]],
        depth2d<float>   shadowTex  [[texture(5)]],
        sampler smp [[sampler(0)]]
    ) {
        uint mat = uint(in.materialID);
        float variant = fract(in.materialID);
        float3 N = normalize(in.normal);
        float3 V = normalize(u.camPos.xyz - in.worldPos);
        float3 L = normalize(u.sunDirAndFog.xyz);

        float4 soilAlb = soilAlbTex.sample(smp, in.uv);
        float4 soilNrm = soilNrmTex.sample(smp, in.uv);
        float3 tNrm = soilNrm.xyz * 2.0 - 1.0;

        float3 albedo = float3(0.25, 0.32, 0.14);
        float roughness = 0.85;
        float cavityAO = in.ao * mix(0.75, 1.0, soilNrm.a);
        float sssWeight = 0.0;
        float3 emissive = float3(0.0);

        if (mat == 1u) {
            // ★ 全连续世界坐标地面材质混合（彻底根除网格折线锯齿，还原实拍航拍土壤/野草/红壤肌理！）
            float wx = in.worldPos.x;
            float wz = in.worldPos.z;
            float4 macroPatch = soilAlbTex.sample(smp, in.worldPos.xz * 0.0085);
            float4 midTuft    = soilAlbTex.sample(smp, in.worldPos.xz * 0.032);
            float4 fineSoil   = soilAlb;

            // 1) 右下鞍部蜿蜒农庄小径中心线 (与 Swift fencePathX 严格一致，宽度柔和自然无折角)
            float fenceX = 60.0 + 0.40 * wz + 7.2 * sin((wz + 108.0) * 0.021);
            float edgeNoise = (midTuft.r - 0.5) * 1.6;
            float trailMask = (wz > -210.0 && wz < 85.0)
                ? exp(-pow((wx - fenceX + edgeNoise) / 1.85, 2.0)) * smoothstep(85.0, 58.0, wz)
                : 0.0;

            // 2) 左前景与左中林缘裸露的索诺玛暖赭红火山壤 (Red Volcanic Loam)
            float2 dLoam1 = (in.worldPos.xz - float2(-102.0, -148.0)) / float2(42.0, 32.0);
            float2 dLoam2 = (in.worldPos.xz - float2(-40.0, 162.0)) / float2(15.0, 26.0);
            float redLoamMask = clamp(exp(-dot(dLoam1, dLoam1)) * 0.92 + exp(-dot(dLoam2, dLoam2)) * 0.78, 0.0, 1.0)
                              * smoothstep(0.28, 0.68, macroPatch.r);

            // 3) 葡萄园修剪垄间温润暗褐草土
            float zMain = smoothstep(-104.0, -76.0, wz) * (1.0 - smoothstep(98.0, 124.0, wz));
            float rMain = 1.0 - smoothstep(fenceX - 8.5, fenceX - 3.2, wx);
            float lMain = smoothstep(-132.0 - 0.14 * wz, -116.0 - 0.14 * wz, wx);
            float vMainMask = zMain * rMain * lMain;

            float2 dUpper = (in.worldPos.xz - float2(8.0, 220.0)) / float2(94.0, 66.0);
            float vUpperMask = smoothstep(0.24, 0.42, exp(-dot(dUpper, dUpper))) * (1.0 - smoothstep(246.0, 264.0, wz));
            float vineyardGround = max(vMainMask, vUpperMask);

            // 4) 右前景自然野牧草斜坡（深沉橄榄草绿 + 枯黄干草簇 + 碎土微斑，彻底告别塑料纯绿高尔夫球场！）
            float rightPastureMask = smoothstep(fenceX - 2.0, fenceX + 4.5, wx) * (1.0 - smoothstep(72.0, 108.0, wz));
            // 5) 远中景第 3 明亮翠绿草甸圆丘
            float2 dMeadow = (in.worldPos.xz - float2(4.0, 645.0)) / float2(108.0, 105.0);
            float farMeadowMask = smoothstep(0.25, 0.55, exp(-dot(dMeadow, dMeadow)));

            float3 forestFloorCol = float3(0.055, 0.082, 0.038) * (0.70 + 0.55 * fineSoil.rgb);
            float3 vineLaneCol    = mix(float3(0.14, 0.15, 0.065), float3(0.18, 0.12, 0.075), midTuft.r) * (0.72 + 0.55 * fineSoil.rgb);

            // 野牧草三色斑驳自然融合：深沉苔藓橄榄绿 + 秋日枯草褐金 + 草丛凹凸明暗斑（消除大片平滑亮绿！）
            float3 wildOlive  = float3(0.088, 0.145, 0.038);
            float3 dryStraw   = float3(0.195, 0.162, 0.056);
            float3 lushTuft   = float3(0.115, 0.195, 0.048);
            float clumpContrast = smoothstep(0.22, 0.78, macroPatch.g * 0.6 + midTuft.r * 0.4);
            float3 rightGrassCol = mix(wildOlive, dryStraw, smoothstep(0.32, 0.76, macroPatch.r));
            rightGrassCol = mix(rightGrassCol, lushTuft, smoothstep(0.45, 0.82, midTuft.g))
                          * (0.52 + 0.78 * clumpContrast) * (0.72 + 0.52 * fineSoil.rgb);

            float3 farMeadowCol = float3(0.145, 0.255, 0.062) * (0.76 + 0.48 * midTuft.rgb);
            float3 redLoamCol   = float3(0.32,  0.132, 0.062) * (0.75 + 0.52 * fineSoil.rgb);
            float3 dirtTrailCol = float3(0.21,  0.152, 0.092) * (0.76 + 0.48 * fineSoil.rgb);

            albedo = forestFloorCol;
            albedo = mix(albedo, farMeadowCol, farMeadowMask);
            albedo = mix(albedo, rightGrassCol, rightPastureMask);
            albedo = mix(albedo, vineLaneCol, vineyardGround);
            albedo = mix(albedo, redLoamCol, redLoamMask);
            albedo = mix(albedo, dirtTrailCol, trailMask * 0.85);

            // 多尺度草丛与土块法线微扰，赋予斜坡丰富的低角度漫射颗粒阴影
            float2 macroGrad = float2(macroPatch.g - 0.5, midTuft.b - 0.5) * 0.45;
            N = normalize(N + float3(tNrm.x * 0.34 + macroGrad.x, 0.0, tNrm.y * 0.34 + macroGrad.y));
            cavityAO *= mix(0.76, 1.0, midTuft.g);
            roughness = 0.86;
            sssWeight = 0.22 * max(rightPastureMask, farMeadowMask);
        } else if (mat == 5u) {
            // 远景四重海岸山脉（浓郁深暗冷杉蓝青底色，配合瑞利群青大气透视还原原片山脉质感）
            float3 nearPine = float3(0.038, 0.075, 0.072);
            float3 farCobalt = float3(0.055, 0.105, 0.185);
            albedo = mix(nearPine, farCobalt, variant) * (0.85 + 0.30 * soilAlb.g);
            roughness = 0.94;
        } else if (mat == 6u) {
            // ★ 细密横向真三维葡萄藤垄：醇厚深橄榄铜绿/琥珀金丝绒叶冠 + 深暗垄沟遮蔽（根根分明不泛白！）
            float4 fol = foliageTex.sample(smp, in.uv * float2(2.6, 1.55));
            float3 vineOlive  = float3(0.105, 0.162, 0.038);
            float3 vineAmber  = float3(0.225, 0.188, 0.046);
            float3 vineBronze = float3(0.205, 0.118, 0.040);
            float autumnMix = clamp(variant * 0.62 + fol.b * 0.38, 0.0, 1.0);
            albedo = mix(vineOlive, mix(vineAmber, vineBronze, smoothstep(0.48, 0.90, autumnMix)), autumnMix);
            albedo *= (0.58 + 0.72 * fol.g);
            N = normalize(N + float3(tNrm.x + (fol.r - 0.5), 0.0, tNrm.y + (fol.g - 0.5)) * 0.42);
            cavityAO = pow(in.ao, 1.35) * (0.58 + 0.42 * fol.g);
            sssWeight = 0.48 * fol.a * smoothstep(0.50, 1.0, in.ao);
            roughness = 0.84;
        } else if (mat == 7u) {
            // 风化橡木栅栏与葡萄架端桩
            float4 bark = barkTex.sample(smp, in.uv * 2.0);
            albedo = bark.rgb * 0.72;
            roughness = bark.a;
        } else if (mat == 8u) {
            // 酒庄石木小屋墙体与深灰木瓦屋顶
            float4 bark = barkTex.sample(smp, in.uv * 1.5);
            albedo = (variant > 0.5) ? float3(0.14, 0.13, 0.13) * (0.8 + 0.3 * bark.r)
                                     : float3(0.34, 0.27, 0.20) * (0.75 + 0.45 * bark.rgb);
            roughness = 0.88;
        } else if (mat == 9u) {
            // 酒庄小屋与远谷农庄暖黄夜窗（2400K 温馨微光）
            albedo = float3(0.12, 0.10, 0.09);
            float warmGlow = u.cloudHawkHome.z * (variant > 0.7 ? 2.15 : 1.35);
            emissive = float3(1.45, 0.92, 0.38) * warmGlow;
        }

        // 严格物理漫反射 max(dot(N,L), 0)（严禁半兰伯特导致背阴塑料感！）
        float ndotl = max(dot(N, L), 0.0);
        float shadow = (mat == 5u) ? 1.0 : sh_sampleShadow(in.worldPos, N, u, shadowTex);
        float cloudGobo = sh_cloudGobo(in.worldPos, u, cloudTex, smp);
        float directMask = shadow * cloudGobo;

        // 半球天光漫射 + 西侧暖霞侧向间接补光（防背光死黑，且严格乘以 cavityAO 保住深垄沟立体感！）
        float hemi = 0.5 + 0.5 * N.y;
        float westBounce = max(-N.x, 0.0) * (0.22 + 0.28 * u.timeAndFactors.w) * (1.0 - u.timeAndFactors.z);
        float3 ambient = (u.ambientSky.xyz * mix(0.38, 1.05, hemi) + u.skyHorizonWest.xyz * westBounce * 0.22) * cavityAO;

        // 草叶与葡萄藤叶片边缘次表面透射（斜阳低掠时泛起丝绒金绿光）
        float backScatter = pow(clamp(dot(V, -L + N * 0.35), 0.0, 1.0), 3.2) * (0.35 + 0.65 * shadow) * cloudGobo;
        float grazingVelvet = pow(1.0 - max(dot(N, V), 0.0), 3.0) * ndotl * 0.28;
        float3 sssTerm = albedo * float3(1.35, 1.25, 0.65) * u.sunColor.xyz * (backScatter * 0.55 + grazingVelvet) * sssWeight;

        // 微弱漫射高光（修剪草甸与叶片角质层柔光）
        float3 H = normalize(L + V);
        float spec = pow(max(dot(N, H), 0.0), mix(28.0, 8.0, roughness)) * (1.0 - roughness) * 0.14;

        float3 lit = albedo * (ambient + u.sunColor.xyz * ndotl * directMask * mix(0.65, 1.0, cavityAO))
                   + sssTerm
                   + u.sunColor.xyz * spec * ndotl * directMask
                   + emissive;

        lit = sh_applyAerialPerspective(lit, in.worldPos, u);
        return float4(max(lit, 0.0), 1.0);
    }
    """#
}
