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
    // 四趟入口：A′ 背景 / A″ 行星（由 wallpaper_fragment 拆分）/ B 轨道线 / C 带点
    #expect(lib.makeFunction(name: "wallpaper_vertex") != nil)
    #expect(lib.makeFunction(name: "background_fragment") != nil)
    #expect(lib.makeFunction(name: "planets_fragment") != nil)
    #expect(lib.makeFunction(name: "orbit_vertex") != nil)
    #expect(lib.makeFunction(name: "orbit_fragment") != nil)
    #expect(lib.makeFunction(name: "belt_vertex") != nil)
    #expect(lib.makeFunction(name: "belt_fragment") != nil)
}
