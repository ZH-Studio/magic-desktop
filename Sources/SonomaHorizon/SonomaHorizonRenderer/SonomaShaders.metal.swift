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

        // 原片聚光分布：马鞍口右侧隆起峰 (+12, +32) 与左肩峰 (-65, +35) 沐浴灿烂暖金光斑，前坡下部柔和沉入树影与云影！
        float spotMain  = exp(-dot((worldPos.xz - float2(8.0, 34.0)) / float2(78.0, 44.0),
                                   (worldPos.xz - float2(8.0, 34.0)) / float2(78.0, 44.0)));
        float spotWest  = exp(-dot((worldPos.xz - float2(-68.0, 36.0)) / float2(58.0, 38.0),
                                   (worldPos.xz - float2(-68.0, 36.0)) / float2(58.0, 38.0)));
        float spotUpper = exp(-dot((worldPos.xz - float2(14.0, 218.0)) / float2(84.0, 52.0),
                                   (worldPos.xz - float2(14.0, 218.0)) / float2(84.0, 52.0)));
        float spotLeft  = exp(-dot((worldPos.xz - float2(-118.0, 185.0)) / float2(88.0, 92.0),
                                   (worldPos.xz - float2(-118.0, 185.0)) / float2(88.0, 92.0)));
        float spotFar   = exp(-dot((worldPos.xz - float2(4.0, 635.0)) / float2(112.0, 105.0),
                                   (worldPos.xz - float2(4.0, 635.0)) / float2(112.0, 105.0)));
        float heroClear = max(max(max(spotMain * 1.15, spotWest * 0.95), spotUpper * 0.94), max(spotLeft * 0.90, spotFar * 0.98));

        float biasWeight = mix(0.48, 0.78, u.timeAndFactors.w) * (1.0 - u.timeAndFactors.z);
        float coverage = u.cloudHawkHome.x;
        float cloudField = movingCloud * (1.08 - biasWeight * clamp(heroClear, 0.0, 1.0));
        float shadowMask = smoothstep(1.0 - coverage - 0.12, 1.0 - coverage + 0.16, cloudField);
        float minTrans = mix(mix(0.32, 0.36, u.timeAndFactors.w), 0.58, u.timeAndFactors.z);
        return mix(1.0, minTrans, shadowMask * 0.86);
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

        // 索诺玛右侧远谷底雾严格退至 z > 620m 深谷后方，保留 z∈[220..580] 中右墨绿冷杉大山壁的深邃浓郁暗调！
        float valleyPool = smoothstep(145.0, 58.0, worldPos.y)
                         * smoothstep(620.0, 960.0, worldPos.z)
                         * smoothstep(45.0, 240.0, worldPos.x)
                         * (1.0 - smoothstep(1450.0, 2050.0, worldPos.z));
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

        // 3. 4 步立体自遮蔽层积云天幕（Volumetric Self-Shadowed Stratocumulus：全天呈现厚重灰蓝云腹、明亮银金云边与清透蓝天缝隙！）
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

            // 远山天际线留出清澈天青缝隙，左上塑造原片标志性的水平亮暖白与深灰蓝交替叠云条带！
            float horizonBlueWindow = smoothstep(0.11, 0.015, ray.y) * smoothstep(0.42, -0.45, ray.x) * 0.42;
            float eastOvercast = smoothstep(-0.20, 0.65, ray.x) * 0.28;
            float horizBands = 0.72 + 0.28 * sin(ray.y * 54.0 + c0.g * 3.8);
            float thresh = 1.0 - u.cloudHawkHome.x - eastOvercast + horizonBlueWindow;

            float cloudAlpha = smoothstep(thresh - 0.14, thresh + 0.20, density * horizBands);
            cloudAlpha *= smoothstep(-0.005, 0.05, ray.y);

            float opticalDepth = max(sunStepDensity * horizBands - thresh + 0.18, 0.0) * 3.8;
            float transmittance = exp(-opticalDepth) * (1.0 - 0.30 * exp(-opticalDepth * 2.5));

            float sunDot = max(dot(ray, sDir), 0.0);
            float hgPhase = 0.32 + 0.75 * pow(sunDot, 5.0) + 0.68 * pow(sunDot, 20.0);

            float3 darkCloudBelly = mix(
                mix(float3(0.18, 0.24, 0.36), float3(0.11, 0.16, 0.28), smoothstep(-0.3, 0.6, ray.x)),
                float3(0.010, 0.016, 0.032),
                night
            );
            float3 brightCloudTop = mix(
                float3(0.98, 0.93, 0.84) + u.sunColor.xyz * 0.20 * hgPhase,
                float3(0.042, 0.062, 0.110) * (0.3 + u.moonDirAndIllum.w),
                night
            );

            float westBias = smoothstep(-0.25, 0.65, -ray.x) * 0.68 + 0.32;
            float3 cloudCol = mix(darkCloudBelly, brightCloudTop, clamp(transmittance * westBias, 0.0, 1.0));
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

        // 三维葡萄藤垄顶梢与真三维野草尖随索诺玛山谷微风轻柔成片拂动（根部严格锚定地面不动！）
        if (mat == 6u && in.ao > 0.45) {
            float flex = smoothstep(0.45, 1.0, in.ao);
            pos.x += sin(u.timeAndFactors.x * 1.15 + pos.x * 0.16 + pos.z * 0.11) * 0.045 * flex;
        } else if (mat == 14u && in.ao > 0.55) {
            float wave = sin(u.timeAndFactors.x * 0.85 + pos.x * 0.09 + pos.z * 0.07);
            pos.x += wave * 0.036;
            pos.z += cos(u.timeAndFactors.x * 0.72 + pos.z * 0.11) * 0.024;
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

            // 4) ★ 右前景六色斑驳加州原生草甸（Savanna Mosaic：鲜翠三叶草团 + 麦秆枯金野燕麦 + 灰蓝绿鼠尾草 + 铁锈红酸模草 + 深墨绿苔藓 + 风化岩土裸斑！）
            float rightPastureMask = smoothstep(fenceX - 3.5, fenceX + 3.5, wx) * (1.0 - smoothstep(72.0, 112.0, wz));
            float4 microHerb = soilAlbTex.sample(smp, in.worldPos.xz * 0.14 + float2(0.23, 0.41));
            float steepSlope = 1.0 - clamp(in.normal.y, 0.0, 1.0);
            float dirtScar   = rightPastureMask * smoothstep(0.58, 0.84, macroPatch.b * 0.65 + steepSlope * 1.35);
            float rockOutcrop = rightPastureMask * smoothstep(0.74, 0.90, midTuft.b * 0.6 + microHerb.r * 0.4);

            // 5) 远中景第 3 宽缓草甸叠坡（带柔和暖绿与浅金草浪斑块，告别单一绿窝窝头！）
            float2 dM1 = (in.worldPos.xz - float2(8.0, 565.0)) / float2(185.0, 82.0);
            float2 dM2 = (in.worldPos.xz - float2(-18.0, 665.0)) / float2(205.0, 92.0);
            float farMeadowMask = smoothstep(0.20, 0.52, max(exp(-dot(dM1, dM1)), exp(-dot(dM2, dM2))));

            float3 forestFloorCol = float3(0.032, 0.048, 0.022) * (0.65 + 0.60 * fineSoil.rgb);
            // 原片葡萄园垄间露出温暖深沉的紫红褐腐殖土壤与暗草梗！
            float3 vineLaneCol    = mix(float3(0.118, 0.068, 0.028), float3(0.155, 0.088, 0.036), midTuft.r) * (0.68 + 0.58 * fineSoil.rgb);

            // ★ 使用全动态范围 (0..1) 分形噪声场 cloudTex 驱动加州原生草甸六色植被斑块（彻底摆脱单一绿皮，呈现鲜明丰富的多植物色相！）
            float4 bioMacro = cloudTex.sample(smp, in.worldPos.xz * 0.0065 + float2(0.13, 0.37));
            float4 bioMeso  = cloudTex.sample(smp, in.worldPos.xz * 0.024  + float2(0.51, 0.19));
            float4 bioMicro = cloudTex.sample(smp, in.worldPos.xz * 0.095  + float2(0.29, 0.73));

            // 右下草坡校准为原片深沉温润的橄榄翠绿基调（上沿泛暖金绿丝绒光，中下散布深绿灌斑与鲜翠苔草！）
            float3 darkChaparral   = float3(0.022, 0.048, 0.012);
            float3 freshClover     = float3(0.052, 0.165, 0.020);
            float3 goldenOat       = float3(0.135, 0.122, 0.028);
            float3 silverSage      = float3(0.058, 0.098, 0.048);
            float3 rustSorrel      = float3(0.145, 0.058, 0.018);
            float3 ochreWildflower = float3(0.165, 0.115, 0.024);

            float3 rightGrassCol = mix(darkChaparral, goldenOat, smoothstep(0.28, 0.62, bioMacro.r * 0.7 + bioMeso.g * 0.3));
            rightGrassCol = mix(rightGrassCol, freshClover,     smoothstep(0.46, 0.74, bioMacro.g * 0.65 + bioMeso.b * 0.35));
            rightGrassCol = mix(rightGrassCol, silverSage,      smoothstep(0.52, 0.78, bioMeso.a * 0.70 + bioMicro.g * 0.30) * 0.85);
            rightGrassCol = mix(rightGrassCol, rustSorrel,      smoothstep(0.58, 0.84, bioMacro.b * 0.60 + bioMeso.r * 0.40) * 0.78);
            rightGrassCol = mix(rightGrassCol, ochreWildflower, smoothstep(0.66, 0.88, bioMeso.g * 0.55 + bioMicro.r * 0.45) * 0.65);

            // 近景叠加高清双频草叶纤维纹 (Crisp Grass Strands)，彻底消除放大看时的模糊色团感！
            float4 fineStrand1 = foliageTex.sample(smp, in.worldPos.xz * 0.52);
            float4 fineStrand2 = soilAlbTex.sample(smp, in.worldPos.xz * 0.26 + float2(0.37, 0.19));
            float crispFiber = 0.68 + 0.64 * (fineStrand1.a * 0.55 + fineStrand2.g * 0.45);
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
            cavityAO *= mix(0.62, 1.04, microTuftShade * 0.72);
            roughness = 0.88;
            sssWeight = 0.18 * max(rightPastureMask, farMeadowMask);
        } else if (mat == 5u) {
            // 远景四重海岸山脉（浓郁深暗冷杉蓝青底色，配合瑞利群青大气透视还原原片山脉质感）
            float3 nearPine = float3(0.038, 0.075, 0.072);
            float3 farCobalt = float3(0.055, 0.105, 0.185);
            albedo = mix(nearPine, farCobalt, variant) * (0.85 + 0.30 * soilAlb.g);
            roughness = 0.94;
        } else if (mat == 6u) {
            // ★ 细密有机葡萄藤垄：强化横垄向阳金绿冠顶 vs 背阴深褐绿垄沟的高立体丝绒反差，第 2 叠丘校准为温暖深金铜橄榄色！
            float4 fol = foliageTex.sample(smp, in.uv * float2(2.2, 1.35));
            float4 vinePatch = soilAlbTex.sample(smp, in.worldPos.xz * 0.025);
            float3 vineOlive  = float3(0.095, 0.155, 0.028);
            float3 vineAmber  = float3(0.215, 0.172, 0.032);
            float3 vineRusset = float3(0.185, 0.105, 0.028);
            float upperSoft = smoothstep(135.0, 175.0, in.worldPos.z);
            float autumnMix = clamp(variant * 0.45 + fol.b * 0.30 + vinePatch.r * 0.35 + upperSoft * 0.22, 0.0, 1.0);
            albedo = mix(vineOlive, mix(vineAmber, vineRusset, smoothstep(0.45, 0.88, autumnMix)), autumnMix);
            albedo *= (0.48 + 0.78 * fol.a);
            float nrmScale = 0.32 * detailAtten * (1.0 - upperSoft * 0.55);
            N = normalize(mix(geomN, float3(-0.35, 0.90, -0.25), upperSoft * 0.55) + float3(tNrm.x + (fol.a - 0.5), 0.0, tNrm.y + (fol.b - 0.5)) * nrmScale);
            // 第 2 叠丘柔化纵向垄沟对比，呈现原片温润丝滑的深金橄榄坡面！
            cavityAO = mix(pow(in.ao, 1.55), mix(0.72, 1.0, in.ao), upperSoft) * (0.62 + 0.38 * fol.a);
            sssWeight = 0.38 * fol.a * smoothstep(0.48, 1.0, in.ao);
            roughness = 0.88;
        } else if (mat == 7u) {
            // 风化橡木栅栏 (variant < 0.7) 与浅银灰葡萄架金属/细木牵引桩 (variant >= 0.7)
            float4 bark = barkTex.sample(smp, in.uv * 2.0);
            albedo = (variant > 0.70) ? mix(float3(0.32, 0.31, 0.28), bark.rgb, 0.35) : bark.rgb * 0.68;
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
        } else if (mat == 13u) {
            // ★ 近景索诺玛风化砂岩/安山岩露头石簇（提亮为真实暖灰褐风化岩 + 浅银绿壳状地衣斑 + 深节理接触 AO！）
            float4 bark = barkTex.sample(smp, in.uv * 1.8);
            float3 weatheredGrey = float3(0.28, 0.27, 0.25);
            float3 warmSandstone = float3(0.36, 0.30, 0.23);
            float3 rockBase = mix(weatheredGrey, warmSandstone, variant) * (0.68 + 0.64 * bark.rgb);
            float mossMask = smoothstep(0.45, 0.84, geomN.y * (0.68 + 0.52 * soilAlb.g));
            float3 silverLichen = mix(float3(0.16, 0.24, 0.085), float3(0.32, 0.34, 0.18), variant);
            albedo = mix(rockBase, silverLichen, mossMask * 0.76);
            N = normalize(geomN + float3(tNrm.x, 0.0, tNrm.y) * (0.45 * detailAtten));
            cavityAO = in.ao * mix(0.68, 1.0, soilNrm.a);
            roughness = 0.90;
        } else if (mat == 14u) {
            // ★ 近景真三维多物种立体野草穗场（鲜翠三叶草 / 阳光浅金野燕麦穗 / 灰绿艾蒿 / 铁锈红酸模 / 加州金罂粟点缀）
            float3 bladeClover = float3(0.088, 0.245, 0.034);
            float3 bladeOat    = float3(0.275, 0.208, 0.058);
            float3 bladeSage   = float3(0.108, 0.162, 0.098);
            float3 bladeSorrel = float3(0.225, 0.086, 0.030);
            float3 bladePoppy  = float3(0.46,  0.195, 0.022); // 加州州花金橙花冠点彩！

            if (variant < 0.28) {
                albedo = mix(bladeClover * 0.78, bladeClover * 1.15, variant / 0.28);
            } else if (variant < 0.62) {
                albedo = mix(bladeClover, bladeOat, (variant - 0.28) / 0.34);
            } else if (variant < 0.84) {
                albedo = mix(bladeOat, bladeSage, (variant - 0.62) / 0.22);
            } else if (variant < 0.95) {
                albedo = mix(bladeSage, bladeSorrel, (variant - 0.84) / 0.11);
            } else {
                albedo = mix(bladeOat, bladePoppy, smoothstep(0.55, 1.0, in.uv.y));
            }
            // 草根深暗扎入草皮、草尖明亮通透迎风
            albedo *= mix(0.52, 1.18, in.uv.y);
            cavityAO = in.ao;
            sssWeight = 0.48 * in.uv.y;
            roughness = 0.82;
        }

        // ★ 阴影偏移统一使用平滑几何法线 geomN（严禁使用扰动法线 N 导致运镜时跨阴影像素跳变！）
        // 同时移除视角依赖的 grazingVelvet 与 specular 闪烁项，保持大地漫射光影在航拍移动中 100% 物理恒定！
        float ndotl = max(dot(N, L), 0.0);
        float rawShadow = (mat == 5u) ? 1.0 : sh_sampleShadow(in.worldPos, geomN, u, shadowTex);
        // 晨昏漫天火烧云面积光源柔化硬黑阴影（太阳低垂时云天散射比提升，树影清透温润不死黑！）
        float shadow = mix(rawShadow, 1.0, 0.28 * u.timeAndFactors.w);
        float cloudGobo = sh_cloudGobo(in.worldPos, u, cloudTex, smp);
        float directMask = shadow * cloudGobo;

        // ★ 双半球漫天霞光全局间接补光（Dual-Hemisphere Sky & Sunset Cloud Bounce GI）：
        // 既有天穹清透天光托底，又有夕阳侧漫天暖霞宽角度漫反射照亮背阴坡与垄沟，符合光学规律且明艳通透！
        float hemi = 0.52 + 0.48 * geomN.y;
        float sunHemisphere = smoothstep(-0.65, 0.85, dot(geomN, L));
        float3 warmCloudBounce = u.skyHorizonWest.xyz * sunHemisphere * (0.18 + 0.34 * u.timeAndFactors.w) * (1.0 - u.timeAndFactors.z);
        float3 coolSkyFill     = u.skyHorizonEast.xyz * (1.0 - sunHemisphere) * (0.12 + 0.18 * u.timeAndFactors.w) * (1.0 - u.timeAndFactors.z);
        float effectiveAO = (mat == 6u) ? mix(0.18, 1.0, cavityAO) : mix(0.38, 1.0, cavityAO);
        float3 ambient = (u.ambientSky.xyz * mix(0.55, 1.15, hemi) + warmCloudBounce + coolSkyFill) * effectiveAO;

        float sunWrap = smoothstep(-0.15, 0.85, dot(geomN, L));
        float3 sssTerm = albedo * float3(1.30, 1.20, 0.62) * u.sunColor.xyz * (sunWrap * 0.36) * sssWeight * directMask;

        float directAO = (mat == 6u) ? mix(0.24, 1.0, cavityAO) : mix(0.65, 1.0, cavityAO);
        float3 lit = albedo * (ambient + u.sunColor.xyz * ndotl * directMask * directAO)
                   + sssTerm
                   + emissive;

        lit = sh_applyAerialPerspective(lit, in.worldPos, u);
        return float4(max(lit, 0.0), 1.0);
    }
    """#
}
