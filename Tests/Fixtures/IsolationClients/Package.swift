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
let localCheckout = environment["SWIFTTLA_PACKAGE_PATH"]
let remoteRevision = environment["SWIFTTLA_PACKAGE_REVISION"]
precondition(localCheckout == nil || remoteRevision == nil, "Select either a checkout path or a published revision")
let swiftTLA: Package.Dependency = if let remoteRevision {
    .package(url: "https://github.com/RoyalPineapple/SwiftTLA.git", revision: remoteRevision)
} else {
    .package(name: "SwiftTLA", path: localCheckout ?? "../../..")
}

let package = Package(
    name: "IsolationClients",
    platforms: [.macOS(.v14), .iOS(.v17)],
    dependencies: controlOnly ? [] : [swiftTLA],
    targets: controlOnly ? [
        .target(name: "IsolationControl", swiftSettings: settings)
    ] : [
        .target(name: "IsolationClient", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA")
        ], swiftSettings: settings + [.enableUpcomingFeature("MemberImportVisibility")], plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]),
        .testTarget(name: "IsolationClientTests", dependencies: ["IsolationClient"], swiftSettings: settings)
    ],
    swiftLanguageModes: [.v6]
)
