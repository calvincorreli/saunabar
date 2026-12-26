// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SaunaBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SaunaBarCore", targets: ["SaunaBarCore"]),
        .executable(name: "SaunaBar", targets: ["SaunaBar"]),
    ],
    targets: [
        .target(
            name: "SaunaBarCore",
            path: "Sources/SaunaBarCore"
        ),
        .executableTarget(
            name: "SaunaBar",
            dependencies: ["SaunaBarCore"],
            path: "Sources/SaunaBar"
        ),
        .testTarget(
            name: "SaunaBarTests",
            dependencies: ["SaunaBarCore"],
            path: "Tests/SaunaBarTests"
        ),
    ]
)
