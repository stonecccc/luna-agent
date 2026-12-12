// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LunaCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .watchOS(.v10),
    ],
    products: [
        .library(
            name: "LunaConnectKit",
            targets: ["LunaConnectKit"]
        ),
        .library(
            name: "LunaWatchCore",
            targets: ["LunaWatchCore"]
        ),
        .library(
            name: "LunaCore",
            targets: ["LunaCore"]
        ),
    ],
    targets: [
        .target(
            name: "LunaConnectKit",
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .target(
            name: "LunaWatchCore",
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .target(
            name: "LunaCore",
            dependencies: ["LunaConnectKit", "LunaWatchCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .testTarget(
            name: "LunaCoreTests",
            dependencies: ["LunaCore", "LunaConnectKit"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
