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
        .executableTarget(
            name: "SolarWallpaperApp",
            dependencies: ["EphemerisKit", "SceneMapper", "WallpaperRenderer"],
            path: "Sources/SolarWallpaperApp"
        ),
        .testTarget(name: "EphemerisKitTests", dependencies: ["EphemerisKit"]),
        .testTarget(name: "SceneMapperTests", dependencies: ["SceneMapper"]),
        .testTarget(name: "WallpaperRendererTests", dependencies: ["WallpaperRenderer"],
                    resources: [.process("Fixtures")]),
    ]
)
