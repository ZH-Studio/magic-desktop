import Metal
import CoreGraphics
import ImageIO
import Foundation

extension MTLDevice {
    /// 统一内存（Apple Silicon）：.shared 且 CPU/GPU 天然一致，免 blit synchronize；
    /// 离散 GPU：.managed + GPU 写后 CPU 读回前 blit synchronize（见 MetalRenderer.synchronizeForReadback）；
    /// 纹理 CPU 上传（replaceRegion）对 GPU 自动可见，无需手动同步
    var recommendedTextureStorage: MTLStorageMode { hasUnifiedMemory ? .shared : .managed }
}

enum TextureLoader {
    /// 行星数组：10 层 2K 等距柱状贴图，ASTC 6×6 压缩、mip 链离线预编码
    /// （Scripts/convert_textures.py：Lanczos+unsharp 逐级生成 → astcenc 编码 → 剥 16 字节头）。
    /// 层号约定：0 水星 1 金星 2 地球 3 地球云 4 火星 5 木星 6 土星 7 天王星 8 海王星 9 月球。
    /// mip 链预编码的意义：GPU box 滤波会把大红斑平均成对比度近零的色斑（spec §1），
    /// 换 CPU 锐化链后细节对比在 LOD 4-7（木星盘 ~LOD 4-5、小天体如月球至 ~7）保留。
    static let planetLayers = ["2k_mercury", "2k_venus_atmosphere", "2k_earth_daymap",
                               "2k_earth_clouds", "2k_mars", "2k_jupiter", "2k_saturn",
                               "2k_uranus", "2k_neptune", "2k_moon"]
    static let planetTexW = 2048, planetTexH = 1024   // 路线 2（回退）改 1536/768：全 mip 级 6 对齐
    static let planetMipLevels = 8                    // 到 16×8 级；更粗 LOD 永不被采样，GPU clamp
                                                       // 须与 Scripts/convert_textures.py 的 LEVELS 同步（改级数 = 重跑脚本 + 改此处）

    static func loadPlanetArray(device: MTLDevice, bundle: Bundle) throws -> MTLTexture {
        guard device.supportsFamily(.apple1) else {
            throw RenderError.unsupportedTarget("ASTC 6×6 需 Apple GPU（本机 GPU 不支持，rgba8 回退已随 v1.0.2 移除）")
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .astc_6x6_ldr, width: planetTexW, height: planetTexH, mipmapped: true)
        desc.textureType = .type2DArray
        desc.arrayLength = planetLayers.count
        desc.mipmapLevelCount = planetMipLevels
        desc.usage = .shaderRead               // mip 预编码，无需 blit 生成
        desc.storageMode = device.recommendedTextureStorage
        guard let tex = device.makeTexture(descriptor: desc) else { throw RenderError.metalSetup }
        for (layer, name) in planetLayers.enumerated() {
            for level in 0..<planetMipLevels {
                let w = max(planetTexW >> level, 1), h = max(planetTexH >> level, 1)
                let bw = (w + 5) / 6, bh = (h + 5) / 6        // 块数（ceil）；每块 16 字节
                guard let url = bundle.url(forResource: "\(name)_mip\(level)", withExtension: "astc") else {
                    throw RenderError.missing("缺贴图 \(name)_mip\(level).astc")
                }
                let data = try Data(contentsOf: url)
                precondition(data.count == bw * bh * 16,
                             "\(name) mip\(level) 字节数 \(data.count) ≠ \(bw * bh * 16)（脚本/加载器布局漂移）")
                data.withUnsafeBytes { raw in
                    tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: level, slice: layer,
                                withBytes: raw.baseAddress!, bytesPerRow: bw * 16,
                                bytesPerImage: bw * bh * 16)
                }
            }
        }
        return tex
    }

    static func loadRing(device: MTLDevice, bundle: Bundle) throws -> MTLTexture {
        let url = try bundle.url(forResource: "2k_saturn_ring", withExtension: "png").unwrap("缺环贴图")
        let img = try loadImage(url)
        return try toTexture(img, device: device)
    }

    static func loadImage(_ url: URL) throws -> CGImage {
        let src = try CGImageSourceCreateWithURL(url as CFURL, nil).unwrap("CGImageSource")
        guard let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw RenderError.textureDecode }
        return img
    }

    static func toTexture(_ img: CGImage, device: MTLDevice) throws -> MTLTexture {
        let w = img.width, h = img.height
        guard let ctx = makeContext(width: w, height: h) else { throw RenderError.textureDecode }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { throw RenderError.textureDecode }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        desc.usage = [.shaderRead, .shaderWrite]   // 环带在屏上强缩小，走 mipmap
        desc.storageMode = device.recommendedTextureStorage
        guard let tex = device.makeTexture(descriptor: desc) else { throw RenderError.metalSetup }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
                    withBytes: data, bytesPerRow: w * 4)
        return tex
    }

    private static func makeContext(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}

extension Optional {
    func unwrap(_ msg: String) throws -> Wrapped {
        guard let self else { throw RenderError.missing(msg) }
        return self
    }
}

enum RenderError: Error, LocalizedError {
    case missing(String)
    case noDevice
    case metalSetup
    case textureDecode
    case unsupportedTarget(String)

    /// localizedDescription 经由此描述直达用户（App 启动失败弹窗展示 MetalRenderer.lastInitError）
    var errorDescription: String? {
        switch self {
        case .missing(let what): return what   // "缺贴图 2k_mercury" 等资源缺失信息原样直达用户
        case .noDevice: return "Metal 设备或命令队列不可用（无 GPU / headless 环境）"
        case .metalSetup: return "Metal 对象创建失败（管线 / 采样器 / 纹理 / 命令缓冲）"
        case .textureDecode: return "图像资源解码失败（贴图文件损坏或不完整）"
        case .unsupportedTarget(let why): return "不支持的渲染目标：\(why)"
        }
    }
}
