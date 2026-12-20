// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RefractKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RefractKit", targets: ["RefractKit"]),
        .library(name: "RefractKitMetal", targets: ["RefractKitMetal"])
    ],
    targets: [
        .target(name: "RefractKit"),
        .target(name: "RefractKitMetal", dependencies: ["RefractKit"]),
        .testTarget(name: "RefractKitTests", dependencies: ["RefractKit"]),
        .testTarget(name: "RefractKitMetalTests", dependencies: ["RefractKit", "RefractKitMetal"])
    ],
    swiftLanguageModes: [.v6]
)
