import Foundation
import Metal
import simd
import SonomaHorizonCore
import SonomaHorizonGeometry

/// 索诺玛天际（Sonoma Horizon）TBDR 零冗余 HDR 物理渲染器：
/// - Pass 0 (2048² Depth, 太阳方向脏标记缓存): 地形 + 78+ 三维葡萄藤垄 + 2600+ 红杉/橡树正交太阳阴影贴图
/// - Pass 1 (Memoryless MSAA -> 硬件 .multisampleResolve 输出至 1x hdrColor & 1x resolvedDepth(.min)):
///     大气天空/层积云/三维星河月相 + J2000 亮星 + 五重山丘/三维藤垄/农舍 + 硬件实例化红杉与秋色谷橡树 + 盘旋红尾鵟
/// - Pass 2 (Alpha Blend on hdrColor, 只读 resolvedDepth 做 28m 真实线性深度软消隐): 右侧林谷 8 层三维平流雾壳
/// - Pass 3-5: 3 级 Dual-Kawase HDR Bloom + ACES Filmic Display P3 色调映射输出
public final class SonomaMetalRenderer {

    public static let msaaSamples = 4
    public static let shadowMapSize = 2048

    public let device: MTLDevice
    let queue: MTLCommandQueue

    let shadowStaticPipeline: MTLRenderPipelineState
    let shadowTreePipeline: MTLRenderPipelineState
    let shadowLivestockPipeline: MTLRenderPipelineState
    let skyPipeline: MTLRenderPipelineState
    let starPipeline: MTLRenderPipelineState
    let opaquePipeline: MTLRenderPipelineState
    let vinePipeline: MTLRenderPipelineState
    let treePipeline: MTLRenderPipelineState
    let farTreePipeline: MTLRenderPipelineState
    let livestockPipeline: MTLRenderPipelineState
    let hawkPipeline: MTLRenderPipelineState
    let fogPipeline: MTLRenderPipelineState
    let brightPipeline: MTLRenderPipelineState
    let blurPipeline: MTLRenderPipelineState
    let compositePipeline: MTLRenderPipelineState

    let sampler: MTLSamplerState
    let skyDepthState: MTLDepthStencilState
    let opaqueDepthState: MTLDepthStencilState

    let opaqueVB: MTLBuffer
    let opaqueIB: MTLBuffer
    let opaqueIndexCount: Int

    let vineVB: MTLBuffer
    let vineIB: MTLBuffer
    let vineIndexCount: Int

    let nearRedwoodVB: MTLBuffer
    let nearRedwoodIB: MTLBuffer
    let nearRedwoodIndexCount: Int

    let redwoodVB: MTLBuffer
    let redwoodIB: MTLBuffer
    let redwoodIndexCount: Int
    let redwoodInstanceBuf: MTLBuffer
    let redwoodNearCount: Int
    let redwoodFarCount: Int

    let nearOakVB: MTLBuffer
    let nearOakIB: MTLBuffer
    let nearOakIndexCount: Int

    let oakVB: MTLBuffer
    let oakIB: MTLBuffer
    let oakIndexCount: Int
    let oakInstanceBuf: MTLBuffer
    let oakNearCount: Int
    let oakFarCount: Int

    let cattleVB: MTLBuffer
    let cattleIB: MTLBuffer
    let cattleIndexCount: Int
    let sheepVB: MTLBuffer
    let sheepIB: MTLBuffer
    let sheepIndexCount: Int
    let cattleInstanceBuf: MTLBuffer
    let sheepInstanceBuf: MTLBuffer

    let hawkVB: MTLBuffer
    let hawkIB: MTLBuffer
    let hawkIndexCount: Int

    let fogVB: MTLBuffer
    let fogIB: MTLBuffer
    let fogIndexCount: Int

    let starVB: MTLBuffer
    let starIB: MTLBuffer
    let starIndexCount: Int

    let soilAlbedoTex: MTLTexture
    let soilNormalTex: MTLTexture
    let foliageClustersTex: MTLTexture
    let cloudFogTex: MTLTexture
    let barkWoodTex: MTLTexture
    let shadowDepthTex: MTLTexture

    private var msaaColor: MTLTexture?
    private var msaaDepth: MTLTexture?
    private var resolvedDepth: MTLTexture?
    private var hdrColor: MTLTexture?
    private var bloom0: MTLTexture?
    private var bloom1: MTLTexture?
    private var bloom2: MTLTexture?
    private var frameSize = SIMD2<Int>(0, 0)
    private static let maxCattleInstances = 24
    private static let maxSheepInstances = 18
    private static let livestockRingSlots = 3
    private var cachedShadowSunDir = SIMD3<Float>(repeating: 99.0)
    private var livestockRingSlot = 0
    private var cachedShadowWindTime: Float = -999.0
    private var cachedShadowHadLivestock = false
    private var cachedShadowWalkCommute = true

    public private(set) static var lastInitError: Error?

    struct FrameUniforms {
        var viewProj: simd_float4x4
        var invViewProj: simd_float4x4
        var lightViewProj: simd_float4x4
        var camPos: SIMD4<Float>
        var camFwd: SIMD4<Float>
        var camRight: SIMD4<Float>
        var camUp: SIMD4<Float>
        var resAndTan: SIMD4<Float>
        var timeAndFactors: SIMD4<Float>    // x=windTime, y=cloudFogTime, z=nightFactor, w=goldenFactor
        var sunDirAndFog: SIMD4<Float>      // xyz=sunDir, w=fogDensity
        var cloudHawkHome: SIMD4<Float>     // x=cloudDeckCoverage, y=hawkVisibility, z=homesteadWarmth, w=sunElevationDeg
        var eqAxisX: SIMD4<Float>
        var eqAxisY: SIMD4<Float>
        var eqAxisZ: SIMD4<Float>
        var moonDirAndIllum: SIMD4<Float>
        var trueSunAndClarity: SIMD4<Float>
        var sunColor: SIMD4<Float>
        var skyZenithWest: SIMD4<Float>
        var skyZenithEast: SIMD4<Float>
        var skyHorizonWest: SIMD4<Float>
        var skyHorizonEast: SIMD4<Float>
        var hazeWarm: SIMD4<Float>
        var hazeCool: SIMD4<Float>
        var ambientSky: SIMD4<Float>
        var sceneTrueSunDir: SIMD4<Float>
        var starMotion: SIMD4<Float>      // x=starVisibility, y=backgroundStarVisibility, z=starTrailFactor, w=livestockVisibility
    }

    public convenience init?(device: MTLDevice) {
        self.init(device: device, bundle: nil)
    }

