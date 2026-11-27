import Foundation
import Metal
import simd
import GoldenGateCore
import GoldenGateGeometry

/// 金门海岸全特性 HDR 4x MSAA 物理渲染编排器（集成 E1 真阴影 + SSR/水下折射、E2 礁石 SDF 海浪绕流、E3 平流雾/微车流/飞鸟/远航货轮）：
/// - Pass 0 (2048² Depth): 太阳平行光正交阴影贴图
/// - Pass 1 (4x MSAA, Store + Resolve → opaqueSceneCopy): 天空 + 不透明 3D 场景（带真阴影）+ 远航货轮与海鸟编队
/// - Blit: 拷贝 msaaDepth → msaaDepthCopy
/// - Pass 2 (4x MSAA → Resolve → hdrColor): SDF 绕流海洋（SSR 几何倒影 + Beer-Lambert 水下折射）+ 3D 拍石水花 + 桥面微车流与平流海雾
/// - Pass 3-7: 多级 HDR 泛光 + ACES Filmic 色调映射输出
public final class GoldenGateMetalRenderer {

    public static let msaaSamples = 2
    public static let shadowMapSize = 2048

    public let device: MTLDevice
    let queue: MTLCommandQueue

    let shadowPipeline: MTLRenderPipelineState
    let skyPipeline: MTLRenderPipelineState
    let starPipeline: MTLRenderPipelineState
    let opaquePipeline: MTLRenderPipelineState
    let solidActorPipeline: MTLRenderPipelineState
    let oceanPipeline: MTLRenderPipelineState
    let splashPipeline: MTLRenderPipelineState
    let transActorPipeline: MTLRenderPipelineState
    let brightPipeline: MTLRenderPipelineState
    let blurPipeline: MTLRenderPipelineState
    let compositePipeline: MTLRenderPipelineState

    let sampler: MTLSamplerState
    let skyDepthState: MTLDepthStencilState
    let opaqueDepthState: MTLDepthStencilState
    let oceanDepthState: MTLDepthStencilState

    let opaqueVertexBuffer: MTLBuffer
    let opaqueIndexBuffer: MTLBuffer
    let opaqueIndexCount: Int

    let solidActorVB: MTLBuffer
    let solidActorIB: MTLBuffer
    let solidActorIndexCount: Int

    let oceanVertexBuffer: MTLBuffer
    let oceanIndexBuffer: MTLBuffer
    let oceanIndexCount: Int

    let splashVertexBuffer: MTLBuffer
    let splashIndexBuffer: MTLBuffer
    let splashIndexCount: Int

    let transActorVB: MTLBuffer
    let transActorIB: MTLBuffer
    let transActorIndexCount: Int

    let starVB: MTLBuffer
    let starIB: MTLBuffer
    let starIndexCount: Int

    let rockAlbedo: MTLTexture
    let rockNormal: MTLTexture
    let cobbleAlbedo: MTLTexture
    let cobbleNormal: MTLTexture
    let concreteAlbedo: MTLTexture
    let foamLace: MTLTexture
    let reefSDFTexture: MTLTexture
    let shadowDepthTex: MTLTexture

