import Foundation
import Metal
import simd
import GoldenGateCore
import GoldenGateGeometry

/// 金门海岸 HDR 4x MSAA 物理渲染编排器：
/// - Pass 1 (4x MSAA): 天空 + 不透明精细 3D 几何（写 msaaColor 与 msaaDepth）
/// - Blit: 拷贝 msaaDepth → msaaDepthCopy（供海洋精确读取水下礁石与滩床深度）
/// - Pass 2 (4x MSAA → Resolve): 潮汐驱动 3D 海洋、透光卷浪与飞溅水花（硬件 `.less` 深度遮挡，并在 Pass 末尾原生 `.multisampleResolve` 到 1x `hdrColor`！）
/// - Pass 3-6: HDR 泛光链
/// - Pass 7: ACES Filmic 色调映射输出
public final class GoldenGateMetalRenderer {

    public static let msaaSamples = 4

    public let device: MTLDevice
    let queue: MTLCommandQueue

    let skyPipeline: MTLRenderPipelineState
    let opaquePipeline: MTLRenderPipelineState
    let oceanPipeline: MTLRenderPipelineState
    let splashPipeline: MTLRenderPipelineState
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
    let oceanVertexBuffer: MTLBuffer
    let oceanIndexBuffer: MTLBuffer
    let oceanIndexCount: Int
    let splashVertexBuffer: MTLBuffer
    let splashIndexBuffer: MTLBuffer
    let splashIndexCount: Int

    let rockAlbedo: MTLTexture
    let rockNormal: MTLTexture
    let cobbleAlbedo: MTLTexture
    let cobbleNormal: MTLTexture
    let concreteAlbedo: MTLTexture
    let foamLace: MTLTexture

    private var msaaColor: MTLTexture?
    private var msaaDepth: MTLTexture?
    private var msaaDepthCopy: MTLTexture?
    private var hdrColor: MTLTexture?
    private var bloomA: MTLTexture?
    private var bloom0: MTLTexture?
    private var bloom1: MTLTexture?
    private var bloom2: MTLTexture?
    private var frameSize = SIMD2<Int>(0, 0)

    public private(set) static var lastInitError: Error?

    struct FrameUniforms {
        var viewProj: simd_float4x4
        var invViewProj: simd_float4x4
        var camPos: SIMD4<Float>
        var camFwd: SIMD4<Float>
        var camRight: SIMD4<Float>
        var camUp: SIMD4<Float>
        var resAndTan: SIMD4<Float>
        var timeNightGolden: SIMD4<Float> // x=waveTime, y=nightFactor, z=goldenFactor, w=tideHeight
        var sunDirAndEl: SIMD4<Float>     // xyz=sunDir, w=tideEnergy
        var sunColor: SIMD4<Float>
        var skyZenithWest: SIMD4<Float>
        var skyZenithEast: SIMD4<Float>
        var skyHorizonWest: SIMD4<Float>
        var skyHorizonEast: SIMD4<Float>
        var hazeWarm: SIMD4<Float>
        var hazeCool: SIMD4<Float>
        var ambientSky: SIMD4<Float>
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
            let sampleCount = device.supportsTextureSampleCount(Self.msaaSamples) ? Self.msaaSamples : 1

            func vertexDescriptor(opaque: Bool) -> MTLVertexDescriptor {
                let vd = MTLVertexDescriptor()
                if opaque {
                    vd.attributes[0].format = .float3; vd.attributes[0].offset = 0;  vd.attributes[0].bufferIndex = 1
                    vd.attributes[1].format = .float3; vd.attributes[1].offset = 16; vd.attributes[1].bufferIndex = 1
                    vd.attributes[2].format = .float2; vd.attributes[2].offset = 32; vd.attributes[2].bufferIndex = 1
                    vd.attributes[3].format = .float;  vd.attributes[3].offset = 40; vd.attributes[3].bufferIndex = 1
                    vd.attributes[4].format = .float;  vd.attributes[4].offset = 44; vd.attributes[4].bufferIndex = 1
                    vd.layouts[1].stride = 48
                } else {
                    vd.attributes[0].format = .float2; vd.attributes[0].offset = 0;  vd.attributes[0].bufferIndex = 1
                    vd.attributes[1].format = .float;  vd.attributes[1].offset = 8;  vd.attributes[1].bufferIndex = 1
                    vd.attributes[2].format = .float;  vd.attributes[2].offset = 12; vd.attributes[2].bufferIndex = 1
                    vd.layouts[1].stride = 16
                }
                return vd
            }

