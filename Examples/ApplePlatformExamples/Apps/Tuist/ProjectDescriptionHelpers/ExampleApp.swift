import ProjectDescription

extension Project {
    /// The project of one example app: a macOS app bundle built from the example package.
    ///
    /// The models and the app code live in the Swift package two folders up. The app target compiles that
    /// package's own SwiftUI sources and links its library product, so there is one copy of the code.
    ///
    /// - Parameters:
    ///   - name: The project and target name, without spaces.
    ///   - displayName: The name macOS shows in the Dock and the menu bar.
    ///   - identifier: The last part of the bundle identifier.
    ///   - sources: The folder of the app's SwiftUI sources under the package's `Sources`.
    ///   - library: The package library product that holds the app's models.
    ///   - permissions: The sentences macOS shows when the app asks for a device.
    public static func exampleApp(
        _ name: String, displayName: String, identifier: String, sources: String, library: String,
        permissions: [String: Plist.Value] = [:],
        extraPackages: [Package] = [], extraTargets: [Target] = [], schemes: [Scheme] = []
    ) -> Project {
        let names: [String: Plist.Value] = ["CFBundleDisplayName": .string(displayName), "CFBundleName": .string(displayName)]
        return Project(
            name: name,
            packages: [.package(path: "../..")] + extraPackages,
            targets: [
                .target(
                    name: name,
                    destinations: .macOS,
                    product: .app,
                    bundleId: "io.github.royalpineapple.swifttla.examples.\(identifier)",
                    deploymentTargets: .macOS("14.0"),
                    infoPlist: .extendingDefault(with: permissions.merging(names) { $1 }),
                    sources: ["../../Sources/\(sources)/**"],
                    dependencies: [.package(product: library)],
                    settings: .settings(base: [
                        "SWIFT_VERSION": "5.0",
                        "CODE_SIGN_STYLE": "Automatic",
                        "CODE_SIGN_IDENTITY": "-",
                        "ENABLE_HARDENED_RUNTIME": "NO"
                    ])
                )
            ] + extraTargets,
            schemes: schemes
        )
    }
}
