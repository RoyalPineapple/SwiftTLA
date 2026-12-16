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
    name: "ApplePlatformExamples",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AccessoryReset", targets: ["AccessoryReset"]),
        .library(name: "Bluetooth", targets: ["Bluetooth"]),
        .library(name: "AVPipeline", targets: ["AVPipeline"]),
        .library(name: "TicketOfficeCheckCommand", targets: ["TicketOfficeCheckCommand"]),
        .library(name: "TicketBooking", targets: ["TicketBooking"]),
        .library(name: "MergeAlgorithm", targets: ["MergeAlgorithm"]),
        .library(name: "SortAlgorithms", targets: ["SortAlgorithms"]),
        .executable(name: "accessory-reset-example", targets: ["AccessoryResetExample"]),
        .executable(name: "bluetooth-example", targets: ["BluetoothExample"]),
        .executable(name: "bluetooth-cli", targets: ["BluetoothCLI"]),
        .executable(name: "av-pipeline-example", targets: ["AVPipelineExample"]),
        .executable(name: "ticket-office-example", targets: ["TicketOfficeExample"]),
        .executable(name: "ticket-office-build-check", targets: ["TicketOfficeBuildCheck"]),
        .executable(name: "sorted-merge-example", targets: ["SortedMergeExample"]),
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
            ]
        ),
        .target(
            name: "Bluetooth",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ]
        ),
        .target(
            name: "AVPipeline",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ]
        ),
        .target(
            name: "TicketBooking",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ]
        ),
        .target(
            name: "MergeAlgorithm",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ]
        ),
        .target(
            name: "SortAlgorithms",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ]
        ),
        .executableTarget(
            name: "AccessoryResetExample",
            dependencies: ["AccessoryReset"]
        ),
        .executableTarget(
            name: "SortVisualizer",
            dependencies: ["SortAlgorithms"]
        ),
        .executableTarget(
            name: "BluetoothExample",
            dependencies: ["Bluetooth"],
            linkerSettings: privacyInfo("Bluetooth")
        ),
        .executableTarget(
            name: "BluetoothCLI",
            dependencies: ["Bluetooth"],
            linkerSettings: privacyInfo("Bluetooth")
        ),
        .executableTarget(
            name: "AVPipelineExample",
            dependencies: ["AVPipeline"],
            linkerSettings: privacyInfo("AVPipeline")
        ),
        .executableTarget(
            name: "SortedMergeExample",
            dependencies: ["MergeAlgorithm"]
        ),
        .executableTarget(
            name: "TicketOfficeExample",
            dependencies: ["TicketBooking"]
        ),
        .executableTarget(
            name: "TicketOfficeBuildCheck", dependencies: ["TicketOfficeCheckCommand"]
        ),
        .target(
            name: "TicketOfficeCheckCommand",
            dependencies: [
                "TicketBooking", .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLABuildChecks", package: "SwiftTLA")
            ]
        ),
        .testTarget(
            name: "ApplePlatformExamplesTests",
            dependencies: [
                .product(name: "SwiftTLABuildChecks", package: "SwiftTLA"),
                .product(name: "SwiftTLACompiler", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA"),
                "AccessoryReset", "Bluetooth", "AVPipeline", "AVPipelineExample", "MergeAlgorithm", "SortVisualizer", "TicketBooking"
            ]
        )
    ]
)
