// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AirSIMCloudV2",
    platforms: [.iOS(.v18), .macOS(.v13)],
    products: [
        .library(name: "AirSIMDomain", targets: ["AirSIMDomain"]),
        .library(name: "AirSIMMedia", targets: ["AirSIMMedia"])
    ],
    targets: [
        .target(name: "AirSIMDomain"),
        .testTarget(name: "AirSIMDomainTests", dependencies: ["AirSIMDomain"]),
        .target(name: "AirSIMMedia"),
        .testTarget(name: "AirSIMMediaTests", dependencies: ["AirSIMMedia"], resources: [.process("Fixtures")])
    ]
)
