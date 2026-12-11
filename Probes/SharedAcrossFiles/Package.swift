// swift-tools-version: 6.0
// Throwaway probes for the shared-across-files design. Not part of the product build.
import CompilerPluginSupport
import Foundation
import PackageDescription

// Tools 6.0: Swift 6 language mode, so strict concurrency is on (the root package enables it explicitly).
let settings: [SwiftSetting] = []
let syntax: [Target.Dependency] = [
    .product(name: "SwiftSyntax", package: "swift-syntax"),
    .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
    .product(name: "SwiftParser", package: "swift-syntax"),
    .product(name: "SwiftDiagnostics", package: "swift-syntax"),
    .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
]

let package = Package(
    name: "SharedAcrossFilesProbes",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/swiftlang/swift-syntax", from: "602.0.0")],
    targets: [
        // The stand-in for SwiftTLAPlugin: the library and shared-type macros, and a model macro that links nothing.
        .macro(name: "ProbeMacros", dependencies: syntax, swiftSettings: settings),
        // The stand-in for SwiftTLA + SwiftTLAMacros: macro declarations and the protocols they conform to.
        .target(name: "ProbeKit", dependencies: ["ProbeMacros"], swiftSettings: settings),
        // A separate Swift module that declares a library and two shared types (Option 1/3 + A).
        .target(name: "SharedFormal", dependencies: ["ProbeKit"], swiftSettings: settings),
        // A user's model plugin that LINKS SharedFormal, so expansion sees its meaning (design A).
        .macro(name: "AppModelPlugin", dependencies: ["SharedFormal"] + syntax, swiftSettings: settings),
        // Two models (abstract + refining) and a warehouse that call the library and use the shared types.
        .executableTarget(name: "App", dependencies: ["ProbeKit", "SharedFormal", "AppModelPlugin"], swiftSettings: settings),
        // Option 1 without linking: the model macro guesses a signature and Swift checks the guess.
        .executableTarget(name: "SignatureOnly", dependencies: ["ProbeKit", "SharedFormal"], swiftSettings: settings),
        // Can a macro write the author's model plugin? The plugin body is one `#TLAModelPlugin(...)` line.
        .target(name: "ProbeExpansion", dependencies: ["ProbeMacros"] + syntax, swiftSettings: settings),
        .macro(name: "GeneratedPlugin", dependencies: ["ProbeExpansion", "ProbeKit", "SharedFormal"] + syntax,
            swiftSettings: settings),
        .executableTarget(name: "GeneratedPluginApp", dependencies: ["GeneratedPlugin"], swiftSettings: settings),
        // One authored file for the library and its plugin: the plugin target reaches it through a symbolic link.
        .target(name: "OneFileLibrary", dependencies: ["ProbeKit"], swiftSettings: settings),
        .macro(name: "OneFilePlugin", dependencies: ["ProbeKit", "ProbeExpansion"] + syntax,
            swiftSettings: settings + [.define("TLA_MODEL_PLUGIN")]),
        .executableTarget(name: "OneFileApp", dependencies: ["OneFileLibrary", "OneFilePlugin"], swiftSettings: settings),
        // Option 2: a build-tool plugin that sees the target's and its dependencies' source files.
        .executableTarget(name: "SourceScanTool", swiftSettings: settings),
        .plugin(name: "SourceScanPlugin", capability: .buildTool(), dependencies: ["SourceScanTool"]),
        .executableTarget(name: "ScannedApp", dependencies: ["SharedFormal"], swiftSettings: settings,
            plugins: ["SourceScanPlugin"]),
    ]
)

// Negative probes: each must FAIL to compile. Built on request only, one at a time:
//   PROBE_NEGATIVE=1 swift build --target SignatureOnlyWrong
if ProcessInfo.processInfo.environment["PROBE_NEGATIVE"] == "1" {
    package.targets += [
        .executableTarget(name: "SignatureOnlyWrong", dependencies: ["ProbeKit", "SharedFormal"], swiftSettings: settings),
        .executableTarget(name: "SignatureOnlyUnpinned", dependencies: ["ProbeKit", "SharedFormal"], swiftSettings: settings),
        .executableTarget(name: "MacroDeclNegative", dependencies: ["ProbeKit", "GeneratedPlugin"], swiftSettings: settings),
        .executableTarget(name: "LinkedTypeError", dependencies: ["ProbeKit", "SharedFormal", "AppModelPlugin"],
            swiftSettings: settings),
    ]
}

// A plugin cannot link the module whose models it expands: SwiftPM rejects the cycle.
//   PROBE_CYCLE=1 swift build --target CycleModels
if ProcessInfo.processInfo.environment["PROBE_CYCLE"] == "1" {
    package.targets += [
        .macro(name: "CyclePlugin", dependencies: ["CycleModels"] + syntax, swiftSettings: settings),
        .target(name: "CycleModels", dependencies: ["CyclePlugin"], swiftSettings: settings),
    ]
}

// Two targets that name the same source folder: SwiftPM rejects the overlap, so the probe uses a symbolic link.
//   PROBE_OVERLAP=1 swift build --target OverlapPlugin
if ProcessInfo.processInfo.environment["PROBE_OVERLAP"] == "1" {
    package.targets.append(.macro(name: "OverlapPlugin", dependencies: ["ProbeKit", "ProbeExpansion"] + syntax,
        path: "Sources/OneFileLibrary", swiftSettings: settings + [.define("TLA_MODEL_PLUGIN")]))
}
