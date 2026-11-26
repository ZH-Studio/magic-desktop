// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SolarWallpaper",
    platforms: [.macOS(.v13)],
    targets: [
        // MARK: - 公用壁纸基础设施层（与具体壁纸内容零耦合）
        .target(
            name: "WallpaperKit",
            dependencies: [],
            path: "Sources/WallpaperKit"
        ),

        // MARK: - 壁纸包 1：太阳系（独立目录层次 Sources/SolarSystem/）
        .target(
            name: "EphemerisKit",
            path: "Sources/SolarSystem/EphemerisKit"
        ),
        .target(
            name: "SceneMapper",
            dependencies: ["EphemerisKit"],
            path: "Sources/SolarSystem/SceneMapper"
        ),
        .target(
            name: "WallpaperRenderer",
            dependencies: ["SceneMapper"],
            path: "Sources/SolarSystem/WallpaperRenderer",
            resources: [.process("Resources/textures")]
        ),
        .target(
            name: "SolarSystemPlugin",
            dependencies: ["WallpaperKit", "SceneMapper", "WallpaperRenderer"],
            path: "Sources/SolarSystem/SolarSystemPlugin"
        ),

        // MARK: - 壁纸包 2：金门日落（独立目录层次 Sources/GoldenGate/）
        .target(
            name: "GoldenGateCore",
            dependencies: ["WallpaperKit"],
            path: "Sources/GoldenGate/GoldenGateCore"
        ),
        .target(
            name: "GoldenGateGeometry",
            dependencies: [],
            path: "Sources/GoldenGate/GoldenGateGeometry"
        ),
        .target(
            name: "GoldenGateRenderer",
            dependencies: ["GoldenGateCore", "GoldenGateGeometry"],
            path: "Sources/GoldenGate/GoldenGateRenderer",
            resources: [.process("Resources/textures")]
        ),
        .target(
            name: "GoldenGatePlugin",
            dependencies: ["WallpaperKit", "GoldenGateCore", "GoldenGateRenderer"],
            path: "Sources/GoldenGate/GoldenGatePlugin"
        ),

        // MARK: - 壁纸包 3：索诺玛天际（独立目录层次 Sources/SonomaHorizon/）
        .target(
            name: "SonomaHorizonCore",
            dependencies: ["WallpaperKit"],
            path: "Sources/SonomaHorizon/SonomaHorizonCore"
        ),
        .target(
            name: "SonomaHorizonGeometry",
            dependencies: [],
            path: "Sources/SonomaHorizon/SonomaHorizonGeometry"
        ),
        .target(
            name: "SonomaHorizonRenderer",
            dependencies: ["SonomaHorizonCore", "SonomaHorizonGeometry"],
            path: "Sources/SonomaHorizon/SonomaHorizonRenderer",
            resources: [.process("Resources/textures")]
        ),
        .target(
            name: "SonomaHorizonPlugin",
            dependencies: ["WallpaperKit", "SonomaHorizonCore", "SonomaHorizonRenderer"],
            path: "Sources/SonomaHorizon/SonomaHorizonPlugin"
        ),

        // MARK: - 系统屏保设置通道（PaperSaverKit，MIT）
        .target(
            name: "PaperSaverKit",
            dependencies: [],
            path: "Sources/PaperSaverKit"
        ),

        // MARK: - 双宿主壳层（仅依赖公用 WallpaperKit 与插件入口，与各壁纸内部模块完全解耦）
        .executableTarget(
            name: "SolarWallpaperApp",
            dependencies: ["WallpaperKit", "SolarSystemPlugin", "GoldenGatePlugin", "SonomaHorizonPlugin", "PaperSaverKit"],
            path: "Sources/SolarWallpaperApp"
        ),
        .target(
            name: "SolarSaver",
            dependencies: ["WallpaperKit", "SolarSystemPlugin", "GoldenGatePlugin", "SonomaHorizonPlugin"],
            path: "Sources/SolarSaver"
        ),

        // MARK: - 测试
        .testTarget(name: "WallpaperKitTests", dependencies: ["WallpaperKit", "SolarSystemPlugin"]),
        .testTarget(
            name: "GoldenGateTests",
            dependencies: ["GoldenGateCore", "GoldenGateGeometry", "GoldenGateRenderer", "GoldenGatePlugin"]
        ),
        .testTarget(
            name: "SonomaHorizonTests",
            dependencies: ["SonomaHorizonCore", "SonomaHorizonGeometry", "SonomaHorizonRenderer", "SonomaHorizonPlugin", "WallpaperKit"]
        ),
        .testTarget(name: "EphemerisKitTests", dependencies: ["EphemerisKit"]),
        .testTarget(name: "SceneMapperTests", dependencies: ["SceneMapper"]),
        .testTarget(
            name: "WallpaperRendererTests",
            dependencies: ["WallpaperRenderer"],
            resources: [.process("Fixtures")]
        ),
    ]
)
