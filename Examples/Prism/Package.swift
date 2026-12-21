// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Prism",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "RefractKit", path: "../..")],
    targets: [
        .executableTarget(
            name: "Prism",
            dependencies: [
                .product(name: "RefractKit", package: "RefractKit"),
                .product(name: "RefractKitMetal", package: "RefractKit")
            ],
            resources: [.copy("Ridge.metal")]
        ),
        .testTarget(name: "PrismTests", dependencies: [
            "Prism", .product(name: "RefractKit", package: "RefractKit")
        ])
    ],
    swiftLanguageModes: [.v6]
)
