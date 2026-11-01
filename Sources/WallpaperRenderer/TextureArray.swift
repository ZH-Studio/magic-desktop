import Metal
import CoreGraphics
import ImageIO

extension MTLDevice {
    /// 统一内存（Apple Silicon）：.shared 且 CPU/GPU 天然一致，免 blit synchronize；
    /// 离散 GPU：.managed + GPU 写后 CPU 读回前 blit synchronize（见 MetalRenderer.synchronizeForReadback）；
    /// 纹理 CPU 上传（replaceRegion）对 GPU 自动可见，无需手动同步
    var recommendedTextureStorage: MTLStorageMode { hasUnifiedMemory ? .shared : .managed }
}

enum TextureLoader {
    /// 把 10 张等距柱状贴图装进一张 texture2d_array（每层 2048×1024）。
    /// 层号约定：0 水星 1 金星 2 地球 3 地球云 4 火星 5 木星 6 土星 7 天王星 8 海王星 9 月球
    static func loadPlanetArray(device: MTLDevice, bundle: Bundle) throws -> MTLTexture {
        let names = ["2k_mercury", "2k_venus_atmosphere", "2k_earth_daymap",
                     "2k_earth_clouds", "2k_mars", "2k_jupiter", "2k_saturn",
                     "2k_uranus", "2k_neptune", "2k_moon"]
        var cgImages: [CGImage] = []
        for n in names {
            let url = try bundle.url(forResource: n, withExtension: "jpg").unwrap("缺贴图 \(n)")
            cgImages.append(try loadImage(url))
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: 2048, height: 1024, mipmapped: true)
        desc.textureType = .type2DArray
        desc.arrayLength = cgImages.count
        desc.usage = [.shaderRead, .shaderWrite]   // blit generateMipmaps 需要
        desc.storageMode = device.recommendedTextureStorage
        guard let tex = device.makeTexture(descriptor: desc) else { throw RenderError.metalSetup }
        for (i, img) in cgImages.enumerated() {
            try blit(img, to: tex, layer: i)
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

    static func blit(_ img: CGImage, to tex: MTLTexture, layer: Int) throws {
        // 统一缩放到 2048×1024 后上传（源图本身即 2K 尺寸，等价 1:1 拷贝）
        let w = 2048, h = 1024
        guard let ctx = makeContext(width: w, height: h) else { throw RenderError.textureDecode }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { throw RenderError.textureDecode }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, slice: layer,
                    withBytes: data, bytesPerRow: w * 4, bytesPerImage: w * h * 4)
        // mipmap 不在此生成：renderer init 里用 blit encoder 统一生成一次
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
