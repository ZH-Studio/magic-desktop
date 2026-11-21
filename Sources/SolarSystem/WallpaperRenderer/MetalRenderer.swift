import Metal
import SceneMapper
import simd
import Foundation
import CoreGraphics
import ImageIO

/// MSL `PlanetUniform` 的 Swift 镜像（布局由 MSLayout.verify() 断言，MSL 侧另有 static_assert 双向锁定）。
/// 字段顺序即内存顺序：center 0..8, radius 8..12, texIndex 12..16, flags 16..20,
/// rotation 20..24（原补齐位改存自转经度偏移，恰保持 lightDir 8 字节对齐）, lightDir 24..32 → 恰 32 字节。
public struct MSPlanetUniform {
    var center: SIMD2<Float> = SIMD2<Float>()
    var radius: Float = 0
    var texIndex: Float = -1
    var flags: Float = 0          // bit0 大气 bit1 云 bit2 环
    var rotation: Float = 0       // 自转经度偏移（弧度；非自转天体 0）
    var lightDir: SIMD2<Float> = SIMD2<Float>()
}

/// MSL `Uniforms` 的偏移表（顶层按字节手工打包，数组在 Swift 结构体内无内联保证，故不用结构体直传）
internal enum MSLayout {
    static let planetStride = 32
    static let maxPlanets = 26          // 8 行星 + 11 卫星 + 2 矮 + 1 彗 = 22（不含太阳），上限留裕量
    static let planetsOffset = 16
    static let cometOffset = 848
    static let cometDirOffset = 864
    static let sunRadiusOffset = 872
    static let sunCenterOffset = 880
    static let milkyAngleOffset = 888
    static let totalBytes = 896

    /// 断言 Swift 镜像结构与偏移表一致（precondition，release 也生效；MSL 侧 static_assert 已锁另一头）
    static func verify() {
        precondition(MemoryLayout<MSPlanetUniform>.stride == planetStride, "MSPlanetUniform stride 漂移")
        precondition(MemoryLayout<MSPlanetUniform>.size == planetStride, "MSPlanetUniform size 漂移")
        precondition(MemoryLayout<MSPlanetUniform>.alignment == 8)
        precondition(MemoryLayout<MSPlanetUniform>.offset(of: \.center) == 0)
        precondition(MemoryLayout<MSPlanetUniform>.offset(of: \.radius) == 8)
        precondition(MemoryLayout<MSPlanetUniform>.offset(of: \.texIndex) == 12)
        precondition(MemoryLayout<MSPlanetUniform>.offset(of: \.flags) == 16)
        precondition(MemoryLayout<MSPlanetUniform>.offset(of: \.rotation) == 20)
        precondition(MemoryLayout<MSPlanetUniform>.offset(of: \.lightDir) == 24)
    }
}

/// 小端定长打包器：平凡类型按镜像布局逐段写入
private struct ByteWriter {
    var bytes: [UInt8] = []
    init(capacity: Int) { bytes.reserveCapacity(capacity) }
    mutating func append<T>(_ value: T) {
        withUnsafeBytes(of: value) { bytes.append(contentsOf: $0) }
    }
}

public struct PixelStats: Sendable {
    public let litFraction: Double
    public let meanBrightness: Double
    public let maxBrightness: Double
}

/// 包装非 LocalizedError 的裸错误（如 MSL 编译 NSError）：把完整描述固定进 errorDescription，
/// 确保 lastInitError 的诊断信息（缺贴图 / 编译错误行号）能原样到达用户。
private struct DescribedError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Metal 渲染器：四趟绘制（同一 render pass encoder 顺序 draw）：
/// A′ 背景（渐变/星野/银河 + 太阳 + 彗尾，无混合）→ B 轨道线（混合）
/// → C 带点（混合）→ A″ 行星（混合，环/云/大气半透明压在背景与线点之上）。
/// 轨道线在行星之下（线穿行星背后），带点在轨道线之上、行星之下（与观感原型一致）。
///
/// 已知取舍：v1 全部渲染 1x（无 MSAA）——细轨道线观感经 golden 基线锁定；
/// 如需更平滑线带，后续加 multisample+resolve 路径。
public final class MetalRenderer {
    public let device: MTLDevice
    public let queue: MTLCommandQueue
    let backgroundPipeline: MTLRenderPipelineState
    let planetsPipeline: MTLRenderPipelineState
    let orbitPipeline: MTLRenderPipelineState
    let beltPipeline: MTLRenderPipelineState
    let sampler: MTLSamplerState
    let planetArray: MTLTexture
    let ringTexture: MTLTexture