    public init?(device: MTLDevice, bundle explicitBundle: Bundle?) {
        let bundle = explicitBundle ?? Self.resolveResourceBundle()
        guard let queue = device.makeCommandQueue() else {
            SonomaMetalRenderer.lastInitError = SHRenderError.metalSetup
            return nil
        }

        do {
            let lib = try device.makeLibrary(source: SonomaShaderSource.fullSource, options: nil)
            let sampleCount = device.supportsTextureSampleCount(Self.msaaSamples) ? Self.msaaSamples
                : (device.supportsTextureSampleCount(4) ? 4 : 1)

            // 1. 顶点描述符构造
            let opaqueVD = MTLVertexDescriptor()
            opaqueVD.attributes[0].format = .float3; opaqueVD.attributes[0].offset = 0;  opaqueVD.attributes[0].bufferIndex = 1
            opaqueVD.attributes[1].format = .float3; opaqueVD.attributes[1].offset = 16; opaqueVD.attributes[1].bufferIndex = 1
            opaqueVD.attributes[2].format = .float2; opaqueVD.attributes[2].offset = 32; opaqueVD.attributes[2].bufferIndex = 1
            opaqueVD.attributes[3].format = .float;  opaqueVD.attributes[3].offset = 40; opaqueVD.attributes[3].bufferIndex = 1
            opaqueVD.attributes[4].format = .float;  opaqueVD.attributes[4].offset = 44; opaqueVD.attributes[4].bufferIndex = 1
            opaqueVD.layouts[1].stride = MemoryLayout<SonomaVertex>.stride

            let starVD = MTLVertexDescriptor()
            starVD.attributes[0].format = .float4; starVD.attributes[0].offset = 0;  starVD.attributes[0].bufferIndex = 1
            starVD.attributes[1].format = .float4; starVD.attributes[1].offset = 16; starVD.attributes[1].bufferIndex = 1
            starVD.layouts[1].stride = MemoryLayout<SonomaStarVertex>.stride

            let hawkVD = MTLVertexDescriptor()
            hawkVD.attributes[0].format = .float3; hawkVD.attributes[0].offset = 0;  hawkVD.attributes[0].bufferIndex = 1
            hawkVD.attributes[1].format = .float3; hawkVD.attributes[1].offset = 16; hawkVD.attributes[1].bufferIndex = 1
            hawkVD.attributes[2].format = .float4; hawkVD.attributes[2].offset = 32; hawkVD.attributes[2].bufferIndex = 1
            hawkVD.attributes[3].format = .float4; hawkVD.attributes[3].offset = 48; hawkVD.attributes[3].bufferIndex = 1
            hawkVD.layouts[1].stride = MemoryLayout<SonomaHawkVertex>.stride

            let livestockVD = MTLVertexDescriptor()
            livestockVD.attributes[0].format = .float3; livestockVD.attributes[0].offset = 0;  livestockVD.attributes[0].bufferIndex = 1
            livestockVD.attributes[1].format = .float3; livestockVD.attributes[1].offset = 16; livestockVD.attributes[1].bufferIndex = 1
            livestockVD.attributes[2].format = .float4; livestockVD.attributes[2].offset = 32; livestockVD.attributes[2].bufferIndex = 1
            livestockVD.layouts[1].stride = MemoryLayout<SonomaLivestockVertex>.stride

            let fogVD = MTLVertexDescriptor()
            fogVD.attributes[0].format = .float3; fogVD.attributes[0].offset = 0;  fogVD.attributes[0].bufferIndex = 1
            fogVD.attributes[1].format = .float2; fogVD.attributes[1].offset = 16; fogVD.attributes[1].bufferIndex = 1
            fogVD.attributes[2].format = .float;  fogVD.attributes[2].offset = 24; fogVD.attributes[2].bufferIndex = 1
            fogVD.attributes[3].format = .float;  fogVD.attributes[3].offset = 28; fogVD.attributes[3].bufferIndex = 1
            fogVD.layouts[1].stride = MemoryLayout<SonomaFogVertex>.stride

            func makePipeline(
                vertex: String,
                fragment: String?,
                colorFormat: MTLPixelFormat,
                vertexDesc: MTLVertexDescriptor?,
                blending: Bool,
                additive: Bool = false,
                alphaToCoverage: Bool = false,
                samples: Int = 1,
                depthFormat: MTLPixelFormat = .invalid
            ) throws -> MTLRenderPipelineState {
                guard let vfn = lib.makeFunction(name: vertex) else {
                    throw SHRenderError.pipeline("缺少顶点函数 \(vertex)")
                }
                let pd = MTLRenderPipelineDescriptor()
                pd.vertexFunction = vfn
                if let fragment {
                    guard let ffn = lib.makeFunction(name: fragment) else {
                        throw SHRenderError.pipeline("缺少片元函数 \(fragment)")
                    }
                    pd.fragmentFunction = ffn
                }
                pd.vertexDescriptor = vertexDesc
                pd.rasterSampleCount = samples
                pd.isAlphaToCoverageEnabled = alphaToCoverage && (samples > 1)
                pd.depthAttachmentPixelFormat = depthFormat
                if colorFormat != .invalid {
                    pd.colorAttachments[0].pixelFormat = colorFormat
                    if blending {
                        pd.colorAttachments[0].isBlendingEnabled = true
                        if additive {
                            pd.colorAttachments[0].sourceRGBBlendFactor = .one
                            pd.colorAttachments[0].destinationRGBBlendFactor = .one
                            pd.colorAttachments[0].sourceAlphaBlendFactor = .zero
                            pd.colorAttachments[0].destinationAlphaBlendFactor = .one
                        } else {
                            pd.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                            pd.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                            pd.colorAttachments[0].sourceAlphaBlendFactor = .one
                            pd.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                        }
                    }
                }
                return try device.makeRenderPipelineState(descriptor: pd)
            }

            shadowStaticPipeline = try makePipeline(
                vertex: "sh_shadow_vertex", fragment: nil,
                colorFormat: .invalid, vertexDesc: opaqueVD, blending: false,
                samples: 1, depthFormat: .depth32Float
            )
            shadowTreePipeline = try makePipeline(
                vertex: "sh_shadow_tree_vertex", fragment: nil,
                colorFormat: .invalid, vertexDesc: opaqueVD, blending: false,
                samples: 1, depthFormat: .depth32Float
            )
            shadowLivestockPipeline = try makePipeline(
                vertex: "sh_shadow_livestock_vertex", fragment: nil,
                colorFormat: .invalid, vertexDesc: livestockVD, blending: false,
                samples: 1, depthFormat: .depth32Float
            )
            skyPipeline = try makePipeline(
                vertex: "sh_sky_vertex", fragment: "sh_sky_fragment",
                colorFormat: .rgba16Float, vertexDesc: nil, blending: false,
                samples: sampleCount, depthFormat: .depth32Float
            )
            starPipeline = try makePipeline(
                vertex: "sh_star_vertex", fragment: "sh_star_fragment",
                colorFormat: .rgba16Float, vertexDesc: starVD, blending: true, additive: true,
                samples: sampleCount, depthFormat: .depth32Float
            )
            opaquePipeline = try makePipeline(
                vertex: "sh_opaque_vertex", fragment: "sh_opaque_fragment",
                colorFormat: .rgba16Float, vertexDesc: opaqueVD, blending: false,
                alphaToCoverage: false, samples: sampleCount, depthFormat: .depth32Float
            )
            vinePipeline = try makePipeline(
                vertex: "sh_opaque_vertex", fragment: "sh_vine_fragment",
                colorFormat: .rgba16Float, vertexDesc: opaqueVD, blending: false,
                alphaToCoverage: true, samples: sampleCount, depthFormat: .depth32Float
            )
            treePipeline = try makePipeline(
                vertex: "sh_tree_vertex", fragment: "sh_tree_fragment",
                colorFormat: .rgba16Float, vertexDesc: opaqueVD, blending: false,
                alphaToCoverage: true, samples: sampleCount, depthFormat: .depth32Float
            )
            farTreePipeline = try makePipeline(
                vertex: "sh_tree_vertex", fragment: "sh_far_tree_fragment",
                colorFormat: .rgba16Float, vertexDesc: opaqueVD, blending: false,
                alphaToCoverage: false, samples: sampleCount, depthFormat: .depth32Float
            )
            livestockPipeline = try makePipeline(
                vertex: "sh_livestock_vertex", fragment: "sh_livestock_fragment",
                colorFormat: .rgba16Float, vertexDesc: livestockVD, blending: false,
                alphaToCoverage: true, samples: sampleCount, depthFormat: .depth32Float
            )
            hawkPipeline = try makePipeline(
                vertex: "sh_hawk_vertex", fragment: "sh_hawk_fragment",
                colorFormat: .rgba16Float, vertexDesc: hawkVD, blending: false,
                samples: sampleCount, depthFormat: .depth32Float
            )
            fogPipeline = try makePipeline(
                vertex: "sh_fog_vertex", fragment: "sh_fog_fragment",
                colorFormat: .rgba16Float, vertexDesc: fogVD, blending: true,
                samples: 1, depthFormat: .invalid
            )
            brightPipeline = try makePipeline(
                vertex: "sh_fs_vertex", fragment: "sh_bright_fragment",
                colorFormat: .rgba16Float, vertexDesc: nil, blending: false
            )
            blurPipeline = try makePipeline(
                vertex: "sh_fs_vertex", fragment: "sh_blur_fragment",
                colorFormat: .rgba16Float, vertexDesc: nil, blending: false
            )
            compositePipeline = try makePipeline(
                vertex: "sh_fs_vertex", fragment: "sh_composite_fragment",
                colorFormat: .rgba8Unorm, vertexDesc: nil, blending: false
            )

            // 2. ASTC 安全采样器（lodMaxClamp = 4.0 避开 32x32/16x16 非 6 整除极小 mip 块异常）
            let sdesc = MTLSamplerDescriptor()
            sdesc.minFilter = .linear
            sdesc.magFilter = .linear
            sdesc.mipFilter = .linear
            sdesc.sAddressMode = .repeat
            sdesc.tAddressMode = .repeat
            sdesc.lodMaxClamp = 4.0
            sdesc.maxAnisotropy = 4
            guard let smp = device.makeSamplerState(descriptor: sdesc) else { throw SHRenderError.metalSetup }
            sampler = smp

            let skyDD = MTLDepthStencilDescriptor()
            skyDD.depthCompareFunction = .always
            skyDD.isDepthWriteEnabled = false
            let opaqueDD = MTLDepthStencilDescriptor()
            opaqueDD.depthCompareFunction = .less
            opaqueDD.isDepthWriteEnabled = true

            guard let sds = device.makeDepthStencilState(descriptor: skyDD),
                  let ods = device.makeDepthStencilState(descriptor: opaqueDD) else {
                throw SHRenderError.metalSetup
            }
            skyDepthState = sds
            opaqueDepthState = ods

            // 3. 加载 5 张索诺玛 ASTC 6×6 PBR 贴图
            let textures = try SonomaTextures.loadAll(device: device, bundle: bundle)
            soilAlbedoTex = textures["sh_soil_grass_albedo"]!
            soilNormalTex = textures["sh_soil_grass_normal"]!
            foliageClustersTex = textures["sh_foliage_clusters"]!
            cloudFogTex = textures["sh_cloud_fog_fbm"]!
            barkWoodTex = textures["sh_bark_wood"]!

            let shDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .depth32Float, width: Self.shadowMapSize, height: Self.shadowMapSize, mipmapped: false
            )
            shDesc.usage = [.renderTarget, .shaderRead]
            shDesc.storageMode = .private
            guard let shTex = device.makeTexture(descriptor: shDesc) else { throw SHRenderError.metalSetup }
            shadowDepthTex = shTex

            // 4. 构建静态三维网格（纯不透明地形/草石木桩走 100% Early-Z HSR；架空葡萄藤篱独立走 Alpha-to-Coverage）
            var staticAcc = SonomaMeshAccumulator(reserveVertices: 120_000, reserveIndices: 360_000)
            var vineAcc   = SonomaMeshAccumulator(reserveVertices: 48_000,  reserveIndices: 160_000)
            SonomaTerrainBuilder.appendTerrainAndMountains(into: &staticAcc)
            SonomaVineyardBuilder.appendVineyardsFenceAndHomestead(into: &staticAcc, vineFoliageInto: &vineAcc)
            SonomaForegroundDetailBuilder.appendForegroundDetails(into: &staticAcc)

            guard let ovb = device.makeBuffer(bytes: staticAcc.vertices, length: MemoryLayout<SonomaVertex>.stride * staticAcc.vertices.count),
                  let oib = device.makeBuffer(bytes: staticAcc.indices, length: MemoryLayout<UInt32>.size * staticAcc.indices.count),
                  let vvb = device.makeBuffer(bytes: vineAcc.vertices, length: max(48, MemoryLayout<SonomaVertex>.stride * vineAcc.vertices.count)),
                  let vib = device.makeBuffer(bytes: vineAcc.indices, length: max(16, MemoryLayout<UInt32>.size * vineAcc.indices.count)) else {
                throw SHRenderError.metalSetup
            }
            opaqueVB = ovb
            opaqueIB = oib
            opaqueIndexCount = staticAcc.indices.count
            vineVB = vvb
            vineIB = vib
            vineIndexCount = vineAcc.indices.count

            let forest = SonomaForestBuilder.buildForest()
            let nearRedwoods = forest.redwoodInstances.filter { $0.posAndScale.z <= 145.0 }
            let farRedwoods  = forest.redwoodInstances.filter { $0.posAndScale.z > 145.0 }
            let orderedRedwoods = nearRedwoods + farRedwoods

            let nearOaks = forest.oakInstances.filter { $0.posAndScale.z <= 285.0 }
            let farOaks  = forest.oakInstances.filter { $0.posAndScale.z > 285.0 }
            let orderedOaks = nearOaks + farOaks

            guard let nrvb = device.makeBuffer(bytes: forest.nearRedwoodMesh.vertices, length: MemoryLayout<SonomaVertex>.stride * forest.nearRedwoodMesh.vertices.count),
                  let nrib = device.makeBuffer(bytes: forest.nearRedwoodMesh.indices, length: MemoryLayout<UInt32>.size * forest.nearRedwoodMesh.indices.count),
                  let rvb = device.makeBuffer(bytes: forest.redwoodMesh.vertices, length: MemoryLayout<SonomaVertex>.stride * forest.redwoodMesh.vertices.count),
                  let rib = device.makeBuffer(bytes: forest.redwoodMesh.indices, length: MemoryLayout<UInt32>.size * forest.redwoodMesh.indices.count),
                  let rInst = device.makeBuffer(bytes: orderedRedwoods, length: max(48, MemoryLayout<SonomaTreeInstance>.stride * orderedRedwoods.count)),
                  let nkvb = device.makeBuffer(bytes: forest.nearOakMesh.vertices, length: MemoryLayout<SonomaVertex>.stride * forest.nearOakMesh.vertices.count),
                  let nkib = device.makeBuffer(bytes: forest.nearOakMesh.indices, length: MemoryLayout<UInt32>.size * forest.nearOakMesh.indices.count),
                  let kvb = device.makeBuffer(bytes: forest.oakMesh.vertices, length: MemoryLayout<SonomaVertex>.stride * forest.oakMesh.vertices.count),
                  let kib = device.makeBuffer(bytes: forest.oakMesh.indices, length: MemoryLayout<UInt32>.size * forest.oakMesh.indices.count),
                  let kInst = device.makeBuffer(bytes: orderedOaks, length: max(48, MemoryLayout<SonomaTreeInstance>.stride * orderedOaks.count)) else {
                throw SHRenderError.metalSetup
            }
            nearRedwoodVB = nrvb; nearRedwoodIB = nrib; nearRedwoodIndexCount = forest.nearRedwoodMesh.indices.count
            redwoodVB = rvb; redwoodIB = rib; redwoodIndexCount = forest.redwoodMesh.indices.count
            redwoodInstanceBuf = rInst
            redwoodNearCount = nearRedwoods.count
            redwoodFarCount = farRedwoods.count

            nearOakVB = nkvb; nearOakIB = nkib; nearOakIndexCount = forest.nearOakMesh.indices.count
            oakVB = kvb; oakIB = kib; oakIndexCount = forest.oakMesh.indices.count
            oakInstanceBuf = kInst
            oakNearCount = nearOaks.count
            oakFarCount = farOaks.count

            let cattleMesh = SonomaLivestockBuilder.buildCattlePrototype()
            let sheepMesh  = SonomaLivestockBuilder.buildSheepPrototype()
            let instStride = MemoryLayout<SonomaLivestockInstance>.stride
            guard let cvb = device.makeBuffer(bytes: cattleMesh.vertices, length: max(48, MemoryLayout<SonomaLivestockVertex>.stride * cattleMesh.vertices.count)),
                  let cib = device.makeBuffer(bytes: cattleMesh.indices, length: max(16, MemoryLayout<UInt32>.size * cattleMesh.indices.count)),
                  let shvb = device.makeBuffer(bytes: sheepMesh.vertices, length: max(48, MemoryLayout<SonomaLivestockVertex>.stride * sheepMesh.vertices.count)),
                  let shib = device.makeBuffer(bytes: sheepMesh.indices, length: max(16, MemoryLayout<UInt32>.size * sheepMesh.indices.count)),
                  let cInst = device.makeBuffer(length: instStride * Self.maxCattleInstances * Self.livestockRingSlots, options: .storageModeShared),
                  let sInst = device.makeBuffer(length: instStride * Self.maxSheepInstances * Self.livestockRingSlots, options: .storageModeShared) else {
                throw SHRenderError.metalSetup
            }
            cattleVB = cvb; cattleIB = cib; cattleIndexCount = cattleMesh.indices.count
            sheepVB = shvb; sheepIB = shib; sheepIndexCount = sheepMesh.indices.count
            cattleInstanceBuf = cInst
            sheepInstanceBuf = sInst

            let hawks = SonomaFogAndActorsBuilder.buildHawksMesh()
            guard let hvb = device.makeBuffer(bytes: hawks.vertices, length: max(64, MemoryLayout<SonomaHawkVertex>.stride * hawks.vertices.count)),
                  let hib = device.makeBuffer(bytes: hawks.indices, length: max(16, MemoryLayout<UInt32>.size * hawks.indices.count)) else {
                throw SHRenderError.metalSetup
            }
            hawkVB = hvb; hawkIB = hib; hawkIndexCount = hawks.indices.count

            let fog = SonomaFogAndActorsBuilder.buildValleyFogMesh()
            guard let fvb = device.makeBuffer(bytes: fog.vertices, length: max(32, MemoryLayout<SonomaFogVertex>.stride * fog.vertices.count)),
                  let fib = device.makeBuffer(bytes: fog.indices, length: max(16, MemoryLayout<UInt32>.size * fog.indices.count)) else {
                throw SHRenderError.metalSetup
            }
            fogVB = fvb; fogIB = fib; fogIndexCount = fog.indices.count

            let stars = SonomaFogAndActorsBuilder.buildStarFieldMesh()
            guard let svb = device.makeBuffer(bytes: stars.vertices, length: max(32, MemoryLayout<SonomaStarVertex>.stride * stars.vertices.count)),
                  let sib = device.makeBuffer(bytes: stars.indices, length: max(16, MemoryLayout<UInt32>.size * stars.indices.count)) else {
                throw SHRenderError.metalSetup
            }
            starVB = svb; starIB = sib; starIndexCount = stars.indices.count

            self.device = device
            self.queue = queue
            SonomaMetalRenderer.lastInitError = nil
        } catch {
            SonomaMetalRenderer.lastInitError = error as? LocalizedError ?? SHRenderError.pipeline("\(error)")
            print("SonomaMetalRenderer init 失败: \(error)")
            return nil
        }
    }

    static func resolveResourceBundle() -> Bundle {
        let host = Bundle(for: SonomaMetalRenderer.self)
        if host.url(forResource: "sh_soil_grass_albedo_mip0", withExtension: "astc") != nil {
            return host
        }
        let name = "SolarWallpaper_SonomaHorizonRenderer.bundle"
        let candidates: [URL?] = [
            host.resourceURL?.appendingPathComponent(name),
            host.bundleURL.appendingPathComponent(name),
            Bundle.main.bundleURL.appendingPathComponent(name),
            Bundle.main.resourceURL?.appendingPathComponent(name),
        ]
        for c in candidates {
            if let u = c, let b = Bundle(url: u),
               b.url(forResource: "sh_soil_grass_albedo_mip0", withExtension: "astc") != nil {
                return b
            }
        }
        return Bundle.module
    }

    private func ensureFramebuffers(width: Int, height: Int) {
        guard frameSize.x != width || frameSize.y != height else { return }
        frameSize = SIMD2<Int>(width, height)
        let samples = device.supportsTextureSampleCount(Self.msaaSamples) ? Self.msaaSamples
            : (device.supportsTextureSampleCount(4) ? 4 : 1)

        func makeTex(_ w: Int, _ h: Int, _ format: MTLPixelFormat, _ usage: MTLTextureUsage, msaa: Int = 1, memoryless: Bool = false) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            if msaa > 1 {
                d.textureType = .type2DMultisample
                d.sampleCount = msaa
            }
            d.usage = usage
            d.storageMode = (memoryless && device.hasUnifiedMemory) ? .memoryless : .private
            return device.makeTexture(descriptor: d)
        }

        // Apple Silicon TBDR 极致优化：MSAA 颜色与深度完全驻留片上 Tile 内存 (.memoryless)
        msaaColor = samples > 1 ? makeTex(width, height, .rgba16Float, [.renderTarget], msaa: samples, memoryless: true) : nil
        msaaDepth = samples > 1 ? makeTex(width, height, .depth32Float, [.renderTarget], msaa: samples, memoryless: true) : nil
        resolvedDepth = makeTex(width, height, .depth32Float, [.renderTarget, .shaderRead], msaa: 1)
        hdrColor = makeTex(width, height, .rgba16Float, [.renderTarget, .shaderRead], msaa: 1)

        let hw = max(width / 3, 1), hh = max(height / 3, 1)
        bloom0 = makeTex(hw, hh, .rgba16Float, [.renderTarget, .shaderRead])
        bloom1 = makeTex(max(hw / 2, 1), max(hh / 2, 1), .rgba16Float, [.renderTarget, .shaderRead])
        bloom2 = makeTex(max(hw / 4, 1), max(hh / 4, 1), .rgba16Float, [.renderTarget, .shaderRead])
    }

    static func buildUniforms(snapshot: SonomaSnapshot, width: Int, height: Int) -> FrameUniforms {
        let R = snapshot.cameraRight
        let U = snapshot.cameraUp
        let F = snapshot.cameraForward
        let pos = snapshot.cameraPos

        var view = matrix_identity_float4x4
        view.columns.0 = SIMD4<Float>(R.x, U.x, F.x, 0)
        view.columns.1 = SIMD4<Float>(R.y, U.y, F.y, 0)
        view.columns.2 = SIMD4<Float>(R.z, U.z, F.z, 0)
        view.columns.3 = SIMD4<Float>(-simd_dot(R, pos), -simd_dot(U, pos), -simd_dot(F, pos), 1)

        // 与 sh_linearEyeDepth 严格一致的近远裁剪面
        let near: Float = 1.5, far: Float = 8500.0
        let yScale = 1.0 / snapshot.tanHalfFovY
        let xScale = yScale / snapshot.aspect
        var proj = matrix_identity_float4x4
        proj.columns.0 = SIMD4<Float>(xScale, 0, 0, 0)
        proj.columns.1 = SIMD4<Float>(0, yScale, 0, 0)
        proj.columns.2 = SIMD4<Float>(0, 0, far / (far - near), 1)
        proj.columns.3 = SIMD4<Float>(0, 0, -near * far / (far - near), 0)

        let viewProj = proj * view
        let invViewProj = simd_inverse(viewProj)

        // 太阳正交阴影贴图矩阵（覆盖近中景两叠葡萄园丘陵、木栅栏草坡与两侧红杉/谷橡树林）
        var lightDir = simd_normalize(snapshot.sunDir)
        if lightDir.y < 0.08 {
            lightDir = simd_normalize(SIMD3<Float>(lightDir.x, 0.08, lightDir.z))
        }
        let focus = SIMD3<Float>(0.0, 74.0, 105.0)
        let lightEye = focus + lightDir * 680.0
        let lightFwd = -lightDir
        let refUp = abs(lightFwd.y) > 0.92 ? SIMD3<Float>(0, 0, 1) : SIMD3<Float>(0, 1, 0)
        let lightR = simd_normalize(simd_cross(refUp, lightFwd))
        let lightU = simd_normalize(simd_cross(lightFwd, lightR))

        var lView = matrix_identity_float4x4
        lView.columns.0 = SIMD4<Float>(lightR.x, lightU.x, lightFwd.x, 0)
        lView.columns.1 = SIMD4<Float>(lightR.y, lightU.y, lightFwd.y, 0)
        lView.columns.2 = SIMD4<Float>(lightR.z, lightU.z, lightFwd.z, 0)
        lView.columns.3 = SIMD4<Float>(-simd_dot(lightR, lightEye), -simd_dot(lightU, lightEye), -simd_dot(lightFwd, lightEye), 1)

        let orthoHalfW: Float = 360.0
        let orthoHalfH: Float = 285.0
        let lNear: Float = 20.0, lFar: Float = 1450.0
        var lProj = matrix_identity_float4x4
        lProj.columns.0 = SIMD4<Float>(1.0 / orthoHalfW, 0, 0, 0)
        lProj.columns.1 = SIMD4<Float>(0, 1.0 / orthoHalfH, 0, 0)
        lProj.columns.2 = SIMD4<Float>(0, 0, 1.0 / (lFar - lNear), 0)
        lProj.columns.3 = SIMD4<Float>(0, 0, -lNear / (lFar - lNear), 1)
        let lightVP = lProj * lView

        func pack(_ v: SIMD3<Float>, _ w: Float = 0) -> SIMD4<Float> { SIMD4<Float>(v.x, v.y, v.z, w) }

        return FrameUniforms(
            viewProj: viewProj,
            invViewProj: invViewProj,
            lightViewProj: lightVP,
            camPos: pack(pos, 1),
            camFwd: pack(F),
            camRight: pack(R),
            camUp: pack(U),
            resAndTan: SIMD4<Float>(Float(width), Float(height), snapshot.tanHalfFovY, snapshot.aspect),
            timeAndFactors: SIMD4<Float>(snapshot.windTime, snapshot.cloudFogTime, snapshot.nightFactor, snapshot.goldenFactor),
            sunDirAndFog: pack(snapshot.sunDir, snapshot.fogDensity),
            cloudHawkHome: SIMD4<Float>(snapshot.cloudDeckCoverage, snapshot.hawkVisibility, snapshot.homesteadWarmth, snapshot.sunElevationDeg),
            eqAxisX: pack(snapshot.eqAxisX),
            eqAxisY: pack(snapshot.eqAxisY),
            eqAxisZ: pack(snapshot.eqAxisZ),
            moonDirAndIllum: pack(snapshot.moonDir, snapshot.moonIllumination),
            trueSunAndClarity: pack(snapshot.trueSunDir, snapshot.nightSkyClarity),
            sunColor: pack(snapshot.sunColor),
            skyZenithWest: pack(snapshot.skyZenithWest),
            skyZenithEast: pack(snapshot.skyZenithEast),
            skyHorizonWest: pack(snapshot.skyHorizonWest),
            skyHorizonEast: pack(snapshot.skyHorizonEast),
            hazeWarm: pack(snapshot.hazeWarmColor),
            hazeCool: pack(snapshot.hazeCoolColor),
            ambientSky: pack(snapshot.ambientSkyColor),
            sceneTrueSunDir: pack(snapshot.sceneTrueSunDir),
            starMotion: SIMD4<Float>(snapshot.starVisibility, snapshot.backgroundStarVisibility, snapshot.starTrailFactor, snapshot.livestockVisibility)
        )
    }

    public func encode(snapshot: SonomaSnapshot, to target: MTLTexture) throws -> MTLCommandBuffer {
        guard target.pixelFormat == .rgba8Unorm else {
            throw SHRenderError.unsupported("索诺玛渲染目标需 rgba8Unorm，实际 \(target.pixelFormat.rawValue)")
        }
        ensureFramebuffers(width: target.width, height: target.height)
        guard let cmd = queue.makeCommandBuffer(),
              let rDepth = resolvedDepth,
              let hdr = hdrColor,
              let b0 = bloom0, let b1 = bloom1, let b2 = bloom2 else {
            throw SHRenderError.metalSetup
        }

        let isMSAA = (msaaColor != nil && msaaDepth != nil)
        var uniforms = Self.buildUniforms(snapshot: snapshot, width: target.width, height: target.height)

        func setUniforms(_ enc: MTLRenderCommandEncoder) {
            withUnsafeBytes(of: &uniforms) { raw in
                enc.setVertexBytes(raw.baseAddress!, length: raw.count, index: 0)
                enc.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0)
            }
        }

        // 更新当前帧草原牧群（牛与羊）漫步、吃草、晨昏归圈与地形贴地实例缓冲（夜间/高倍速收牧时零开销跳过；3 槽环形偏移消除 CPU/GPU 读写竞争）
        let activeCattleCount: Int
        let activeSheepCount: Int
        let cattleSlotOffset: Int
        let sheepSlotOffset: Int

        if snapshot.livestockVisibility <= 0.005 {
            activeCattleCount = 0
            activeSheepCount = 0
            cattleSlotOffset = 0
            sheepSlotOffset = 0
        } else {
            let herd = SonomaLivestockSimulator.simulate(
                windTime: snapshot.windTime,
                sunElevationDeg: snapshot.sunElevationDeg,
                walkCommute: snapshot.livestockWalkCommute,
                isMorning: snapshot.isMorningSun
            )
            activeCattleCount = min(herd.cattle.count, Self.maxCattleInstances)
            activeSheepCount  = min(herd.sheep.count, Self.maxSheepInstances)
            let instStride = MemoryLayout<SonomaLivestockInstance>.stride
            cattleSlotOffset = livestockRingSlot * instStride * Self.maxCattleInstances
            sheepSlotOffset  = livestockRingSlot * instStride * Self.maxSheepInstances
            livestockRingSlot = (livestockRingSlot + 1) % Self.livestockRingSlots

            if activeCattleCount > 0 {
                herd.cattle.withUnsafeBytes { raw in
                    if let src = raw.baseAddress {
                        memcpy(cattleInstanceBuf.contents().advanced(by: cattleSlotOffset), src, activeCattleCount * instStride)
                    }
                }
            }
            if activeSheepCount > 0 {
                herd.sheep.withUnsafeBytes { raw in
                    if let src = raw.baseAddress {
                        memcpy(sheepInstanceBuf.contents().advanced(by: sheepSlotOffset), src, activeSheepCount * instStride)
                    }
                }
            }
        }

        let hasVisibleLivestock = snapshot.livestockVisibility > 0.005 && (activeCattleCount + activeSheepCount) > 0
        let castLivestockShadows = snapshot.livestockVisibility >= 0.25 && (activeCattleCount + activeSheepCount) > 0

        func encodeLivestockDraws(_ enc: MTLRenderCommandEncoder) {
            if activeCattleCount > 0, cattleIndexCount > 0 {
                enc.setVertexBuffer(cattleVB, offset: 0, index: 1)
                enc.setVertexBuffer(cattleInstanceBuf, offset: cattleSlotOffset, index: 2)
                enc.drawIndexedPrimitives(
                    type: .triangle, indexCount: cattleIndexCount, indexType: .uint32,
                    indexBuffer: cattleIB, indexBufferOffset: 0, instanceCount: activeCattleCount
                )
            }
            if activeSheepCount > 0, sheepIndexCount > 0 {
                enc.setVertexBuffer(sheepVB, offset: 0, index: 1)
                enc.setVertexBuffer(sheepInstanceBuf, offset: sheepSlotOffset, index: 2)
                enc.drawIndexedPrimitives(
                    type: .triangle, indexCount: sheepIndexCount, indexType: .uint32,
                    indexBuffer: sheepIB, indexBufferOffset: 0, instanceCount: activeSheepCount
                )
            }
        }

        // ---- Pass 0: 2048² 太阳方向与牧群节流脏标记缓存正交阴影贴图 ----
        let curSunDir = simd_normalize(snapshot.sunDir)
        if simd_distance(curSunDir, cachedShadowSunDir) > 0.0012
            || (castLivestockShadows != cachedShadowHadLivestock)
            || (snapshot.livestockWalkCommute != cachedShadowWalkCommute && castLivestockShadows)
            || (castLivestockShadows && abs(snapshot.windTime - cachedShadowWindTime) >= 0.20) {
            cachedShadowSunDir = curSunDir
            cachedShadowHadLivestock = castLivestockShadows
            if castLivestockShadows {
                cachedShadowWindTime = snapshot.windTime
                cachedShadowWalkCommute = snapshot.livestockWalkCommute
            }
            let rpShadow = MTLRenderPassDescriptor()
            rpShadow.depthAttachment.texture = shadowDepthTex
            rpShadow.depthAttachment.loadAction = .clear
            rpShadow.depthAttachment.clearDepth = 1.0
            rpShadow.depthAttachment.storeAction = .store
            guard let encSh = cmd.makeRenderCommandEncoder(descriptor: rpShadow) else { throw SHRenderError.metalSetup }
            encSh.setDepthStencilState(opaqueDepthState)
            encSh.setDepthBias(0.0018, slopeScale: 2.4, clamp: 0.025)
            withUnsafeBytes(of: &uniforms) { raw in
                encSh.setVertexBytes(raw.baseAddress!, length: raw.count, index: 0)
            }

            encSh.setRenderPipelineState(shadowStaticPipeline)
            encSh.setVertexBuffer(opaqueVB, offset: 0, index: 1)
            encSh.drawIndexedPrimitives(
                type: .triangle, indexCount: opaqueIndexCount, indexType: .uint32,
                indexBuffer: opaqueIB, indexBufferOffset: 0
            )
            if vineIndexCount > 0 {
                encSh.setVertexBuffer(vineVB, offset: 0, index: 1)
                encSh.drawIndexedPrimitives(
                    type: .triangle, indexCount: vineIndexCount, indexType: .uint32,
                    indexBuffer: vineIB, indexBufferOffset: 0
                )
            }

            encSh.setRenderPipelineState(shadowTreePipeline)
            let totalRedwoods = redwoodNearCount + redwoodFarCount
            if totalRedwoods > 0 {
                encSh.setVertexBuffer(redwoodVB, offset: 0, index: 1)
                encSh.setVertexBuffer(redwoodInstanceBuf, offset: 0, index: 2)
                encSh.drawIndexedPrimitives(
                    type: .triangle, indexCount: redwoodIndexCount, indexType: .uint32,
                    indexBuffer: redwoodIB, indexBufferOffset: 0, instanceCount: totalRedwoods
                )
            }
            let totalOaks = oakNearCount + oakFarCount
            if totalOaks > 0 {
                encSh.setVertexBuffer(oakVB, offset: 0, index: 1)
                encSh.setVertexBuffer(oakInstanceBuf, offset: 0, index: 2)
                encSh.drawIndexedPrimitives(
                    type: .triangle, indexCount: oakIndexCount, indexType: .uint32,
                    indexBuffer: oakIB, indexBufferOffset: 0, instanceCount: totalOaks
                )
            }

            if castLivestockShadows {
                encSh.setRenderPipelineState(shadowLivestockPipeline)
                encodeLivestockDraws(encSh)
            }
            encSh.endEncoding()
        }

        // ---- Pass 1: 片上 Memoryless MSAA 主场景不透明通道 -> Tile 级硬件解析输出至 hdrColor & resolvedDepth(.min) ----
        let rp1 = MTLRenderPassDescriptor()
        if isMSAA, let mCol = msaaColor, let mDep = msaaDepth {
            rp1.colorAttachments[0].texture = mCol
            rp1.colorAttachments[0].resolveTexture = hdr
            rp1.colorAttachments[0].loadAction = .clear
            rp1.colorAttachments[0].storeAction = .multisampleResolve
            rp1.depthAttachment.texture = mDep
            rp1.depthAttachment.resolveTexture = rDepth
            rp1.depthAttachment.depthResolveFilter = .min
            rp1.depthAttachment.loadAction = .clear
            rp1.depthAttachment.clearDepth = 1.0
            rp1.depthAttachment.storeAction = .multisampleResolve
        } else {
            rp1.colorAttachments[0].texture = hdr
            rp1.colorAttachments[0].loadAction = .clear
            rp1.colorAttachments[0].storeAction = .store
            rp1.depthAttachment.texture = rDepth
            rp1.depthAttachment.loadAction = .clear
            rp1.depthAttachment.clearDepth = 1.0
            rp1.depthAttachment.storeAction = .store
        }
        rp1.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        guard let enc1 = cmd.makeRenderCommandEncoder(descriptor: rp1) else { throw SHRenderError.metalSetup }
        setUniforms(enc1)
        enc1.setFragmentSamplerState(sampler, index: 0)

        // 1A. 大气、层积云穹顶与三维银河/Meeus 月相
        enc1.setRenderPipelineState(skyPipeline)
        enc1.setDepthStencilState(skyDepthState)
        enc1.setFragmentTexture(cloudFogTex, index: 0)
        enc1.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // 1B. 夜间与暮光期绘制 J2000 真实亮星与星座（被后绘制的山脉与红杉自然遮挡）
        if snapshot.nightFactor > 0.05, starIndexCount > 0, (snapshot.starVisibility > 0.005 || snapshot.backgroundStarVisibility > 0.005) {
            enc1.setRenderPipelineState(starPipeline)
            enc1.setVertexBuffer(starVB, offset: 0, index: 1)
            enc1.drawIndexedPrimitives(
                type: .triangle, indexCount: starIndexCount, indexType: .uint32,
                indexBuffer: starIB, indexBufferOffset: 0
            )
        }

        // 1C. 五重起伏山脉、木栅栏、露头山石与酒庄小屋（100% 纯不透明硬件 Early-Z HSR 极速通道）
        enc1.setRenderPipelineState(opaquePipeline)
        enc1.setDepthStencilState(opaqueDepthState)
        enc1.setVertexBuffer(opaqueVB, offset: 0, index: 1)
        enc1.setFragmentTexture(soilAlbedoTex, index: 0)
        enc1.setFragmentTexture(soilNormalTex, index: 1)
        enc1.setFragmentTexture(foliageClustersTex, index: 2)
        enc1.setFragmentTexture(cloudFogTex, index: 3)
        enc1.setFragmentTexture(barkWoodTex, index: 4)
        enc1.setFragmentTexture(shadowDepthTex, index: 5)
        enc1.drawIndexedPrimitives(
            type: .triangle, indexCount: opaqueIndexCount, indexType: .uint32,
            indexBuffer: opaqueIB, indexBufferOffset: 0
        )

        // 1C-2. 架空 VSP 葡萄藤叶篱（独立 Alpha-to-Coverage 参差葡萄叶丛剪影通道）
        if vineIndexCount > 0 {
            enc1.setRenderPipelineState(vinePipeline)
            enc1.setVertexBuffer(vineVB, offset: 0, index: 1)
            enc1.drawIndexedPrimitives(
                type: .triangle, indexCount: vineIndexCount, indexType: .uint32,
                indexBuffer: vineIB, indexBufferOffset: 0
            )
        }

        // 1D. 双精度 LOD 森林：先绘远山 100% Early-Z 密林打底，再绘近中景 4x MSAA + fwidth 抗锯齿点彩千针/满天星碎叶森林！
        enc1.setFragmentTexture(foliageClustersTex, index: 0)
        enc1.setFragmentTexture(cloudFogTex, index: 1)
        enc1.setFragmentTexture(barkWoodTex, index: 2)
        enc1.setFragmentTexture(shadowDepthTex, index: 3)

        enc1.setRenderPipelineState(farTreePipeline)
        if redwoodFarCount > 0 {
            enc1.setVertexBuffer(redwoodVB, offset: 0, index: 1)
            enc1.setVertexBuffer(
                redwoodInstanceBuf,
                offset: redwoodNearCount * MemoryLayout<SonomaTreeInstance>.stride,
                index: 2
            )
            enc1.drawIndexedPrimitives(
                type: .triangle, indexCount: redwoodIndexCount, indexType: .uint32,
                indexBuffer: redwoodIB, indexBufferOffset: 0, instanceCount: redwoodFarCount
            )
        }
        if oakFarCount > 0 {
            enc1.setVertexBuffer(oakVB, offset: 0, index: 1)
            enc1.setVertexBuffer(
                oakInstanceBuf,
                offset: oakNearCount * MemoryLayout<SonomaTreeInstance>.stride,
                index: 2
            )
            enc1.drawIndexedPrimitives(
                type: .triangle, indexCount: oakIndexCount, indexType: .uint32,
                indexBuffer: oakIB, indexBufferOffset: 0, instanceCount: oakFarCount
            )
        }

        enc1.setRenderPipelineState(treePipeline)
        if redwoodNearCount > 0 {
            enc1.setVertexBuffer(nearRedwoodVB, offset: 0, index: 1)
            enc1.setVertexBuffer(redwoodInstanceBuf, offset: 0, index: 2)
            enc1.drawIndexedPrimitives(
                type: .triangle, indexCount: nearRedwoodIndexCount, indexType: .uint32,
                indexBuffer: nearRedwoodIB, indexBufferOffset: 0, instanceCount: redwoodNearCount
            )
        }
        if oakNearCount > 0 {
            enc1.setVertexBuffer(nearOakVB, offset: 0, index: 1)
            enc1.setVertexBuffer(oakInstanceBuf, offset: 0, index: 2)
            enc1.drawIndexedPrimitives(
                type: .triangle, indexCount: nearOakIndexCount, indexType: .uint32,
                indexBuffer: nearOakIB, indexBufferOffset: 0, instanceCount: oakNearCount
            )
        }

        // 1F. 草原放牧牛羊群（硬件实例化关节动画 + 荷斯坦/海福特/安格斯/绵羊毛色 + 太阳投射阴影）
        if hasVisibleLivestock {
            enc1.setRenderPipelineState(livestockPipeline)
            enc1.setFragmentTexture(cloudFogTex, index: 1)
            enc1.setFragmentTexture(shadowDepthTex, index: 3)
            encodeLivestockDraws(enc1)
        }

        // 1E. 白昼乘山谷热气流盘旋的红尾鵟
        if snapshot.hawkVisibility > 0.01, hawkIndexCount > 0 {
            enc1.setRenderPipelineState(hawkPipeline)
            enc1.setVertexBuffer(hawkVB, offset: 0, index: 1)
            enc1.drawIndexedPrimitives(
                type: .triangle, indexCount: hawkIndexCount, indexType: .uint32,
                indexBuffer: hawkIB, indexBufferOffset: 0
            )
        }
        enc1.endEncoding()

        // ---- Pass 2: 深度软交界半体积峡谷流雾（读取 1x resolvedDepth，Alpha 叠加至 hdrColor）----
        if fogIndexCount > 0 {
            let rpFog = MTLRenderPassDescriptor()
            rpFog.colorAttachments[0].texture = hdr
            rpFog.colorAttachments[0].loadAction = .load
            rpFog.colorAttachments[0].storeAction = .store
            guard let encFog = cmd.makeRenderCommandEncoder(descriptor: rpFog) else { throw SHRenderError.metalSetup }
            encFog.setRenderPipelineState(fogPipeline)
            setUniforms(encFog)
            encFog.setVertexBuffer(fogVB, offset: 0, index: 1)
            encFog.setFragmentTexture(cloudFogTex, index: 0)
            encFog.setFragmentTexture(rDepth, index: 1)
            encFog.setFragmentSamplerState(sampler, index: 0)
            encFog.drawIndexedPrimitives(
                type: .triangle, indexCount: fogIndexCount, indexType: .uint32,
                indexBuffer: fogIB, indexBufferOffset: 0
            )
            encFog.endEncoding()
        }

        // ---- Pass 3-5: Dual-Kawase 多级 HDR 柔和泛光 + ACES Filmic 色调映射输出 ----
        func runPostPass(pipeline: MTLRenderPipelineState, outTex: MTLTexture, step: SIMD2<Float>? = nil, bindUniforms: Bool = false, inputs: [MTLTexture]) throws {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = outTex
            rp.colorAttachments[0].loadAction = .dontCare
            rp.colorAttachments[0].storeAction = .store
            guard let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { throw SHRenderError.metalSetup }
            enc.setRenderPipelineState(pipeline)
            if var st = step {
                enc.setFragmentBytes(&st, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            } else if bindUniforms {
                withUnsafeBytes(of: &uniforms) { raw in
                    enc.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0)
                }
            }
            for (idx, t) in inputs.enumerated() {
                enc.setFragmentTexture(t, index: idx)
            }
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        try runPostPass(pipeline: brightPipeline, outTex: b0, inputs: [hdr])
        try runPostPass(
            pipeline: blurPipeline, outTex: b1,
            step: SIMD2<Float>(1.5 / Float(max(b0.width, 1)), 1.5 / Float(max(b0.height, 1))),
            inputs: [b0]
        )
        try runPostPass(
            pipeline: blurPipeline, outTex: b2,
            step: SIMD2<Float>(2.0 / Float(max(b1.width, 1)), 2.0 / Float(max(b1.height, 1))),
            inputs: [b1]
        )
        try runPostPass(pipeline: compositePipeline, outTex: target, bindUniforms: true, inputs: [hdr, b0, b1, b2])

        return cmd
    }
}
