// swift-tools-version: 5.9

import PackageDescription
import CompilerPluginSupport

let settings: [SwiftSetting] = [
    .enableExperimentalFeature("StrictConcurrency")
]

let crypto: Target.Dependency = .product(name: "Crypto", package: "swift-crypto")

let nativeCompilerSources = [
    "MacroCompilation.swift",
    "ModelSourceCompiler.swift",
    "DirectCopyParserSyntax.swift",
    "OrderedIntSourceSyntaxCheck.swift",
    "StateCopySyntax.swift",
    "SpecParser+Algorithm.swift",
    "SpecParser+Checking.swift",
    "SpecParser+FormalDeclarations.swift",
    "SpecParser+GeneratedComposition.swift",
    "SpecParser+SpecBuilder.swift",
    "SpecParser+Validation.swift",
    "SpecParser.swift",
    "NativeFunctionPlan.swift",
    "NativeRecordValueMembers.swift",
    "NativeSwiftEmitter+Actor.swift",
    "NativeSwiftEmitter+Assumptions.swift",
    "NativeSwiftEmitter+Boolean.swift",
    "NativeSwiftEmitter+CollectionCommit.swift",
    "NativeSwiftEmitter+Configuration.swift",
    "NativeSwiftEmitter+Export.swift",
    "NativeSwiftEmitter+Machine.swift",
    "NativeSwiftEmitter+Projection.swift",
    "NativeSwiftEmitter+Refinement.swift",
    "NativeSwiftEmitter+Union.swift",
    "NativeSwiftEmitter+Validation.swift",
    "NativeSwiftEmitter.swift",
    "NativeTypeDeclarations.swift",
    "GeneratedMachineAPI.swift",
]

let package = Package(
    name: "SwiftTLA",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SwiftTLA", targets: ["SwiftTLA"]),
        .library(name: "SwiftTLAMacros", targets: ["SwiftTLAMacros"]),
        .library(name: "SwiftTLANativeCompiler", targets: ["SwiftTLANativeCompiler"])
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax", from: "602.0.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.12.3")
    ],
    targets: [
        .target(name: "SwiftTLA", dependencies: [crypto], swiftSettings: settings),
        .target(name: "SwiftTLAMacros", dependencies: ["SwiftTLA", "SwiftTLAPlugin"], swiftSettings: settings),
        .target(name: "SwiftTLACompilerSupport", dependencies: [
            "SwiftTLA",
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax")
        ], swiftSettings: settings),
        .target(name: "SwiftTLANativeCompiler", dependencies: [
            .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            "SwiftTLA",
            "SwiftTLACompilerSupport",
            .product(name: "SwiftBasicFormat", package: "swift-syntax"),
            .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax")
        ], path: "Sources/SwiftTLAPlugin", exclude: [
            "EffectsMacro.swift",
            "ModelMacro+Conformance.swift",
            "ModelMacro.swift",
            "Plugin.swift",
            "RecordValueMacro.swift",
            "SpecExpressionMacro.swift",
            "TupleValueMacro.swift",
        ], sources: nativeCompilerSources, swiftSettings: settings),
        .macro(name: "SwiftTLAPlugin", dependencies: [
            "SwiftTLACompilerSupport",
            "SwiftTLANativeCompiler",
            "SwiftTLA",
            .product(name: "SwiftBasicFormat", package: "swift-syntax"),
            .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
            .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax")
        ], exclude: nativeCompilerSources, swiftSettings: settings),
        // Canonical compiler models used by repository validation tools.
        .target(
            name: "CanonicalUpstreamCorpus",
            dependencies: ["SwiftTLA", "SwiftTLAMacros", "SwiftTLANativeCompiler"],
            path: "Sources/UpstreamParity/CanonicalCorpus",
            swiftSettings: settings
        ),
        .target(
            name: "UpstreamParity",
            dependencies: [
                "SwiftTLA",
                "SwiftTLAMacros",
                "CanonicalUpstreamCorpus",
                "SwiftTLACompilerSupport",
                "SwiftTLANativeCompiler",
                crypto,
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SwiftSyntax", package: "swift-syntax")
            ],
            exclude: ["Examples/AGENTS.md", "CanonicalCorpus"],
            swiftSettings: settings
        ),
        .executableTarget(
            name: "tlc-validate",
            dependencies: ["SwiftTLA", "UpstreamParity"],
            path: "Sources/TLCValidate"
        ),
        // Exports the canonical upstream Algorithm corpus for independent
        // translator and TLC evidence.
        .executableTarget(
            name: "canonical-corpus-export",
            dependencies: ["SwiftTLA", "CanonicalUpstreamCorpus", crypto],
            path: "Tools/CanonicalCorpusExport"
        ),
        // Compiler semantic tests.
        .testTarget(name: "SwiftTLATests", dependencies: [
            "SwiftTLA",
            "SwiftTLAMacros",
            "SwiftTLAPlugin",
            "SwiftTLANativeCompiler",
            "SwiftTLACompilerSupport",
            "UpstreamParity",
            .product(name: "SwiftParser", package: "swift-syntax"),
            .product(name: "SwiftSyntax", package: "swift-syntax")
        ], swiftSettings: settings),
        // Corpus and conformance tests.
        .testTarget(name: "SwiftTLAParityTests", dependencies: [
            "SwiftTLA",
            "SwiftTLAMacros",
            "CanonicalUpstreamCorpus",
            "UpstreamParity",
            "SwiftTLAPlugin",
            "SwiftTLANativeCompiler",
            "SwiftTLACompilerSupport",
            crypto
        ], path: "Tests/SwiftTLAParityTests", swiftSettings: settings)
    ]
)
