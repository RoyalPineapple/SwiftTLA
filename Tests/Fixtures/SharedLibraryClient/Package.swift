// swift-tools-version: 5.9

import CompilerPluginSupport
import PackageDescription

let package = Package(
    name: "SharedLibraryClient",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(name: "SwiftTLA", path: "../../.."),
        .package(url: "https://github.com/swiftlang/swift-syntax", exact: "602.0.0")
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
        .macro(name: "SharedPhasePlugin", dependencies: [
            "SharedPhaseLibrary",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAModelExpansion", package: "SwiftTLA"),
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
        ]),
        .testTarget(name: "SharedLibraryClientTests", dependencies: [
            "OtherPhaseLibrary",
            "SharedPhaseLibrary",
            "SharedPhasePlugin",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA"),
            .product(name: "SwiftTLACompiler", package: "SwiftTLA")
        ], plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")])
    ]
)
