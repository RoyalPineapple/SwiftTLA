// swift-tools-version: 5.9

import PackageDescription

#if os(Linux)
let excludedViews = ["CounterView.swift", "READMEClockView.swift"]
#else
let excludedViews: [String] = []
#endif

let swiftTLA: Package.Dependency
if let revision = Context.environment["SWIFTTLA_PACKAGE_REVISION"] {
    swiftTLA = .package(url: "https://github.com/RoyalPineapple/SwiftTLA.git", revision: revision)
} else {
    swiftTLA = .package(name: "SwiftTLA", path: "../../..")
}

let package = Package(
    name: "GeneratedMachineDocumentation",
    platforms: [.macOS(.v14)],
    dependencies: [swiftTLA],
    targets: [
        .target(
            name: "GeneratedMachineDocumentation",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ],
            exclude: excludedViews,
            swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        ),
        .testTarget(
            name: "GeneratedMachineDocumentationTests",
            dependencies: [
                "GeneratedMachineDocumentation",
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA"),
                .product(name: "SwiftTLATesting", package: "SwiftTLA")
            ],
            swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
            plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
        )
    ]
)
