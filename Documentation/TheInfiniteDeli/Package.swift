// swift-tools-version: 6.0
import PackageDescription
import CompilerPluginSupport

let package = Package(
    name: "TheInfiniteDeli",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(name: "SwiftTLA", path: "../.."),
        .package(url: "https://github.com/swiftlang/swift-syntax", from: "602.0.0")
    ],
    targets: [
        .target(name: "DeliMenu", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLADeclarations", package: "SwiftTLA")
        ]),
        .macro(name: "MenuPlugin", dependencies: [
            "DeliMenu",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAModelExpansion", package: "SwiftTLA"),
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
        ])
    ]
)

for chapter in ["01", "02", "03", "04"] {
    let menu: [Target.Dependency] = chapter == "01" ? [] : ["DeliMenu", "MenuPlugin"]
    package.targets.append(.testTarget(
        name: "Chapter" + chapter,
        dependencies: menu + [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA"),
            .product(name: "SwiftTLATesting", package: "SwiftTLA")
        ],
        path: "Sources/" + chapter,
        swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
        plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
    ))
}
