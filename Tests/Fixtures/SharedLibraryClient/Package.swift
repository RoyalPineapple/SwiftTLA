// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "SharedLibraryClient",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(name: "SwiftTLA", path: "../../..")
    ],
    targets: [
        .target(name: "SharedPhaseLibrary", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLADeclarations", package: "SwiftTLA")
        ]),
        .target(name: "OtherPhaseLibrary", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLADeclarations", package: "SwiftTLA")
        ]),
        .testTarget(name: "SharedLibraryClientTests", dependencies: [
            "OtherPhaseLibrary",
            "SharedPhaseLibrary",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA")
        ], plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")])
    ]
)