    /// 最近一次 init 失败原因（诊断用：MSL 编译诊断、贴图缺失等；App 启动失败弹窗直接展示其 localizedDescription）
    public private(set) static var lastInitError: Error?

    /// 银河带角（spec §2.4：-32° 斜穿画面）。p 空间（uv.x 已乘 aspect、y 向下）里带方向角 = -milkyAngle，
    /// 720×450（aspect 1.6）下屏幕角 -32° 折算 p 角 ≈ -21.3° → milkyAngle = +21.3°。
    /// Task 11 已按真实像素断言验证：带上点 (557,102) 与对侧暗角落差 0.177（FullSceneTests）。
    static let milkyAngle: Double = 21.3 * .pi / 180

    public convenience init?() {
        self.init(device: nil, resourceBundle: nil)
    }

    public init?(device explicitDevice: MTLDevice?, resourceBundle: Bundle? = nil) {
        guard let device = explicitDevice ?? MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            MetalRenderer.lastInitError = RenderError.noDevice
            return nil
        }
        do {
            let resolvedBundle = resourceBundle ?? Self.defaultResourceBundle()
            let stack = try Self.setup(device: device, queue: queue, bundle: resolvedBundle)
            // 类可失败 init 规则：存储属性赋值后不得再 return nil → 全部在 setup 成功后统一赋值
            self.device = device
            self.queue = queue
            self.backgroundPipeline = stack.backgroundPipeline
            self.planetsPipeline = stack.planetsPipeline
            self.orbitPipeline = stack.orbitPipeline
            self.beltPipeline = stack.beltPipeline
            self.sampler = stack.sampler
            self.planetArray = stack.planetArray
            self.ringTexture = stack.ringTexture
            MetalRenderer.lastInitError = nil   // 成功路径清空上次失败原因
        } catch {
            // RenderError 走 LocalizedError 原描述；裸 NSError（MSL 编译诊断等）的
            // localizedDescription 可能丢细节 → 包一层把完整描述固定进 errorDescription
            MetalRenderer.lastInitError = error as? LocalizedError ?? DescribedError(message: "\(error)")
            print("MetalRenderer init 失败: \(error)")
            return nil
        }
        #if DEBUG
        debugPrint("MSL/Swift uniform 布局: planet \(MemoryLayout<MSPlanetUniform>.stride)B ×\(MSLayout.maxPlanets) @\(MSLayout.planetsOffset), comet @\(MSLayout.cometOffset), total \(MSLayout.totalBytes)B")
        #endif
    }

    private static func defaultResourceBundle() -> Bundle {
        let hostBundle = Bundle(for: MetalRenderer.self)
        if hostBundle.url(forResource: "2k_mercury_mip0", withExtension: "astc") != nil {
            return hostBundle
        }
        let bundleName = "SolarWallpaper_WallpaperRenderer.bundle"
        let candidates: [URL?] = [
            hostBundle.resourceURL?.appendingPathComponent(bundleName),
            hostBundle.bundleURL.appendingPathComponent(bundleName),
            Bundle.main.bundleURL.appendingPathComponent(bundleName),
            Bundle.main.resourceURL?.appendingPathComponent(bundleName),
        ]
        for urlOpt in candidates {
            if let url = urlOpt, let b = Bundle(url: url),
               b.url(forResource: "2k_mercury_mip0", withExtension: "astc") != nil {
                return b
            }
        }
        return Bundle.module
    }

    private static func setup(device: MTLDevice, queue: MTLCommandQueue, bundle: Bundle) throws
        -> (backgroundPipeline: MTLRenderPipelineState, planetsPipeline: MTLRenderPipelineState,
            orbitPipeline: MTLRenderPipelineState, beltPipeline: MTLRenderPipelineState,
            sampler: MTLSamplerState, planetArray: MTLTexture, ringTexture: MTLTexture) {
        // throws 版 makeLibrary 抛出的 NSError 带 MSL 诊断行号（nil 返回值版本拿不到）
        let lib = try device.makeLibrary(source: ShaderSource.main, options: nil)
        let vfn = try lib.makeFunction(name: "wallpaper_vertex").unwrap("缺少 wallpaper_vertex")
        let fnBackground = try lib.makeFunction(name: "background_fragment").unwrap("缺少 background_fragment")
        let fnPlanets = try lib.makeFunction(name: "planets_fragment").unwrap("缺少 planets_fragment")
        let vfnOrbit = try lib.makeFunction(name: "orbit_vertex").unwrap("缺少 orbit_vertex")
        let fnOrbit = try lib.makeFunction(name: "orbit_fragment").unwrap("缺少 orbit_fragment")
        let vfnBelt = try lib.makeFunction(name: "belt_vertex").unwrap("缺少 belt_vertex")
        let fnBelt = try lib.makeFunction(name: "belt_fragment").unwrap("缺少 belt_fragment")

        func makePipeline(vertex: MTLFunction, fragment: MTLFunction, blending: Bool) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = vertex
            d.fragmentFunction = fragment
            d.colorAttachments[0].pixelFormat = .rgba8Unorm
            d.rasterSampleCount = 1   // v1 全部 1x（无 MSAA，见类注释已知取舍）
            if blending {
                d.colorAttachments[0].isBlendingEnabled = true
                d.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                d.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
                d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }

        // 背景趟无混合（整趟不透明打底）；轨道线/带点/行星趟开 sourceAlpha 混合
        let backgroundPipeline = try makePipeline(vertex: vfn, fragment: fnBackground, blending: false)
        let planetsPipeline = try makePipeline(vertex: vfn, fragment: fnPlanets, blending: true)
        let orbitPipeline = try makePipeline(vertex: vfnOrbit, fragment: fnOrbit, blending: true)
        let beltPipeline = try makePipeline(vertex: vfnBelt, fragment: fnBelt, blending: true)

        let sdesc = MTLSamplerDescriptor()
        sdesc.minFilter = .linear
        sdesc.magFilter = .linear
        sdesc.mipFilter = .linear
        sdesc.sAddressMode = .repeat        // 经度环绕
        sdesc.tAddressMode = .clampToEdge   // 纬度夹边
        guard let smp = device.makeSamplerState(descriptor: sdesc) else { throw RenderError.metalSetup }

        let planetArray = try TextureLoader.loadPlanetArray(device: device, bundle: bundle)
        // mip 链已随 ASTC 预编码（TextureLoader 注释），无需 blit 生成
        let ringTexture = try TextureLoader.loadRing(device: device, bundle: bundle)
        try generateMipmaps(ringTexture, on: queue)   // 环仍 blit 生成
        return (backgroundPipeline, planetsPipeline, orbitPipeline, beltPipeline, smp, planetArray, ringTexture)
    }

    // MARK: - 渲染

    /// 离屏渲染（测试 / golden 基线）
    public func renderOffscreen(snapshot: SceneSnapshot, width: Int, height: Int) throws -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = [.shaderRead, .renderTarget]
        desc.storageMode = device.recommendedTextureStorage
        guard let tex = device.makeTexture(descriptor: desc) else { throw RenderError.metalSetup }
        try render(snapshot: snapshot, to: tex)
        return tex
    }

    /// 编码不提交：四趟全部编入内部创建的 command buffer 后返回，由调用方决定 present/commit
    /// （MTKView 呈现路径：`cmd.present(drawable)` + `cmd.commit()`，不等 GPU 完成）。
    /// 四趟顺序（spec §4 + 观感原型）：A′ 背景 → B 轨道线 → C 带点 → A″ 行星。
    public func encode(snapshot: SceneSnapshot, to target: MTLTexture) throws -> MTLCommandBuffer {
        guard target.pixelFormat == .rgba8Unorm else {
            throw RenderError.unsupportedTarget("像素格式 \(target.pixelFormat.rawValue) 非 rgba8Unorm")
        }
        guard target.sampleCount == 1 else {
            throw RenderError.unsupportedTarget("sampleCount \(target.sampleCount) 非 1（v1 全部渲染 1x 无 MSAA，见 MetalRenderer 头注释）")
        }
        guard let cmd = queue.makeCommandBuffer() else { throw RenderError.metalSetup }
        let rpass = MTLRenderPassDescriptor()
        rpass.colorAttachments[0].texture = target
        rpass.colorAttachments[0].loadAction = .clear
        rpass.colorAttachments[0].storeAction = .store
        rpass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpass) else { throw RenderError.metalSetup }
        let uniforms = makeUniforms(snapshot: snapshot, width: target.width, height: target.height)

        // ---- 趟 A′ 背景：渐变/星野/银河 + 太阳核心 + 彗尾，无混合（不透明打底） ----
        enc.setRenderPipelineState(backgroundPipeline)
        uniforms.withUnsafeBufferPointer { buf in
            enc.setFragmentBytes(buf.baseAddress!, length: buf.count, index: 0)
        }
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

        // ---- 趟 B 轨道线：折线展开为独立线段（.line 两顶点一段）----
        // Metal 线宽固定 1px（"细线"观感），1x 采样下 retina 物理像素密度已足够平滑；混合开（alpha 0.07-0.22）
        let lineGeom = Self.orbitGeometry(orbits: snapshot.orbits)
        if lineGeom.positions.count >= 2 {
            try lineGeom.positions.withUnsafeBytes { pos in
                guard let posBuf = device.makeBuffer(bytes: pos.baseAddress!, length: pos.count) else {
                    throw RenderError.metalSetup
                }
                try lineGeom.colors.withUnsafeBytes { col in
                    guard let colBuf = device.makeBuffer(bytes: col.baseAddress!, length: col.count) else {
                        throw RenderError.metalSetup
                    }
                    enc.setRenderPipelineState(orbitPipeline)
                    enc.setVertexBuffer(posBuf, offset: 0, index: 0)   // packed_float2 逻辑坐标
                    enc.setVertexBuffer(colBuf, offset: 0, index: 1)    // packed_float4 RGBA
                    uniforms.withUnsafeBufferPointer { u in
                        enc.setVertexBytes(u.baseAddress!, length: u.count, index: 2)   // 同一 Uniforms 布局
                    }
                    enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: lineGeom.positions.count)
                }
            }
        }

        // ---- 趟 C 带点：小行星 + 柯伊伯合并为一个点精灵数组（混合开） ----
        let belt = Self.beltVertices(snapshot: snapshot)
        if !belt.isEmpty {
            try belt.withUnsafeBytes { raw in
                guard let buf = device.makeBuffer(bytes: raw.baseAddress!, length: raw.count) else {
                    throw RenderError.metalSetup
                }
                enc.setRenderPipelineState(beltPipeline)
                enc.setVertexBuffer(buf, offset: 0, index: 0)   // packed_float4 (x,y,size,alpha)
                uniforms.withUnsafeBufferPointer { u in
                    enc.setVertexBytes(u.baseAddress!, length: u.count, index: 1)
                }
                enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: belt.count)
            }
        }

        // ---- 趟 A″ 行星：循环（含环/云/大气），混合开（压在背景/轨道线/带点之上） ----
        enc.setRenderPipelineState(planetsPipeline)
        uniforms.withUnsafeBufferPointer { buf in
            enc.setFragmentBytes(buf.baseAddress!, length: buf.count, index: 0)
        }
        enc.setFragmentTexture(planetArray, index: 0)
        enc.setFragmentTexture(ringTexture, index: 1)
        enc.setFragmentSamplerState(sampler, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

        enc.endEncoding()
        return cmd
    }

    /// encode + commit + 等待完成（离屏同步路径：renderOffscreen / 测试用，签名保持不变）。
    public func render(snapshot: SceneSnapshot, to target: MTLTexture) throws {
        let cmd = try encode(snapshot: snapshot, to: target)
        cmd.commit()
        cmd.waitUntilCompleted()
    }

    // MARK: - 几何展开

    /// OrbitLine 折线 → 独立线段顶点对（`.line` 原语：每 2 顶点一段，全部轨道合并一次 draw call）。
    /// N 点折线 → N−1 段 → 2(N−1) 顶点，两个端点各带该线颜色。
    static func orbitGeometry(orbits: [OrbitLine])
        -> (positions: [SIMD2<Float>], colors: [SIMD4<Float>]) {
        var positions: [SIMD2<Float>] = []
        var colors: [SIMD4<Float>] = []
        let totalVerts = orbits.reduce(0) { $0 + max($1.points.count - 1, 0) * 2 }
        positions.reserveCapacity(totalVerts)
        colors.reserveCapacity(totalVerts)
        for line in orbits where line.points.count >= 2 {
            let c = SIMD4<Float>(Float(line.color.r), Float(line.color.g),
                                 Float(line.color.b), Float(line.color.a))
            for i in 0..<(line.points.count - 1) {
                let a = line.points[i], b = line.points[i + 1]
                positions.append(SIMD2<Float>(Float(a.x), Float(a.y)))
                positions.append(SIMD2<Float>(Float(b.x), Float(b.y)))
                colors.append(c)
                colors.append(c)
            }
        }
        return (positions, colors)
    }

    /// 带点 → (x, y, size, alpha) 点精灵数组：小行星 + 柯伊伯合并一趟（颜色固定由 shader 给出，
    /// alpha 0.55/0.4 经 w 分量传入作为点 alpha）
    static func beltVertices(snapshot: SceneSnapshot) -> [SIMD4<Float>] {
        var pts: [SIMD4<Float>] = []
        pts.reserveCapacity(snapshot.asteroidPoints.count + snapshot.kuiperPoints.count)
        for p in snapshot.asteroidPoints + snapshot.kuiperPoints {
            pts.append(SIMD4<Float>(Float(p.x), Float(p.y), Float(p.size), Float(p.alpha)))
        }
        return pts
    }

    // MARK: - Uniforms

    /// 打包 896 字节 uniform（顶层含数组无内联保证 → 手工按 MSLayout 偏移逐段写入）
    func makeUniforms(snapshot: SceneSnapshot, width: Int, height: Int) -> [UInt8] {
        MSLayout.verify()
        var w = ByteWriter(capacity: MSLayout.totalBytes)

        // res + planetCount + _pad
        w.append(SIMD2<Float>(Float(width), Float(height)))
        let sun = snapshot.bodies.first { $0.kind == .sun }
        let sunCenter = SIMD2<Float>(Float(sun?.center.x ?? 0), Float(sun?.center.y ?? 0))
        // 按 center.y 升序（远→近：屏幕 y 小 = 远侧先画）。遮挡由绘制顺序保证——行星趟内
        // 逐行星 over 合成，球盘 alpha=1 直接替换先画者，近侧（y 大）始终压在远侧之上。
        // （卫星"随母行星后画"的旧序已被统一排序取代：卫星在母行星后方（y 更小）时被母行星覆盖。）
        let bodies = snapshot.bodies
            .filter { $0.kind != .sun }   // 太阳单独走 sunCenter/sunRadius
            .sorted { $0.center.y < $1.center.y }
        let count = min(bodies.count, MSLayout.maxPlanets)        // 超过 26 截断
        w.append(UInt32(count))
        w.append(UInt32(0))

        // planets[26]
        for i in 0..<MSLayout.maxPlanets {
            if i < count {
                let b = bodies[i]
                let center = SIMD2<Float>(Float(b.center.x), Float(b.center.y))
                // 指向太阳的单位向量（屏幕平面）
                let toSun = sunCenter - center
                let len = (toSun.x * toSun.x + toSun.y * toSun.y).squareRoot()
                let lightDir = len > 1e-6 ? SIMD2<Float>(toSun.x / len, toSun.y / len) : SIMD2<Float>(1, 0)
                var flags: Float = 0
                if b.atmosphere { flags += 1 }
                if b.clouds { flags += 2 }
                if b.ring { flags += 4 }
                w.append(MSPlanetUniform(center: center, radius: Float(b.radius),
                                         texIndex: Float(b.texIndex), flags: flags,
                                         rotation: Float(b.rotation), lightDir: lightDir))
            } else {
                w.append(MSPlanetUniform())   // 补零到定长 26
            }
        }

        // comet：彗尾反太阳方向（= normalize(彗星位矢)），长度 ∝ 1/r²（spec §2.3）；无彗星 → z = 0
        var comet = SIMD4<Float>(0, 0, 0, 0)
        var cometDir = SIMD2<Float>(0, 0)
        if let c = snapshot.bodies.first(where: { $0.kind == .comet }) {
            let center = SIMD2<Float>(Float(c.center.x), Float(c.center.y))
            let rel = center - sunCenter
            let d2 = max(rel.x * rel.x + rel.y * rel.y, 1)
            let tail = min(150_000.0 / d2, 200.0)   // 逻辑 px：近日点长尾、远距不可见
            comet = SIMD4<Float>(center.x, center.y, Float(tail), 0)
            let len = (rel.x * rel.x + rel.y * rel.y).squareRoot()
            cometDir = len > 1e-6 ? SIMD2<Float>(rel.x / len, rel.y / len) : SIMD2<Float>(1, 0)
        }
        w.append(comet)
        w.append(cometDir)

        // sunRadius + _pad2 + sunCenter + milkyAngle + _pad3
        w.append(Float(sun?.radius ?? 13))
        w.append(Float(0))
        w.append(sunCenter)
        w.append(Float(Self.milkyAngle))
        w.append(Float(0))

        precondition(w.bytes.count == MSLayout.totalBytes, "uniform 打包长度漂移")
        return w.bytes
    }

    // MARK: - 读回与统计

    /// 离散 GPU（managed 存储）读回前需 GPU→CPU 同步；统一内存（shared）免同步
    private func synchronizeForReadback(_ tex: MTLTexture) throws {
        guard tex.storageMode == .managed else { return }
        guard let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeBlitCommandEncoder() else { throw RenderError.metalSetup }
        enc.synchronize(resource: tex)
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
    }

    public func pixelStats(_ tex: MTLTexture) throws -> PixelStats {
        try synchronizeForReadback(tex)
        let w = tex.width, h = tex.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        data.withUnsafeMutableBytes {
            tex.getBytes($0.baseAddress!, bytesPerRow: w * 4,
                         from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        }
        var lit = 0
        var sum = 0.0
        var maxV = 0.0
        for i in stride(from: 0, to: data.count, by: 4) {
            let v = (Double(data[i]) + Double(data[i + 1]) + Double(data[i + 2])) / 765.0
            sum += v
            if v > 0.05 { lit += 1 }
            maxV = max(maxV, v)
        }
        let n = Double(w * h)
        return PixelStats(litFraction: Double(lit) / n, meanBrightness: sum / n, maxBrightness: maxV)
    }

    /// 单像素读回（Task 11 区域断言用）
    public func readPixel(_ tex: MTLTexture, x: Int, y: Int) throws -> (Double, Double, Double) {
        precondition(x >= 0 && x < tex.width && y >= 0 && y < tex.height, "readPixel 越界")
        try synchronizeForReadback(tex)
        var px = [UInt8](repeating: 0, count: 4)
        px.withUnsafeMutableBytes {
            tex.getBytes($0.baseAddress!, bytesPerRow: 4,
                         from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
        }
        return (Double(px[0]) / 255, Double(px[1]) / 255, Double(px[2]) / 255)
    }

    /// 全帧 RGBA8 读回（golden 基线比对用）。managed 存储先 blit 同步（shared 免同步）。
    public func readAllPixels(_ tex: MTLTexture) throws -> [UInt8] {
        try synchronizeForReadback(tex)
        let w = tex.width, h = tex.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        data.withUnsafeMutableBytes {
            tex.getBytes($0.baseAddress!, bytesPerRow: w * 4,
                         from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        }
        return data
    }

    /// 纹理写盘为 PNG（golden 基线生成）。
    /// 行序天然对齐：Metal 渲染目标原点在左上（getBytes 行 0 = 画面顶行），
    /// PNG 行序同为顶行在前——无需翻转（"PNG 在左下"是 CGContext/OpenGL 坐标系的误解，
    /// 已由 CG 探针实验与 TextureLoader 链路双重验证）。
    public func savePNG(_ tex: MTLTexture, to url: URL) throws {
        let w = tex.width, h = tex.height
        let pix = try readAllPixels(tex)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let prov = CGDataProvider(data: NSData(bytes: pix, length: pix.count)),
              let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                                bytesPerRow: w * 4, space: cs,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
        else { throw RenderError.textureDecode }
        CGImageDestinationAddImage(dest, img, nil)
        guard CGImageDestinationFinalize(dest) else { throw RenderError.textureDecode }
    }

    // MARK: - Mipmap

    /// blit 生成 mipmap（一次性）。
    /// synchronize(resource:) 语义是 GPU→CPU 回读同步（离散 GPU managed 存储，见 synchronizeForReadback）；
    /// 纹理 CPU 上传（replaceRegion）本身无需手动同步。
    private static func generateMipmaps(_ tex: MTLTexture, on queue: MTLCommandQueue) throws {
        guard let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeBlitCommandEncoder() else { throw RenderError.metalSetup }
        enc.generateMipmaps(for: tex)
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
    }
}
