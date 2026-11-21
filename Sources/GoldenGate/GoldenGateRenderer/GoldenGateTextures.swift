import Foundation
import Metal
import CoreGraphics

/// 金门日落 ASTC 6×6 PBR 贴图集加载器。
/// 每张贴图 7 级 mip 预编码（1024 → 16），文件已剥除 16 字节 astc 头（块数据裸排布）。
/// RGBA 语义：
///   gg_rock_albedo     : RGB 反照率 + A 粗糙度
///   gg_rock_normal     : RGB 切线法线（线性编码）+ A 环境光遮蔽
///   gg_concrete_albedo : RGB 反照率 + A 粗糙度
///   gg_foam_lace       : R 浪核 G 网丝 B 气泡 A 密度
enum GoldenGateTextures {
    static let textureNames = [
        "gg_rock_albedo",
        "gg_rock_normal",
        "gg_cobble_albedo",
        "gg_cobble_normal",
        "gg_concrete_albedo",
        "gg_foam_lace",
    ]
    static let texSize = 1024
    static let mipLevels = 7
    static let block = 6

    static func loadAll(device: MTLDevice, bundle: Bundle) throws -> [String: MTLTexture] {
        guard device.supportsFamily(.apple1) else {
            throw GGRenderError.unsupported("ASTC 6×6 需 Apple GPU 家族")
        }
        var result: [String: MTLTexture] = [:]
        for name in textureNames {
            result[name] = try loadTexture(name: name, device: device, bundle: bundle)
        }
        return result
    }

    static func loadTexture(name: String, device: MTLDevice, bundle: Bundle) throws -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .astc_6x6_ldr, width: texSize, height: texSize, mipmapped: true)
        desc.usage = .shaderRead
        desc.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let tex = device.makeTexture(descriptor: desc) else { throw GGRenderError.metalSetup }
        for level in 0..<mipLevels {
            let w = max(texSize >> level, 1)
            let h = max(texSize >> level, 1)
            let bw = (w + block - 1) / block
            let bh = (h + block - 1) / block
            guard let url = bundle.url(forResource: "\(name)_mip\(level)", withExtension: "astc") else {
                throw GGRenderError.missing("缺贴图 \(name)_mip\(level).astc")
            }
            let data = try Data(contentsOf: url)
            guard data.count == bw * bh * 16 else {
                throw GGRenderError.missing("\(name)_mip\(level) 字节数 \(data.count) ≠ \(bw * bh * 16)")
            }
            data.withUnsafeBytes { raw in
                tex.replace(
                    region: MTLRegionMake2D(0, 0, w, h),
                    mipmapLevel: level, slice: 0,
                    withBytes: raw.baseAddress!,
                    bytesPerRow: bw * 16,
                    bytesPerImage: bw * bh * 16
                )
            }
        }
        return tex
    }
}

enum GGRenderError: Error, LocalizedError {
    case missing(String)
    case metalSetup
    case unsupported(String)
    case pipeline(String)

    var errorDescription: String? {
        switch self {
        case .missing(let what): return what
        case .metalSetup: return "Metal 对象创建失败"
        case .unsupported(let why): return "不支持的渲染环境: \(why)"
        case .pipeline(let why): return "管线创建失败: \(why)"
        }
    }
}
