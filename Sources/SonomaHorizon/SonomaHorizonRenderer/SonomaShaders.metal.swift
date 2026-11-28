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
        float4   sceneTrueSunDir;  // 与 GGFrameUniforms 布局对齐保留字段
        float4   starMotion;       // x=starVisibility, y=backgroundStarVisibility, z=starTrailFactor, w=livestockVisibility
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

    // ---- 连续无奇点 3D 哈希噪声与 2D 微星沙哈希（用于夜空三维银河尘埃带与 Cube-Sphere 星场，彻底杜绝 atan2 割线拉丝） ----
    inline float sh_hash2(float2 p) {
        return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453123);
    }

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

        // 低空太阳方向米氏前向霞光 + 晨昏宽角东方朝霞/西方晚霞漫射带
        float3 sDir = normalize(u.sunDirAndFog.xyz);
        float mu = max(dot(dir, sDir), 0.0);
        float dayMask = 1.0 - u.timeAndFactors.z;
        float2 dxz = dir.xz;
        float2 sxz = sDir.xz;
        float2 dHoriz = (dot(dxz, dxz) > 1e-5) ? normalize(dxz) : float2(0.0, 1.0);
        float2 sHoriz = (dot(sxz, sxz) > 1e-5) ? normalize(sxz) : float2(1.0, 0.0);
        float horizSunDot = max(dot(dHoriz, sHoriz), 0.0);
        float broadGlow = pow(horizSunDot, 1.8) * exp(-max(dir.y, 0.0) * 9.5) * 0.24 * u.timeAndFactors.w * dayMask;
        float mieBroad = pow(mu, 4.5) * (0.28 + 0.52 * u.timeAndFactors.w) * dayMask;
        float mieTight = pow(mu, 24.0) * (0.35 + 0.45 * u.timeAndFactors.w) * dayMask;
        base += u.sunColor.xyz * (mieBroad * 0.24 + mieTight * 0.22 + broadGlow * 0.55) * smoothstep(-0.08, 0.35, dir.y + 0.12);
        return base;
    }

    // ---- 全天候大光比游走云隙阴影（All-Day Dramatic Cloud Gobo：无论清晨、正午或斜阳，均塑造立体阳光斑与深沉云影！） ----
    inline float sh_cloudGobo(float3 worldPos, constant SHUniforms& u, texture2d<float> cloudTex, sampler smp) {
        float cfTime = u.timeAndFactors.y;
        float3 sDir = normalize(u.sunDirAndFog.xyz);
        float projScale = 1.0 / max(sDir.y, 0.18);
        float2 cloudPlane = worldPos.xz - sDir.xz * (max(260.0 - worldPos.y, 0.0) * min(projScale, 3.2));

        float2 uvMain = cloudPlane * 0.00115 + float2(cfTime * 0.0046, -cfTime * 0.0020);
        float2 uvSub  = cloudPlane * 0.00265 + float2(cfTime * 0.0068 + 0.31, cfTime * 0.0014 - 0.17);

        float g1 = cloudTex.sample(smp, uvMain).r;
        float g2 = cloudTex.sample(smp, uvSub).g;
        float movingCloud = g1 * 0.62 + g2 * 0.38;

        // 原片聚光分布：主山丘马鞍脊背 (+12, +36) 与左肩峰 (-64, +36) 沐浴温暖金琥珀斜阳聚焦带，前坡与谷底沉入深沉树影与云影对比！
        float spotMain  = exp(-dot((worldPos.xz - float2(12.0, 34.0)) / float2(52.0, 26.0),
                                   (worldPos.xz - float2(12.0, 34.0)) / float2(52.0, 26.0)));
        float spotWest  = exp(-dot((worldPos.xz - float2(-64.0, 36.0)) / float2(42.0, 25.0),
                                   (worldPos.xz - float2(-64.0, 36.0)) / float2(42.0, 25.0)));
        float spotUpper = exp(-dot((worldPos.xz - float2(10.0, 210.0)) / float2(68.0, 40.0),
                                   (worldPos.xz - float2(10.0, 210.0)) / float2(68.0, 40.0)));
        float spotLeft  = exp(-dot((worldPos.xz - float2(-114.0, 175.0)) / float2(82.0, 86.0),
                                   (worldPos.xz - float2(-114.0, 175.0)) / float2(82.0, 86.0)));
        float spotFar   = exp(-dot((worldPos.xz - float2(4.0, 635.0)) / float2(112.0, 105.0),
                                   (worldPos.xz - float2(4.0, 635.0)) / float2(112.0, 105.0)));
        float heroClear = max(max(max(spotMain * 1.18, spotWest * 0.96), spotUpper * 0.94), max(spotLeft * 0.92, spotFar * 0.98));

        // ★ 全天候大光比戏剧性流云阴影（白天与黄昏均保持 4:1 明暗聚光对比，让山峦与葡萄园全天富有呼吸感，绝不平晒如绿西瓜！）
        float biasWeight = mix(0.55, 0.80, u.timeAndFactors.w) * (1.0 - u.timeAndFactors.z);
        float coverage = u.cloudHawkHome.x;
        float cloudField = movingCloud * (1.10 - biasWeight * clamp(heroClear, 0.0, 1.0));
        float shadowMask = smoothstep(1.0 - coverage - 0.10, 1.0 - coverage + 0.14, cloudField);
        float minTrans = mix(mix(0.20, 0.26, u.timeAndFactors.w), 0.84, u.timeAndFactors.z);
        return mix(1.0, minTrans, shadowMask * 0.90);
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

        float hazeAmount = 1.0 - exp(-max(dist - 360.0, 0.0) * 0.00046);
        hazeAmount = clamp(hazeAmount, 0.0, 0.88);

        // 原片远山呈现清透饱和的群青钴蓝色（左缘微带暖霞，中右为纯净普鲁士蓝）
        float3 sDir = normalize(u.sunDirAndFog.xyz);
        float sunAlign = pow(max(dot(vDir, sDir), 0.0), 3.0);
        float3 hazeCol = mix(u.hazeCool.xyz, u.hazeWarm.xyz, sunAlign * 0.55);

        // 索诺玛右侧远谷底雾严格退至 z > 620m 深谷后方，保留 z∈[220..580] 中右墨绿冷杉大山壁的深邃浓郁暗调！
        float valleyPool = smoothstep(145.0, 58.0, worldPos.y)
                         * smoothstep(620.0, 960.0, worldPos.z)
                         * smoothstep(45.0, 240.0, worldPos.x)
                         * (1.0 - smoothstep(1450.0, 2050.0, worldPos.z));
        float poolAmt = clamp(valleyPool * u.sunDirAndFog.w * 0.62, 0.0, 0.78);
        float nightMoon = clamp(smoothstep(-0.02, 0.16, normalize(u.moonDirAndIllum.xyz).y) * u.moonDirAndIllum.w, 0.0, 1.0);
        float3 nightMistTint = mix(float3(0.020, 0.030, 0.054), float3(0.052, 0.068, 0.108), nightMoon);
        float3 mistTint = mix(float3(0.68, 0.73, 0.82), nightMistTint, u.timeAndFactors.z);

        float3 col = mix(baseCol, hazeCol, hazeAmount);
        col = mix(col, mistTint, poolAmt);
        return col;
    }

    // ---- 人眼暗视觉 Purkinje 光谱迁移（视杆细胞 507nm 清冷松翠响应，白昼 night==0 严格恒等零增量） ----
    inline float3 sh_nightScotopicAlbedo(float3 albedo, float night, float floorLum, float shiftAmt) {
        if (night <= 0.001) { return albedo; }
        float lum = dot(albedo, float3(0.24, 0.64, 0.12));
        float3 scotopic = float3(0.56, 0.96, 0.86) * max(lum, floorLum);
        return mix(albedo, scotopic, clamp(smoothstep(0.20, 1.0, night) * shiftAmt, 0.0, 0.65));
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
        // 阴影贴图采用静止基准树冠投影地面，避免缓存阴影与风摆错位引发游移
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
        float3 skyAtmos = col;
        float night = u.timeAndFactors.z;
        float nightVis = smoothstep(0.08, 0.72, night);
        float horizonExtinct = smoothstep(0.03, 0.14, ray.y);

        // 1. 夜晚真实宇宙天球：银河系银道带（含大裂隙尘埃带）、M31、M45 与 Cube-Sphere 背景繁星
        if (nightVis > 0.005 && ray.y > 0.002) {
            float3 eqDir = normalize(float3(
                dot(ray, u.eqAxisX.xyz),
                dot(ray, u.eqAxisY.xyz),
                dot(ray, u.eqAxisZ.xyz)
            ));
            float deepSkyVis = nightVis * horizonExtinct * u.trueSunAndClarity.w;

            // (a) 真实银河系（IAU J2000 银道坐标系：银心人马座、天鹅/仙后旋臂与大裂隙暗尘埃带 + 微星沙尘层）
            const float3 galX = float3(-0.054876, -0.873437, -0.483835);
            const float3 galZ = float3(-0.867666, -0.198076,  0.455984);
            const float3 galY = normalize(cross(galZ, galX));
            float sinB = dot(eqDir, galZ);
            if (abs(sinB) < 0.42) {
                float galU = dot(eqDir, galX);
                float galV = dot(eqDir, galY);
                float coreBulge = pow(clamp(galU * 0.5 + 0.5, 0.0, 1.0), 3.4);
                float cygnusAlign = clamp(galU * 0.189 + galV * 0.982, 0.0, 1.0);
                float cassioAlign = clamp(-galU * 0.547 + galV * 0.837, 0.0, 1.0);
                float cygnusArm = pow(cygnusAlign, 8.0) * 0.50;
                float cassioArm = pow(cassioAlign, 8.0) * 0.34;
                float bandWidth = 0.105 + 0.070 * coreBulge;
                float mwProfile = exp(-pow(sinB / bandWidth, 2.0));

                float3 gDir = float3(galU, galV, sinB);
                float starCloud = 0.52 + 0.80 * (0.6 * sh_fbm3(gDir * 7.2 + float3(1.3, -2.1, 0.7))
                                               + 0.4 * sh_fbm3(gDir * 11.5 + float3(-2.7, 1.4, -0.9)));
                float fineCloud = sh_noise3(gDir * 24.0);
                float dustRift  = smoothstep(0.36, 0.72, sh_fbm3(gDir * 13.5 + float3(-4.2, 3.1, 2.4)))
                                * exp(-pow((sinB - 0.010) / 0.044, 2.0));

                float2 mwUV1 = float2(galU * 3.8 - galV * 2.9, sinB * 8.2 + galV * 1.4);
                float2 mwUV2 = float2(galV * 4.1 + galU * 2.7, sinB * 9.0 - galU * 1.3);
                float2 dustGrid = (mwUV1 + mwUV2 * 0.73) * 95.0;
                float  dHash    = sh_hash2(floor(dustGrid));
                float  starSand = (dHash > 0.72) ? smoothstep(0.30, 0.03, length(fract(dustGrid) - 0.5)) * fract(dHash * 29.3) * u.starMotion.y : 0.0;

                float mwLum = mwProfile * (0.34 + 0.90 * coreBulge + cygnusArm + cassioArm)
                            * (starCloud * (0.82 + 0.36 * fineCloud) + starSand * 0.45)
                            * (1.0 - 0.82 * dustRift);
                float3 outerArmCol = float3(0.046, 0.066, 0.112);
                float3 bulgeWarm   = float3(0.118, 0.088, 0.064);
                col += mix(outerArmCol, bulgeWarm, clamp(coreBulge * 1.15 + cygnusArm * 0.35, 0.0, 1.0)) * (mwLum * deepSkyVis * 0.80);
            }

            // (b) M31 仙女座大星系（倾斜 3.4:1 旋涡银盘 + 尘埃环 + 核球）
            const float3 m31Center = float3(0.73859, 0.13938, 0.65959);
            float cosM31 = dot(eqDir, m31Center);
            if (cosM31 > 0.9975) {
                float3 m31East  = normalize(cross(float3(0.0, 0.0, 1.0), m31Center));
                float3 m31North = cross(m31Center, m31East);
                float dx = dot(eqDir - m31Center, m31East);
                float dy = dot(eqDir - m31Center, m31North);
                float uMaj = ( dx * 0.616 + dy * 0.788) / 0.036;
                float vMin = (-dx * 0.788 + dy * 0.616) / 0.0105;
                float rEll = sqrt(max(uMaj * uMaj + vMin * vMin, 1e-6));
                float core = exp(-rEll * 4.5) * 0.68;
                float spiralRing = 1.0 - 0.32 * exp(-pow((rEll - 0.42) / 0.11, 2.0));
                float disk = exp(-rEll * 2.0) * spiralRing;
                float3 m31Col = float3(0.30, 0.25, 0.19) * core + float3(0.115, 0.138, 0.185) * disk;
                col += m31Col * deepSkyVis * 2.23;
            }

            // (c) M45 昴星团七姊妹蓝色反射星云
            const float3 m45Center = float3(0.50042, 0.76287, 0.40865);
            float cosM45 = dot(eqDir, m45Center);
            if (cosM45 > 0.9990) {
                float d2 = max(0.0, 2.0 * (1.0 - cosM45)) / (0.014 * 0.014);
                col += float3(0.06, 0.11, 0.22) * 1.65 * exp(-d2 * 1.8) * deepSkyVis;
            }

            // (d) Cube-Sphere 随地球自转背景微星场（限制 HDR 上限 <= 0.76 防止触发 0.82 Bloom 闪烁）
            float3 aEq = abs(eqDir);
            float2 cubeUV;
            float  faceID;
            if (aEq.z >= aEq.x && aEq.z >= aEq.y) {
                cubeUV = eqDir.xy / aEq.z;
                faceID = (eqDir.z > 0.0) ? 1.0 : 2.0;
            } else if (aEq.x >= aEq.y) {
                cubeUV = eqDir.yz / aEq.x;
                faceID = (eqDir.x > 0.0) ? 3.0 : 4.0;
            } else {
                cubeUV = eqDir.xz / aEq.y;
                faceID = (eqDir.y > 0.0) ? 5.0 : 6.0;
            }
            float2 starGrid = cubeUV * 210.0 + faceID * 73.7;
            float2 sCell = floor(starGrid);
            float2 sFrac = fract(starGrid) - 0.5;
            float  sHash = sh_hash2(sCell);
            if (sHash > 0.988 && u.starMotion.y > 0.005) {
                float2 jitter = float2(fract(sHash * 31.7) - 0.5, fract(sHash * 67.3) - 0.5) * 0.52;
                float  dStar  = length(sFrac - jitter);
                float  magW   = pow(fract(sHash * 113.1), 2.4);
                float  twinkAmp = mix(0.05, 0.18, smoothstep(0.7, 0.99, u.starMotion.y));
                float  twink  = (1.0 - twinkAmp) + twinkAmp * sin(u.timeAndFactors.x * (1.6 + fract(sHash * 19.0) * 2.2) + sHash * 50.0);
                float  pt     = smoothstep(0.20, 0.02, dStar) * (0.25 + 0.95 * magW) * twink;
                float3 stTint = mix(float3(0.82, 0.90, 1.12), float3(1.10, 0.94, 0.78), fract(sHash * 43.9));
                float3 cubeStar = stTint * pt * 0.95 * u.starMotion.y * nightVis * horizonExtinct * (0.55 + 0.45 * u.trueSunAndClarity.w);
                float maxC = max(cubeStar.r, max(cubeStar.g, cubeStar.b));
                col += cubeStar * min(1.0, 0.76 / max(maxC, 1e-4));
            }
        }

        // 2. 统一高质量 3D 球面月相与月晕（0.0175 rad + 五处潮汐锁定月海 + Lommel-Seeliger + 地球反照）
        float3 mDir = normalize(u.moonDirAndIllum.xyz);
        float  moonIllum = u.moonDirAndIllum.w;
        float3 moonHaloCol = float3(0.0);
        if (mDir.y > 0.0 && moonIllum > 0.02 && ray.y > -0.02) {
            float cosMoon = max(dot(ray, mDir), 0.0);
            float moonHalo = (0.024 * pow(cosMoon, 18.0) + 0.085 * pow(cosMoon, 160.0))
                           * moonIllum * smoothstep(0.0, 0.08, mDir.y) * (0.15 + 0.85 * night);
            moonHaloCol = float3(0.42, 0.52, 0.72) * moonHalo;
            col += moonHaloCol;
        }
        if (mDir.y > -0.018 && ray.y > 0.0 && moonIllum > 0.008) {
            const float moonRadiusRad = 0.0175;
            float cosM = dot(ray, mDir);
            if (cosM > 0.99964) {
                float3 mUpRef = abs(mDir.y) < 0.95 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
                float3 mRight = normalize(cross(mUpRef, mDir));
                float3 mOrthoUp = cross(mDir, mRight);
                float  mx = dot(ray - mDir, mRight) / moonRadiusRad;
                float  my = dot(ray - mDir, mOrthoUp) / moonRadiusRad;
                float  r2 = mx * mx + my * my;
                if (r2 < 1.0) {
                    float  mz = sqrt(max(1.0 - r2, 0.0));
                    float3 moonN = normalize(-mDir * mz + mRight * mx + mOrthoUp * my);
                    float3 trueSun = normalize(u.trueSunAndClarity.xyz);

                    float mare = 0.0;
                    mare += 0.34 * exp(-((mx + 0.36) * (mx + 0.36) * 7.5 + (my - 0.08) * (my - 0.08) * 4.5)); // 风暴洋
                    mare += 0.32 * exp(-((mx + 0.14) * (mx + 0.14) * 14.0 + (my - 0.34) * (my - 0.34) * 14.0)); // 雨海
                    mare += 0.28 * exp(-((mx - 0.18) * (mx - 0.18) * 18.0 + (my - 0.22) * (my - 0.22) * 18.0)); // 澄海
                    mare += 0.30 * exp(-((mx - 0.30) * (mx - 0.30) * 14.0 + (my + 0.02) * (my + 0.02) * 15.0)); // 静海
                    mare += 0.24 * exp(-((mx - 0.56) * (mx - 0.56) * 28.0 + (my - 0.14) * (my - 0.14) * 24.0)); // 危海
                    float crater = sh_fbm3(float3(mx * 3.2 + 1.5, my * 3.2 + 1.5, 2.3));
                    float regolithAlbedo = clamp(1.00 - mare * (0.85 + 0.45 * crater) - (crater - 0.5) * 0.16, 0.34, 1.05);

                    float sDot = dot(moonN, trueSun);
                    float terminator = smoothstep(-0.045, 0.075, sDot + (crater - 0.5) * 0.06);
                    float lommel = sDot / (max(sDot, 0.0) + mz * 0.55 + 0.08);
                    float litIntensity = terminator * clamp(lommel * 1.15, 0.0, 0.96);

                    float lowWarm = exp(-max(mDir.y, 0.0) * 9.0);
                    float3 moonTint = mix(float3(0.96, 0.94, 0.88), float3(1.16, 0.80, 0.42), lowWarm * 0.72);
                    float3 litMoon = moonTint * regolithAlbedo * litIntensity * smoothstep(0.0, 0.04, mDir.y);

                    float3 earthshine = float3(0.022, 0.032, 0.052) * regolithAlbedo * (1.0 - moonIllum) * nightVis;
                    float  edgeAA = 1.0 - smoothstep(0.90, 1.0, sqrt(r2));

                    float3 baseBehind = (skyAtmos + moonHaloCol) * mix(1.0, 0.25, nightVis);
                    float3 moonSurface = baseBehind + litMoon + earthshine;
                    col = mix(col, moonSurface, edgeAA);
                }
            }
        }

        // 3. 4 步立体自遮蔽层积云天幕（Volumetric Self-Shadowed Stratocumulus：全天呈现厚重灰蓝云腹、明亮银金云边与清透蓝天缝隙；入夜轻盈疏透）
        if (ray.y > -0.01) {
            float cfTime = u.timeAndFactors.y;
            float3 sDir = normalize(u.sunDirAndFog.xyz);
            float planeDist = 1.0 / (max(ray.y, 0.032) + 0.075);
            float2 baseUV = ray.xz * planeDist * 0.20 + float2(cfTime * 0.0022, -cfTime * 0.0009);

            // 采样云体基底与向太阳偏移的厚度差（模拟真实积云内部光线消光 Beer-Lambert Law！）
            float4 c0 = cloudTex.sample(smp, baseUV);
            float4 c1 = cloudTex.sample(smp, baseUV * 2.35 + float2(cfTime * 0.0038 + 0.31, 0.17));
            float4 cSun = cloudTex.sample(smp, baseUV + sDir.xz * 0.085);

            float density = c0.a * 0.58 + c1.g * 0.28 + c1.b * 0.14;
            float sunStepDensity = cSun.a * 0.62 + c1.r * 0.38;

            // 远山天际线留出暖晴霞缝与清澈天青过渡，左上塑造原片标志性的亮奶油金与深灰蓝层积云条带！
            float horizonBlueWindow = smoothstep(0.11, 0.015, ray.y) * smoothstep(0.42, -0.45, ray.x) * 0.44;
            float eastOvercast = smoothstep(-0.20, 0.65, ray.x) * 0.28;
            float horizBands = 0.72 + 0.28 * sin(ray.y * 58.0 + c0.g * 4.2);
            float thresh = 1.0 - u.cloudHawkHome.x - eastOvercast + horizonBlueWindow;

            float cloudAlpha = smoothstep(thresh - 0.14, thresh + 0.20, density * horizBands);
            cloudAlpha *= smoothstep(-0.005, 0.05, ray.y);

            float opticalDepth = max(sunStepDensity * horizBands - thresh + 0.18, 0.0) * 3.5;
            float transmittance = exp(-opticalDepth) * (1.0 - 0.28 * exp(-opticalDepth * 2.5));

            float sunDot = max(dot(ray, sDir), 0.0);
            float hgPhase = 0.34 + 0.78 * pow(sunDot, 5.0) + 0.72 * pow(sunDot, 20.0);

            float moonLit = clamp(smoothstep(-0.02, 0.16, mDir.y) * moonIllum, 0.0, 1.0);
            float3 darkCloudBelly = mix(
                mix(float3(0.20, 0.26, 0.38), float3(0.11, 0.16, 0.28), smoothstep(-0.3, 0.6, ray.x)),
                float3(0.012, 0.018, 0.036) * (0.65 + 0.55 * moonLit),
                night
            );
            float3 brightCloudTop = mix(
                float3(1.06, 0.96, 0.80) + u.sunColor.xyz * 0.24 * hgPhase,
                float3(0.044, 0.060, 0.102) * (0.45 + 0.85 * moonLit),
                night
            );

            float sunSign = (sDir.x >= 0.0) ? 1.0 : -1.0;
            float sunSideBias = smoothstep(-0.28, 0.58, ray.x * sunSign) * 0.72 + 0.28;
            float3 cloudCol = mix(darkCloudBelly, brightCloudTop, clamp(transmittance * sunSideBias, 0.0, 1.0));
            col = mix(col, cloudCol, cloudAlpha * mix(0.92, 0.38, night));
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

        // 三维葡萄藤垄顶梢与真三维野草尖随索诺玛山谷微风轻柔成片拂动（根部严格锚定地面不动！）
        if (mat == 6u && in.ao > 0.45) {
            float flex = smoothstep(0.45, 1.0, in.ao);
            pos.x += sin(u.timeAndFactors.x * 1.15 + pos.x * 0.16 + pos.z * 0.11) * 0.045 * flex;
        } else if (mat == 14u && in.ao > 0.55) {
            float wave = sin(u.timeAndFactors.x * 0.85 + pos.x * 0.09 + pos.z * 0.07);
            pos.x += wave * 0.006;
            pos.z += cos(u.timeAndFactors.x * 0.72 + pos.z * 0.11) * 0.004;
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
        float3 geomN = normalize(in.normal);
        float3 N = geomN;
        float distCam = length(u.camPos.xyz - in.worldPos);
        float3 L = normalize(u.sunDirAndFog.xyz);
        // 随距离平滑衰减微观法线扰动（防止中远景运镜移动时跨像素法线混叠闪烁！）
        float detailAtten = 1.0 / (1.0 + distCam * 0.0055);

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

            // 1) 右下山坳自然矮篱灌草阴影线 (与 Swift fencePathX 严格对齐 42° 黄金斜线！)
            float fenceX = 66.0 + 0.56 * wz
                         + 8.5 * sin((wz + 115.0) * 0.021)
                         + 3.8 * cos((wz + 35.0) * 0.054);
            float hedgeLine = (wz > -210.0 && wz < 82.0)
                ? exp(-pow((wx - fenceX + (midTuft.r - 0.5) * 2.2) / 1.6, 2.0)) * smoothstep(82.0, 48.0, wz)
                : 0.0;

            // 2) 左前景红土陡崖 + 中景第 2 叠丘左侧蜿蜒爬向森林口的暖红土路 + 最右环山弯角金色土路
            float2 dLoam1 = (in.worldPos.xz - float2(-112.0, -156.0)) / float2(36.0, 28.0);
            float2 dLoam2 = (in.worldPos.xz - float2(-64.0, 215.0)) / float2(11.0, 42.0);
            float2 dTurnout = (in.worldPos.xz - float2(90.0, 14.0)) / float2(13.0, 16.0);
            float redLoamMask = clamp(exp(-dot(dLoam1, dLoam1)) * 0.95 + exp(-dot(dLoam2, dLoam2)) * 0.85, 0.0, 1.0)
                              * smoothstep(0.20, 0.62, macroPatch.r);
            float goldRoadTurnout = exp(-dot(dTurnout, dTurnout)) * 0.85;

            // 3) 葡萄园垄间斑驳暗褐草土底色
            float edgeWarp = (midTuft.g - 0.5) * 7.5;
            float zNorthLim = 98.0 + min(0.0, wx + 18.0) * 0.44;
            float zMain = smoothstep(-132.0, -96.0, wz + edgeWarp) * (1.0 - smoothstep(zNorthLim - 16.0, zNorthLim + 8.0, wz + edgeWarp));
            float rMain = 1.0 - smoothstep(fenceX - 5.0, fenceX - 0.5, wx + edgeWarp * 0.35);
            float lMain = smoothstep(-156.0 - 0.14 * wz, -134.0 - 0.14 * wz, wx + edgeWarp);
            float vMainMask = zMain * rMain * lMain;

            float2 dUpper = (in.worldPos.xz - float2(8.0, 216.0)) / float2(108.0, 74.0);
            float vUpperMask = smoothstep(0.18, 0.38, exp(-dot(dUpper, dUpper))) * (1.0 - smoothstep(246.0, 266.0, wz));
            float vineyardGround = max(vMainMask, vUpperMask);

            // 4) ★ 右前景六色斑驳加州原生草甸
            float rightPastureMask = smoothstep(fenceX - 3.5, fenceX + 3.5, wx) * (1.0 - smoothstep(72.0, 112.0, wz));
            float4 microHerb = soilAlbTex.sample(smp, in.worldPos.xz * 0.14 + float2(0.23, 0.41));
            float steepSlope = 1.0 - clamp(in.normal.y, 0.0, 1.0);
            float dirtScar   = rightPastureMask * smoothstep(0.58, 0.84, macroPatch.b * 0.65 + steepSlope * 1.35);
            float rockOutcrop = rightPastureMask * smoothstep(0.74, 0.90, midTuft.b * 0.6 + microHerb.r * 0.4);

            // 5) 远中景第 3 宽缓草甸叠坡
            float2 dM1 = (in.worldPos.xz - float2(8.0, 565.0)) / float2(185.0, 82.0);
            float2 dM2 = (in.worldPos.xz - float2(-18.0, 665.0)) / float2(205.0, 92.0);
            float farMeadowMask = smoothstep(0.20, 0.52, max(exp(-dot(dM1, dM1)), exp(-dot(dM2, dM2))));

            float3 forestFloorCol = float3(0.032, 0.048, 0.022) * (0.65 + 0.60 * fineSoil.rgb);

            // ★ 4K 原片级索诺玛酒庄地面：消除平直带状斑马纹，打造真实“暖褐土底隐约可见 + 柔和橄榄牧草过渡 + 鲜明立体藤垄影线”！
            float4 fineStrand1 = foliageTex.sample(smp, in.worldPos.xz * 0.52);
            float4 fineStrand2 = soilAlbTex.sample(smp, in.worldPos.xz * 0.26 + float2(0.37, 0.19));
            float crispFiber = 0.72 + 0.56 * (fineStrand1.a * 0.55 + fineStrand2.g * 0.45);

            float3 oliveCoverGrass = mix(float3(0.064, 0.108, 0.016), float3(0.104, 0.132, 0.022), macroPatch.g);
            float3 underVineEarth  = mix(float3(0.052, 0.036, 0.014), float3(0.074, 0.044, 0.018), midTuft.r);

            float3 vineLaneCol = oliveCoverGrass * 0.72;
            float vineTrellisShadow = 1.0;
            float vineGrassSSS = 0.0;

            if (vMainMask > 0.01) {
                float baseZCoord = wz + 0.00078 * (wx + 12.0) * (wx + 12.0) - 1.8 * sin((wx + 80.0) * 0.022);
                float rowCoord = (baseZCoord + 120.0) / 3.10;
                float cosRow = cos(rowCoord * 6.2831853);

                // 株下褐土与行间草皮呈柔软有机混合（降低死板几何等高线感！）
                float grassStrip = smoothstep(0.55, -0.15, cosRow + (fineStrand1.a - 0.5) * 0.44);
                float wheelTrack = exp(-pow((abs(fract(rowCoord) - 0.5) - 0.18) / 0.06, 2.0)) * 0.14;
                float3 alleyCol = mix(underVineEarth, oliveCoverGrass * crispFiber * (1.0 - wheelTrack * 0.22), grassStrip);

                // 第 14 排 (baseZ ≈ 18.6) 自然浅黄褐碎石拖拉机作业横道
                float tractorLane = exp(-pow((baseZCoord - 18.6) / 1.05, 2.0));
                float3 mainVineGround = mix(alleyCol, float3(0.148, 0.115, 0.052) * (0.80 + 0.35 * fineSoil.rgb), tractorLane * 0.65);

                // 架空立式藤篱投在地面上的细腻平行暗影阶梯 + 株丛脉动遮蔽（打碎尺规完美等距条纹！）
                float sunShiftZ = clamp(-L.z / max(L.y, 0.18), -1.8, 1.8) * 0.78;
                float shadowRowCoord = (baseZCoord - sunShiftZ + 120.0) / 3.10;
                float clumpGap = 0.78 + 0.44 * sin(wx * (6.2831853 / 2.15) + midTuft.g * 3.14);
                float shadowBand = smoothstep(0.22, 0.90, cos(shadowRowCoord * 6.2831853)) * clumpGap * (1.0 - tractorLane);
                float postTick   = smoothstep(0.66, 0.96, cos(wx * (6.2831853 / 6.45))) * smoothstep(0.0, 0.75, cos(rowCoord * 6.2831853));
                vineTrellisShadow = 1.0 - clamp(shadowBand * 0.66 + postTick * 0.25, 0.0, 0.76) * detailAtten;

                vineLaneCol = mainVineGround;
                vineGrassSSS = grassStrip * 0.24;
            }
            if (vUpperMask > 0.01) {
                float uInterceptCoord = wz - 0.34 * (wx + 20.0) + 0.00065 * (wx - 12.0) * (wx - 12.0);
                float uCos = cos((uInterceptCoord - 132.0) / 2.35 * 6.2831853);
                float uGrass = smoothstep(0.58, -0.05, uCos);
                float3 uCol = mix(underVineEarth * 0.92, oliveCoverGrass * 1.12, uGrass) * (0.78 + 0.40 * fineSoil.rgb);
                float uShade = 1.0 - 0.34 * smoothstep(0.28, 0.92, uCos);
                vineLaneCol = mix(vineLaneCol, uCol * uShade, vUpperMask);
            }

            float4 bioMacro = cloudTex.sample(smp, in.worldPos.xz * 0.0065 + float2(0.13, 0.37));
            float4 bioMeso  = cloudTex.sample(smp, in.worldPos.xz * 0.024  + float2(0.51, 0.19));
            float4 bioMicro = cloudTex.sample(smp, in.worldPos.xz * 0.095  + float2(0.29, 0.73));

            float3 darkChaparral   = float3(0.022, 0.044, 0.011);
            float3 freshClover     = float3(0.044, 0.118, 0.018);
            float3 goldenOat       = float3(0.118, 0.105, 0.024);
            float3 silverSage      = float3(0.052, 0.084, 0.042);
            float3 rustSorrel      = float3(0.125, 0.052, 0.016);
            float3 ochreWildflower = float3(0.135, 0.095, 0.022);

            float3 rightGrassCol = mix(darkChaparral, goldenOat, smoothstep(0.28, 0.62, bioMacro.r * 0.7 + bioMeso.g * 0.3));
            rightGrassCol = mix(rightGrassCol, freshClover,     smoothstep(0.46, 0.74, bioMacro.g * 0.65 + bioMeso.b * 0.35));
            rightGrassCol = mix(rightGrassCol, silverSage,      smoothstep(0.52, 0.78, bioMeso.a * 0.70 + bioMicro.g * 0.30) * 0.85);
            rightGrassCol = mix(rightGrassCol, rustSorrel,      smoothstep(0.58, 0.84, bioMacro.b * 0.60 + bioMeso.r * 0.40) * 0.78);
            rightGrassCol = mix(rightGrassCol, ochreWildflower, smoothstep(0.66, 0.88, bioMeso.g * 0.55 + bioMicro.r * 0.45) * 0.65);

            float microTuftShade = (0.58 + 0.78 * smoothstep(0.16, 0.84, bioMicro.g * 0.55 + fineSoil.g * 0.45)) * crispFiber;
            rightGrassCol *= microTuftShade;

            float3 farMeadowCol = mix(float3(0.095, 0.185, 0.042), float3(0.155, 0.195, 0.052), macroPatch.r) * (0.72 + 0.52 * midTuft.rgb);
            float3 redLoamCol   = float3(0.275, 0.108, 0.046) * (0.68 + 0.60 * fineSoil.rgb);
            float3 dirtScarCol  = float3(0.175, 0.128, 0.076) * (0.70 + 0.55 * fineSoil.rgb);
            float3 greyRockCol  = float3(0.165, 0.162, 0.148) * (0.75 + 0.45 * microHerb.b);

            albedo = forestFloorCol;
            albedo = mix(albedo, farMeadowCol, farMeadowMask);
            albedo = mix(albedo, rightGrassCol, rightPastureMask);
            albedo = mix(albedo, dirtScarCol, dirtScar * 0.76);
            albedo = mix(albedo, greyRockCol, rockOutcrop * 0.65);
            albedo = mix(albedo, vineLaneCol, vineyardGround);
            albedo = mix(albedo, redLoamCol, redLoamMask);
            albedo = mix(albedo, float3(0.26, 0.19, 0.095), goldRoadTurnout);
            albedo = mix(albedo, darkChaparral * 0.75, hedgeLine * 0.72);

            float2 macroGrad = (float2(bioMeso.g - 0.5, bioMeso.b - 0.5) * 0.68 + float2(bioMicro.r - 0.5, bioMicro.g - 0.5) * 0.42) * detailAtten;
            N = normalize(geomN + float3(tNrm.x * 0.42 * detailAtten + macroGrad.x, 0.0, tNrm.y * 0.42 * detailAtten + macroGrad.y));
            cavityAO *= mix(0.62, 1.04, microTuftShade * 0.72) * mix(1.0, vineTrellisShadow, vineyardGround);
            roughness = 0.88;
            sssWeight = max(0.18 * max(rightPastureMask, farMeadowMask), vineGrassSSS * vineyardGround);
        } else if (mat == 5u) {
            float3 nearPine = float3(0.038, 0.075, 0.072);
            float3 farCobalt = float3(0.055, 0.105, 0.185);
            albedo = mix(nearPine, farCobalt, variant) * (0.85 + 0.30 * soilAlb.g);
            roughness = 0.94;
        } else if (mat == 7u) {
            float4 bark = barkTex.sample(smp, in.uv * 2.0);
            albedo = (variant > 0.72) ? bark.rgb * 0.55 : bark.rgb * 0.36;
            roughness = 0.92;
        } else if (mat == 8u) {
            float4 bark = barkTex.sample(smp, in.uv * 1.5);
            albedo = (variant > 0.5) ? float3(0.14, 0.13, 0.13) * (0.8 + 0.3 * bark.r)
                                     : float3(0.34, 0.27, 0.20) * (0.75 + 0.45 * bark.rgb);
            roughness = 0.88;
        } else if (mat == 9u) {
            albedo = float3(0.12, 0.10, 0.09);
            float warmGlow = u.cloudHawkHome.z * (variant > 0.7 ? 2.15 : 1.35);
            emissive = float3(1.45, 0.92, 0.38) * warmGlow;
        } else if (mat == 13u) {
            float4 bark = barkTex.sample(smp, in.uv * 1.8);
            float3 weatheredGrey = float3(0.24, 0.23, 0.21);
            float3 warmSandstone = float3(0.30, 0.25, 0.19);
            float3 rockBase = mix(weatheredGrey, warmSandstone, variant) * (0.68 + 0.64 * bark.rgb);
            float mossMask = smoothstep(0.45, 0.84, geomN.y * (0.68 + 0.52 * soilAlb.g));
            float3 silverLichen = mix(float3(0.14, 0.20, 0.075), float3(0.26, 0.28, 0.14), variant);
            albedo = mix(rockBase, silverLichen, mossMask * 0.76);
            N = normalize(geomN + float3(tNrm.x, 0.0, tNrm.y) * (0.45 * detailAtten));
            cavityAO = in.ao * mix(0.68, 1.0, soilNrm.a);
            roughness = 0.90;
        } else if (mat == 14u) {
            // ★ 近景真三维多物种立体野草穗场（统一沉稳融入索诺玛原生草甸色阶，去除刺眼亮黄芝麻点！）
            float3 bladeClover = float3(0.048, 0.118, 0.018);
            float3 bladeOat    = float3(0.115, 0.098, 0.025);
            float3 bladeSage   = float3(0.058, 0.088, 0.048);
            float3 bladeSorrel = float3(0.125, 0.052, 0.018);
            float3 bladePoppy  = float3(0.145, 0.085, 0.018);

            if (variant < 0.28) {
                albedo = mix(bladeClover * 0.78, bladeClover * 1.12, variant / 0.28);
            } else if (variant < 0.62) {
                albedo = mix(bladeClover, bladeOat, (variant - 0.28) / 0.34);
            } else if (variant < 0.84) {
                albedo = mix(bladeOat, bladeSage, (variant - 0.62) / 0.22);
            } else if (variant < 0.95) {
                albedo = mix(bladeSage, bladeSorrel, (variant - 0.84) / 0.11);
            } else {
                albedo = mix(bladeOat, bladePoppy, smoothstep(0.55, 1.0, in.uv.y));
            }
            albedo *= mix(0.45, 0.92, in.uv.y);
            cavityAO = in.ao;
            sssWeight = 0.36 * in.uv.y;
            roughness = 0.85;
        }

        if (mat != 8u && mat != 9u && mat != 13u) {
            albedo = sh_nightScotopicAlbedo(albedo, u.timeAndFactors.z, 0.042, 0.50);
        }

        float ndotl = max(dot(N, L), 0.0);
        float rawShadow = (mat == 5u) ? 1.0 : sh_sampleShadow(in.worldPos, geomN, u, shadowTex);
        float shadow = mix(rawShadow, 1.0, 0.28 * u.timeAndFactors.w);
        float cloudGobo = sh_cloudGobo(in.worldPos, u, cloudTex, smp);
        float directMask = shadow * cloudGobo;

        float hemi = 0.52 + 0.48 * geomN.y;
        float sunHemisphere = smoothstep(-0.65, 0.85, dot(geomN, L));
        float3 warmCloudBounce = u.skyHorizonWest.xyz * sunHemisphere * (0.18 + 0.34 * u.timeAndFactors.w) * (1.0 - u.timeAndFactors.z);
        float3 coolSkyFill     = u.skyHorizonEast.xyz * (1.0 - sunHemisphere) * (0.12 + 0.18 * u.timeAndFactors.w) * (1.0 - u.timeAndFactors.z);
        float3 nightSkyFill    = float3(0.014, 0.022, 0.034) * hemi * u.timeAndFactors.z;
        float effectiveAO = mix(0.38, 1.0, cavityAO);
        float3 ambient = (u.ambientSky.xyz * mix(0.55, 1.15, hemi) + warmCloudBounce + coolSkyFill + nightSkyFill) * effectiveAO;

        float sunWrap = smoothstep(-0.15, 0.85, dot(geomN, L));
        float3 sssTerm = albedo * float3(1.30, 1.20, 0.62) * u.sunColor.xyz * (sunWrap * 0.36) * sssWeight * directMask;

        float directAO = mix(0.65, 1.0, cavityAO);
        float3 lit = albedo * (ambient + u.sunColor.xyz * ndotl * directMask * directAO)
                   + sssTerm
                   + emissive;

        lit = sh_applyAerialPerspective(lit, in.worldPos, u);
        return float4(max(lit, 0.0), 1.0);
    }

    // ★ 独立架空 VSP 葡萄藤叶篱片元着色器（4x MSAA Alpha-to-Coverage 参差葡萄叶丛剪影，不污染地形 Early-Z！）
    fragment float4 sh_vine_fragment(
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
        float variant = fract(in.materialID);
        float3 geomN = normalize(in.normal);
        float distCam = length(u.camPos.xyz - in.worldPos);
        float3 L = normalize(u.sunDirAndFog.xyz);
        float detailAtten = 1.0 / (1.0 + distCam * 0.0055);

        float3 tNrm = soilNrmTex.sample(smp, in.uv).xyz * 2.0 - 1.0;
        // ★ 原片级“聚光斑块 + 株丛微孔隙”葡萄藤叶篱：山脊两团暖光区绽放灿烂金绿，坡下与背阴侧沉入醇厚红褐秋意！
        float4 fol = foliageTex.sample(smp, in.uv * float2(1.85, 1.55));
        float4 vineFine = foliageTex.sample(smp, in.worldPos.xz * 0.58);
        float4 vinePatch = soilAlbTex.sample(smp, in.worldPos.xz * 0.024);

        float distFromBot = min(in.uv.x, 1.0 - in.uv.x);
        float botEnvelope = smoothstep(0.01, 0.14, distFromBot);
        float topJagged   = 1.0 - 0.36 * exp(-pow((in.uv.x - 0.50) / 0.12, 2.0));
        // 沿行长每 2.15m 隐现单株分丛微缺口，彻底碎裂死板几何条带感！
        float vineClumpWave = 0.80 + 0.24 * sin(in.worldPos.x * 2.92 + vinePatch.r * 4.5);
        float rawLeafDensity = (fol.a * 0.62 + vineFine.a * 0.38) * botEnvelope * topJagged * vineClumpWave;

        float upperSoft = smoothstep(130.0, 168.0, in.worldPos.z);
        float aaWin = max(fwidth(rawLeafDensity) * 1.8, 0.16);
        float outAlpha = mix(clamp((rawLeafDensity - 0.25) / aaWin + 0.5, 0.0, 1.0), 1.0, upperSoft);
        if (outAlpha < 0.03) {
            return float4(0.0);
        }

        // 醇厚三色秋叶过渡（主调深橄榄 + 左上山脊迎阳暖黄绿金梢 + 坡面深秋铜红老叶）
        float3 deepOliveVine  = float3(0.054, 0.092, 0.014);
        float3 sunlitGoldVine = float3(0.165, 0.212, 0.024);
        float3 russetAutumn   = float3(0.182, 0.084, 0.018);
        float3 darkCordonWood = float3(0.034, 0.022, 0.010);

        float goldRatio = clamp(variant * 0.42 + vinePatch.g * 0.45 + fol.b * 0.25, 0.0, 1.0);
        float russetRatio = smoothstep(0.54, 0.90, variant * 0.48 + vinePatch.r * 0.52);
        float3 canopyHue = mix(mix(deepOliveVine, sunlitGoldVine, goldRatio), russetAutumn, russetRatio * 0.54);
        // 第 2 叠丘保留清晰温暖斜阳铜橄榄调（不再发暗发青！）
        canopyHue = mix(canopyHue, mix(russetAutumn * 1.05, sunlitGoldVine, 0.48), upperSoft * 0.45);

        float bushClump = smoothstep(0.16, 0.80, rawLeafDensity);
        float3 albedo = mix(darkCordonWood, canopyHue, bushClump) * (0.58 + 0.72 * vineFine.a);
        albedo = sh_nightScotopicAlbedo(albedo, u.timeAndFactors.z, 0.050, 0.54);

        float nrmScale = 0.48 * detailAtten * (1.0 - upperSoft * 0.50);
        float3 N = normalize(mix(geomN, float3(-0.34, 0.91, -0.22), upperSoft * 0.48) + float3(tNrm.x + (vineFine.a - 0.5) * 1.3, 0.0, tNrm.y + (fol.b - 0.5) * 1.3) * nrmScale);
        float cavityAO = mix(pow(in.ao, 1.55), mix(0.72, 1.0, in.ao), upperSoft) * (0.45 + 0.55 * bushClump);
        float sssWeight = 0.58 * bushClump * smoothstep(0.42, 1.0, in.ao);

        float ndotl = max(dot(N, L), 0.0);
        float rawShadow = sh_sampleShadow(in.worldPos, geomN, u, shadowTex);
        float shadow = mix(rawShadow, 1.0, 0.28 * u.timeAndFactors.w);
        float cloudGobo = sh_cloudGobo(in.worldPos, u, cloudTex, smp);
        float directMask = shadow * cloudGobo;

        float hemi = 0.52 + 0.48 * geomN.y;
        float sunHemisphere = smoothstep(-0.65, 0.85, dot(geomN, L));
        float3 warmCloudBounce = u.skyHorizonWest.xyz * sunHemisphere * (0.18 + 0.34 * u.timeAndFactors.w) * (1.0 - u.timeAndFactors.z);
        float3 coolSkyFill     = u.skyHorizonEast.xyz * (1.0 - sunHemisphere) * (0.12 + 0.18 * u.timeAndFactors.w) * (1.0 - u.timeAndFactors.z);
        float3 nightSkyFill    = float3(0.016, 0.025, 0.036) * hemi * u.timeAndFactors.z;
        float3 ambient = (u.ambientSky.xyz * mix(0.55, 1.15, hemi) + warmCloudBounce + coolSkyFill + nightSkyFill) * mix(mix(0.20, 0.42, u.timeAndFactors.z), 1.0, cavityAO);

        float sunWrap = smoothstep(-0.15, 0.85, dot(geomN, L));
        float3 vineSssTint = mix(float3(1.32, 1.22, 0.60), float3(0.72, 1.06, 0.96), u.timeAndFactors.z);
        float3 sssTerm = albedo * vineSssTint * u.sunColor.xyz * (sunWrap * 0.40) * sssWeight * directMask;

        float3 lit = albedo * (ambient + u.sunColor.xyz * ndotl * directMask * mix(0.28, 1.0, cavityAO)) + sssTerm;
        lit = sh_applyAerialPerspective(lit, in.worldPos, u);
        return float4(max(lit, 0.0), outAlpha);
    }
    """#
}
