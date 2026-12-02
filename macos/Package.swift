// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenTM",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "OpenTMClient",
            targets: ["OpenTMClient"]
        ),
        .executable(
            name: "OpenTMApp",
            targets: ["OpenTMApp"]
        )
    ],
    targets: [
        .target(
            name: "OpenTMClient",
            path: "Sources/OpenTMClient"
        ),
        .executableTarget(
            name: "OpenTMApp",
            dependencies: ["OpenTMClient"],
            path: "Sources/OpenTMApp"
        ),
        .testTarget(
            name: "OpenTMClientTests",
            dependencies: ["OpenTMClient"],
            path: "Tests/OpenTMClientTests"
        )
    ]
)
