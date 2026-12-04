// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Apus",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Apus", targets: ["Apus"]),
    ],
    targets: [
        // UI を持たない部分。Foundation だけに依存し、テストはここに対して書く
        .target(name: "ApusCore"),
        .executableTarget(
            name: "Apus",
            dependencies: ["ApusCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ApusCoreTests",
            dependencies: ["ApusCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
