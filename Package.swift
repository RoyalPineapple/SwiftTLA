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
        .executable(name: "swifttla-export", targets: ["swifttla-export"]),
        .plugin(name: "SwiftTLAGate", targets: ["SwiftTLAGate"])
    ],
    dependencies: [
        .package(url: "https://github.com/RoyalPineapple/TLAPlusSyntax.git", .upToNextMinor(from: "0.2.5")),
        // 603 recognizes the compiler's zero-length shutdown message for executable macros.
        .package(url: "https://github.com/swiftlang/swift-syntax", from: "603.0.0"),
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
        .target(name: "SwiftTLATesting", dependencies: ["SwiftTLA", "SwiftTLACompilerStack", "SwiftTLAModelPluginMacro", "SwiftTLAPurity", crypto], path: "Sources/Testing", swiftSettings: settings),
        // Checks that untranslated Swift reaches only code whose source it read, or approved standard functions. Reads SIL.
        .target(name: "SwiftTLAPurity", path: "Sources/Purity", swiftSettings: settings),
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
            .product(name: "SwiftLexicalLookup", package: "swift-syntax"),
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
        .testTarget(name: "SwiftTLAGateTests", dependencies: ["SwiftTLAGateCore", "SwiftTLAExport", "SwiftTLACheckedModel", "GateModelFixtures"],
            path: "Tests/GateTests", exclude: ["Models", "LateRefusalCases", "Exported", "Exported.expected", "Validation.expected", "WordTable"], swiftSettings: settings),
        // The gate tests' model sources, compiled through @TLAModel as an author's target would.
        // Links to models in Tests/GateTests/Models, which the gate tests read as text.
        .target(name: "GateModelFixtures", dependencies: ["SwiftTLA", "SwiftTLAMacros"], path: "Tests/GateModelFixtures",
            swiftSettings: settings, plugins: [.plugin(name: "SwiftTLAGate")]),
        // Writes the committed .tla and .cfg files; `--check` is what CI runs.
        .executableTarget(name: "swifttla-export", dependencies: ["SwiftTLAModelExpansion", "SwiftTLACompiler", "SwiftTLAGateCore", "SwiftTLACompilerSupport", "SwiftTLAExport", "SwiftTLACheckedModel", "SwiftTLAFormalStrings", crypto], swiftSettings: settings),
        // Runs the gate on a whole target at each build; a thin wrapper around the same tool.
        .plugin(name: "SwiftTLAGate", capability: .buildTool(), dependencies: ["swifttla-export"], path: "Plugins/Gate"),
        .target(name: "GateRecordFixtures", dependencies: ["SwiftTLA", "SwiftTLAMacros"],
            path: "Tests/GateRecordFixtures", swiftSettings: settings, plugins: [.plugin(name: "SwiftTLAGate")]),
        // Shared test inputs and child-process trap attribution.
        .target(name: "ModelRunSupport", path: "Tests/ModelRunSupport", swiftSettings: settings),
        .target(name: "CheckFixtures", dependencies: ["SwiftTLA", "SwiftTLAMacros"],
            path: "Tests/CheckFixtures", swiftSettings: settings, plugins: [.plugin(name: "SwiftTLAGate")]),
        // Every way of composing models (scripts/composition-shapes.py): its graph is TLC's, or it is a listed gap.
        .testTarget(name: "CompositionShapeTests", dependencies: ["SwiftTLA", "SwiftTLAMacros", "SwiftTLACompiler",
            .product(name: "SwiftParser", package: "swift-syntax"), .product(name: "SwiftSyntax", package: "swift-syntax")],
            path: "Tests/CompositionShapeTests", exclude: ["shapes.json"], swiftSettings: settings,
            plugins: [.plugin(name: "SwiftTLAGate")]),
        // Keep exhaustive graph comparisons together, independent of the larger compiler fixture suites.
        .testTarget(name: "LinkedCompositionTests", dependencies: ["SwiftTLA", "SwiftTLAEngineModels", "ModelRunSupport"],
            path: "Tests/LinkedCompositionTests",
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
            "SwiftTLAFormalStrings",
            "SwiftTLACheckedModel",
            "SwiftTLAGateCore",
            "SwiftTLAExport",
            "SwiftTLAStandardLibraries",
            .product(name: "SwiftBasicFormat", package: "swift-syntax"),
            .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax")
        ], path: "Sources/Compiler", exclude: ["README.md"], swiftSettings: settings),
        // Swift Testing expressions expand directly at the check site.
        .macro(name: "SwiftTLAModelPluginMacro", dependencies: [
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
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
            "SwiftTLA", "SwiftTLACompiler", "SwiftTLACompilerSupport", "SwiftTLADeclarationExpansion",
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
        // The German protocol's shared types (@TLAShared) imported by UpstreamPorts.
        .target(name: "GermanProtocolTypes", dependencies: ["SwiftTLA", "SwiftTLADeclarations"],
            path: "Examples/Sources/GermanProtocolTypes", swiftSettings: settings),
        .target(name: "UpstreamPorts", dependencies: ["SwiftTLA", "SwiftTLAMacros", "SwiftTLACheckedModel", "GermanProtocolTypes"],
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

// A release build compiles a test module as a unit. Keep CI jobs within the hosted memory
// limit by building only their selected test products. Unfiltered builds include every test.
let testProducts = Context.environment["SWIFTTLA_TEST_PRODUCTS"].map { Set($0.split(separator: " ").map(String.init)) }
if FileManager.default.fileExists(atPath: Context.packageDirectory + "/Tests/SwiftTLATests") {
    // Shared declarations in their own module, for the tests of models that name them.
    // Check the Apple app's actual policy library on both hosts without requiring SwiftUI.
    package.targets.append(.target(name: "AccessoryPolicy", dependencies: ["SwiftTLA", "SwiftTLADeclarations"],
        path: "Demo/Models/Sources/AccessoryPolicy", swiftSettings: settings))
    package.targets.append(.target(name: "SharedTypeFixtures", dependencies: ["SwiftTLA", "SwiftTLADeclarations"],
        path: "Tests/SharedTypeFixtures", swiftSettings: settings))
    package.targets.append(.target(name: "LinkedLibraryFixtures", dependencies: [
        "SwiftTLA", "SwiftTLAMacros", "SharedTypeFixtures"
    ], path: "Tests/LinkedLibraryFixtures", swiftSettings: settings, plugins: [.plugin(name: "SwiftTLAGate")]))
    let portTestDependencies: [Target.Dependency] = hasPorts ? ["PortTestScope", "UpstreamPorts"] : []
    package.targets.append(
        .testTarget(name: "SwiftTLATests", dependencies: [
            "SwiftTLA", "SwiftTLATesting",
            "SwiftTLAMacros", "ModelRunSupport",
            "SwiftTLADeclarationExpansion", "SwiftTLAModelExpansion", "SwiftTLAEngineModels", "SortedMergeExampleModel", "SortAlgorithmsExampleModel",
            "SharedTypeFixtures", "LinkedLibraryFixtures", "AccessoryPolicy",
            // Holders of owned members with checked bindings.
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

if let testProducts {
    let available = Set(package.targets.filter { $0.type == .test }.map(\.name))
    precondition(!testProducts.isEmpty && testProducts.isSubset(of: available), "Unknown or empty test product selection")
    // --build-tests also builds every non-test target left in the root package.
    // Keep the published products, tools and selected tests, plus their local dependencies.
    let targets = Dictionary(uniqueKeysWithValues: package.targets.map { ($0.name, $0) })
    var pending = Array(testProducts) + package.products.compactMap { $0 as? Product.Library }.flatMap(\.targets)
    pending += package.targets.filter { $0.type == .executable || $0.type == .plugin }.map(\.name)
    var needed = Set<String>()
    while let name = pending.popLast() {
        guard needed.insert(name).inserted, let target = targets[name] else { continue }
        for dependency in target.dependencies {
            switch dependency {
            case .targetItem(let child, _), .byNameItem(let child, _): pending.append(child)
            case .productItem: break // Built by the dependency package.
            @unknown default: fatalError("Unknown dependency of \(name)")
            }
        }
    }
    package.targets.removeAll { !needed.contains($0.name) }
}
