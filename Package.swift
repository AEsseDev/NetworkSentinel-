// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NetworkSentinel",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "SentinelCore", targets: ["SentinelCore"]),
        .executable(name: "sentinel", targets: ["sentinel"]),
        .executable(name: "NetworkSentinelGUI", targets: ["NetworkSentinelGUI"])
    ],
    targets: [
        .target(name: "SentinelCore"),
        .executableTarget(
            name: "sentinel",
            dependencies: ["SentinelCore"]
        ),
        .executableTarget(
            name: "NetworkSentinelGUI",
            dependencies: ["SentinelCore"]
        ),
        .testTarget(
            name: "SentinelCoreTests",
            dependencies: ["SentinelCore"]
        )
    ]
)
