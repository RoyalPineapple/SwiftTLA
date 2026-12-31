// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RenamedHolder",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RelayKit", targets: ["RelayKit"]),
        .executable(name: "DoorClient", targets: ["DoorClient"])
    ],
    dependencies: [.package(name: "SwiftTLA", path: "../../..")],
    targets: [
        .target(name: "RelayKit", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA")
        ], plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]),
        .executableTarget(name: "DoorClient", dependencies: [
            "RelayKit",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA")
        ], plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]),
        .testTarget(name: "DoorTests", dependencies: [
            "DoorClient", "RelayKit",
            .product(name: "SwiftTLATesting", package: "SwiftTLA")
        ])
    ]
)
