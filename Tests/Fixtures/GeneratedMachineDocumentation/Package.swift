// swift-tools-version: 5.9

import PackageDescription

#if os(Linux)
let excludedViews = ["CounterView.swift", "READMEClockView.swift"]
#else
let excludedViews: [String] = []
#endif

let package = Package(
    name: "GeneratedMachineDocumentation",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "SwiftTLA", path: "../../..")],
    targets: [
        .target(
            name: "GeneratedMachineDocumentation",
            dependencies: [
                .product(name: "SwiftTLA", package: "SwiftTLA"),
                .product(name: "SwiftTLAMacros", package: "SwiftTLA")
            ],
            exclude: excludedViews
        ),
        .testTarget(
            name: "GeneratedMachineDocumentationTests",
            dependencies: ["GeneratedMachineDocumentation", .product(name: "SwiftTLANativeCompiler", package: "SwiftTLA")]
        )
    ]
)
