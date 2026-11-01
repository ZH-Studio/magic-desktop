import Testing
import Metal
@testable import WallpaperRenderer

@Test func shaderLibraryCompiles() throws {
    // MSL 语法/布局断言门禁（独立于贴图加载，~0.2s）：
    // makeLibrary 时 static_assert/__builtin_offsetof 生效，函数入口存在性由 #expect 锁定
    guard let device = MTLCreateSystemDefaultDevice() else {
        Issue.record("Metal 设备不可用")
        return
    }
    let lib = try device.makeLibrary(source: ShaderSource.main, options: nil)
    #expect(lib.makeFunction(name: "wallpaper_fragment") != nil)
    #expect(lib.makeFunction(name: "wallpaper_vertex") != nil)
}
