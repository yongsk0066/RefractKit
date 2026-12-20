// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Loupe",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "RefractKit", path: "../..")],
    targets: [
        .target(name: "LoupeWindow", dependencies: [.product(name: "RefractKit", package: "RefractKit")]),
        .executableTarget(name: "StaticLoupe", dependencies: [
            "LoupeWindow", .product(name: "RefractKit", package: "RefractKit")
        ]),
        .executableTarget(name: "FieldLoupe", dependencies: [
            "LoupeWindow", .product(name: "RefractKit", package: "RefractKit")
        ]),
        .executableTarget(name: "MetalLoupe", dependencies: [
            "LoupeWindow", .product(name: "RefractKit", package: "RefractKit"),
            .product(name: "RefractKitMetal", package: "RefractKit")
        ], resources: [.copy("Loupe.metal")])
    ],
    swiftLanguageModes: [.v6]
)
