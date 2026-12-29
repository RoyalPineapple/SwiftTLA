// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TheInfiniteDeli",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(name: "SwiftTLA", path: "../..")
    ],
    targets: [
        .target(name: "DeliMenu", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLADeclarations", package: "SwiftTLA")
        ])
    ]
)

for chapter in ["01", "02", "03", "04"] {
    let menu: [Target.Dependency] = chapter == "01" ? [] : ["DeliMenu"]
    package.targets.append(.testTarget(
        name: "Chapter" + chapter,
        dependencies: menu + [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA"),
            .product(name: "SwiftTLATesting", package: "SwiftTLA")
        ],
        path: "Sources/" + chapter,
        plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
    ))
}
