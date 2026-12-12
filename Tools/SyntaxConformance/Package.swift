// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SyntaxConformance",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/RoyalPineapple/TLAPlusSyntax.git", exact: "0.0.7")],
    targets: [
        .testTarget(
            name: "SyntaxConformanceTests",
            dependencies: [
                .product(name: "TLAPlusParser", package: "TLAPlusSyntax"),
                .product(name: "TLAPlusSyntax", package: "TLAPlusSyntax"),
                .product(name: "PlusCalParser", package: "TLAPlusSyntax")
            ],
            path: "Tests"
        )
    ]
)
