import ProjectDescription

extension Project {
    /// The project of one example app: a macOS app bundle built from the example package.
    ///
    /// The app code lives in the Swift package two folders up (MacApps) and the models in the demo models package
    /// beside it. The app target compiles the app's SwiftUI sources and links the library products, so there is one
    /// copy of the code.
    ///
    /// - Parameters:
    ///   - name: The project and target name, without spaces.
    ///   - displayName: The name macOS shows in the Dock and the menu bar.
    ///   - identifier: The last part of the bundle identifier.
    ///   - sources: The folder of the app's SwiftUI sources under the package's `Sources`.
    ///   - libraries: The library products the app links: its models, and any adapter library of MacApps.
    ///   - permissions: The sentences macOS shows when the app asks for a device.
    public static func demoApp(
        _ name: String, displayName: String, identifier: String, sources: String, libraries: [String],
        permissions: [String: Plist.Value] = [:]
    ) -> Project {
        let names: [String: Plist.Value] = ["CFBundleDisplayName": .string(displayName), "CFBundleName": .string(displayName)]
        return Project(
            name: name,
            packages: [.package(path: "../.."), .package(path: "../../../ApplePlatformDemo")],
            targets: [
                .target(
                    name: name,
                    destinations: .macOS,
                    product: .app,
                    bundleId: "io.github.royalpineapple.swifttla.demo.\(identifier)",
                    deploymentTargets: .macOS("14.0"),
                    infoPlist: .extendingDefault(with: permissions.merging(names) { $1 }),
                    sources: ["../../Sources/\(sources)/**"],
                    dependencies: libraries.map { .package(product: $0) },
                    settings: .settings(base: [
                        "SWIFT_VERSION": "5.0",
                        "CODE_SIGN_STYLE": "Automatic",
                        "CODE_SIGN_IDENTITY": "-",
                        "ENABLE_HARDENED_RUNTIME": "NO"
                    ])
                )
            ]
        )
    }
}
