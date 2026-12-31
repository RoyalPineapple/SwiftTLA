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

// Each CI job builds one chapter and its test runner. A normal checkout runs all four.
let selected = Context.environment["SWIFTTLA_DELI_CHAPTER"]
for chapter in ["01", "02", "03", "04"] {
    let name = "Chapter" + chapter
    if let selected, name != selected { continue }
    let menu: [Target.Dependency] = chapter == "01" ? [] : ["DeliMenu"]
    package.targets.append(.testTarget(
        name: name,
        dependencies: menu + [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA"),
            .product(name: "SwiftTLATesting", package: "SwiftTLA")
        ],
        path: "Sources/" + chapter,
        plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
    ))
}
