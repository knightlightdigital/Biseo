// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Biseo",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "BiseoCore", targets: ["BiseoCore"]),
        .executable(name: "Biseo", targets: ["Biseo"])
    ],
    targets: [
        .target(
            name: "BiseoCore",
            path: "Sources/BiseoCore",
            resources: [
                .copy("Resources/Themes")
            ]
        ),
        .executableTarget(
            name: "Biseo",
            dependencies: ["BiseoCore"],
            path: "Sources/Biseo",
            resources: [
                .copy("Resources/biseo_icon.png")
            ]
        ),
        .testTarget(
            name: "BiseoCoreTests",
            dependencies: ["BiseoCore"],
            path: "Tests/BiseoCoreTests"
        )
    ]
)
