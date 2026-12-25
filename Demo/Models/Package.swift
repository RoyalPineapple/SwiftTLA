// swift-tools-version: 5.9

import CompilerPluginSupport
import PackageDescription

// The demo models and their checks. Everything here builds and is tested on Linux as well as macOS.
// The apps, and the code that talks to Apple's frameworks, are in ../MacApps.
//
// Two SwiftUI views stay beside the models they show, because those models are internal to their module.
// They are compiled only where SwiftUI exists.
#if os(Linux) || os(Windows)
let accessoryResetViews = ["AccessoryResetDemoView.swift"]
let ticketBookingViews = ["TicketOfficeView.swift"]
#else
let accessoryResetViews: [String] = []
let ticketBookingViews: [String] = []
#endif

let package = Package(
    name: "DemoModels",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AccessoryReset", targets: ["AccessoryReset"]),
        .library(name: "Bluetooth", targets: ["Bluetooth"]),
        .library(name: "AVPipeline", targets: ["AVPipeline"]),
        .library(name: "TicketBooking", targets: ["TicketBooking"]),
        .library(name: "MergeAlgorithm", targets: ["MergeAlgorithm"]),
        .library(name: "SortAlgorithms", targets: ["SortAlgorithms"])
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
            exclude: accessoryResetViews,
            swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        ),
        .target(
            name: "Bluetooth",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ],
            swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        ),
        .target(
            name: "AVPipeline",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ],
            swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        ),
        .target(
            name: "TicketBooking",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ],
            exclude: ticketBookingViews,
            swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        ),
        .target(
            name: "MergeAlgorithm",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ],
            swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        ),
        .target(
            name: "SortAlgorithms",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ],
            swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        ),
        .testTarget(
            name: "DemoModelsTests",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA"),
                .product(name: "SwiftTLATesting", package: "SwiftTLA"),
                "AccessoryReset", "Bluetooth", "AVPipeline", "MergeAlgorithm", "TicketBooking"
            ],
            swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
            // SortedMergeDefectFixtures declares a model that a #check runs: the gate must record it.
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        )
    ]
)
