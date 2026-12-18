// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AIRoster",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AIRoster", targets: ["AIRoster"]),
        .library(name: "AIRosterCore", targets: ["AIRosterCore"]),
    ],
    targets: [
        .target(name: "AIRosterCore"),
        .executableTarget(
            name: "AIRoster",
            dependencies: ["AIRosterCore"],
            resources: [.copy("Assets")]
        ),
        .testTarget(name: "AIRosterCoreTests", dependencies: ["AIRosterCore"]),
    ]
)
