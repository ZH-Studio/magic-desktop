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
    float4 sdfBounds;         // minX, maxX, minZ, maxZ（海岸礁石 2D SDF 范围）
    float4 actorMotion;       // x=maritimeTime, y=birdVisibility, z=shipVisibility, w=trafficTrailFactor
    float4 eqAxisX;           // xyz=J2000 春分点世界方向
    float4 eqAxisY;           // xyz=J2000 RA=6h 世界方向
    float4 eqAxisZ;           // xyz=J2000 北天极世界方向
    float4 moonDirAndIllum;   // xyz=月球真实世界方向, w=月相照明比(0..1)
    float4 trueSunAndClarity; // xyz=真实太阳三维世界方向, w=夜空星河清晰度
    float4 sunColor;
    float4 skyZenithWest;
    float4 skyZenithEast;
    float4 skyHorizonWest;
    float4 skyHorizonEast;
    float4 hazeWarm;
    float4 hazeCool;
    float4 ambientSky;
    float4 sceneTrueSunDir;   // xyz=白昼地理取景标架下的未截断真实太阳三维方向
    float4 starMotion;        // x=starVisibility, y=backgroundStarVisibility, z=starTrailFactor, w=0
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

// 4-tap 柔和太阳平行光阴影贴图采样（远距快速裁剪 + 近中景 2048² 高精度投影）
float gg_sampleShadow(float3 worldPos, float3 normal, constant GGFrameUniforms &u, depth2d<float> shadowMap) {
    if (worldPos.z > -465.0 || worldPos.x < -265.0 || worldPos.x > 85.0) { return 1.0; }
    float3 sunDir = normalize(u.sunDirAndEl.xyz);
    float ndl = clamp(dot(normal, sunDir), 0.0, 1.0);
    float3 biasedPos = worldPos + normal * (0.14 + 0.22 * (1.0 - ndl)) + sunDir * 0.08;
    float4 lClip = u.lightViewProj * float4(biasedPos, 1.0);
    float3 lNDC  = lClip.xyz / max(lClip.w, 1e-5);
    float2 suv   = float2(lNDC.x * 0.5 + 0.5, 0.5 - lNDC.y * 0.5);

    float edgeFade = smoothstep(0.0, 0.08, suv.x) * (1.0 - smoothstep(0.92, 1.0, suv.x))
                   * smoothstep(0.0, 0.08, suv.y) * (1.0 - smoothstep(0.92, 1.0, suv.y))
                   * step(0.001, lNDC.z) * step(lNDC.z, 0.999);
    if (edgeFade <= 0.001) { return 1.0; }

    constexpr sampler shSmp(coord::normalized, address::clamp_to_edge, filter::nearest);
    float texel = 1.0 / 2048.0;
    float2 offsets[4] = {
        float2(-0.75, -0.35) * texel,
        float2( 0.75,  0.35) * texel,
        float2(-0.35,  0.75) * texel,
        float2( 0.35, -0.75) * texel
    };
    float lit = 0.0;
    for (int i = 0; i < 4; i++) {
        float sd = shadowMap.sample(shSmp, suv + offsets[i]);
        lit += (lNDC.z <= sd + 0.0008) ? 0.25 : 0.0;
    }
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
    float v = 0.0, a = 0.5333;
    for (int i = 0; i < 3; i++) {
        v += a * gg_noise(p);
        p = p * 2.05 + float2(7.7, 13.1);
        a *= 0.5;
    }
    return v;
}

// 纯大气瑞利/霞光散射场（不含穿墙太阳圆盘强核，专供海面与湿沙环境反射调用，杜绝礁石阴影内无视遮挡反射出死白太阳斑！）
float3 gg_skyAtmosphere(float3 rayDir, constant GGFrameUniforms &u) {
    float el = max(rayDir.y, -0.02);
    float westWeight = clamp(0.5 - 0.5 * rayDir.x, 0.0, 1.0);

    float3 zenith  = mix(u.skyZenithEast.xyz,  u.skyZenithWest.xyz,  smoothstep(0.15, 0.85, westWeight));
    float3 horizon = mix(u.skyHorizonEast.xyz, u.skyHorizonWest.xyz, smoothstep(0.08, 0.92, westWeight));

    float hCurve = pow(clamp(el / 0.45, 0.0, 1.0), 0.60);
    float3 col = mix(horizon, zenith, hCurve);

    float3 sunDir = normalize(u.sunDirAndEl.xyz);
    float cosTheta = max(dot(rayDir, sunDir), 0.0);
    float2 rxz = rayDir.xz;
    float2 sxz = sunDir.xz;
    float2 rHoriz = (dot(rxz, rxz) > 1e-5) ? normalize(rxz) : float2(0.0, 1.0);
    float2 sHoriz = (dot(sxz, sxz) > 1e-5) ? normalize(sxz) : float2(1.0, 0.0);
    float horizSunDot = max(dot(rHoriz, sHoriz), 0.0);
    float horizonGlow = exp(-max(el, 0.0) * 14.0) * pow(cosTheta, 2.8);
    float wideDawnGlow = exp(-max(el, 0.0) * 10.0) * pow(horizSunDot, 1.7) * max(0.0, sunDir.x);
    float haloNightAtten = mix(1.0, 0.14, u.timeNightGolden.y);
    col += u.sunColor.xyz * ((0.14 * horizonGlow + 0.11 * wideDawnGlow) * u.timeNightGolden.z);
    col += u.sunColor.xyz * (0.14 * pow(cosTheta, 6.0) * haloNightAtten);
    return col;
}

