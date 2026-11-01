import Metal
import SceneMapper
import simd
import Foundation

/// MSL `PlanetUniform` 的 Swift 镜像（布局由 MSLayout.verify() 断言，MSL 侧另有 static_assert 双向锁定）。
/// 字段顺序即内存顺序：center 0..8, radius 8..12, texIndex 12..16, flags 16..20,
/// pad0 20..24（显式补齐使 lightDir 8 字节对齐）, lightDir 24..32 → 恰 32 字节。
public struct MSPlanetUniform {
    var center: SIMD2<Float> = SIMD2<Float>()
    var radius: Float = 0
    var texIndex: Float = -1
    var flags: Float = 0          // bit0 大气 bit1 云 bit2 环
    var pad0: Float = 0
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
        precondition(MemoryLayout<MSPlanetUniform>.offset(of: \.pad0) == 20)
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

/// Metal 渲染器：单个全屏着色器趟（深空背景 + 太阳 + 行星循环 + 土星环 + 彗尾）。
/// 轨道线与带点是 Task 10 的 B/C 趟，本任务不画。
public final class MetalRenderer {
    public let device: MTLDevice
    public let queue: MTLCommandQueue
    /// rasterSampleCount 必须与渲染目标一致：离屏测试纹理 1x，MTKView（Task 12）4x → 两条管线
    let pipeline1x: MTLRenderPipelineState
    let pipeline4x: MTLRenderPipelineState
    let sampler: MTLSamplerState
    let planetArray: MTLTexture
    let ringTexture: MTLTexture

    /// 最近一次 init 失败原因（诊断用：MSL 编译诊断、贴图缺失等）
    public private(set) static var lastInitError: String?

    /// 银河带角（spec §2.4：-32° 斜穿画面）。p 空间（uv.x 已乘 aspect、y 向下）里带方向角 = -milkyAngle，
    /// 720×450（aspect 1.6）下屏幕角 -32° 折算 p 角 ≈ -21.3° → milkyAngle = +21.3°。Task 11 按真实像素断言微调。
    static let milkyAngle: Double = 21.3 * .pi / 180

    public init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            MetalRenderer.lastInitError = "Metal 设备或命令队列不可用（无 GPU / headless）"
            return nil
        }
        do {
            let stack = try Self.setup(device: device, queue: queue)
            // 类可失败 init 规则：存储属性赋值后不得再 return nil → 全部在 setup 成功后统一赋值
            self.device = device
            self.queue = queue
            self.pipeline1x = stack.pipeline1x
            self.pipeline4x = stack.pipeline4x
            self.sampler = stack.sampler
            self.planetArray = stack.planetArray
            self.ringTexture = stack.ringTexture
            MetalRenderer.lastInitError = nil   // 成功路径清空上次失败原因
        } catch {
            MetalRenderer.lastInitError = "\(error)"
            print("MetalRenderer init 失败: \(error)")
            return nil
        }
        #if DEBUG
        debugPrint("MSL/Swift uniform 布局: planet \(MemoryLayout<MSPlanetUniform>.stride)B ×\(MSLayout.maxPlanets) @\(MSLayout.planetsOffset), comet @\(MSLayout.cometOffset), total \(MSLayout.totalBytes)B")
        #endif
    }

    private static func setup(device: MTLDevice, queue: MTLCommandQueue) throws
        -> (pipeline1x: MTLRenderPipelineState, pipeline4x: MTLRenderPipelineState,
            sampler: MTLSamplerState, planetArray: MTLTexture, ringTexture: MTLTexture) {
        // throws 版 makeLibrary 抛出的 NSError 带 MSL 诊断行号（nil 返回值版本拿不到）
        let lib = try device.makeLibrary(source: ShaderSource.main, options: nil)
        let fn = try lib.makeFunction(name: "wallpaper_fragment").unwrap("缺少 wallpaper_fragment")
        let vfn = try lib.makeFunction(name: "wallpaper_vertex").unwrap("缺少 wallpaper_vertex")
        func pipelineDescriptor(sampleCount: Int) -> MTLRenderPipelineDescriptor {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = vfn
            d.fragmentFunction = fn
            d.colorAttachments[0].pixelFormat = .rgba8Unorm
            d.rasterSampleCount = sampleCount
            return d
        }
        let pipeline1x = try device.makeRenderPipelineState(descriptor: pipelineDescriptor(sampleCount: 1))
        let pipeline4x = try device.makeRenderPipelineState(descriptor: pipelineDescriptor(sampleCount: 4))

        let sdesc = MTLSamplerDescriptor()
        sdesc.minFilter = .linear
        sdesc.magFilter = .linear
        sdesc.mipFilter = .linear
        sdesc.sAddressMode = .repeat        // 经度环绕
        sdesc.tAddressMode = .clampToEdge   // 纬度夹边
        guard let smp = device.makeSamplerState(descriptor: sdesc) else { throw RenderError.metalSetup }

        let bundle = Bundle.module
        let planetArray = try TextureLoader.loadPlanetArray(device: device, bundle: bundle)
        try generateMipmaps(planetArray, on: queue)
        let ringTexture = try TextureLoader.loadRing(device: device, bundle: bundle)
        try generateMipmaps(ringTexture, on: queue)
        return (pipeline1x, pipeline4x, smp, planetArray, ringTexture)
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

    /// 编码 + 提交 + 等待完成（离屏同步用；Task 12 再抽出 encode-only 版本供 MTKView present 流程）
    public func render(snapshot: SceneSnapshot, to target: MTLTexture) throws {
        guard target.pixelFormat == .rgba8Unorm else {
            throw RenderError.unsupportedTarget("像素格式 \(target.pixelFormat.rawValue) 非 rgba8Unorm")
        }
        guard target.sampleCount == 1 || target.sampleCount == 4 else {
            throw RenderError.unsupportedTarget("sampleCount \(target.sampleCount) 非 1/4（无对应管线）")
        }
        guard let cmd = queue.makeCommandBuffer() else { throw RenderError.metalSetup }
        let rpass = MTLRenderPassDescriptor()
        rpass.colorAttachments[0].texture = target
        rpass.colorAttachments[0].loadAction = .clear
        rpass.colorAttachments[0].storeAction = .store
        rpass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpass) else { throw RenderError.metalSetup }
        enc.setRenderPipelineState(target.sampleCount == 4 ? pipeline4x : pipeline1x)
        let uniforms = makeUniforms(snapshot: snapshot, width: target.width, height: target.height)
        uniforms.withUnsafeBufferPointer { buf in
            enc.setFragmentBytes(buf.baseAddress!, length: buf.count, index: 0)
        }
        enc.setFragmentTexture(planetArray, index: 0)
        enc.setFragmentTexture(ringTexture, index: 1)
        enc.setFragmentSamplerState(sampler, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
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
        let bodies = snapshot.bodies.filter { $0.kind != .sun }   // 太阳单独走 sunCenter/sunRadius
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
                                         pad0: 0, lightDir: lightDir))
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
