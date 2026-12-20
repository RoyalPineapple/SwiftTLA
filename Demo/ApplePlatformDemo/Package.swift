// swift-tools-version: 5.9

import CompilerPluginSupport
import Foundation
import PackageDescription

// SwiftPM executables need an embedded usage description when macOS asks for access.
func privacyInfo(_ directory: String) -> [LinkerSetting] {
    let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Resources/\(directory)/Info.plist").path
    return [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                          "-Xlinker", "__info_plist", "-Xlinker", path])]
}

let package = Package(
    name: "ApplePlatformDemo",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AccessoryReset", targets: ["AccessoryReset"]),
        .library(name: "Bluetooth", targets: ["Bluetooth"]),
        .library(name: "AVPipeline", targets: ["AVPipeline"]),
        .library(name: "TicketBooking", targets: ["TicketBooking"]),
        .library(name: "MergeAlgorithm", targets: ["MergeAlgorithm"]),
        .library(name: "SortAlgorithms", targets: ["SortAlgorithms"]),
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
        .package(url: "https://github.com/swiftlang/swift-syntax", exact: "602.0.0")
    ],
    targets: [
        .target(name: "AccessoryPolicy", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLADeclarations", package: "SwiftTLA")
        ]),
        .macro(name: "AccessoryModelPlugin", dependencies: [
            "AccessoryPolicy",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAModelExpansion", package: "SwiftTLA"),
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
        ]),
        .target(
            name: "AccessoryReset",
            dependencies: [
                "AccessoryPolicy", "AccessoryModelPlugin",
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        ),
        .target(
            name: "Bluetooth",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        ),
        .target(
            name: "AVPipeline",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        ),
        .target(
            name: "TicketBooking",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        ),
        .target(
            name: "MergeAlgorithm",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        ),
        .target(
            name: "SortAlgorithms",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        ),
        .executableTarget(
            name: "AccessoryResetDemo",
            dependencies: ["AccessoryReset"]
        ),
        .executableTarget(
            name: "SortVisualizer",
            dependencies: ["SortAlgorithms"]
        ),
        .executableTarget(
            name: "BluetoothDemo",
            dependencies: ["Bluetooth"],
            linkerSettings: privacyInfo("Bluetooth")
        ),
        .executableTarget(
            name: "BluetoothCLI",
            dependencies: ["Bluetooth"],
            linkerSettings: privacyInfo("Bluetooth")
        ),
        .executableTarget(
            name: "AVPipelineDemo",
            dependencies: ["AVPipeline"],
            linkerSettings: privacyInfo("AVPipeline")
        ),
        .executableTarget(
            name: "SortedMergeDemo",
            dependencies: ["MergeAlgorithm"]
        ),
        .executableTarget(
            name: "TicketOfficeDemo",
            dependencies: ["TicketBooking"]
        ),
        .testTarget(
            name: "ApplePlatformDemoTests",
            dependencies: [
                .product(name: "SwiftTLACompiler", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA"),
                .product(name: "SwiftTLATesting", package: "SwiftTLA"),
                "AccessoryReset", "Bluetooth", "AVPipeline", "AVPipelineDemo", "MergeAlgorithm", "SortVisualizer", "TicketBooking"
            ]
        )
    ]
)
