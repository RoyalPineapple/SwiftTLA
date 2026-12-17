// swift-tools-version: 6.0

import PackageDescription

let checkout = Context.environment["SWIFTTLA_PACKAGE_PATH"] ?? "../../../../.."

let package = Package(
    name: "SeatPolicy",
    platforms: [.macOS(.v14)],
    products: [.library(name: "SeatPolicyLibrary", targets: ["SeatPolicyLibrary"])],
    dependencies: [.package(name: "SwiftTLA", path: checkout)],
    targets: [
        .target(name: "SeatPolicyLibrary", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLADeclarations", package: "SwiftTLA")
        ])
    ],
    swiftLanguageModes: [.v6]
)
