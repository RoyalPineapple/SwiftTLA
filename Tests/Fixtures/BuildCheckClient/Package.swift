// swift-tools-version: 6.0

import CompilerPluginSupport
import PackageDescription

// The demonstration copies this package out of the checkout and names the candidate here.
let checkout = Context.environment["SWIFTTLA_PACKAGE_PATH"] ?? "../../.."

let package = Package(
    name: "BuildCheckClient",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ticket-office-client", targets: ["TicketOfficeClient"]),
        .executable(name: "ticket-office-build-check", targets: ["TicketOfficeBuildCheck"]),
        .executable(name: "swift6-surface", targets: ["Swift6Surface"])
    ],
    dependencies: [
        .package(name: "SwiftTLA", path: checkout),
        .package(name: "SeatPolicy", path: "Dependencies/SeatPolicy"),
        .package(url: "https://github.com/swiftlang/swift-syntax", exact: "602.0.0")
    ],
    targets: [
        .macro(name: "TicketBookingPlugin", dependencies: [
            .product(name: "SeatPolicyLibrary", package: "SeatPolicy"),
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAModelExpansion", package: "SwiftTLA"),
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
        ]),
        .target(name: "TicketBooking", dependencies: [
            "TicketBookingPlugin",
            .product(name: "SeatPolicyLibrary", package: "SeatPolicy"),
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA")
        ]),
        // The demonstration copies this target and the next from the Ticket Office example.
        .target(name: "TicketOfficeCheckCommand", dependencies: [
            "TicketBooking",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLABuildChecks", package: "SwiftTLA")
        ]),
        .executableTarget(name: "TicketOfficeBuildCheck", dependencies: ["TicketOfficeCheckCommand"]),
        .executableTarget(name: "TicketOfficeClient", dependencies: [
            "TicketBooking", .product(name: "SwiftTLA", package: "SwiftTLA")
        ]),
        .executableTarget(name: "Swift6Surface", dependencies: [
            "TicketBooking",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA")
        ])
    ],
    swiftLanguageModes: [.v6]
)
