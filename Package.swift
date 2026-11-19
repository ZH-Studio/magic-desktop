// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SolarWallpaper",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "EphemerisKit"),
        .target(name: "SceneMapper", dependencies: ["EphemerisKit"]),
        .target(
            name: "WallpaperRenderer",
            dependencies: ["SceneMapper"],
            resources: [.process("Resources/textures")]
        ),
        // PaperSaverKit：macOS 14+ 的屏保/壁纸选择控制（改 com.apple.wallpaper 的
        // Index.plist 存储 + 重启 WallpaperAgent——26 上屏保选择的唯一真实通道，
        // ByHost moduleDict 已失效）。源码拷贝自 AerialScreensaver/PaperSaver（MIT，
        // 见目录内 LICENSE），语言模式随本包 Swift 5。
        .target(
            name: "PaperSaverKit",
            dependencies: [],
            path: "Sources/PaperSaverKit"
        ),
        .executableTarget(
            name: "SolarWallpaperApp",
            dependencies: ["SceneMapper", "WallpaperRenderer", "PaperSaverKit"],
            path: "Sources/SolarWallpaperApp"
        ),
        // 屏保壳：随 swift build/test 编译做类型检查；.saver bundle 由
        // Scripts/make-saver.sh 链接本 target 与三模块的对象文件产出（MH_BUNDLE）。
        // 本 target 无资源 → SwiftPM 不生成 Bundle.module accessor，
        // SolarSaverView.swift 里的自定义扩展（指向 .saver 主 bundle）不冲突。
        .target(
            name: "SolarSaver",
            dependencies: ["SceneMapper", "WallpaperRenderer"],
            path: "Sources/SolarSaver"
        ),
        .testTarget(name: "EphemerisKitTests", dependencies: ["EphemerisKit"]),
        .testTarget(name: "SceneMapperTests", dependencies: ["SceneMapper"]),
        .testTarget(name: "WallpaperRendererTests", dependencies: ["WallpaperRenderer"],
                    resources: [.process("Fixtures")]),
    ]
)
