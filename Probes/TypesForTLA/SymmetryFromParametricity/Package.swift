// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SymmetryFromParametricity",
    dependencies: [.package(name: "SwiftTLA", path: "../../..")],
    targets: [
        // Plain Swift: the derivation, the reduced search and the soundness test. Builds in a second.
        .executableTarget(name: "SymmetryProbe"),
        // The real compiler on a real generic model: what the TLA+ export says today.
        .executableTarget(name: "ProductExport", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA"),
            .product(name: "SwiftTLANativeCompiler", package: "SwiftTLA"),
        ]),
    ]
)
