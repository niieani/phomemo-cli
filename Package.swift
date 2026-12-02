// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PhomemoPrinter",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "phomemo-printer", targets: ["PhomemoCLI"]),
        .executable(name: "PhomemoPrinterApp", targets: ["PhomemoPrinterApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.6.0")
    ],
    targets: [
        // Rendering, ESC/POS encoding, printer status protocol and the shared job model.
        .target(
            name: "PhomemoCore",
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        // IOBluetooth RFCOMM implementation of `LabelPrinter`.
        .target(
            name: "PhomemoBluetooth",
            dependencies: ["PhomemoCore"],
            linkerSettings: [.linkedFramework("IOBluetooth"), .linkedFramework("CoreBluetooth")]
        ),
        // Unix socket protocol, client, server and job queue of the print service.
        .target(
            name: "PhomemoService",
            dependencies: ["PhomemoCore"]
        ),
        .executableTarget(
            name: "PhomemoCLI",
            dependencies: [
                "PhomemoCore",
                "PhomemoBluetooth",
                "PhomemoService",
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ]
        ),
        // Main executable of Phomemo Printer.app: login item registration and the service.
        .executableTarget(
            name: "PhomemoPrinterApp",
            dependencies: ["PhomemoCore", "PhomemoBluetooth", "PhomemoService"],
            linkerSettings: [.linkedFramework("ServiceManagement")]
        ),
        .testTarget(
            name: "PhomemoCoreTests",
            dependencies: ["PhomemoCore"],
            resources: [.process("Fixtures")]
        ),
        .testTarget(
            name: "PhomemoServiceTests",
            dependencies: ["PhomemoCore", "PhomemoService"]
        )
    ]
)
