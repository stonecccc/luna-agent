// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LunaCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .watchOS(.v10)
    ],
    products: [
        .library(
            name: "LunaCore",
            targets: ["LunaCore"]
        )
    ],
    targets: [
        .target(
            name: "LunaCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "LunaCoreTests",
            dependencies: ["LunaCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
