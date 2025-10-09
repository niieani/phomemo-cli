// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PhomemoPrinter",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "phomemo-printer",
            targets: ["PhomemoCLI"]
        )
    ],
    dependencies: [
        .package(
            url: "https://github.com/apple/swift-argument-parser.git",
            from: "1.3.0"
        ),
        .package(
            url: "https://github.com/apple/swift-testing.git",
            from: "0.9.0"
        )
    ],
    targets: [
        .target(
            name: "PhomemoCore",
            dependencies: [],
            linkerSettings: [
                .linkedFramework("IOBluetooth"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "PhomemoCLI",
            dependencies: [
                "PhomemoCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ]
        ),
        .testTarget(
            name: "PhomemoCoreTests",
            dependencies: [
                "PhomemoCore",
                .product(name: "Testing", package: "swift-testing")
            ],
            resources: [
                .process("Fixtures")
            ]
        )
    ]
)