            func makePipeline(
                vertex: String, fragment: String,
                colorFormat: MTLPixelFormat,
                vertexDesc: MTLVertexDescriptor?,
                blending: Bool,
                samples: Int = 1,
                depthFormat: MTLPixelFormat = .invalid
            ) throws -> MTLRenderPipelineState {
                guard let vfn = lib.makeFunction(name: vertex) else { throw GGRenderError.pipeline("缺顶点函数 \(vertex)") }
                guard let ffn = lib.makeFunction(name: fragment) else { throw GGRenderError.pipeline("缺片元函数 \(fragment)") }
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = vfn
                d.fragmentFunction = ffn
                d.colorAttachments[0].pixelFormat = colorFormat
                if let vd = vertexDesc { d.vertexDescriptor = vd }
                d.rasterSampleCount = samples
                if depthFormat != .invalid {
                    d.depthAttachmentPixelFormat = depthFormat
                }
                if blending {
                    d.colorAttachments[0].isBlendingEnabled = true
                    d.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                    d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                    d.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
                    d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                }
                return try device.makeRenderPipelineState(descriptor: d)
            }

            skyPipeline = try makePipeline(
                vertex: "gg_sky_vertex", fragment: "gg_sky_fragment",
                colorFormat: .rgba16Float, vertexDesc: nil, blending: false,
                samples: sampleCount, depthFormat: .depth32Float
            )
            opaquePipeline = try makePipeline(
                vertex: "gg_opaque_vertex", fragment: "gg_opaque_fragment",
                colorFormat: .rgba16Float, vertexDesc: vertexDescriptor(opaque: true), blending: false,
                samples: sampleCount, depthFormat: .depth32Float
            )
            oceanPipeline = try makePipeline(
                vertex: "gg_ocean_vertex", fragment: "gg_ocean_fragment",
                colorFormat: .rgba16Float, vertexDesc: vertexDescriptor(opaque: false), blending: true,
                samples: sampleCount, depthFormat: .depth32Float
            )
            let splashVD = MTLVertexDescriptor()
            splashVD.attributes[0].format = .float4; splashVD.attributes[0].offset = 0;  splashVD.attributes[0].bufferIndex = 1
            splashVD.attributes[1].format = .float4; splashVD.attributes[1].offset = 16; splashVD.attributes[1].bufferIndex = 1
            splashVD.layouts[1].stride = 32
            splashPipeline = try makePipeline(
                vertex: "gg_splash_vertex", fragment: "gg_splash_fragment",
                colorFormat: .rgba16Float, vertexDesc: splashVD, blending: true,
                samples: sampleCount, depthFormat: .depth32Float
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
        let samples = device.supportsTextureSampleCount(Self.msaaSamples) ? Self.msaaSamples : 1

        func makeTex(_ w: Int, _ h: Int, _ format: MTLPixelFormat, _ usage: MTLTextureUsage, msaa: Int = 1) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            if msaa > 1 {
                d.textureType = .type2DMultisample
                d.sampleCount = msaa
            }
            d.usage = usage
            d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }

        msaaColor = makeTex(width, height, .rgba16Float, [.renderTarget], msaa: samples)
        msaaDepth = makeTex(width, height, .depth32Float, [.renderTarget], msaa: samples)
        msaaDepthCopy = makeTex(width, height, .depth32Float, [.shaderRead], msaa: samples)
        hdrColor = makeTex(width, height, .rgba16Float, [.renderTarget, .shaderRead])

        let hw = max(width / 2, 1), hh = max(height / 2, 1)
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

        func pack(_ v: SIMD3<Float>, _ w: Float = 0) -> SIMD4<Float> { SIMD4<Float>(v.x, v.y, v.z, w) }

        return FrameUniforms(
            viewProj: viewProj,
            invViewProj: invViewProj,
            camPos: pack(pos, 1),
            camFwd: pack(F),
            camRight: pack(R),
            camUp: pack(U),
            resAndTan: SIMD4<Float>(Float(width), Float(height), snapshot.tanHalfFovY, snapshot.aspect),
            timeNightGolden: SIMD4<Float>(snapshot.waveTime, snapshot.nightFactor, snapshot.goldenFactor, snapshot.tideHeight),
            sunDirAndEl: pack(snapshot.sunDir, snapshot.tideEnergy),
            sunColor: pack(snapshot.sunColor),
            skyZenithWest: pack(snapshot.skyZenithWest),
            skyZenithEast: pack(snapshot.skyZenithEast),
            skyHorizonWest: pack(snapshot.skyHorizonWest),
            skyHorizonEast: pack(snapshot.skyHorizonEast),
            hazeWarm: pack(snapshot.hazeWarmColor),
            hazeCool: pack(snapshot.hazeCoolColor),
            ambientSky: pack(snapshot.ambientSkyColor)
        )
    }

