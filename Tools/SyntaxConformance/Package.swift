// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SyntaxConformance",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/RoyalPineapple/TLAPlusSyntax.git", revision: "82f80683ef54df42077b283c3c3b6deb9d51a60d")],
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
