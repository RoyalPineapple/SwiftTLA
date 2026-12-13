import ProjectDescription

let project = Project(
    name: "DraftSaveDemo",
    packages: [
        .package(url: "https://github.com/RoyalPineapple/SwiftTLA.git", .revision("SWIFTTLA_REHEARSAL_REVISION"))
    ],
    targets: [
        .target(
            name: "DraftSaveDemo",
            destinations: .iOS,
            product: .app,
            bundleId: "io.github.royalpineapple.swifttla.examples.draft-save",
            deploymentTargets: .iOS("17.0"),
            infoPlist: .extendingDefault(with: ["CFBundleDisplayName": .string("Draft Save")]),
            sources: ["Sources/**"],
            dependencies: [.package(product: "SwiftTLA"), .package(product: "SwiftTLAMacros")],
            settings: .settings(base: ["SWIFT_VERSION": "5.0"])
        ),
        .target(
            name: "DraftSaveDemoUITests",
            destinations: .iOS,
            product: .uiTests,
            bundleId: "io.github.royalpineapple.swifttla.examples.draft-save.ui-tests",
            deploymentTargets: .iOS("17.0"),
            infoPlist: .default,
            sources: ["UITests/**"],
            dependencies: [.target(name: "DraftSaveDemo")],
            settings: .settings(base: ["SWIFT_VERSION": "5.0"])
        )
    ],
    schemes: [
        .scheme(
            name: "DraftSaveDemo",
            buildAction: .buildAction(targets: ["DraftSaveDemo"]),
            testAction: .targets(["DraftSaveDemoUITests"]),
            runAction: .runAction(executable: .executable("DraftSaveDemo"))
        )
    ]
)
