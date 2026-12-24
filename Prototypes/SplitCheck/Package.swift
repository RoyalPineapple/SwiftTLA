// swift-tools-version: 6.0
// Prototype: check a composed system one model at a time, with each neighbour replaced by a stand-in generated
// from its code. Not product code. See DESIGN.md.
import Foundation
import PackageDescription
import CompilerPluginSupport

let package = Package(
    name: "SplitCheck",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(name: "SwiftTLA", path: "../.."),
        .package(url: "https://github.com/swiftlang/swift-syntax", from: "602.0.0")
    ],
    targets: [
        .target(name: "SplitGenCore", dependencies: [
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax"),
            .product(name: "SwiftSyntaxBuilder", package: "swift-syntax")
        ]),
        .executableTarget(name: "split-gen", dependencies: ["SplitGenCore"]),
        .testTarget(name: "SplitGenTests", dependencies: ["SplitGenCore"]),
        // Value types the systems share between models (@TLAShared), and the model macro that knows them.
        .target(name: "SplitShared", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLADeclarations", package: "SwiftTLA")
        ]),
        .macro(name: "SplitPlugin", dependencies: [
            "SplitShared",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAModelExpansion", package: "SwiftTLA"),
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
        ]),
        .target(name: "SplitCheckKit", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLATesting", package: "SwiftTLA"),
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftParser", package: "swift-syntax")
        ])
    ]
)

// Each folder in Systems/ is one composed system: its own source, the generated pieces and the tests that compare
// the split verdicts with a full check.
let systems = (try? FileManager.default.contentsOfDirectory(atPath: Context.packageDirectory + "/Systems")) ?? []
for name in systems.sorted() where !name.hasPrefix(".") {
    package.targets.append(.testTarget(
        name: "System" + name,
        dependencies: [
            "SplitCheckKit", "SplitShared", "SplitPlugin",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA"),
            .product(name: "SwiftTLATesting", package: "SwiftTLA")
        ],
        path: "Systems/" + name,
        // Split.gen/ holds split-gen's output for comparison with the hand-written Split/; it is not built.
        exclude: ["README.md", "Split.gen"].filter { FileManager.default.fileExists(atPath: Context.packageDirectory + "/Systems/\(name)/\($0)") },
        plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
    ))
}
