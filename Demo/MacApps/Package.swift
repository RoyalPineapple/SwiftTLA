// swift-tools-version: 5.9

import Foundation
import PackageDescription

// What needs a Mac: the demo apps, the adapters for Apple's frameworks and the tests that use them.
// The models these apps run, and their checks, are in ../Models, which builds on Linux too.

// SwiftPM executables need an embedded usage description when macOS asks for access.
func privacyInfo(_ directory: String) -> [LinkerSetting] {
    let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Resources/\(directory)/Info.plist").path
    return [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                          "-Xlinker", "__info_plist", "-Xlinker", path])]
}

let models = "DemoModels"

let package = Package(
    name: "MacApps",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BluetoothCentral", targets: ["BluetoothCentral"]),
        .executable(name: "accessory-reset-demo", targets: ["AccessoryResetDemo"]),
        .executable(name: "bluetooth-demo", targets: ["BluetoothDemo"]),
        .executable(name: "bluetooth-cli", targets: ["BluetoothCLI"]),
        .executable(name: "av-pipeline-demo", targets: ["AVPipelineDemo"]),
        .executable(name: "ticket-office-demo", targets: ["TicketOfficeDemo"]),
        .executable(name: "sorted-merge-demo", targets: ["SortedMergeDemo"]),
        .executable(name: "sort-visualizer", targets: ["SortVisualizer"])
    ],
    dependencies: [
        .package(name: "SwiftTLA", path: "../.."),
        .package(name: models, path: "../Models")
    ],
    targets: [
        // The CoreBluetooth adapters that the window and the command-line scanner share.
        .target(
            name: "BluetoothCentral",
            dependencies: [
                .product(name: "Bluetooth", package: models),
                .product(name: "SwiftTLA", package: "SwiftTLA")
            ]
        ),
        .executableTarget(
            name: "AccessoryResetDemo",
            dependencies: [.product(name: "AccessoryReset", package: models)]
        ),
        .executableTarget(
            name: "SortVisualizer",
            dependencies: [.product(name: "SortAlgorithms", package: models)]
        ),
        .executableTarget(
            name: "BluetoothDemo",
            dependencies: ["BluetoothCentral", .product(name: "Bluetooth", package: models)],
            linkerSettings: privacyInfo("Bluetooth")
        ),
        .executableTarget(
            name: "BluetoothCLI",
            dependencies: [
                "BluetoothCentral", .product(name: "Bluetooth", package: models),
                .product(name: "SwiftTLA", package: "SwiftTLA")
            ],
            linkerSettings: privacyInfo("Bluetooth")
        ),
        .executableTarget(
            name: "AVPipelineDemo",
            dependencies: [
                .product(name: "AVPipeline", package: models),
                .product(name: "SwiftTLA", package: "SwiftTLA")
            ],
            linkerSettings: privacyInfo("AVPipeline")
        ),
        .executableTarget(
            name: "SortedMergeDemo",
            dependencies: [.product(name: "MergeAlgorithm", package: models)]
        ),
        .executableTarget(
            name: "TicketOfficeDemo",
            dependencies: [.product(name: "TicketBooking", package: models)]
        ),
        .testTarget(
            name: "MacAppsTests",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "AVPipeline", package: models),
                .product(name: "Bluetooth", package: models),
                "BluetoothCentral", "AVPipelineDemo", "SortVisualizer"
            ]
        )
    ]
)
