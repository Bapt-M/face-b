// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FaceB",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "FaceBApp", targets: ["FaceBApp"])
    ],
    targets: [
        .target(name: "FaceBCore"),
        .target(name: "NowPlaying", dependencies: ["FaceBCore"], resources: [.copy("Resources")]),
        .target(name: "RoomKit", dependencies: ["FaceBCore"], resources: [.copy("Resources")]),
        .target(name: "Editor", dependencies: ["FaceBCore", "RoomKit"]),
        .target(name: "DesktopShell", dependencies: ["FaceBCore"]),
        .executableTarget(
            name: "FaceBApp",
            dependencies: ["FaceBCore", "NowPlaying", "RoomKit", "Editor", "DesktopShell"]
        ),
        .testTarget(name: "FaceBCoreTests", dependencies: ["FaceBCore"]),
        .testTarget(name: "NowPlayingTests", dependencies: ["NowPlaying", "FaceBCore"]),
        .testTarget(name: "RoomKitTests", dependencies: ["RoomKit", "FaceBCore"]),
        .testTarget(name: "EditorTests", dependencies: ["Editor", "RoomKit", "FaceBCore"]),
        .testTarget(name: "DesktopShellTests", dependencies: ["DesktopShell", "FaceBCore"]),
    ]
)
