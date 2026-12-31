// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TheInfiniteDeli",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(name: "SwiftTLA", path: "../..")
    ]
)

// CI builds each configuration once. A normal checkout includes all chapters.
let selected = Context.environment["SWIFTTLA_DELI_CHAPTERS"].map { Set($0.split(separator: " ").map(String.init)) }
let chapters = ["01", "02", "03", "04"]
if let selected {
    precondition(!selected.isEmpty && selected.isSubset(of: chapters.map { "Chapter" + $0 }))
}
if selected != ["Chapter01"] {
    package.targets.append(.target(name: "DeliMenu", dependencies: [
        .product(name: "SwiftTLA", package: "SwiftTLA"),
        .product(name: "SwiftTLADeclarations", package: "SwiftTLA")
    ]))
}
for chapter in chapters {
    let name = "Chapter" + chapter
    if let selected, !selected.contains(name) { continue }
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
