// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VoxoraCloudV2",
    platforms: [.iOS(.v18), .macOS(.v13)],
    products: [
        .library(name: "VoxoraDomain", targets: ["VoxoraDomain"]),
        .library(name: "VoxoraMedia", targets: ["VoxoraMedia"])
    ],
    targets: [
        .target(name: "VoxoraDomain"),
        .testTarget(name: "VoxoraDomainTests", dependencies: ["VoxoraDomain"]),
        .target(name: "VoxoraMedia"),
        .testTarget(name: "VoxoraMediaTests", dependencies: ["VoxoraMedia"], resources: [.process("Fixtures")])
    ]
)