    public func encode(snapshot: GoldenGateSnapshot, to target: MTLTexture) throws -> MTLCommandBuffer {
        guard target.pixelFormat == .rgba8Unorm else {
            throw GGRenderError.unsupported("金门渲染目标需 rgba8Unorm，实际 \(target.pixelFormat.rawValue)")
        }
        ensureFramebuffers(width: target.width, height: target.height)
        guard let cmd = queue.makeCommandBuffer(),
              let mCol = msaaColor, let mDep = msaaDepth, let mDepCopy = msaaDepthCopy,
              let hdr = hdrColor, let bA = bloomA, let b0 = bloom0, let b1 = bloom1, let b2 = bloom2 else {
            throw GGRenderError.metalSetup
        }
        let isMSAA = mCol.sampleCount > 1
        var uniforms = Self.buildUniforms(snapshot: snapshot, width: target.width, height: target.height)

        func setUniforms(_ enc: MTLRenderCommandEncoder) {
            withUnsafeBytes(of: &uniforms) { raw in
                enc.setVertexBytes(raw.baseAddress!, length: raw.count, index: 0)
                enc.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0)
            }
        }

        // ---- Pass 1：4x MSAA 天空 + 不透明精细 3D 几何 ----
        let rp1 = MTLRenderPassDescriptor()
        rp1.colorAttachments[0].texture = isMSAA ? mCol : hdr
        rp1.colorAttachments[0].loadAction = .clear
        rp1.colorAttachments[0].storeAction = .store
        rp1.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        rp1.depthAttachment.texture = mDep
        rp1.depthAttachment.loadAction = .clear
        rp1.depthAttachment.clearDepth = 1.0
        rp1.depthAttachment.storeAction = .store
        guard let enc1 = cmd.makeRenderCommandEncoder(descriptor: rp1) else { throw GGRenderError.metalSetup }

        enc1.setRenderPipelineState(skyPipeline)
        enc1.setDepthStencilState(skyDepthState)
        setUniforms(enc1)
        enc1.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        enc1.setRenderPipelineState(opaquePipeline)
        enc1.setDepthStencilState(opaqueDepthState)
        setUniforms(enc1)
        enc1.setVertexBuffer(opaqueVertexBuffer, offset: 0, index: 1)
        enc1.setFragmentTexture(rockAlbedo, index: 0)
        enc1.setFragmentTexture(rockNormal, index: 1)
        enc1.setFragmentTexture(cobbleAlbedo, index: 2)
        enc1.setFragmentTexture(cobbleNormal, index: 3)
        enc1.setFragmentTexture(concreteAlbedo, index: 4)
        enc1.setFragmentSamplerState(sampler, index: 0)
        enc1.drawIndexedPrimitives(
            type: .triangle, indexCount: opaqueIndexCount, indexType: .uint32,
            indexBuffer: opaqueIndexBuffer, indexBufferOffset: 0
        )
        enc1.endEncoding()

        // ---- Blit：拷贝 MSAA 深度快照供海洋精确重建水深 ----
        guard let blit = cmd.makeBlitCommandEncoder() else { throw GGRenderError.metalSetup }
        blit.copy(
            from: mDep, sourceSlice: 0, sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: mDep.width, height: mDep.height, depth: 1),
            to: mDepCopy, destinationSlice: 0, destinationLevel: 0,
            destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        blit.endEncoding()

        // ---- Pass 2：4x MSAA 3D 海洋与碎浪，结束时硬件 Resolve 到 1x hdrColor ----
        let rp2 = MTLRenderPassDescriptor()
        if isMSAA {
            rp2.colorAttachments[0].texture = mCol
            rp2.colorAttachments[0].resolveTexture = hdr
            rp2.colorAttachments[0].loadAction = .load
            rp2.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            rp2.colorAttachments[0].texture = hdr
            rp2.colorAttachments[0].loadAction = .load
            rp2.colorAttachments[0].storeAction = .store
        }
        rp2.depthAttachment.texture = mDep
        rp2.depthAttachment.loadAction = .load
        rp2.depthAttachment.storeAction = .dontCare
        guard let enc2 = cmd.makeRenderCommandEncoder(descriptor: rp2) else { throw GGRenderError.metalSetup }
        enc2.setRenderPipelineState(oceanPipeline)
        enc2.setDepthStencilState(oceanDepthState)
        setUniforms(enc2)
        enc2.setVertexBuffer(oceanVertexBuffer, offset: 0, index: 1)
        enc2.setFragmentTexture(mDepCopy, index: 0)
        enc2.setFragmentTexture(foamLace, index: 1)
        enc2.setFragmentSamplerState(sampler, index: 0)
        enc2.drawIndexedPrimitives(
            type: .triangle, indexCount: oceanIndexCount, indexType: .uint32,
            indexBuffer: oceanIndexBuffer, indexBufferOffset: 0
        )

        // 同通道无缝绘制迎浪礁石 3D 飞溅水花与逆光水珠（复用 4x MSAA 与硬件深度遮挡！）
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
