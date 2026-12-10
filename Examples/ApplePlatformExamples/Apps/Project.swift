import ProjectDescription

// The example apps as macOS app bundles.
//
// The models and the app code live in the Swift package one folder up. Each app target here compiles the
// package's own SwiftUI sources and links the package's library product, so there is one copy of the code.
// Generate the Xcode project with `tuist generate`; the generated project is not committed.

/// One windowed example: the target's name, the name macOS shows, the folder of its SwiftUI sources in the package, the
/// package library it uses, and the permission sentences macOS shows for it.
func exampleApp(
    _ name: String, displayName: String, identifier: String, sources: String, library: String,
    permissions: [String: Plist.Value] = [:]
) -> Target {
    .target(
        name: name,
        destinations: .macOS,
        product: .app,
        bundleId: "io.github.royalpineapple.swifttla.examples.\(identifier)",
        deploymentTargets: .macOS("14.0"),
        infoPlist: .extendingDefault(with: permissions.merging(["CFBundleDisplayName": .string(displayName), "CFBundleName": .string(displayName)]) { $1 }),
        sources: ["../Sources/\(sources)/**"],
        dependencies: [.package(product: library)],
        settings: .settings(base: [
            "SWIFT_VERSION": "5.0",
            "CODE_SIGN_STYLE": "Automatic",
            "CODE_SIGN_IDENTITY": "-",
            "ENABLE_HARDENED_RUNTIME": "NO"
        ])
    )
}

let project = Project(
    name: "SwiftTLAExamples",
    packages: [.package(path: "..")],
    targets: [
        exampleApp("SortVisualizer", displayName: "Sort Visualizer", identifier: "sort-visualizer", sources: "SortVisualizer", library: "SortAlgorithms"),
        exampleApp("SortedMerge", displayName: "Sorted Merge", identifier: "sorted-merge", sources: "SortedMergeExample", library: "MergeAlgorithm"),
        exampleApp(
            "BluetoothBrowser", displayName: "Bluetooth Browser", identifier: "bluetooth-browser", sources: "BluetoothExample", library: "Bluetooth",
            permissions: ["NSBluetoothAlwaysUsageDescription": "Scan for nearby Bluetooth peripherals and browse their services."]),
        exampleApp(
            "Camera", displayName: "Camera", identifier: "camera", sources: "AVPipelineExample", library: "AVPipeline",
            permissions: ["NSCameraUsageDescription": "Take photos and record videos from your camera."])
    ]
)