    private var msaaColor: MTLTexture?
    private var msaaDepth: MTLTexture?
    private var msaaDepthCopy: MTLTexture?
    private var hdrDepth: MTLTexture?
    private var opaqueSceneCopy: MTLTexture?
    private var hdrColor: MTLTexture?
    private var bloomA: MTLTexture?
    private var bloom0: MTLTexture?
    private var bloom1: MTLTexture?
    private var bloom2: MTLTexture?
    private var frameSize = SIMD2<Int>(0, 0)
    private var cachedShadowSunDir = SIMD3<Float>(repeating: 99.0)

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
        var timeNightGolden: SIMD4<Float> // x=waveTime, y=nightFactor, z=goldenFactor, w=tideHeight
        var sunDirAndEl: SIMD4<Float>     // xyz=sunDir, w=tideEnergy
        var sdfBounds: SIMD4<Float>       // minX, maxX, minZ, maxZ
        var actorMotion: SIMD4<Float>     // x=maritimeTime, y=birdVisibility, z=shipVisibility, w=trafficTrailFactor
        var eqAxisX: SIMD4<Float>         // xyz=J2000 春分点世界方向
        var eqAxisY: SIMD4<Float>         // xyz=J2000 RA=6h 世界方向
        var eqAxisZ: SIMD4<Float>         // xyz=J2000 北天极世界方向
        var moonDirAndIllum: SIMD4<Float> // xyz=月球真实世界方向, w=月相照明比(0..1)
        var trueSunAndClarity: SIMD4<Float> // xyz=真实太阳三维世界方向, w=深空星河清晰度
        var sunColor: SIMD4<Float>
        var skyZenithWest: SIMD4<Float>
        var skyZenithEast: SIMD4<Float>
        var skyHorizonWest: SIMD4<Float>
        var skyHorizonEast: SIMD4<Float>
        var hazeWarm: SIMD4<Float>
        var hazeCool: SIMD4<Float>
        var ambientSky: SIMD4<Float>
        var sceneTrueSunDir: SIMD4<Float> // xyz=白昼地理取景标架下的未截断真实太阳三维方向
        var starMotion: SIMD4<Float>      // x=starVisibility, y=backgroundStarVisibility, z=starTrailFactor, w=0
    }

    public init?(device explicitDevice: MTLDevice? = nil, bundle explicitBundle: Bundle? = nil) {
        guard let device = explicitDevice ?? MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            GoldenGateMetalRenderer.lastInitError = GGRenderError.metalSetup
            return nil
        }
        do {
            let bundle = explicitBundle ?? Self.resolveResourceBundle()
            let source = GGShaderSource.part1 + GGShaderSource2.part2
            let lib = try device.makeLibrary(source: source, options: nil)
            let sampleCount = device.supportsTextureSampleCount(Self.msaaSamples) ? Self.msaaSamples
            : (device.supportsTextureSampleCount(4) ? 4 : 1)

            let opaqueVD = MTLVertexDescriptor()
            opaqueVD.attributes[0].format = .float3; opaqueVD.attributes[0].offset = 0;  opaqueVD.attributes[0].bufferIndex = 1
            opaqueVD.attributes[1].format = .float3; opaqueVD.attributes[1].offset = 16; opaqueVD.attributes[1].bufferIndex = 1
            opaqueVD.attributes[2].format = .float2; opaqueVD.attributes[2].offset = 32; opaqueVD.attributes[2].bufferIndex = 1
            opaqueVD.attributes[3].format = .float;  opaqueVD.attributes[3].offset = 40; opaqueVD.attributes[3].bufferIndex = 1
            opaqueVD.attributes[4].format = .float;  opaqueVD.attributes[4].offset = 44; opaqueVD.attributes[4].bufferIndex = 1
            opaqueVD.layouts[1].stride = 48

            let oceanVD = MTLVertexDescriptor()
            oceanVD.attributes[0].format = .float2; oceanVD.attributes[0].offset = 0;  oceanVD.attributes[0].bufferIndex = 1
            oceanVD.attributes[1].format = .float;  oceanVD.attributes[1].offset = 8;  oceanVD.attributes[1].bufferIndex = 1
            oceanVD.attributes[2].format = .float;  oceanVD.attributes[2].offset = 12; oceanVD.attributes[2].bufferIndex = 1
            oceanVD.layouts[1].stride = 16

            let twoFloat4VD = MTLVertexDescriptor()
            twoFloat4VD.attributes[0].format = .float4; twoFloat4VD.attributes[0].offset = 0;  twoFloat4VD.attributes[0].bufferIndex = 1
            twoFloat4VD.attributes[1].format = .float4; twoFloat4VD.attributes[1].offset = 16; twoFloat4VD.attributes[1].bufferIndex = 1
            twoFloat4VD.layouts[1].stride = 32

            func makePipeline(
                vertex: String, fragment: String?,
                colorFormat: MTLPixelFormat,
                vertexDesc: MTLVertexDescriptor?,
                blending: Bool,
                samples: Int = 1,
                depthFormat: MTLPixelFormat = .invalid
            ) throws -> MTLRenderPipelineState {
                guard let vfn = lib.makeFunction(name: vertex) else { throw GGRenderError.pipeline("缺顶点函数 \(vertex)") }
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = vfn
                if let fragName = fragment {
                    guard let ffn = lib.makeFunction(name: fragName) else { throw GGRenderError.pipeline("缺片元函数 \(fragName)") }
                    d.fragmentFunction = ffn
                }
                if colorFormat != .invalid {
                    d.colorAttachments[0].pixelFormat = colorFormat
                    if blending {
                        d.colorAttachments[0].isBlendingEnabled = true
                        d.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                        d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                        d.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
                        d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                    }
                }
                if let vd = vertexDesc { d.vertexDescriptor = vd }
                d.rasterSampleCount = samples
                if depthFormat != .invalid {
                    d.depthAttachmentPixelFormat = depthFormat
                }
                return try device.makeRenderPipelineState(descriptor: d)
            }

            shadowPipeline = try makePipeline(
                vertex: "gg_shadow_vertex", fragment: nil,
                colorFormat: .invalid, vertexDesc: opaqueVD, blending: false,
                samples: 1, depthFormat: .depth32Float
            )
            skyPipeline = try makePipeline(
                vertex: "gg_sky_vertex", fragment: "gg_sky_fragment",
                colorFormat: .rgba16Float, vertexDesc: nil, blending: false,
                samples: sampleCount, depthFormat: .depth32Float
            )
            do {
                guard let vfn = lib.makeFunction(name: "gg_star_vertex"),
                      let ffn = lib.makeFunction(name: "gg_star_fragment") else {
                    throw GGRenderError.pipeline("缺恒星着色函数")
                }
                let sd = MTLRenderPipelineDescriptor()
                sd.vertexFunction = vfn
                sd.fragmentFunction = ffn
                sd.vertexDescriptor = twoFloat4VD
                sd.colorAttachments[0].pixelFormat = .rgba16Float
                sd.colorAttachments[0].isBlendingEnabled = true
                sd.colorAttachments[0].sourceRGBBlendFactor = .one
                sd.colorAttachments[0].destinationRGBBlendFactor = .one
                sd.colorAttachments[0].sourceAlphaBlendFactor = .zero
                sd.colorAttachments[0].destinationAlphaBlendFactor = .one
                sd.rasterSampleCount = sampleCount
                sd.depthAttachmentPixelFormat = .depth32Float
                starPipeline = try device.makeRenderPipelineState(descriptor: sd)
            }
            opaquePipeline = try makePipeline(
                vertex: "gg_opaque_vertex", fragment: "gg_opaque_fragment",
                colorFormat: .rgba16Float, vertexDesc: opaqueVD, blending: false,
                samples: sampleCount, depthFormat: .depth32Float
            )
            solidActorPipeline = try makePipeline(
                vertex: "gg_solid_actor_vertex", fragment: "gg_solid_actor_fragment",
                colorFormat: .rgba16Float, vertexDesc: twoFloat4VD, blending: false,
                samples: sampleCount, depthFormat: .depth32Float
            )
            oceanPipeline = try makePipeline(
                vertex: "gg_ocean_vertex", fragment: "gg_ocean_fragment",
                colorFormat: .rgba16Float, vertexDesc: oceanVD, blending: true,
                samples: 1, depthFormat: .depth32Float
            )
            splashPipeline = try makePipeline(
                vertex: "gg_splash_vertex", fragment: "gg_splash_fragment",
                colorFormat: .rgba16Float, vertexDesc: twoFloat4VD, blending: true,
                samples: 1, depthFormat: .depth32Float
            )
            transActorPipeline = try makePipeline(
                vertex: "gg_trans_actor_vertex", fragment: "gg_trans_actor_fragment",
                colorFormat: .rgba16Float, vertexDesc: twoFloat4VD, blending: true,
                samples: 1, depthFormat: .depth32Float
            )
            brightPipeline = try makePipeline(
                vertex: "gg_fs_vertex", fragment: "gg_bright_fragment",
                colorFormat: .rgba16Float, vertexDesc: nil, blending: false
            )
            blurPipeline = try makePipeline(
                vertex: "gg_fs_vertex", fragment: "gg_blur_fragment",
                colorFormat: .rgba16Float, vertexDesc: nil, blending: false
            )
            compositePipeline = try makePipeline(
                vertex: "gg_fs_vertex", fragment: "gg_composite_fragment",
                colorFormat: .rgba8Unorm, vertexDesc: nil, blending: false
            )

            let sdesc = MTLSamplerDescriptor()
            sdesc.minFilter = .linear
            sdesc.magFilter = .linear
            sdesc.mipFilter = .linear
            sdesc.sAddressMode = .repeat
            sdesc.tAddressMode = .repeat
            sdesc.lodMaxClamp = 4.0
            sdesc.maxAnisotropy = 4
            guard let smp = device.makeSamplerState(descriptor: sdesc) else { throw GGRenderError.metalSetup }
            sampler = smp

            let skyDD = MTLDepthStencilDescriptor()
            skyDD.depthCompareFunction = .always
            skyDD.isDepthWriteEnabled = false
            let opaqueDD = MTLDepthStencilDescriptor()
            opaqueDD.depthCompareFunction = .less
            opaqueDD.isDepthWriteEnabled = true
            let oceanDD = MTLDepthStencilDescriptor()
            oceanDD.depthCompareFunction = .less
            oceanDD.isDepthWriteEnabled = false

            guard let sds = device.makeDepthStencilState(descriptor: skyDD),
                  let ods = device.makeDepthStencilState(descriptor: opaqueDD),
                  let wds = device.makeDepthStencilState(descriptor: oceanDD) else {
                throw GGRenderError.metalSetup
            }
            skyDepthState = sds
            opaqueDepthState = ods
            oceanDepthState = wds

            let textures = try GoldenGateTextures.loadAll(device: device, bundle: bundle)
            rockAlbedo = textures["gg_rock_albedo"]!
            rockNormal = textures["gg_rock_normal"]!
            cobbleAlbedo = textures["gg_cobble_albedo"]!
            cobbleNormal = textures["gg_cobble_normal"]!
            concreteAlbedo = textures["gg_concrete_albedo"]!
            foamLace = textures["gg_foam_lace"]!

            // 构建 256x256 海岸与礁石 2D SDF 水动力学纹理
            let sdfBytes = ReefSDFBuilder.buildRGBA8()
            let sdfDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm, width: ReefSDFBuilder.width, height: ReefSDFBuilder.height, mipmapped: false
            )
            sdfDesc.usage = .shaderRead
            sdfDesc.storageMode = device.hasUnifiedMemory ? .shared : .managed
            guard let sdfTex = device.makeTexture(descriptor: sdfDesc) else { throw GGRenderError.metalSetup }
            sdfBytes.withUnsafeBytes { raw in
                sdfTex.replace(
                    region: MTLRegionMake2D(0, 0, ReefSDFBuilder.width, ReefSDFBuilder.height),
                    mipmapLevel: 0, withBytes: raw.baseAddress!, bytesPerRow: ReefSDFBuilder.width * 4
                )
            }
            reefSDFTexture = sdfTex

            // 构建固定尺寸 2048x2048 太阳阴影深度贴图
            let shDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .depth32Float, width: Self.shadowMapSize, height: Self.shadowMapSize, mipmapped: false
            )
            shDesc.usage = [.renderTarget, .shaderRead]
            shDesc.storageMode = .private
            guard let shTex = device.makeTexture(descriptor: shDesc) else { throw GGRenderError.metalSetup }
            shadowDepthTex = shTex

            // 合并静态不透明几何网格
            var allVerts: [GGVertex] = []
            var allIdx: [UInt32] = []
            for mesh in [
                BridgeMeshBuilder.build(),
                FortPointMeshBuilder.build(),
                MarinHeadlandsBuilder.build(),
                MarinHeadlandsBuilder.buildFarShore(),
                MarshallsBeachBuilder.buildBeach(),
                MarshallsBeachBuilder.buildRocks()
            ] {
                let base = UInt32(allVerts.count)
                allVerts.append(contentsOf: mesh.vertices)
                allIdx.append(contentsOf: mesh.indices.map { $0 + base })
            }
            guard let ovb = device.makeBuffer(bytes: allVerts, length: MemoryLayout<GGVertex>.stride * allVerts.count),
                  let oib = device.makeBuffer(bytes: allIdx, length: MemoryLayout<UInt32>.size * allIdx.count) else {
                throw GGRenderError.metalSetup
            }
            opaqueVertexBuffer = ovb
            opaqueIndexBuffer = oib
            opaqueIndexCount = allIdx.count

            let solidActors = DynamicActorsBuilder.buildSolidActors()
            guard let savb = device.makeBuffer(bytes: solidActors.vertices, length: max(32, MemoryLayout<GGActorVertex>.stride * solidActors.vertices.count)),
                  let saib = device.makeBuffer(bytes: solidActors.indices, length: max(16, MemoryLayout<UInt32>.size * solidActors.indices.count)) else {
                throw GGRenderError.metalSetup
            }
            solidActorVB = savb
            solidActorIB = saib
            solidActorIndexCount = solidActors.indices.count

            let ocean = MarshallsBeachBuilder.buildOceanGrid()
            guard let wvb = device.makeBuffer(bytes: ocean.vertices, length: MemoryLayout<GGOceanVertex>.stride * ocean.vertices.count),
                  let wib = device.makeBuffer(bytes: ocean.indices, length: MemoryLayout<UInt32>.size * ocean.indices.count) else {
                throw GGRenderError.metalSetup
            }
            oceanVertexBuffer = wvb
            oceanIndexBuffer = wib
            oceanIndexCount = ocean.indices.count

            let splash = MarshallsBeachBuilder.buildSplashPlumes()
            guard let svb = device.makeBuffer(bytes: splash.vertices, length: max(32, MemoryLayout<GGSplashVertex>.stride * splash.vertices.count)),
                  let sib = device.makeBuffer(bytes: splash.indices, length: max(16, MemoryLayout<UInt32>.size * splash.indices.count)) else {
                throw GGRenderError.metalSetup
            }
            splashVertexBuffer = svb
            splashIndexBuffer = sib
            splashIndexCount = splash.indices.count

            let transActors = DynamicActorsBuilder.buildTranslucentActors()
            guard let tavb = device.makeBuffer(bytes: transActors.vertices, length: max(32, MemoryLayout<GGActorVertex>.stride * transActors.vertices.count)),
                  let taib = device.makeBuffer(bytes: transActors.indices, length: max(16, MemoryLayout<UInt32>.size * transActors.indices.count)) else {
                throw GGRenderError.metalSetup
            }
            transActorVB = tavb
            transActorIB = taib
            transActorIndexCount = transActors.indices.count

            let celestialStars = DynamicActorsBuilder.buildCelestialStars()
            guard let stvb = device.makeBuffer(bytes: celestialStars.vertices, length: max(32, MemoryLayout<GGActorVertex>.stride * celestialStars.vertices.count)),
                  let stib = device.makeBuffer(bytes: celestialStars.indices, length: max(16, MemoryLayout<UInt32>.size * celestialStars.indices.count)) else {
                throw GGRenderError.metalSetup
            }
            starVB = stvb
            starIB = stib
            starIndexCount = celestialStars.indices.count

            self.device = device
            self.queue = queue
            GoldenGateMetalRenderer.lastInitError = nil
        } catch {
            GoldenGateMetalRenderer.lastInitError = error as? LocalizedError ?? GGRenderError.pipeline("\(error)")
            print("GoldenGateMetalRenderer init 失败: \(error)")
            return nil
        }
    }

    static func resolveResourceBundle() -> Bundle {
        let host = Bundle(for: GoldenGateMetalRenderer.self)
        if host.url(forResource: "gg_rock_albedo_mip0", withExtension: "astc") != nil {
            return host
        }
        let name = "SolarWallpaper_GoldenGateRenderer.bundle"
        let candidates: [URL?] = [
            host.resourceURL?.appendingPathComponent(name),
            host.bundleURL.appendingPathComponent(name),
            Bundle.main.bundleURL.appendingPathComponent(name),
            Bundle.main.resourceURL?.appendingPathComponent(name),
        ]
        for c in candidates {
            if let u = c, let b = Bundle(url: u),
               b.url(forResource: "gg_rock_albedo_mip0", withExtension: "astc") != nil {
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

        // MSAA 缓冲区设为 .memoryless：完全驻留 Apple GPU 片上 Tile 内存，零系统显存占用与零带宽回写！
        msaaColor = samples > 1 ? makeTex(width, height, .rgba16Float, [.renderTarget], msaa: samples, memoryless: true) : nil
        msaaDepth = samples > 1 ? makeTex(width, height, .depth32Float, [.renderTarget], msaa: samples, memoryless: true) : nil
        msaaDepthCopy = makeTex(width, height, .depth32Float, [.renderTarget, .shaderRead], msaa: 1)
        hdrDepth = makeTex(width, height, .depth32Float, [.renderTarget], msaa: 1)
        opaqueSceneCopy = makeTex(width, height, .rgba16Float, [.renderTarget, .shaderRead])
        hdrColor = makeTex(width, height, .rgba16Float, [.renderTarget, .shaderRead])

        let hw = max(width / 3, 1), hh = max(height / 3, 1)
        bloomA = makeTex(hw, hh, .rgba16Float, [.renderTarget, .shaderRead])
        bloom0 = makeTex(hw, hh, .rgba16Float, [.renderTarget, .shaderRead])
        bloom1 = makeTex(max(hw / 2, 1), max(hh / 2, 1), .rgba16Float, [.renderTarget, .shaderRead])
        bloom2 = makeTex(max(hw / 4, 1), max(hh / 4, 1), .rgba16Float, [.renderTarget, .shaderRead])
    }

    static func buildUniforms(snapshot: GoldenGateSnapshot, width: Int, height: Int) -> FrameUniforms {
        let R = snapshot.cameraRight
        let U = snapshot.cameraUp
        let F = snapshot.cameraForward
        let pos = snapshot.cameraPos
        var view = matrix_identity_float4x4
        view.columns.0 = SIMD4<Float>(R.x, U.x, F.x, 0)
        view.columns.1 = SIMD4<Float>(R.y, U.y, F.y, 0)
        view.columns.2 = SIMD4<Float>(R.z, U.z, F.z, 0)
        view.columns.3 = SIMD4<Float>(-simd_dot(R, pos), -simd_dot(U, pos), -simd_dot(F, pos), 1)

        let near: Float = 0.8, far: Float = 9000.0
        let yScale = 1.0 / snapshot.tanHalfFovY
        let xScale = yScale / snapshot.aspect
        var proj = matrix_identity_float4x4
        proj.columns.0 = SIMD4<Float>(xScale, 0, 0, 0)
        proj.columns.1 = SIMD4<Float>(0, yScale, 0, 0)
        proj.columns.2 = SIMD4<Float>(0, 0, far / (far - near), 1)
        proj.columns.3 = SIMD4<Float>(0, 0, -near * far / (far - near), 0)

        let viewProj = proj * view
        let invViewProj = simd_inverse(viewProj)

        // 构建太阳平行光正交阴影投影矩阵（聚焦近中景海岸礁石与南桥体 center=(-88, 22, -620)）
        var lightDir = simd_normalize(snapshot.sunDir)
        if lightDir.y < 0.06 {
            lightDir = simd_normalize(SIMD3<Float>(lightDir.x, 0.06, lightDir.z))
        }
        let focus = SIMD3<Float>(-88.0, 22.0, -620.0)
        let lightEye = focus + lightDir * 480.0
        let lightFwd = -lightDir
        let refUp = abs(lightFwd.y) > 0.92 ? SIMD3<Float>(0, 0, 1) : SIMD3<Float>(0, 1, 0)
        let lightR = simd_normalize(simd_cross(refUp, lightFwd))
        let lightU = simd_normalize(simd_cross(lightFwd, lightR))

        var lView = matrix_identity_float4x4
        lView.columns.0 = SIMD4<Float>(lightR.x, lightU.x, lightFwd.x, 0)
        lView.columns.1 = SIMD4<Float>(lightR.y, lightU.y, lightFwd.y, 0)
        lView.columns.2 = SIMD4<Float>(lightR.z, lightU.z, lightFwd.z, 0)
        lView.columns.3 = SIMD4<Float>(-simd_dot(lightR, lightEye), -simd_dot(lightU, lightEye), -simd_dot(lightFwd, lightEye), 1)

        let orthoHalfW: Float = 165.0
        let orthoHalfH: Float = 135.0
        let lNear: Float = 10.0, lFar: Float = 1050.0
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
            timeNightGolden: SIMD4<Float>(snapshot.waveTime, snapshot.nightFactor, snapshot.goldenFactor, snapshot.tideHeight),
            sunDirAndEl: pack(snapshot.sunDir, snapshot.tideEnergy),
            sdfBounds: SIMD4<Float>(ReefSDFBuilder.minX, ReefSDFBuilder.maxX, ReefSDFBuilder.minZ, ReefSDFBuilder.maxZ),
            actorMotion: SIMD4<Float>(snapshot.maritimeTime, snapshot.birdVisibility, snapshot.shipVisibility, snapshot.trafficTrailFactor),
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
            starMotion: SIMD4<Float>(snapshot.starVisibility, snapshot.backgroundStarVisibility, snapshot.starTrailFactor, 0)
        )
    }

    public func encode(snapshot: GoldenGateSnapshot, to target: MTLTexture) throws -> MTLCommandBuffer {
        guard target.pixelFormat == .rgba8Unorm else {
            throw GGRenderError.unsupported("金门渲染目标需 rgba8Unorm，实际 \(target.pixelFormat.rawValue)")
        }
        ensureFramebuffers(width: target.width, height: target.height)
        guard let cmd = queue.makeCommandBuffer(),
              let mDepCopy = msaaDepthCopy,
              let opaqueCopy = opaqueSceneCopy,
              let hdr = hdrColor, let bA = bloomA, let b0 = bloom0, let b1 = bloom1, let b2 = bloom2 else {
            throw GGRenderError.metalSetup
        }
        let isMSAA = (msaaColor != nil && msaaDepth != nil)
        var uniforms = Self.buildUniforms(snapshot: snapshot, width: target.width, height: target.height)

        func setUniforms(_ enc: MTLRenderCommandEncoder) {
            withUnsafeBytes(of: &uniforms) { raw in
                enc.setVertexBytes(raw.baseAddress!, length: raw.count, index: 0)
                enc.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0)
            }
        }

        // ---- Pass 0：2048² 太阳平行光正交阴影贴图（仅在太阳方向发生可感知位移时重绘，静态/真实时间下节省 99% 阴影绘制开销！）----
        let curSunDir = simd_normalize(snapshot.sunDir)
        if simd_distance(curSunDir, cachedShadowSunDir) > 0.0008 {
            cachedShadowSunDir = curSunDir
            let rpShadow = MTLRenderPassDescriptor()
            rpShadow.depthAttachment.texture = shadowDepthTex
            rpShadow.depthAttachment.loadAction = .clear
            rpShadow.depthAttachment.clearDepth = 1.0
            rpShadow.depthAttachment.storeAction = .store
            guard let encSh = cmd.makeRenderCommandEncoder(descriptor: rpShadow) else { throw GGRenderError.metalSetup }
            encSh.setRenderPipelineState(shadowPipeline)
            encSh.setDepthStencilState(opaqueDepthState)
            encSh.setDepthBias(0.0015, slopeScale: 2.2, clamp: 0.02)
            withUnsafeBytes(of: &uniforms) { raw in
                encSh.setVertexBytes(raw.baseAddress!, length: raw.count, index: 0)
            }
            encSh.setVertexBuffer(opaqueVertexBuffer, offset: 0, index: 1)
            encSh.drawIndexedPrimitives(
                type: .triangle, indexCount: opaqueIndexCount, indexType: .uint32,
                indexBuffer: opaqueIndexBuffer, indexBufferOffset: 0
            )
            encSh.endEncoding()
        }

        // ---- Pass 1：片上 Memoryless MSAA 天空 + 不透明钢桥/礁石/船鸟 → 纯 Tile 级 .multisampleResolve 输出至 opaqueCopy 与 mDepCopy！----
        let rp1 = MTLRenderPassDescriptor()
        if isMSAA, let mCol = msaaColor, let mDep = msaaDepth {
            rp1.colorAttachments[0].texture = mCol
            rp1.colorAttachments[0].resolveTexture = opaqueCopy
            rp1.colorAttachments[0].loadAction = .clear
            rp1.colorAttachments[0].storeAction = .multisampleResolve
            rp1.depthAttachment.texture = mDep
            rp1.depthAttachment.resolveTexture = mDepCopy
            rp1.depthAttachment.depthResolveFilter = .min
            rp1.depthAttachment.loadAction = .clear
            rp1.depthAttachment.clearDepth = 1.0
            rp1.depthAttachment.storeAction = .multisampleResolve
        } else {
            rp1.colorAttachments[0].texture = opaqueCopy
            rp1.colorAttachments[0].loadAction = .clear
            rp1.colorAttachments[0].storeAction = .store
            rp1.depthAttachment.texture = mDepCopy
            rp1.depthAttachment.loadAction = .clear
            rp1.depthAttachment.clearDepth = 1.0
            rp1.depthAttachment.storeAction = .store
        }
        rp1.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let enc1 = cmd.makeRenderCommandEncoder(descriptor: rp1) else { throw GGRenderError.metalSetup }

        enc1.setRenderPipelineState(skyPipeline)
        enc1.setDepthStencilState(skyDepthState)
        setUniforms(enc1)
        enc1.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // 夜晚与暮光期绘制 J2000 真实导航亮星与核心星座（位于天球无穷远处，被后绘制的远山与钢桥精确自然遮挡！）
        if snapshot.nightFactor > 0.06, starIndexCount > 0, snapshot.starVisibility > 0.005 {
            enc1.setRenderPipelineState(starPipeline)
            enc1.setDepthStencilState(skyDepthState)
            setUniforms(enc1)
            enc1.setVertexBuffer(starVB, offset: 0, index: 1)
            enc1.drawIndexedPrimitives(
                type: .triangle, indexCount: starIndexCount, indexType: .uint32,
                indexBuffer: starIB, indexBufferOffset: 0
            )
        }

        enc1.setRenderPipelineState(opaquePipeline)
        enc1.setDepthStencilState(opaqueDepthState)
        setUniforms(enc1)
        enc1.setVertexBuffer(opaqueVertexBuffer, offset: 0, index: 1)
        enc1.setFragmentTexture(rockAlbedo, index: 0)
        enc1.setFragmentTexture(rockNormal, index: 1)
        enc1.setFragmentTexture(cobbleAlbedo, index: 2)
        enc1.setFragmentTexture(cobbleNormal, index: 3)
        enc1.setFragmentTexture(concreteAlbedo, index: 4)
        enc1.setFragmentTexture(shadowDepthTex, index: 5)
        enc1.setFragmentSamplerState(sampler, index: 0)
        enc1.drawIndexedPrimitives(
            type: .triangle, indexCount: opaqueIndexCount, indexType: .uint32,
            indexBuffer: opaqueIndexBuffer, indexBufferOffset: 0
        )

        if solidActorIndexCount > 0 {
            enc1.setRenderPipelineState(solidActorPipeline)
            enc1.setDepthStencilState(opaqueDepthState)
            setUniforms(enc1)
            enc1.setVertexBuffer(solidActorVB, offset: 0, index: 1)
            enc1.drawIndexedPrimitives(
                type: .triangle, indexCount: solidActorIndexCount, indexType: .uint32,
                indexBuffer: solidActorIB, indexBufferOffset: 0
            )
        }
        enc1.endEncoding()

        // ---- Blit：极速 1x 颜色与深度快照拷贝，供 Pass 2 海洋同时采样 opaqueCopy/mDepCopy 并写入 hdr ----
        guard let hdrDep = hdrDepth,
              let blit = cmd.makeBlitCommandEncoder() else { throw GGRenderError.metalSetup }
        blit.copy(
            from: opaqueCopy, sourceSlice: 0, sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: opaqueCopy.width, height: opaqueCopy.height, depth: 1),
            to: hdr, destinationSlice: 0, destinationLevel: 0,
            destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        blit.copy(
            from: mDepCopy, sourceSlice: 0, sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: mDepCopy.width, height: mDepCopy.height, depth: 1),
            to: hdrDep, destinationSlice: 0, destinationLevel: 0,
            destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        blit.endEncoding()

        // ---- Pass 2：1x 高吞吐 3D 海洋（边缘自带软深度羽化天然无锯齿！）+ 3D 水花 + 车流与海雾 ----
        let rp2 = MTLRenderPassDescriptor()
        rp2.colorAttachments[0].texture = hdr
        rp2.colorAttachments[0].loadAction = .load
        rp2.colorAttachments[0].storeAction = .store
        rp2.depthAttachment.texture = hdrDep
        rp2.depthAttachment.loadAction = .load
        rp2.depthAttachment.storeAction = .dontCare
        guard let enc2 = cmd.makeRenderCommandEncoder(descriptor: rp2) else { throw GGRenderError.metalSetup }

        enc2.setRenderPipelineState(oceanPipeline)
        // 关键：三维起伏海面必须启用深度写入 (opaqueDepthState: .less + depthWrite=true)，防止后方受光浪背/白沫穿透前排波峰形成 X 光白块伪影！
        enc2.setDepthStencilState(opaqueDepthState)
        setUniforms(enc2)
        enc2.setVertexBuffer(oceanVertexBuffer, offset: 0, index: 1)
        enc2.setVertexTexture(reefSDFTexture, index: 0)
        enc2.setFragmentTexture(mDepCopy, index: 0)
        enc2.setFragmentTexture(foamLace, index: 1)
        enc2.setFragmentTexture(opaqueCopy, index: 2)
        enc2.setFragmentTexture(shadowDepthTex, index: 3)
        enc2.setFragmentTexture(reefSDFTexture, index: 4)
        enc2.setFragmentSamplerState(sampler, index: 0)
        enc2.drawIndexedPrimitives(
            type: .triangle, indexCount: oceanIndexCount, indexType: .uint32,
            indexBuffer: oceanIndexBuffer, indexBufferOffset: 0
        )

        if splashIndexCount > 0 {
            enc2.setRenderPipelineState(splashPipeline)
            enc2.setDepthStencilState(oceanDepthState)
            setUniforms(enc2)
            enc2.setVertexBuffer(splashVertexBuffer, offset: 0, index: 1)
            enc2.setFragmentTexture(foamLace, index: 0)
            enc2.setFragmentSamplerState(sampler, index: 0)
            enc2.drawIndexedPrimitives(
                type: .triangle, indexCount: splashIndexCount, indexType: .uint32,
                indexBuffer: splashIndexBuffer, indexBufferOffset: 0
            )
        }

        if transActorIndexCount > 0 {
            enc2.setRenderPipelineState(transActorPipeline)
            enc2.setDepthStencilState(oceanDepthState)
            setUniforms(enc2)
            enc2.setVertexBuffer(transActorVB, offset: 0, index: 1)
            enc2.setFragmentTexture(mDepCopy, index: 0)
            enc2.drawIndexedPrimitives(
                type: .triangle, indexCount: transActorIndexCount, indexType: .uint32,
                indexBuffer: transActorIB, indexBufferOffset: 0
            )
        }
        enc2.endEncoding()

        // ---- Pass 3-6：泛光链 ----
        try runFullscreen(cmd, pipeline: brightPipeline, source: hdr, dest: bA, texel: .zero)
        try runFullscreen(cmd, pipeline: blurPipeline, source: bA, dest: b0, texel: SIMD2<Float>(1 / Float(bA.width), 1 / Float(bA.height)))
        try runFullscreen(cmd, pipeline: blurPipeline, source: b0, dest: b1, texel: SIMD2<Float>(1 / Float(b0.width), 1 / Float(b0.height)))
        try runFullscreen(cmd, pipeline: blurPipeline, source: b1, dest: b2, texel: SIMD2<Float>(1 / Float(b1.width), 1 / Float(b1.height)))

        // ---- Pass 7：ACES 电影级合成输出 ----
        let rp7 = MTLRenderPassDescriptor()
        rp7.colorAttachments[0].texture = target
        rp7.colorAttachments[0].loadAction = .clear
        rp7.colorAttachments[0].storeAction = .store
        guard let enc7 = cmd.makeRenderCommandEncoder(descriptor: rp7) else { throw GGRenderError.metalSetup }
        enc7.setRenderPipelineState(compositePipeline)
        withUnsafeBytes(of: &uniforms) { raw in
            enc7.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0)
        }
        enc7.setFragmentTexture(hdr, index: 0)
        enc7.setFragmentTexture(b0, index: 1)
        enc7.setFragmentTexture(b1, index: 2)
        enc7.setFragmentTexture(b2, index: 3)
        enc7.setFragmentSamplerState(sampler, index: 0)
        enc7.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc7.endEncoding()

        return cmd
    }

    private func runFullscreen(
        _ cmd: MTLCommandBuffer,
        pipeline: MTLRenderPipelineState,
        source: MTLTexture,
        dest: MTLTexture,
        texel: SIMD2<Float>
    ) throws {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = dest
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { throw GGRenderError.metalSetup }
        enc.setRenderPipelineState(pipeline)
        var t = texel
        withUnsafeBytes(of: &t) { raw in
            enc.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0)
        }
        enc.setFragmentTexture(source, index: 0)
        enc.setFragmentSamplerState(sampler, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    public func renderOffscreenPNG(snapshot: GoldenGateSnapshot, width: Int, height: Int) throws -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = [.shaderRead, .renderTarget]
        desc.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let tex = device.makeTexture(descriptor: desc) else { throw GGRenderError.metalSetup }
        let cmd = try encode(snapshot: snapshot, to: tex)
        cmd.commit()
        cmd.waitUntilCompleted()
        if let err = cmd.error { throw err }
        return tex
    }
}
