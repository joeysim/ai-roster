// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AIUsage",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AIUsage", targets: ["AIUsage"]),
        .library(name: "AIUsageCore", targets: ["AIUsageCore"]),
    ],
    targets: [
        .target(name: "AIUsageCore"),
        .executableTarget(
            name: "AIUsage",
            dependencies: ["AIUsageCore"],
            resources: [.copy("Assets")]
        ),
        .testTarget(name: "AIUsageCoreTests", dependencies: ["AIUsageCore"]),
    ]
)
