import Foundation
import Metal

/// 索诺玛天际 ASTC 6×6 7 级 mip PBR 贴图集加载器（裸块数据，无 16 字节文件头）。
enum SonomaTextures {
    static let textureNames = [
        "sh_soil_grass_albedo",
        "sh_soil_grass_normal",
        "sh_foliage_clusters",
        "sh_cloud_fog_fbm",
        "sh_bark_wood",
    ]
    static let texSize = 1024
    static let mipLevels = 7
    static let block = 6

    static func loadAll(device: MTLDevice, bundle: Bundle) throws -> [String: MTLTexture] {
        guard device.supportsFamily(.apple1) else {
            throw SHRenderError.unsupported("ASTC 6×6 需 Apple Silicon GPU 家族")
        }
        var result: [String: MTLTexture] = [:]
        for name in textureNames {
            result[name] = try loadTexture(name: name, device: device, bundle: bundle)
        }
        return result
    }

    static func loadTexture(name: String, device: MTLDevice, bundle: Bundle) throws -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .astc_6x6_ldr,
            width: texSize,
            height: texSize,
            mipmapped: true
        )
        desc.usage = .shaderRead
        desc.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let tex = device.makeTexture(descriptor: desc) else {
            throw SHRenderError.metalSetup
        }
        for level in 0..<mipLevels {
            let w = max(texSize >> level, 1)
            let h = max(texSize >> level, 1)
            let bw = (w + block - 1) / block
            let bh = (h + block - 1) / block
            guard let url = bundle.url(forResource: "\(name)_mip\(level)", withExtension: "astc") else {
                throw SHRenderError.missing("缺少贴图 \(name)_mip\(level).astc")
            }
            let data = try Data(contentsOf: url)
            guard data.count == bw * bh * 16 else {
                throw SHRenderError.missing("\(name)_mip\(level) 字节数 \(data.count) != \(bw * bh * 16)")
            }
            data.withUnsafeBytes { raw in
                tex.replace(
                    region: MTLRegionMake2D(0, 0, w, h),
                    mipmapLevel: level,
                    slice: 0,
                    withBytes: raw.baseAddress!,
                    bytesPerRow: bw * 16,
                    bytesPerImage: bw * bh * 16
                )
            }
        }
        return tex
    }
}

public enum SHRenderError: Error, LocalizedError {
    case missing(String)
    case metalSetup
    case unsupported(String)
    case pipeline(String)

    public var errorDescription: String? {
        switch self {
        case .missing(let what): return what
        case .metalSetup: return "索诺玛 Metal 对象创建失败"
        case .unsupported(let why): return "不支持的渲染环境: \(why)"
        case .pipeline(let why): return "索诺玛着色管线创建失败: \(why)"
        }
    }
}
