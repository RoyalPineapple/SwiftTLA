// swift-tools-version: 6.0

import Foundation
import PackageDescription
import CompilerPluginSupport

// Every target builds in Swift 6 language mode (the tools-version default), so strict concurrency is always on.
let settings: [SwiftSetting] = []

let crypto: Target.Dependency = .product(name: "Crypto", package: "swift-crypto")

let package = Package(
    name: "SwiftTLA",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "SwiftTLA", targets: ["SwiftTLA"]),
        .library(name: "SwiftTLAMacros", targets: ["SwiftTLAMacros"]),
        .library(name: "SwiftTLATesting", targets: ["SwiftTLATesting"]),
        .library(name: "SwiftTLADeclarations", targets: ["SwiftTLADeclarations"]),
        .library(name: "SwiftTLAModelExpansion", targets: ["SwiftTLAModelExpansion"]),
        .executable(name: "swifttla-export", targets: ["swifttla-export"]),
        .plugin(name: "SwiftTLAGate", targets: ["SwiftTLAGate"])
    ],
    dependencies: [
        .package(url: "https://github.com/RoyalPineapple/TLAPlusSyntax.git", .upToNextMinor(from: "0.2.5")),
        .package(url: "https://github.com/swiftlang/swift-syntax", from: "602.0.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.12.3")
    ],
    targets: [
        // The native runtime and both exports share the spelling of formal strings.
        .target(name: "SwiftTLAFormalStrings", path: "Sources/FormalStrings", swiftSettings: settings),
        // A 64-bit Swift Int takes four signed/unsigned limbs in TLC.
        .target(name: "SwiftTLAIntegerEncoding", dependencies: [
            "SwiftTLAFormalStrings",
            .product(name: "TLAPlusSyntax", package: "TLAPlusSyntax"),
            .product(name: "TLAPlusSyntaxBuilder", package: "TLAPlusSyntax"),
        ], path: "Sources/IntegerEncoding", swiftSettings: settings),
        .target(name: "SwiftTLA", dependencies: [
            "SwiftTLAFormalStrings", crypto, .product(name: "TLAPlusSyntax", package: "TLAPlusSyntax"),
            .product(name: "TLAPlusParser", package: "TLAPlusSyntax"),
            .product(name: "TLAPlusSyntaxBuilder", package: "TLAPlusSyntax"),
        ], swiftSettings: settings),
        .target(name: "SwiftTLAMacros", dependencies: [
            "SwiftTLA", "SwiftTLADeclarations", "SwiftTLAStandardLibraries", "SwiftTLAModelPlugin"
        ], path: "Sources/Macros", swiftSettings: settings),
        // `#check` for test targets: runs a model's check in a child process, so a trap in the model is a finding.
        // Its expansion only writes syntax, so it shares the syntax-only plugin of `@TLAModelPlugin`.
        .target(name: "SwiftTLATesting", dependencies: ["SwiftTLA", "SwiftTLAModelPluginMacro", crypto], path: "Sources/Testing", swiftSettings: settings),
        // What the gate hands the export: a model with names resolved, types and spans on every node. Imports nothing.
        .target(name: "SwiftTLACompilerStack", path: "Sources/CompilerStack", swiftSettings: settings),
        .target(name: "SwiftTLACheckedModel", path: "Sources/CheckedModel", swiftSettings: settings),
        .testTarget(name: "SwiftTLACheckedModelTests", dependencies: ["SwiftTLACheckedModel"], path: "Tests/CheckedModelTests", swiftSettings: settings),
        // The new TLA+ export. It depends on TLAPlusSyntax only, never on the runtime or the old compiler.
        .target(name: "SwiftTLAExport", dependencies: [
            "SwiftTLACompilerStack",
            "SwiftTLACheckedModel", "SwiftTLAFormalStrings", "SwiftTLAIntegerEncoding",
            .product(name: "TLAPlusSyntax", package: "TLAPlusSyntax"),
            .product(name: "TLAPlusParser", package: "TLAPlusSyntax"),
            .product(name: "TLAPlusSyntaxBuilder", package: "TLAPlusSyntax"),
        ], path: "Sources/TLAExport", swiftSettings: settings),
        .testTarget(name: "SwiftTLAExportTests", dependencies: [
            "SwiftTLAExport", "SwiftTLACheckedModel",
            .product(name: "TLAPlusSyntax", package: "TLAPlusSyntax"),
            .product(name: "TLAPlusParser", package: "TLAPlusSyntax"),
            .product(name: "TLAPlusSyntaxBuilder", package: "TLAPlusSyntax"),
        ], path: "Tests/TLAExportTests", exclude: ["Goldens"], swiftSettings: settings),
        // The only refuser: Swift source in, checked model or diagnostics out.
        .target(name: "SwiftTLAGateCore", dependencies: [
            "SwiftTLACompilerStack",
            .product(name: "TLAPlusParser", package: "TLAPlusSyntax"),
            .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            "SwiftTLAStandardLibraries",
            "SwiftTLACheckedModel", "SwiftTLAFormalStrings",
            .product(name: "SwiftOperators", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax"),
            .product(name: "SwiftSyntax", package: "swift-syntax"),
        ], path: "Sources/GateCore", resources: [
            // Compile the actual authored declarations into the build tool only.
            .embedInCode("../EngineModels/AdmissionRules.swift"),
            .embedInCode("../EngineModels/Mailbox.swift"),
            .embedInCode("../EngineModels/Driver.swift"),
            .embedInCode("../EngineModels/Continuations.swift"),
            .embedInCode("../EngineModels/LeasePool.swift"),
        ], swiftSettings: settings),
        .testTarget(name: "SwiftTLAGateTests", dependencies: ["SwiftTLAGateCore", "SwiftTLAExport", "SwiftTLACheckedModel"],
            path: "Tests/GateTests", exclude: ["Models", "LateRefusalCases", "Exported", "Exported.expected", "Validation.expected", "WordTable"], swiftSettings: settings),
        // Writes the committed .tla and .cfg files; `--check` is what CI runs.
        .executableTarget(name: "swifttla-export", dependencies: ["SwiftTLACompiler", "SwiftTLAGateCore", "SwiftTLACompilerSupport", "SwiftTLAExport", "SwiftTLACheckedModel", crypto], swiftSettings: settings),
        // Runs the gate on a whole target at each build; a thin wrapper around the same tool.
        .plugin(name: "SwiftTLAGate", capability: .buildTool(), dependencies: ["swifttla-export"], path: "Plugins/Gate"),
        .target(name: "GateRecordFixtures", dependencies: ["SwiftTLA", "SwiftTLAMacros"],
            path: "Tests/GateRecordFixtures", swiftSettings: settings, plugins: [.plugin(name: "SwiftTLAGate")]),
        // The models SwiftTLATestingTests checks, in a target the gate reads whole: `#check` needs the gate record
        // of a model with members.
        // Runs an author's model in place for tests that step it by hand.
        .target(name: "ModelRunSupport", dependencies: ["SwiftTLA"], path: "Tests/ModelRunSupport", swiftSettings: settings),
        .target(name: "CheckFixtures", dependencies: ["SwiftTLA", "SwiftTLAMacros"],
            path: "Tests/CheckFixtures", swiftSettings: settings, plugins: [.plugin(name: "SwiftTLAGate")]),
        // Every way of composing models (scripts/composition-shapes.py): its graph is TLC's, or it is a listed gap.
        .testTarget(name: "CompositionShapeTests", dependencies: ["SwiftTLA", "SwiftTLAMacros", "SwiftTLACompiler",
            .product(name: "SwiftParser", package: "swift-syntax"), .product(name: "SwiftSyntax", package: "swift-syntax")],
            path: "Tests/CompositionShapeTests", exclude: ["shapes.json"], swiftSettings: settings,
            plugins: [.plugin(name: "SwiftTLAGate")]),
        // The checker's composer of linked models, held to TLC's graphs of the linked shapes, with conformances
        // written by hand as the macro will write them.
        .testTarget(name: "LinkedCompositionTests", dependencies: ["SwiftTLA"], path: "Tests/LinkedCompositionTests",
            swiftSettings: settings),
        .testTarget(name: "SwiftTLATestingTests", dependencies: [
            "CheckFixtures", "GateRecordFixtures", "ParityModels", "ModelRunSupport",
            // Compare a native class table with the export of the same directed model.
            "UpstreamParity", "SwiftTLAGateCore", "SwiftTLACheckedModel", "SwiftTLAExport",
            "SwiftTLATesting", "SwiftTLA", "SwiftTLAMacros", "SwiftTLAModelPluginMacro",
            .product(name: "SwiftParser", package: "swift-syntax"),
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
        ], path: "Tests/TestingTests", swiftSettings: settings),
        .target(name: "SwiftTLAStandardLibraries", dependencies: ["SwiftTLA", "SwiftTLADeclarations"],
            path: "Sources/StandardLibraries", swiftSettings: settings),
        .target(name: "SwiftTLADeclarations", dependencies: ["SwiftTLA", "SwiftTLADeclarationPlugin"], path: "Sources/Declarations", swiftSettings: settings),
        .target(name: "SwiftTLACompilerSupport", dependencies: [
            "SwiftTLACompilerStack",
            "SwiftTLA",
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax")
        ], path: "Sources/CompilerSupport", swiftSettings: settings),
        // Native generation uses the checked reader. SwiftTLAExport owns the formal output.
        .target(name: "SwiftTLACompiler", dependencies: [
            crypto,
            .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            "SwiftTLA",
            "SwiftTLACompilerSupport",
            "SwiftTLACheckedModel",
            "SwiftTLAGateCore",
            "SwiftTLAStandardLibraries",
            .product(name: "SwiftBasicFormat", package: "swift-syntax"),
            .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax")
        ], path: "Sources/Compiler", exclude: ["README.md"], swiftSettings: settings),
        // Writes an author's model plugin (`@TLAModelPlugin`). Syntax only, so the expansion library can declare it.
        .macro(name: "SwiftTLAModelPluginMacro", dependencies: [
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
        ], path: "Sources/ModelPluginMacro", swiftSettings: settings),
        .target(name: "SwiftTLADeclarationExpansion", dependencies: [
            "SwiftTLA", "SwiftTLACompilerSupport",
            .product(name: "SwiftBasicFormat", package: "swift-syntax"),
            .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax"),
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
        ], path: "Sources/DeclarationExpansion", swiftSettings: settings),
        .macro(name: "SwiftTLADeclarationPlugin", dependencies: [
            "SwiftTLADeclarationExpansion",
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
        ], path: "Sources/DeclarationPlugin", swiftSettings: settings),
        .target(name: "SwiftTLAModelExpansion", dependencies: [
            "SwiftTLAGateCore",
            "SwiftTLA", "SwiftTLACompiler", "SwiftTLACompilerSupport", "SwiftTLADeclarationExpansion", "SwiftTLAModelPluginMacro",
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            .product(name: "SwiftBasicFormat", package: "swift-syntax"),
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax"),
            .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax")
        ], path: "Sources/ModelExpansion", swiftSettings: settings),
        .macro(name: "SwiftTLAModelPlugin", dependencies: [
            "SwiftTLAModelExpansion", "SwiftTLA",
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
        ], path: "Sources/ModelPlugin", swiftSettings: settings),
        // Models of the engine's own state machines. The current version generates the next version's machines from them.
        .target(name: "SwiftTLAEngineModels", dependencies: ["SwiftTLA", "SwiftTLADeclarations", "SwiftTLAMacros"],
            path: "Sources/EngineModels", swiftSettings: settings, plugins: [.plugin(name: "SwiftTLAGate")]),
        // The sorted-merge example's model, built here so that its exported TLA+ can be compared with TLC.
        .target(name: "SortedMergeExampleModel", dependencies: ["SwiftTLA", "SwiftTLAMacros"],
            path: "Demo/Models/Sources/MergeAlgorithm", exclude: ["MergeSession.swift"],
            swiftSettings: settings, plugins: [.plugin(name: "SwiftTLAGate")]),
        // The sort visualizer's four models and the frames its window draws, built here so that the main tests run them.
        .target(name: "SortAlgorithmsExampleModel", dependencies: ["SwiftTLA", "SwiftTLAMacros"],
            path: "Demo/Models/Sources/SortAlgorithms", swiftSettings: settings, plugins: [.plugin(name: "SwiftTLAGate")]),
        // Expands a model source file to plain Swift, the way the compiler plugin does.
        .executableTarget(name: "swifttla-generate", dependencies: [
            "SwiftTLAModelExpansion", "SwiftTLA",
            .product(name: "SwiftBasicFormat", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax"),
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax")
        ], path: "Sources/Generate", swiftSettings: settings),
        // The comparison tools use Foundation and their own graph equality. Keep them outside
        // the model target so the plugin checks every declaration with the same Swift rules.
        .target(name: "ParityModels", dependencies: ["SwiftTLA", "SwiftTLAMacros", "SwiftTLACheckedModel"],
            path: "Sources/UpstreamParity/ValidationModels", swiftSettings: settings, plugins: [.plugin(name: "SwiftTLAGate")]),
        .target(
            name: "UpstreamParity",
            dependencies: [
                "SwiftTLAExport", "SwiftTLAGateCore", "SwiftTLACheckedModel",
                "SwiftTLAFormalStrings", "SwiftTLAIntegerEncoding",
                "SwiftTLA",
                "ParityModels",
                crypto,
                .product(name: "TLAPlusSyntax", package: "TLAPlusSyntax"),
                .product(name: "TLAPlusParser", package: "TLAPlusSyntax"),
            ],
            path: "Sources/UpstreamParity/Conformance", swiftSettings: settings
        ),
        .target(name: "SwiftTLAPortChecker", dependencies: ["SwiftTLA", "UpstreamParity"], path: "Sources/PortChecker")
    ]
)

// Build the repository's integrated validation suites when the ports are checked out alongside them.
// The upstream example ports, their comparisons and their tests are built on request only:
// set SWIFTTLA_UPSTREAM_EXAMPLES=1. The default build is the product and its own tests.
let hasPorts = Context.environment["SWIFTTLA_UPSTREAM_EXAMPLES"] == "1"
    && FileManager.default.fileExists(atPath: Context.packageDirectory + "/Examples/Sources/UpstreamPorts")
if hasPorts {
    package.targets += [
        // The German protocol's shared types (@TLAShared), linked by UpstreamModelPlugin.
        .target(name: "GermanProtocolTypes", dependencies: ["SwiftTLA", "SwiftTLADeclarations"],
            path: "Examples/Sources/GermanProtocolTypes", swiftSettings: settings),
        .macro(name: "UpstreamModelPlugin", dependencies: [
            "SwiftTLA", "SwiftTLAModelExpansion", "GermanProtocolTypes",
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
        ], path: "Examples/Plugins/UpstreamModelPlugin", swiftSettings: settings),
        .target(name: "UpstreamPorts", dependencies: ["SwiftTLA", "SwiftTLAMacros", "SwiftTLACheckedModel", "GermanProtocolTypes", "UpstreamModelPlugin"],
            path: "Examples/Sources/UpstreamPorts", exclude: ["AGENTS.md"], swiftSettings: settings,
            plugins: [.plugin(name: "SwiftTLAGate")]),
        .target(name: "PortRegistry", dependencies: ["SwiftTLA", "UpstreamPorts", "GermanProtocolTypes", "UpstreamParity"],
            path: "Examples/Sources/PortRegistry", swiftSettings: settings),
        .executableTarget(name: "tlc-validate", dependencies: ["PortRegistry", "SwiftTLAPortChecker"],
            path: "Examples/Sources/TLCValidate"),
        .target(name: "PortTestScope", dependencies: ["PortRegistry", "UpstreamParity"], path: "Examples/Tests/Support"),
        // Corpus and conformance tests.
        .testTarget(name: "SwiftTLAParityTests", dependencies: [
            "ModelRunSupport", "SwiftTLA", "SwiftTLATesting", "SwiftTLAGateCore", "SwiftTLAExport",
            "SwiftTLAMacros",
            "SwiftTLAPortChecker", "PortRegistry", "GermanProtocolTypes",
            "UpstreamPorts",
            "UpstreamParity", "ParityModels",
            "SwiftTLAModelExpansion", "PortTestScope", "SwiftTLACheckedModel",
            "SwiftTLACompiler", "SwiftTLAIntegerEncoding",
            crypto
        ], path: "Tests/ParityTests", swiftSettings: settings)
    ]
}

// An optimized build compiles each test target as one unit, and several at once need more memory than a hosted
// runner has. The release-mode port suites run only SwiftTLAParityTests, so they set SWIFTTLA_PARITY_TESTS_ONLY=1
// and build no other test target.
if Context.environment["SWIFTTLA_TEMPORAL_TESTS_ONLY"] == "1" {
    package.targets.removeAll { $0.type == .test && $0.name != "LinkedCompositionTests" }
} else if Context.environment["SWIFTTLA_PARITY_TESTS_ONLY"] == "1" {
    // SwiftPM also builds non-test fixture targets left in the manifest. These
    // belong exclusively to the ordinary products and compete with UpstreamPorts.
    package.targets.removeAll {
        ($0.type == .test && $0.name != "SwiftTLAParityTests")
            || $0.name == "CheckFixtures" || $0.name == "GateRecordFixtures"
    }
}
if FileManager.default.fileExists(atPath: Context.packageDirectory + "/Tests/SwiftTLATests"),
   Context.environment["SWIFTTLA_PARITY_TESTS_ONLY"] != "1",
   Context.environment["SWIFTTLA_TEMPORAL_TESTS_ONLY"] != "1" {
    // Shared declarations in their own module, for the tests of models that name them.
    // Check the Apple app's actual library and plugin on both hosts without requiring SwiftUI.
    package.targets.append(.target(name: "AccessoryPolicy", dependencies: ["SwiftTLA", "SwiftTLADeclarations"],
        path: "Demo/Models/Sources/AccessoryPolicy", swiftSettings: settings))
    package.targets.append(.macro(name: "AccessoryModelPlugin", dependencies: [
        "AccessoryPolicy", "SwiftTLA", "SwiftTLAModelExpansion",
        .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
        .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
    ], path: "Demo/Models/Sources/AccessoryModelPlugin", swiftSettings: settings))
    package.targets.append(.target(name: "SharedTypeFixtures", dependencies: ["SwiftTLA", "SwiftTLADeclarations"],
        path: "Tests/SharedTypeFixtures", swiftSettings: settings))
    package.targets.append(.macro(name: "LibraryFixturePlugin", dependencies: [
        "SharedTypeFixtures", "SwiftTLA", "SwiftTLAModelExpansion",
        .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
        .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
    ], path: "Tests/LibraryFixturePlugin", swiftSettings: settings))
    package.targets.append(.target(name: "LinkedLibraryFixtures", dependencies: [
        "SwiftTLA", "SwiftTLAMacros", "SharedTypeFixtures", "LibraryFixturePlugin"
    ], path: "Tests/LinkedLibraryFixtures", swiftSettings: settings, plugins: [.plugin(name: "SwiftTLAGate")]))
    let portTestDependencies: [Target.Dependency] = hasPorts ? ["PortTestScope", "UpstreamPorts"] : []
    package.targets.append(
        .testTarget(name: "SwiftTLATests", dependencies: [
            "SwiftTLA", "SwiftTLATesting",
            "SwiftTLAMacros", "ModelRunSupport",
            "SwiftTLADeclarationExpansion", "SwiftTLAModelExpansion", "SwiftTLAEngineModels", "SortedMergeExampleModel", "SortAlgorithmsExampleModel",
            "SharedTypeFixtures", "LinkedLibraryFixtures", "AccessoryPolicy", "AccessoryModelPlugin",
            // Holders of owned members, checked with the gate plugin's record.
            "CheckFixtures",
            "SwiftTLACompiler",
            "SwiftTLACompilerSupport",
            "UpstreamParity", "ParityModels",
            // The composed graph comparison reads fixtures through the gate and the export.
            "SwiftTLAGateCore", "SwiftTLAExport", "SwiftTLAFormalStrings", "SwiftTLAIntegerEncoding",
            .product(name: "TLAPlusSyntax", package: "TLAPlusSyntax"),
            .product(name: "TLAPlusParser", package: "TLAPlusSyntax"),
            .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax"),
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax")
        ] + portTestDependencies, exclude: hasPorts ? [] : ["PortIntegration"], swiftSettings: settings)
    )
}
