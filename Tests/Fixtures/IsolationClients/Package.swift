// swift-tools-version: 6.2

import PackageDescription

let environment = Context.environment
let isolationMode = environment["SWIFTTLA_ISOLATION_MODE"] ?? "nonisolated"
let settings: [SwiftSetting] = switch isolationMode {
case "nonisolated": []
case "main-actor": [.defaultIsolation(MainActor.self)]
default: fatalError("SWIFTTLA_ISOLATION_MODE must be nonisolated or main-actor")
}
let controlOnly = environment["SWIFTTLA_ISOLATION_CONTROL"] == "1"

let package = Package(
    name: "IsolationClients",
    platforms: [.macOS(.v14), .iOS(.v17)],
    dependencies: controlOnly ? [] : [
        .package(name: "SwiftTLA", path: environment["SWIFTTLA_PACKAGE_PATH"] ?? "../../..")
    ],
    targets: controlOnly ? [
        .target(name: "IsolationControl", swiftSettings: settings)
    ] : [
        .target(name: "IsolationClient", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA")
        ], swiftSettings: settings),
        .testTarget(name: "IsolationClientTests", dependencies: ["IsolationClient"], swiftSettings: settings)
    ],
    swiftLanguageModes: [.v6]
)
