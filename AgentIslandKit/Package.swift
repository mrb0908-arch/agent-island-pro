// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AgentIslandKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AgentIslandKit", targets: ["AgentIslandKit"]),
    ],
    targets: [
        .target(
            name: "AgentIslandKit",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "AgentIslandKitTests",
            dependencies: ["AgentIslandKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
