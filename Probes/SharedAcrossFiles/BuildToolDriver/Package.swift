// swift-tools-version: 6.0
// Probe: a SwiftPM build-tool plugin as the ONE model driver, on the real German protocol models.
// It depends on the SwiftTLA package at the repository root. Not part of the product build.
import PackageDescription

let syntax: [Target.Dependency] = [
    .product(name: "SwiftSyntax", package: "swift-syntax"),
    .product(name: "SwiftParser", package: "swift-syntax"),
    .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
    .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax"),
]
let runtime: [Target.Dependency] = [
    .product(name: "SwiftTLA", package: "SwiftTLA"),
    .product(name: "SwiftTLAMacros", package: "SwiftTLA"),
]
// The ports are Swift 5 language mode in the root package; the generated code is compiled the same way.
let ports: [SwiftSetting] = [.swiftLanguageMode(.v5), .enableExperimentalFeature("StrictConcurrency")]

let package = Package(
    name: "BuildToolDriverProbe",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(name: "SwiftTLA", path: "../../.."),
        .package(url: "https://github.com/swiftlang/swift-syntax", from: "602.0.0"),
    ],
    targets: [
        // The driver: expands every model file of a target, the way the compiler plugin does.
        .executableTarget(name: "GenerateModels", dependencies: syntax + [
            .product(name: "SwiftTLAModelExpansion", package: "SwiftTLA"),
            .product(name: "SwiftTLA", package: "SwiftTLA"),
        ]),
        .plugin(name: "GenerateModelsPlugin", capability: .buildTool(), dependencies: ["GenerateModels"]),
        // Baseline: today's route, the macros, on the unchanged port files (symbolic links).
        .target(name: "MacroGerman", dependencies: runtime, swiftSettings: ports),
        // The same unchanged files as `.swifttla`, expanded by the build-tool plugin instead of the macros.
        .target(name: "ToolGerman", dependencies: runtime, swiftSettings: ports, plugins: ["GenerateModelsPlugin"]),
        // Shared types: Node, CacheState and Command declared ONCE in `GermanTypes.tlatypes`.
        .target(name: "ToolGermanShared", dependencies: runtime, swiftSettings: ports, plugins: ["GenerateModelsPlugin"]),
        // Runs the refinement check of the shared-type models and of the baseline.
        .executableTarget(name: "GermanRun", dependencies: ["MacroGerman", "ToolGermanShared"] + runtime,
            swiftSettings: ports),
    ]
)
