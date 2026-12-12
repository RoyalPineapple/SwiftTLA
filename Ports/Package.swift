// swift-tools-version: 5.9
import Foundation
import CompilerPluginSupport
import PackageDescription

let settings: [SwiftSetting] = [.enableExperimentalFeature("StrictConcurrency")]

let package = Package(
    name: "Ports",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "tlc-validate", targets: ["tlc-validate"])],
    dependencies: [
        .package(name: "SwiftTLA", path: Context.environment["SWIFTTLA_PACKAGE_PATH"] ?? ".."),
        .package(url: "https://github.com/swiftlang/swift-syntax", from: "602.0.0")
    ],
    targets: [
        .target(name: "UpstreamFormalModules", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"), .product(name: "SwiftTLADeclarations", package: "SwiftTLA")
        ],
            path: "Sources/UpstreamPorts/KeyValueStore/Modules", swiftSettings: settings),
        .target(name: "GermanProtocolTypes", dependencies: [.product(name: "SwiftTLA", package: "SwiftTLA"), .product(name: "SwiftTLAMacros", package: "SwiftTLA")],
            swiftSettings: settings),
        .macro(name: "UpstreamModelPlugin", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"), .product(name: "SwiftTLAModelExpansion", package: "SwiftTLA"), "UpstreamFormalModules", "GermanProtocolTypes",
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
        ], path: "Plugins/UpstreamModelPlugin", swiftSettings: settings),
        .target(name: "UpstreamPorts", dependencies: [.product(name: "SwiftTLA", package: "SwiftTLA"), .product(name: "SwiftTLAMacros", package: "SwiftTLA"), "UpstreamFormalModules", "GermanProtocolTypes", "UpstreamModelPlugin"],
            path: "Sources/UpstreamPorts", exclude: ["KeyValueStore/Modules", "AGENTS.md"], swiftSettings: settings),
        .target(name: "PortRegistry", dependencies: [.product(name: "SwiftTLA", package: "SwiftTLA"), "UpstreamPorts", "UpstreamFormalModules", "GermanProtocolTypes",
            .product(name: "SwiftTLAStandardLibraries", package: "SwiftTLA"),
            .product(name: "SwiftTLAPortChecker", package: "SwiftTLA")]),
        .executableTarget(name: "tlc-validate", dependencies: ["PortRegistry",
            .product(name: "SwiftTLAPortChecker", package: "SwiftTLA")], path: "Sources/TLCValidate")
    ]
)
