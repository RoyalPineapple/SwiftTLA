// swift-tools-version: 6.0
import Foundation
import PackageDescription

guard let syntaxPath = ProcessInfo.processInfo.environment["TLA_PLUS_SYNTAX_PATH"], syntaxPath.hasPrefix("/") else {
    fatalError("Set TLA_PLUS_SYNTAX_PATH to an absolute path to the pinned TLAPlusSyntax checkout.")
}

let package = Package(
    name: "SyntaxConformance",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "TLAPlusSyntax", path: syntaxPath)],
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