// 完整天空穹顶着色（大气散射 + 太阳日冕圆盘 + 月球华晕）
float3 gg_skyColor(float3 rayDir, constant GGFrameUniforms &u) {
    float3 col = gg_skyAtmosphere(rayDir, u);
    float3 sunDir = normalize(u.sunDirAndEl.xyz);
    float cosTheta = max(dot(rayDir, sunDir), 0.0);
    float dayCoronaMask = 1.0 - smoothstep(0.35, 0.85, u.timeNightGolden.y);
    float haloNightAtten = mix(1.0, 0.22, u.timeNightGolden.y);
    col += u.sunColor.xyz * ((0.55 * pow(cosTheta, 48.0) + 1.8 * pow(cosTheta, 520.0)) * haloNightAtten * dayCoronaMask);

    float3 sceneSun = normalize(u.sceneTrueSunDir.xyz);
    if (sceneSun.y > -0.04) {
        float cosTrueSun = max(dot(rayDir, sceneSun), 0.0);
        float sunDisc = smoothstep(0.99965, 0.99988, cosTrueSun);
        col += u.sunColor.xyz * 6.0 * sunDisc;
    }

    float3 moonDir = normalize(u.moonDirAndIllum.xyz);
    float moonIllum = u.moonDirAndIllum.w;
    if (moonDir.y > 0.0 && moonIllum > 0.02) {
        float cosMoon = max(dot(rayDir, moonDir), 0.0);
        float moonHalo = (0.024 * pow(cosMoon, 18.0) + 0.085 * pow(cosMoon, 160.0))
                       * moonIllum * smoothstep(0.0, 0.08, moonDir.y) * (0.15 + 0.85 * u.timeNightGolden.y);
        col += float3(0.42, 0.52, 0.72) * moonHalo;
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
    // 关键物理守卫：地平线以下 (rd.y < 0) 为太平洋深水海床方向，严禁在无海床网格覆盖的远海海底写入烈日天空高亮值（防止礁石浅水边缘折射/半透明混合漏出死白亮斑！）
    if (rd.y < 0.002) {
        float abyssFade = smoothstep(-0.018, 0.002, rd.y);
        float3 abyssFloor = float3(0.008, 0.024, 0.032) * clamp(1.0 - u.timeNightGolden.y * 0.85, 0.08, 1.0);
        col = mix(abyssFloor, col, abyssFade);
    }
    float nightVis = smoothstep(0.08, 0.72, u.timeNightGolden.y);
    float horizonExtinct = smoothstep(0.010, 0.17, rd.y); // 近地平线真实瑞利大气消光（兼顾璀璨星野与地平大气）

    // 1. 夜晚真实宇宙天球：银河系银道带（含大裂隙尘埃带）、仙女座大星系 M31、昴星团 M45 与随地球自转的背景繁星
    if (nightVis > 0.005 && rd.y > 0.002) {
        // 将当前视线转换到 J2000 天球赤道单位向量 eqDir = (cosDec*cosRA, cosDec*sinRA, sinDec)
        float3 eqDir = normalize(float3(dot(rd, u.eqAxisX.xyz), dot(rd, u.eqAxisY.xyz), dot(rd, u.eqAxisZ.xyz)));
        float deepSkyVis = nightVis * horizonExtinct * u.trueSunAndClarity.w;

        // (a) 真实银河系（IAU J2000 银道坐标系：银心人马座 Gx、天鹅旋臂方向 Gy、北银极 Gz + 亿万微星沙颗粒！）
        const float3 galX = float3(-0.054876, -0.873437, -0.483835);
        const float3 galZ = float3(-0.867666, -0.198076,  0.455984);
        const float3 galY = normalize(cross(galZ, galX));
        float sinB = dot(eqDir, galZ); // 银纬正弦
        if (abs(sinB) < 0.42) {
            float galU = dot(eqDir, galX);
            float galV = dot(eqDir, galY);

            float coreBulge = pow(clamp(galU * 0.5 + 0.5, 0.0, 1.0), 3.4);
            // 用无奇点连续点积代替 atan2 角度差，彻底消除 ±π 反银心割线跳变！
            float cygnusAlign = clamp(galU * 0.189 + galV * 0.982, 0.0, 1.0);   // l ≈ 79° 天鹅座恒星云
            float cassioAlign = clamp(-galU * 0.547 + galV * 0.837, 0.0, 1.0);  // l ≈ 123° 仙后-英仙旋臂
            float cygnusArm = pow(cygnusAlign, 8.0) * 0.50;
            float cassioArm = pow(cassioAlign, 8.0) * 0.34;
            float bandWidth = 0.105 + 0.070 * coreBulge;
            float mwProfile = exp(-pow(sinB / bandWidth, 2.0));

            // 在连续三维银道向量 (galU, galV, sinB) 上采样星云与大裂隙暗尘埃带（全天球 C∞ 光滑无拉丝！）
            float2 mwUV1 = float2(galU * 5.2 - galV * 3.8, sinB * 5.6 + galV * 1.6);
            float2 mwUV2 = float2(galV * 5.4 + galU * 3.9, sinB * 6.0 - galU * 1.5);
            float starCloud = 0.48 + 0.72 * (0.6 * gg_fbm(mwUV1 * 1.9 + float2(2.1, 0.7)) + 0.4 * gg_fbm(mwUV2 * 2.2));
            float fineCloud = gg_noise(mwUV1 * 8.5 + mwUV2 * 4.2);
            float dustRift  = smoothstep(0.36, 0.74, gg_fbm(mwUV2 * 2.8 + float2(5.4, -1.3)))
                            * exp(-pow((sinB - 0.010) / 0.044, 2.0));

            // 银河微星沙尘层（高密度细碎恒星颗粒，快进时淡出避免下雪感）
            float2 dustGrid = (mwUV1 + mwUV2 * 0.73) * 95.0;
            float  dHash    = gg_hash(floor(dustGrid));
            float  starSand = (dHash > 0.72) ? smoothstep(0.32, 0.04, length(fract(dustGrid) - 0.5)) * fract(dHash * 29.3) * u.starMotion.y : 0.0;

            float mwLum = mwProfile * (0.34 + 0.90 * coreBulge + cygnusArm + cassioArm)
                        * (starCloud * (0.82 + 0.36 * fineCloud) + starSand * 0.50)
                        * (1.0 - 0.80 * dustRift);

            float3 outerArmCol = float3(0.050, 0.068, 0.112); // 旋臂年轻蓝白恒星云
            float3 bulgeWarm   = float3(0.130, 0.098, 0.072); // 银心老年恒星暖金琥珀辉光
            col += mix(outerArmCol, bulgeWarm, clamp(coreBulge * 1.15 + cygnusArm * 0.35, 0.0, 1.0)) * (mwLum * deepSkyVis * 0.95);
        }

        // (b) 仙女座大星系 Andromeda Galaxy M31（J2000 RA=10.685°, Dec=+41.269°，温润渐变核球 + 柔滑倾斜旋涡银盘！）
        const float3 m31Center = float3(0.73859, 0.13938, 0.65959);
        float cosM31 = dot(eqDir, m31Center);
        if (cosM31 > 0.9975) {
            float3 m31East  = normalize(cross(float3(0.0, 0.0, 1.0), m31Center));
            float3 m31North = cross(m31Center, m31East);
            float dx = dot(eqDir - m31Center, m31East);
            float dy = dot(eqDir - m31Center, m31North);
            // 沿 PA=38° 主轴旋转并施加 3.4:1 倾角椭圆压缩（还原真实 M31 柔美纺锤状旋涡星盘与微弱尘埃环！）
            float uMaj = ( dx * 0.616 + dy * 0.788) / 0.036;
            float vMin = (-dx * 0.788 + dy * 0.616) / 0.0105;
            float rEll = sqrt(max(uMaj * uMaj + vMin * vMin, 1e-6));
            float core = exp(-rEll * 4.5) * 0.68;
            float spiralRing = 1.0 - 0.32 * exp(-pow((rEll - 0.42) / 0.11, 2.0));
            float disk = exp(-rEll * 2.0) * spiralRing;
            float3 m31Col = float3(0.30, 0.25, 0.19) * core + float3(0.115, 0.138, 0.185) * disk;
            col += m31Col * deepSkyVis * (1.35 * 1.65);
        }

        // (c) 昴星团七姊妹蓝色反射星云柔光 Pleiades M45（J2000 RA=56.75°, Dec=+24.12°）
        const float3 m45Center = float3(0.50042, 0.76287, 0.40865);
        float cosM45 = dot(eqDir, m45Center);
        if (cosM45 > 0.9990) {
            float d2 = max(0.0, 2.0 * (1.0 - cosM45)) / (0.014 * 0.014);
            col += float3(0.06, 0.11, 0.22) * 1.65 * exp(-d2 * 1.8) * deepSkyVis;
        }

        // (d) 随地球自转同步东升西落的三维天球微星场（Cube-Sphere 投影采样 eqDir，两极无畸变且围绕北极星真实旋转！）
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
        float  sHash = gg_hash(sCell);
        if (sHash > 0.986 && u.starMotion.y > 0.005) {
            float2 jitter = float2(fract(sHash * 31.7) - 0.5, fract(sHash * 67.3) - 0.5) * 0.52;
            float  dStar  = length(sFrac - jitter);
            float  magW   = pow(fract(sHash * 113.1), 2.4);
            float  twinkAmp = mix(0.06, 0.22, smoothstep(0.7, 0.99, u.starMotion.y));
            float  twink  = (1.0 - twinkAmp) + twinkAmp * sin(u.timeNightGolden.x * (1.6 + fract(sHash * 19.0) * 2.2) + sHash * 50.0);
            float  pt     = smoothstep(0.22, 0.02, dStar) * (0.25 + 0.95 * magW) * twink;
            float3 stTint = mix(float3(0.82, 0.90, 1.12), float3(1.10, 0.94, 0.78), fract(sHash * 43.9));
            float3 cubeStar = stTint * pt * 1.28 * u.starMotion.y * nightVis * horizonExtinct * (0.55 + 0.45 * u.trueSunAndClarity.w);
            float  maxC = max(cubeStar.r, max(cubeStar.g, cubeStar.b));
            col += cubeStar * min(1.0, 1.05 / max(maxC, 1e-4));
        }
    }

    // 2. 真实轨道与真实 3D 球面月相的月球（新月隐没、蛾眉月抱地球反照、弦月半明、满月皎洁月海清晰！）
    float3 moonDir = normalize(u.moonDirAndIllum.xyz);
    float  moonIllum = u.moonDirAndIllum.w;
    if (moonDir.y > -0.018 && rd.y > 0.0 && moonIllum > 0.008) {
        const float moonRadius = 0.0175; // ~1.00° 写实中长焦视觉月面角半径
        float cosM = dot(rd, moonDir);
        if (cosM > 0.99964) {
            float3 mUpRef = abs(moonDir.y) < 0.95 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
            float3 mRight = normalize(cross(mUpRef, moonDir));
            float3 mUp    = cross(moonDir, mRight);
            float  mx     = dot(rd - moonDir, mRight) / moonRadius;
            float  my     = dot(rd - moonDir, mUp) / moonRadius;
            float  r2     = mx * mx + my * my;
            if (r2 < 1.0) {
                float  mz    = sqrt(max(1.0 - r2, 0.0));
                // 注意：moonDir 从观测者指向月球，故月球正面朝向观测者的球面外法线中心分量为 -moonDir * mz！
                float3 moonN = normalize(-moonDir * mz + mRight * mx + mUp * my);
                float3 trueSun = normalize(u.trueSunAndClarity.xyz);

                // 潮汐锁定正面真实月海分布（风暴洋、雨海、澄海、静海、危海）与微陨石坑粗糙度
                float mare = 0.0;
                mare += 0.34 * exp(-((mx + 0.36) * (mx + 0.36) * 7.5 + (my - 0.08) * (my - 0.08) * 4.5)); // 风暴洋 Oceanus Procellarum
                mare += 0.32 * exp(-((mx + 0.14) * (mx + 0.14) * 14.0 + (my - 0.34) * (my - 0.34) * 14.0)); // 雨海 Mare Imbrium
                mare += 0.28 * exp(-((mx - 0.18) * (mx - 0.18) * 18.0 + (my - 0.22) * (my - 0.22) * 18.0)); // 澄海 Mare Serenitatis
                mare += 0.30 * exp(-((mx - 0.30) * (mx - 0.30) * 14.0 + (my + 0.02) * (my + 0.02) * 15.0)); // 静海 Mare Tranquillitatis
                mare += 0.24 * exp(-((mx - 0.56) * (mx - 0.56) * 28.0 + (my - 0.14) * (my - 0.14) * 24.0)); // 危海 Mare Crisium
                float crater = gg_fbm(float2(mx, my) * 6.5 + 3.1);
                float regolithAlbedo = clamp(1.00 - mare * (0.85 + 0.45 * crater) - (crater - 0.5) * 0.16, 0.34, 1.05);

                // Lommel-Seeliger 无大气风化层球面光照 + 明暗晨昏线环形山微起伏！
                float sDot = dot(moonN, trueSun);
                float terminator = smoothstep(-0.045, 0.075, sDot + (crater - 0.5) * 0.06);
                float lommel = sDot / (max(sDot, 0.0) + mz * 0.55 + 0.08);
                float litIntensity = terminator * clamp(lommel * 1.15, 0.0, 0.96);

                // 近地平线低空月亮受大气瑞利消光自然偏暖琥珀金，高空呈清透银白，不触发泛光死白以清晰展现正面月海轮廓！
                float lowWarm = exp(-max(moonDir.y, 0.0) * 9.0);
                float3 moonTint = mix(float3(1.02, 1.00, 0.94), float3(1.22, 0.84, 0.44), lowWarm * 0.72);
                float3 litMoon  = moonTint * regolithAlbedo * litIntensity * smoothstep(0.0, 0.04, moonDir.y);

                // 峨眉月/残月暗面微弱地球反照（Earthshine，“新月抱旧月”）与实体遮星
                float3 earthshine = float3(0.022, 0.032, 0.052) * regolithAlbedo * (1.0 - moonIllum) * nightVis;
                float  edgeAA     = 1.0 - smoothstep(0.90, 1.0, sqrt(r2));

                // 白昼/暮色中月亮暗面融于前方大气散射，夜晚月亮实体压住背后星光
                float3 baseBehind = gg_skyColor(rd, u) * mix(1.0, 0.25, nightVis);
                float3 moonSurface = baseBehind + litMoon + earthshine;
                col = mix(col, moonSurface, edgeAA);
            }
        }
    }

    return float4(col, 1.0);
}

// MARK: - J2000 真实导航亮星与核心星座渲染管线（随本地恒星时真实东升西落！）

struct StarVOut {
    float4 pos [[position]];
    float2 uv;
    float3 starColor;
    float  brightness;
    float  trail;
};

vertex StarVOut gg_star_vertex(GGActorVertexIn in [[stage_in]], constant GGFrameUniforms &u [[buffer(0)]]) {
    StarVOut o;
    float3 eqVec = normalize(in.localPosAndKind.xyz);
    float  vMag  = in.localPosAndKind.w;
    float2 qUV   = in.params.xy;
    float  bv    = in.params.z;
    float  seed  = in.params.w;

    // 由赤道基向量一步变换至当前时刻场景三维世界方向
    float3 worldDir = normalize(u.eqAxisX.xyz * eqVec.x + u.eqAxisY.xyz * eqVec.y + u.eqAxisZ.xyz * eqVec.z);

    float starVis = u.starMotion.x;
    // 地平线以下、被真实月球圆盘实体遮挡或延时星点淡出时直接裁剪！
    float3 moonDir = normalize(u.moonDirAndIllum.xyz);
    bool occludedByMoon = (moonDir.y > -0.018 && u.moonDirAndIllum.w > 0.008 && dot(worldDir, moonDir) > 0.99984);
    if (worldDir.y <= 0.015 || occludedByMoon || starVis <= 0.005) {
        o.pos = float4(2.0, 2.0, 2.0, 1.0);
        o.uv = float2(0.0);
        o.starColor = float3(0.0);
        o.brightness = 0.0;
        o.trail = 0.0;
        return o;
    }

    // 投射到相机无穷远天球并按像素尺寸张开抗锯齿星点四边形（1s=1h 延时态沿天球赤道周日切线微拉出纤细星轨！）
    float3 starWP = u.camPos.xyz + worldDir * 4000.0;
    float4 clip   = u.viewProj * float4(starWP, 1.0);
    if (clip.w <= 0.1) {
        o.pos = float4(2.0, 2.0, 2.0, 1.0);
        o.uv = float2(0.0);
        o.starColor = float3(0.0);
        o.brightness = 0.0;
        o.trail = 0.0;
        return o;
    }

    float3 tangentWorld = cross(u.eqAxisZ.xyz, worldDir);
    float  tanLen = length(tangentWorld);
    float3 aheadDir = (tanLen > 1e-4) ? normalize(worldDir + tangentWorld * 0.015) : worldDir;
    float4 clipAhead = u.viewProj * float4(u.camPos.xyz + aheadDir * 4000.0, 1.0);
    float2 ndcCur = clip.xy / clip.w;
    float2 ndcAhead = (clipAhead.w > 0.1) ? (clipAhead.xy / clipAhead.w) : (ndcCur + float2(1e-4, 0.0));
    float2 trailDirPx = (ndcAhead - ndcCur) * (u.resAndTan.xy * 0.5);
    float  trailPxLen = length(trailDirPx);
    float2 pxAxisX = (trailPxLen > 1e-4) ? (trailDirPx / trailPxLen) : float2(1.0, 0.0);
    float2 pxAxisY = float2(-pxAxisX.y, pxAxisX.x);

    // 普格森视星等光度比：按屏幕垂直分辨率自适应保持针尖级锐利星点，拒绝大圆球感
    float flux = pow(2.512, clamp(1.5 - vMag, -1.8, 2.5));
    float resScale = clamp(u.resAndTan.y / 1200.0, 0.78, 1.6);
    float pixRadius = (1.55 + max(0.0, 1.5 - vMag) * 0.75) * resScale;
    float trail = u.starMotion.z * smoothstep(0.15, 0.9, tanLen);
    float stretch = 1.0 + trail * min(trailPxLen * 0.95, 6.2);
    float yRadius = mix(pixRadius, min(pixRadius, 1.75 * resScale), clamp(trail * 2.2, 0.0, 1.0));
    float2 pxOffset = pxAxisX * (qUV.x * pixRadius * stretch) + pxAxisY * (qUV.y * yRadius);
    float2 ndcOffset = pxOffset * 2.0 / max(u.resAndTan.xy, float2(1.0));

    o.pos = float4(clip.xy + ndcOffset * clip.w, clip.w * 0.99985, clip.w);
    o.uv  = qUV;

    // 恒星 B-V 色指数映射真实黑体色温：蓝白 B/A 型星 -> 纯白 -> 黄色 G 型星 -> 橙红 K/M 巨星（参宿四/心宿二/毕宿五）
    float3 blueStar = float3(0.74, 0.86, 1.22);
    float3 whiteStar = float3(1.00, 0.99, 0.98);
    float3 goldStar  = float3(1.12, 0.94, 0.72);
    float3 redGiant  = float3(1.28, 0.68, 0.42);
    float3 tint;
    if (bv < 0.05) {
        tint = mix(blueStar, whiteStar, clamp((bv + 0.25) / 0.30, 0.0, 1.0));
    } else if (bv < 0.85) {
        tint = mix(whiteStar, goldStar, (bv - 0.05) / 0.80);
    } else {
        tint = mix(goldStar, redGiant, clamp((bv - 0.85) / 0.95, 0.0, 1.0));
    }

    // 大气消光与低空湍流闪烁（快进倍率自动渐隐暗星且关闭闪烁，仅保留柔和一等主星避免飘雪感）
    float extinct = smoothstep(0.008, 0.18, worldDir.y);
    float brightWeight = smoothstep(2.2, 0.9, vMag);
    float starMotionFade = pow(max(starVis, 0.0), 1.0 + 3.0 * (1.0 - brightWeight));
    float twinkleMix = min(1.0 - smoothstep(0.05, 0.3, u.starMotion.z), smoothstep(0.2, 0.8, u.starMotion.y));
    float twinkleAmp = mix(0.38, 0.12, smoothstep(0.05, 0.45, worldDir.y)) * twinkleMix * 0.45;
    float twinkle = (1.0 - twinkleAmp * 0.5) + twinkleAmp * (0.5 + 0.5 * sin(u.timeNightGolden.x * (2.2 + fract(seed) * 2.5) + seed * 19.0));
    // 晨昏暮光渐亮时一等亮星最先浮现，暗星随夜深依次点亮
    float magVis = smoothstep(0.06 + clamp(vMag, -1.0, 3.5) * 0.11, 0.65 + clamp(vMag, -1.0, 3.5) * 0.08, u.timeNightGolden.y);

    o.starColor = tint;
    o.brightness = flux * extinct * twinkle * magVis * starMotionFade * (0.62 + 0.38 * u.trueSunAndClarity.w);
    o.trail = trail;
    return o;
}

fragment float4 gg_star_fragment(StarVOut in [[stage_in]]) {
    if (in.brightness <= 0.002) { discard_fragment(); }
    float r = length(in.uv);
    if (r > 1.0) { discard_fragment(); }
    // 高斯艾里斑核心（拖尾态平滑过渡为平顶纤细周日星迹）+ 一等亮星纤细柔和十字星芒
    float tNorm = clamp(in.trail, 0.0, 1.0);
    float xExp = mix(2.0, 4.0, tNorm);
    float xScale = mix(7.5, 2.4, tNorm);
    float core = exp(-in.uv.y * in.uv.y * 8.5 - pow(abs(in.uv.x), xExp) * xScale);
    float spike = (exp(-abs(in.uv.x) * 14.0) * exp(-abs(in.uv.y) * 2.8)
                 + exp(-abs(in.uv.y) * 14.0) * exp(-abs(in.uv.x) * 2.8))
                * smoothstep(0.8, 2.5, in.brightness) * 0.22 * (1.0 - clamp(in.trail * 1.8, 0.0, 1.0));
    float intensity = (core + spike) * in.brightness * 1.35 / (1.0 + in.trail * 0.40);
    return float4(clamp(in.starColor * intensity, 0.0, 8.0), 1.0);
}

// MARK: - 不透明 3D PBR 通道（含潮汐水位实时浸湿效果）

// 人眼暗视觉 Purkinje 光谱迁移（视杆细胞 507nm 银青灰响应，白昼 night==0 严格恒等零增量）
inline float3 gg_nightScotopicAlbedo(float3 albedo, float night, float floorLum, float shiftAmt) {
    if (night <= 0.001) { return albedo; }
    float lum = dot(albedo, float3(0.24, 0.64, 0.12));
    float3 scotopic = float3(0.78, 0.96, 1.24) * max(lum, floorLum);
    return mix(albedo, scotopic, clamp(night * shiftAmt, 0.0, 0.65));
}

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

    float wetReflectMask = 0.0;

    if (mat == 1) {
        // 重工业铆接钢铁大桥（Sherwin-Williams International Orange 铁丹底漆 + 钢箱板铆钉接缝 + 海盐雨水风化垂痕）：
        // 彻底摒弃鲜艳光滑的 3D 打印塑料色，还原 1937 年重型铆接钢塔的深沉铁丹质感与钢板凹凸折光！
        float2 plateCoord = float2((in.worldPos.x + in.worldPos.z) * 0.42, in.worldPos.y * 0.74);
        float2 plateFrac  = fract(plateCoord);
        float  seamH = 1.0 - smoothstep(0.0, 0.055, min(plateFrac.y, 1.0 - plateFrac.y));
        float  seamV = 1.0 - smoothstep(0.0, 0.045, min(plateFrac.x, 1.0 - plateFrac.x));
        float  plateSeam = max(seamH, seamV * 0.75);

        // 每块钢板微弱的焊接热变形枕状起伏（Oil-canning Micro-camber），让斜阳掠过钢塔时呈现真实工业钢板光泽！
        float  plateHash = gg_hash(floor(plateCoord));
        float  oilCanX   = (plateFrac.x - 0.5) * (0.06 + 0.06 * plateHash);
        float  oilCanY   = (plateFrac.y - 0.5) * 0.07 - seamH * 0.14;
        n = normalize(n + float3(oilCanX, oilCanY, -oilCanX * 0.7));

        float  macroWeather = gg_fbm(float2((in.worldPos.x + in.worldPos.z) * 0.08, in.worldPos.y * 0.05));
        float  rainStreak   = gg_fbm(float2((in.worldPos.x + in.worldPos.z) * 0.85, in.worldPos.y * 0.14));
        float  rivetRow     = 0.95 + 0.06 * sin(plateCoord.x * 38.0) * sin(plateCoord.y * 38.0);

        float3 ioPrime = float3(0.42, 0.078, 0.024); // 正宗厚重国际橘铁丹红（白昼强光下亦浓郁沉稳不发飘）
        float3 ioRust  = float3(0.19, 0.040, 0.016); // 海雾氧化深铁锈红褐
        float  grime   = clamp(macroWeather * 0.48 + rainStreak * 0.28 + plateSeam * 0.35 + (1.0 - ao) * 0.30, 0.0, 0.92);
        albedo = mix(ioPrime, ioRust, grime) * rivetRow * (0.94 + 0.10 * plateHash);
        ao *= (1.0 - plateSeam * 0.38);
        cavityShadow = mix(0.42, 1.0, ao);
        roughness = clamp(0.38 + 0.34 * grime, 0.32, 0.82);
        specStrength = mix(0.38, 0.14, grime);
    } else if (mat == 2) {
        // 1937 年 Art Deco 木模浇筑风化混凝土塔墩与锚碇巨墙（真实低反照率花岗岩骨料水泥，白昼西晒绝不过曝泛白！）
        float4 tex = concreteAlb.sample(smp, in.uv * 1.5);
        float  liftPhase = fract(in.worldPos.y / 1.52);
        float  liftSeam  = 1.0 - smoothstep(0.0, 0.055, min(liftPhase, 1.0 - liftPhase));
        float  vertGrime = gg_fbm(float2((in.worldPos.x + in.worldPos.z) * 0.32, in.worldPos.y * 0.045));
        float  pitting   = gg_noise(float2(in.worldPos.x + in.worldPos.z, in.worldPos.y) * 5.2);

        n = normalize(n + float3((pitting - 0.5) * 0.14, -liftSeam * 0.22, (vertGrime - 0.5) * 0.12));
        float3 rawConcrete = tex.rgb * float3(0.54, 0.50, 0.45) * (0.80 + 0.30 * pitting);
        float3 agedStain   = float3(0.25, 0.24, 0.22);
        albedo = mix(rawConcrete, agedStain, clamp(vertGrime * 0.48 + liftSeam * 0.45, 0.0, 0.82));
        ao *= (1.0 - liftSeam * 0.36);
        cavityShadow = mix(0.55, 1.0, ao);
        roughness = clamp(mix(0.78, 0.96, tex.a) + 0.08 * vertGrime, 0.68, 0.98);

        // 墩底潮间带深色盐水浸润与海苔暗带
        float pierWet = 1.0 - smoothstep(0.1, 2.4, heightAboveTide);
        albedo *= mix(float3(1.0), float3(0.42, 0.44, 0.42), pierWet);
        specStrength = mix(0.05, 0.38, pierWet);
        wetReflectMask = pierWet * 0.45;
    } else if (mat == 3) {
        albedo = float3(0.065, 0.062, 0.066);
        roughness = 0.92;
    } else if (mat == 4) {
        // 直径 0.92m 主悬索缠绕钢缆与细吊索（螺旋钢股微凹凸与金属漆面高光）
        float strand = sin(in.worldPos.z * 8.5 + in.worldPos.y * 6.0) * 0.08;
        n = normalize(n + float3(0.0, strand, -strand));
        albedo = float3(0.42, 0.082, 0.028) * (0.88 + 0.16 * gg_noise(in.worldPos.yz * 2.5));
        roughness = 0.34;
        specStrength = 0.48;
    } else if (mat == 5) {
        float row = floor(in.uv.y * 38.0);
        float colPhase = fract(in.uv.x * 16.0 + row * 0.5);
        float mortar = (colPhase < 0.06 || fract(in.uv.y * 38.0) < 0.08) ? 1.0 : 0.0;
        float3 brick = float3(0.38, 0.135, 0.075) * (0.86 + 0.28 * gg_noise(in.uv * 64.0));
        albedo = mix(brick, float3(0.25, 0.20, 0.16), mortar * 0.68);
        roughness = 0.88;
    } else if (mat == 6) {
        // Marin Headlands 北加州真实海岸山脉地貌：金褐枯草坡脊 + 山谷深橄榄常绿灌木（Chaparral）+ 陡坡裸露褐灰基岩！
        float vegMacro = gg_fbm(in.worldPos.xz * 0.0055);
        float gully    = gg_fbm(in.worldPos.xz * 0.018 + 2.7);
        float rockSteep = 1.0 - smoothstep(0.58, 0.86, n.y);
        float3 chaparral = float3(0.048, 0.062, 0.038); // 山坳深橄榄绿灌丛
        float3 goldGrass = float3(0.165, 0.128, 0.072); // 加州海岸标志性暖金褐草坡
        float3 cliffRock = float3(0.11, 0.095, 0.082);  // 陡崖裸岩
        albedo = mix(chaparral, goldGrass, smoothstep(0.32, 0.72, vegMacro * 0.65 + n.y * 0.35));
        albedo = mix(albedo, cliffRock, rockSteep * 0.75) * (0.78 + 0.42 * gully);
        albedo = gg_nightScotopicAlbedo(albedo, u.timeNightGolden.y, 0.052, 0.54);
        // 冲沟法线微扰动，让白昼与清晨斜阳在远山山坡投出真实沟壑立体体积！
        n = normalize(n + float3((gully - 0.5) * 0.24, 0.0, (vegMacro - 0.5) * 0.24));
        roughness = 0.96;
        specStrength = 0.015;
    } else if (mat == 7) {
        // Marshall's Beach 北加州真实深色铁矿/玄武岩混合细沙滩（全天候扎实矿物椒盐颗粒，正午绝不过曝成白奶油！）：
        float sInland = in.uv.x;
        float grainMacro = gg_fbm(in.worldPos.xz * 2.2);
        float grainMed   = gg_fbm(in.worldPos.xz * 11.5);
        float grainMicro = gg_noise(in.worldPos.xz * 68.0);
        float saltPepper = gg_noise(in.worldPos.xz * 145.0); // 黑磁铁矿砂与石英晶粒椒盐微质感
        float pebblePatch = (gg_fbm(in.worldPos.xz * 0.45) - 0.44) * 2.6;
        float cobbleMix = smoothstep(0.55, 3.0, sInland + pebblePatch);

        float swashWave = 0.5 + 0.5 * sin(t * 0.68 - sInland * 0.35 + gg_fbm(in.worldPos.xz * 0.25) * 2.2);
        float dynamicWetLimit = 0.32 + 0.42 * swashWave;
        // 水面以下的海床泡在水中无空气-水界面，严禁产生天空镜面反射！仅退潮刚露在空气中的湿沙滩有薄水膜反光
        float aboveWater = smoothstep(-0.04, 0.05, heightAboveTide);
        float wetFilm = (1.0 - smoothstep(0.03, dynamicWetLimit, heightAboveTide)) * aboveWater * (1.0 - cobbleMix * 0.72);

        float puddleNoise = gg_fbm(in.worldPos.xz * 0.55 + 3.1);
        float tidePool = smoothstep(0.56, 0.72, puddleNoise) * (1.0 - smoothstep(0.02, 0.22, heightAboveTide)) * aboveWater * (1.0 - cobbleMix);
        wetFilm = max(wetFilm, tidePool * 0.92);

        // 紧实平顺的真实海滩细沙（去除规则灯芯绒条纹，代之以大尺度自然沙洲缓坡、扇形退潮水迹弧与密集椒盐矿物砂粒！）
        float swashArc = gg_fbm(float2(sInland * 0.85, in.worldPos.z * 0.12) + grainMacro * 0.6);
        float pepperContrast = 0.78 + 0.42 * saltPepper;
        // 北加州深暖灰褐矿物干沙 vs 油亮深墨褐湿沙
        float3 drySand = float3(0.235, 0.185, 0.138) * (0.86 + 0.26 * grainMacro) * (0.88 + 0.22 * grainMed) * pepperContrast;
        float3 wetSand = float3(0.082, 0.066, 0.052) * (0.88 + 0.22 * grainMacro) * (0.90 + 0.18 * swashArc);
        float3 sandAlb = mix(drySand, wetSand, clamp(wetFilm * 1.15, 0.0, 1.0));

        // 退潮留下的湿沙暗边与高潮海藻碎屑暗迹（移除干沙上脱离水面的假白线，真正的白沫滚边由海洋水线前缘物理渲染！）
        float wrackLine = exp(-pow((sInland - 1.45 - (swashArc - 0.5) * 1.4) / 0.14, 2.0)) * smoothstep(0.42, 0.78, grainMed);
        sandAlb *= (1.0 - wrackLine * 0.32);

        float2 cobUV = in.worldPos.xz * 0.26;
        float4 cobAlb = cobbleAlbedo.sample(smp, cobUV);
        float4 cobNrm = cobbleNormal.sample(smp, cobUV);
        albedo = mix(sandAlb, cobAlb.rgb * 0.82, cobbleMix);
        albedo = gg_nightScotopicAlbedo(albedo, u.timeNightGolden.y, 0.040, 0.40);

        float3 N = n;
        // 纯粹细腻天然风沙与砂砾微凹凸法线（无人工正弦垄沟！）
        float sandRipX = ((grainMicro - 0.5) * 0.20 + (grainMed - 0.5) * 0.10) * (1.0 - tidePool);
        float sandRipZ = ((saltPepper - 0.5) * 0.20 + (grainMacro - 0.5) * 0.08) * (1.0 - tidePool);
        float3 sandN = normalize(N + float3(sandRipX, 0.0, sandRipZ));

        float3 upRef = abs(N.y) < 0.92 ? float3(0, 1, 0) : float3(1, 0, 0);
        float3 TPre = cross(upRef, N);
        float3 T = TPre * rsqrt(max(dot(TPre, TPre), 1e-8));
        float3 B = cross(N, T);
        float3 tn = cobNrm.xyz * 2.0 - 1.0;
        float3 cobWorldN = normalize(T * (tn.x * 1.15) + B * (tn.y * 1.15) + N * max(tn.z, 0.30));
        n = normalize(mix(sandN, cobWorldN, cobbleMix));
        float safeCobAO = clamp(cobNrm.a, 0.08, 1.0);
        ao *= mix(0.90 + 0.10 * grainMed, safeCobAO, cobbleMix * 0.92);
        cavityShadow = mix(0.90 + 0.10 * grainMacro, safeCobAO * safeCobAO, cobbleMix);

        float3 sunDir = normalize(u.sunDirAndEl.xyz);
        float shSand = gg_sampleShadow(in.worldPos, N, u, shadowMap);
        float ndl = max(dot(n, sunDir), 0.0) * cavityShadow * shSand;
        float3 hSand = normalize(sunDir + v + float3(0, 1e-4, 0));
        // 阳光下石英砂粒针尖微晶闪烁（Quartz Micro-glint）
        float sandSparkle = pow(max(dot(n, hSand), 1e-4), mix(36.0, 180.0, wetFilm)) * (0.04 + 0.24 * wetFilm) * smoothstep(0.65, 0.98, saltPepper);
        float3 direct = albedo * (u.sunColor.xyz * ndl * (1.0 - u.timeNightGolden.y * 0.35) + u.ambientSky.xyz * 0.95 * ao * cavityShadow)
                      + u.sunColor.xyz * sandSparkle * ndl;

        float3 reflN = normalize(mix(n, float3(0, 1, 0), tidePool * 0.92));
        float3 reflDir = reflect(-v, reflN);
        reflDir.y = max(reflDir.y, 0.04);
        float3 envRefl = gg_skyColor(normalize(reflDir), u);
        float bridgeReflMask = smoothstep(-98.0, -45.0, in.worldPos.x) * (1.0 - smoothstep(-480.0, -350.0, in.worldPos.z));
        envRefl = mix(envRefl, float3(0.62, 0.20, 0.07) * (0.35 + 0.65 * u.timeNightGolden.z), bridgeReflMask * 0.38 * (1.0 - u.timeNightGolden.y));
        float fresnel = 0.025 + 0.90 * pow(max(1.0 - clamp(dot(reflN, v), 0.0, 1.0), 1e-4), 4.0);
        float reflWeight = clamp(max(wetFilm * fresnel * 0.72, tidePool * 0.75), 0.0, 0.78);
        return float4(clamp(mix(direct, clamp(envRefl, 0.0, 1.8) * 0.75, reflWeight), 0.0, 8.0), 1.0);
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

        // 真实低反照率海蚀火成岩/蛇纹岩色彩（白昼强顶光下保持深沉坚硬晶石色泽，绝不发粉发白像水泥块！）
        float3 lithoColor;
        if (rockVar < 0.34) {
            lithoColor = float3(0.125, 0.185, 0.178); // Franciscan 深青绿蛇纹岩/硬绿岩
        } else if (rockVar < 0.62) {
            lithoColor = float3(0.095, 0.105, 0.120); // 深玄武岩/辉绿岩
        } else if (rockVar < 0.84) {
            lithoColor = float3(0.205, 0.148, 0.105); // 铁锈暖褐杂砂岩
        } else {
            lithoColor = float3(0.235, 0.228, 0.210); // 花岗闪长岩卵石
        }

        // 叠加密集矿物晶粒斑点（Granite/Basalt Mineral Speckle），赋予白天特写下的真实粗粝石材肌理！
        float speckle = 0.80 + 0.40 * gg_noise(in.worldPos.xz * 85.0 + in.worldPos.y * 75.0);
        albedo = mix(alb.rgb * 0.92, lithoColor * (0.80 + 0.40 * cragMacro), 0.62)
               * (0.76 + 0.44 * cragMed) * (0.86 + 0.26 * cragFine) * speckle;

        // 约 38% 的石头表面贯穿 1~2 道锐利纯白石英地质细脉
        if (rockVar > 0.58) {
            float veinCoord = in.worldPos.x * (2.6 + rockVar) + in.worldPos.y * 1.9 - in.worldPos.z * 1.4 + cragMed * 0.85;
            float veinLine = exp(-abs(sin(veinCoord * 3.14159)) * 42.0);
            albedo = mix(albedo, float3(0.46, 0.44, 0.41), veinLine * 0.75);
        }

        // 潮间带水线根部暗橄榄绿海藻/藤壶附着带
        float algaeBand = (1.0 - smoothstep(0.05, 0.48, heightAboveTide)) * smoothstep(-0.35, -0.05, heightAboveTide);
        albedo = mix(albedo, float3(0.055, 0.078, 0.045) * (0.7 + 0.6 * cragFine), algaeBand * 0.60);

        float3 N = n;
        float3 upRef = abs(N.y) < 0.92 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
        float3 TPre = cross(upRef, N);
        float3 T = TPre * rsqrt(max(dot(TPre, TPre), 1e-8));
        float3 B = cross(N, T);
        float3 tn = nrm.xyz * 2.0 - 1.0;

        // 三维空间裂隙与劈理棱线微法线（增大凹凸幅度，使白昼高仰角阳光下每一道石纹裂缝都投出锋利立体明暗！）
        float gx = (gg_fbm((in.worldPos.xz + float2(0.032, 0.0)) * 5.2 + in.worldPos.y * 3.8) - cragMed) * 2.8
                 + (gg_noise((in.worldPos.xz + float2(0.012, 0.0)) * 32.0) - 0.5) * 0.72;
        float gy = (gg_fbm((in.worldPos.xz + float2(0.0, 0.032)) * 5.2 + in.worldPos.y * 3.8) - cragMed) * 2.8
                 + (gg_noise((in.worldPos.xz + float2(0.0, 0.012)) * 32.0) - 0.5) * 0.72;

        n = normalize(T * (tn.x * 0.32 + gx * 0.55) + B * (tn.y * 0.32 + gy * 0.55) + N);
        float safeRockAO = clamp(nrm.a, 0.08, 1.0);

        float groundContactAO = 0.52 + 0.48 * smoothstep(-0.22, 0.70, heightAboveTide);
        ao *= mix(1.0, safeRockAO, 0.52) * (0.72 + 0.28 * cragMed) * groundContactAO;
        cavityShadow = mix(1.0, pow(safeRockAO, 2.2), 0.72) * (0.72 + 0.38 * cragMed);
        roughness = clamp(0.68 + 0.24 * cragMed - 0.08 * cragFine, 0.45, 0.96);

        float wetZone = 1.0 - smoothstep(0.06, 1.12, heightAboveTide);
        float airWetFilm = wetZone * smoothstep(-0.05, 0.06, heightAboveTide); // 仅水面上方暴露在空气中的湿岩面有薄水膜！
        albedo *= mix(float3(1.0), float3(0.46, 0.50, 0.52), wetZone);
        albedo = gg_nightScotopicAlbedo(albedo, u.timeNightGolden.y, 0.042, 0.46);
        // 粗粝海蚀岩即使浸湿也保留微凹石纹粗糙度 (>= 0.34)，绝不能变成光滑不锈钢镜子把夕阳反射成 9 倍死白块！
        roughness = mix(roughness, 0.34, airWetFilm * 0.80);
        specStrength = mix(0.03, 0.24, airWetFilm) * cavityShadow;
        wetReflectMask = pow(airWetFilm, 1.50);

        float dropSpark = smoothstep(0.86, 0.98, gg_noise(in.worldPos.xz * 150.0 + in.worldPos.y * 130.0));
        specStrength += airWetFilm * dropSpark * 0.16;
    } else if (mat == 9) {
        float blink = 0.50 + 0.50 * sin(u.timeNightGolden.x * 2.5);
        return float4(float3(2.8, 0.16, 0.10) * blink * (0.28 + 0.72 * u.timeNightGolden.y), 1.0);
    } else if (mat == 10) {
        float nightGlow = smoothstep(0.05, 0.60, u.timeNightGolden.y);
        return float4(mix(float3(0.24, 0.22, 0.20), float3(3.6, 2.4, 1.15), nightGlow), 1.0);
    }

    // 真实硬朗工业与地质光影系统（废除平光半兰伯特包裹光，重塑受光面与深沉背阴腔体的强烈体积感！）
    float3 sunDir = normalize(u.sunDirAndEl.xyz);
    float shadowVis = (mat == 6) ? 1.0 : gg_sampleShadow(in.worldPos, n, u, shadowMap);
    float rawDot = dot(n, sunDir);
    float ndl = max(rawDot, 0.0) * cavityShadow * shadowVis;

    // 粗糙表面微孔漫反射压实（Oren-Nayar 边缘微暗化，赋予巨石与混凝土沉甸甸的实体质量感！）
    float viewN = clamp(dot(n, v), 0.0, 1.0);
    float solidMassFactor = (mat == 8 || mat == 11 || mat == 2) ? mix(0.82, 1.04, pow(viewN, 0.45)) : 1.0;
    float3 sunDirect = u.sunColor.xyz * ndl;

    float skyUp = clamp(n.y * 0.55 + 0.45, 0.0, 1.0);
    float downDarken = (mat == 1 || mat == 8 || mat == 11) ? smoothstep(-0.65, 0.25, n.y) * 0.42 + 0.58 : 1.0;
    float sunSideBounce = clamp(dot(n, normalize(float3(sunDir.x, 0.0, sunDir.z))) * 0.5 + 0.5, 0.0, 1.0) * u.timeNightGolden.z;
    // 西侧广阔太平洋海天漫反射补光（West Ocean-Sky Bounce Fill）：
    // 清晨与上午太阳位于东侧（大桥与海崖背后）时，朝西 (-X) 的桥塔、混凝土扶壁与礁石面自然接收来自太平洋海面的清透天蓝侧光，彻底消除逆光死灰感；
    // 夜间保留柔和海天星月漫射补光兜底（night == 0 时系数仍精确为 1.0，白昼零回归），避免西面礁石与海崖轮廓塌陷！
    float nightWestFill = mix(1.0, 0.24, u.timeNightGolden.y);
    float dayWestBounce = clamp(-n.x * 0.65 + 0.35, 0.0, 1.0) * (1.0 - u.timeNightGolden.y);
    float westOceanBounce = clamp(-n.x * 0.65 + 0.35, 0.0, 1.0) * nightWestFill;
    float rockFacetContrast = (mat == 8 || mat == 11) ? (0.68 + 0.52 * pow(skyUp, 1.8) + 0.28 * westOceanBounce) : (0.85 + 0.42 * westOceanBounce);
    // 白昼高仰角阳光照射广阔海面与海岸后，向大桥与混凝土竖直西立面反射柔和的海洋天光间接照明（Daytime Sea-Bounce Indirect GI，严格仅限白昼！）
    float sunHighBounce = clamp(sunDir.y, 0.0, 1.0) * dayWestBounce * ((mat == 1 || mat == 2 || mat == 4) ? 0.18 : 0.05);
    float nightCliffLift = (mat == 6) ? 0.40 : ((mat == 8 || mat == 11) ? 0.20 : 0.06);
    float3 hemiAmbient = (u.ambientSky.xyz * ((0.40 + 0.95 * skyUp) * rockFacetContrast + nightCliffLift * u.timeNightGolden.y)
                        + u.sunColor.xyz * sunHighBounce
                        + u.hazeWarm.xyz * (0.06 * sunSideBounce))
                       * downDarken * mix(1.0, cavityShadow, 0.72);

    float3 hPre = sunDir + v;
    float3 hVec = hPre * rsqrt(max(dot(hPre, hPre), 1e-8));
    float spec = pow(max(dot(n, hVec), 1e-5), mix(12.0, 280.0, 1.0 - roughness)) * specStrength;
    if (mat == 1 || mat == 4) {
        spec += pow(max(dot(n, hVec), 1e-5), 9.0) * 0.14 * shadowVis;
    }

    // 钢桥涂层在清晨/白昼背光侧接收太平洋冷蓝天际微金属掠射光泽（Metallic Paint Sky Sheen，塑造全天候重型钢铁质感！）
    float3 bridgeSkySheen = float3(0.0);
    if ((mat == 1 || mat == 4) && u.timeNightGolden.y < 0.8) {
        float graz = pow(max(1.0 - viewN, 1e-4), 3.2) * clamp(n.y * 0.5 + 0.5 - n.x * 0.3, 0.0, 1.0);
        bridgeSkySheen = u.ambientSky.xyz * graz * 0.26 * ao;
    }

    float3 envSpec = float3(0.0);
    if (wetReflectMask > 0.01) {
        float fres = 0.02 + 0.65 * pow(max(1.0 - viewN, 1e-5), 4.5);
        float3 rDir = reflect(-v, n);
        rDir.y = max(rDir.y, 0.12);
        // 粗糙湿岩面将天空反射漫射柔化（钳制太阳圆盘强核 <= 1.35，彻底根除礁石根部掠射角过曝死白月牙斑！）
        float3 diffuseSkyRefl = clamp(gg_skyColor(normalize(rDir), u), 0.0, 1.35);
        envSpec = diffuseSkyRefl * fres * wetReflectMask * 0.34;
    }

    float3 col = albedo * solidMassFactor * (sunDirect + hemiAmbient) * ao
               + u.sunColor.xyz * spec * max(rawDot, 0.0) * shadowVis
               + envSpec + bridgeSkySheen;

    // 夜晚模式金门大桥结构景观照明（桥面两侧建筑暖金洗墙灯柔和向上衰减，混凝土高处保留夜色层次！）
    if (u.timeNightGolden.y > 0.08 && (mat == 1 || mat == 2 || mat == 4)) {
        float deckDist = abs(in.worldPos.y - 67.0);
        float floodScale = (mat == 2) ? 0.52 : 1.0;
        float flood = (exp(-deckDist * 0.018) * 0.38 + exp(-in.worldPos.y * 0.024) * 0.18) * floodScale;
        col += albedo * float3(1.75, 0.98, 0.44) * flood * u.timeNightGolden.y;
    }

    // 大气透视散射
    float3 viewRay = normalize(in.worldPos - u.camPos.xyz);
    float sunAlign = max(dot(viewRay, sunDir), 0.0);
    float mieScatter = pow(sunAlign, 4.2);

    if (mat == 6) {
        // 晴朗白昼空气清透，露出远山金褐草坡与深绿冲沟立体光影；晨昏低角度阳光时保留浓郁大气霞雾；晴朗星夜适度收敛浓雾以展现山脊轮廓！
        float distKm = dist * 0.001;
        float layerDepth = smoothstep(2.45, 4.20, distKm);
        float hazeDensity = mix(mix(0.32, 0.22, u.timeNightGolden.y), 0.72, u.timeNightGolden.z);
        float fogFactor = mix(hazeDensity * 0.72, hazeDensity * 1.18, layerDepth);
        float lowMist = exp(-max(in.worldPos.y, 0.0) * 0.0090);
        float warmWeight = clamp(mieScatter * 1.50 + pow(sunAlign, 2.0) * 0.42, 0.0, 1.0);
        float3 hillHaze = mix(u.hazeCool.xyz * mix(0.68, 0.45, u.timeNightGolden.z), u.hazeWarm.xyz * 0.86, warmWeight);
        col = mix(col, hillHaze, clamp(fogFactor + 0.12 * lowMist, 0.0, 0.88));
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
    float  visWeight;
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
    float t       = u.timeNightGolden.x;
    float tShip   = u.actorMotion.x;
    float birdVis = u.actorMotion.y;
    float shipVis = u.actorMotion.z;
    float tideY   = u.timeNightGolden.w;
    float kind    = in.localPosAndKind.w;
    o.kind = kind;
    o.tierID = 0.0;
    o.visWeight = 1.0;

    if (abs(kind - 3.0) < 0.2) {
        // kind == 3.0: 196m 工业级流线远洋集装箱巨轮（沿 z=580 从西 -1500m 稳健驶入海湾 +1000m；延时快进按 tShip 优雅提速，1s=1d 时平滑退场）
        o.visWeight = shipVis;
        if (shipVis <= 0.005) {
            o.worldPos = float3(0.0);
            o.localPos = float3(0.0);
            o.normal   = float3(0.0, 1.0, 0.0);
            o.colorID  = 0.0;
            o.pos      = float4(2.0, 2.0, 2.0, 1.0);
            return o;
        }
        float shipX = -1500.0 + fract(tShip * 5.4 / 2500.0 + 0.46) * 2500.0;
        float pitchRock = sin(t * 0.42) * 0.0045;
        float rollRock  = cos(t * 0.35) * 0.008;
        float heave     = sin(t * 0.55) * 0.18;
        float3 lp = in.localPosAndKind.xyz * smoothstep(0.0, 0.35, shipVis);
        float3 tilted = float3(
            lp.x,
            lp.y + lp.x * pitchRock - lp.z * rollRock,
            lp.z + lp.y * rollRock
        );
        float3 wp = float3(shipX + tilted.x, tideY + heave + tilted.y, 580.0 + tilted.z);
        o.worldPos = wp;
        o.localPos = in.localPosAndKind.xyz;
        o.normal = normalize(in.params.xyz);
        o.colorID = in.params.w;
        o.pos = u.viewProj * float4(wp, 1.0);
    } else if (kind > 4.5) {
        // kind == 5.0: 旧金山湾迎风倾斜白帆游艇（错开航道与相位，延时快进按 tShip 提速，1s=1d 平滑退场）
        o.visWeight = shipVis;
        if (shipVis <= 0.005) {
            o.worldPos = float3(0.0);
            o.localPos = float3(0.0);
            o.normal   = float3(0.0, 1.0, 0.0);
            o.colorID  = 0.0;
            o.pos      = float4(2.0, 2.0, 2.0, 1.0);
            return o;
        }
        float yID = floor(in.params.w);
        float part = fract(in.params.w);
        float laneZ = (yID < 0.5) ? 340.0 : 880.0;
        float dirSign = (yID < 0.5) ? -1.0 : 1.0;
        float prog = fract(tShip * (2.4 / 1600.0) + (yID < 0.5 ? 0.18 : 0.68));
        float yachtX = (dirSign < 0.0) ? mix(180.0, -780.0, prog) : mix(-650.0, 260.0, prog);

        float3 lp = in.localPosAndKind.xyz * smoothstep(0.0, 0.35, shipVis);
        lp.x *= dirSign;
        float bob = sin(t * 1.15 + yID * 3.1) * 0.16;
        float3 wp = float3(yachtX + lp.x, tideY + bob + lp.y, laneZ + lp.z * dirSign);
        o.worldPos = wp;
        o.localPos = lp;
        o.normal = normalize(float3(in.params.x * dirSign, in.params.y, in.params.z * dirSign));
        o.colorID = part;
        o.pos = u.viewProj * float4(wp, 1.0);
    } else {
        // kind == 2.0: 远、中、近三层解剖级真 3D 海鸥（真实时间优雅盘旋；快进延时摄影下平滑收拢融入海雾退场，避免蚊虫般乱闪！）
        o.visWeight = birdVis;
        if (birdVis <= 0.005) {
            o.worldPos = float3(0.0);
            o.localPos = float3(0.0);
            o.normal   = float3(0.0, 1.0, 0.0);
            o.colorID  = 0.0;
            o.pos      = float4(2.0, 2.0, 2.0, 1.0);
            return o;
        }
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
        lp *= smoothstep(0.0, 0.45, birdVis);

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
        col = mix(col, airHaze, clamp(fogT * 0.72 + (1.0 - in.visWeight), 0.0, 0.98));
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
        col = mix(col, airHaze, clamp(fogT * 0.68 + (1.0 - in.visWeight), 0.0, 0.98));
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
            float3 skyBg = gg_skyColor(normalize(-v), u);
            col = mix(skyBg, col, in.visWeight);
        } else {
            float fogT = 1.0 - exp(-max(dist - 65.0, 0.0) * 0.00045);
            float3 airHaze = mix(u.hazeCool.xyz * 0.85, u.hazeWarm.xyz * 0.78, pow(sunAlign, 3.5));
            col = mix(col, airHaze, clamp(fogT * 0.58 + (1.0 - in.visWeight), 0.0, 0.98));
        }

        return float4(clamp(col, 0.0, 10.0), 1.0);
    }
}
"""
}
