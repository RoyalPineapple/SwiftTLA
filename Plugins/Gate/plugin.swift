import Foundation
import PackagePlugin

/// Runs the gate on every Swift file of the target at each build, and writes each model's TLA+
/// module and configuration into the build folder.
///
///     .target(name: "MyModels", swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
///             plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")])
///
/// The plugin API does not show a target's settings, so the record file it adds checks
/// `hasFeature(MemberImportVisibility)` itself and stops the build without it: the gate reads only
/// this target, and without the feature a member another module adds to a standard type reaches
/// every file of it.
///
/// A refusal fails the build at the authored line. All the work is done by `swifttla-export`, a
/// plain command-line tool, so a build system without package plugins can run the same command.
@main struct SwiftTLAGate: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        guard let module = target as? SourceModuleTarget else { return [] }
        let sources = module.sourceFiles(withSuffix: "swift").map(\.url)
        if sources.isEmpty { return [] }
        // Local dependencies can provide @TLALibrary functions and @TLAShared value enums. The gate checks
        // their complete sources before admitting the import.
        var libraries: [URL] = []
        var arguments: [String] = []
        for dependency in module.dependencies {
            guard case .target(let target) = dependency, let source = target as? SourceModuleTarget,
                  !["SwiftTLA", "SwiftTLAMacros", "SwiftTLADeclarations", "SwiftTLATesting"].contains(source.name) else { continue }
            for file in source.sourceFiles(withSuffix: "swift") {
                libraries.append(file.url)
                arguments += ["--library-source", source.moduleName, file.url.path]
            }
        }
        let output = context.pluginWorkDirectoryURL.appending(path: "Exported")
        // The tool writes this file last and only when nothing was refused. It is compiled into the
        // target, so the target itself carries the fact that its whole module went through the gate.
        // Swift requires distinct source basenames within a module, even across directories.
        let names = Set(sources.map { $0.lastPathComponent.lowercased() })
        var filename = "SwiftTLAGateRecord.swift"
        var next = 2
        while names.contains(filename.lowercased()) {
            filename = "SwiftTLAGateRecord\(next).swift"
            next += 1
        }
        let record = context.pluginWorkDirectoryURL.appending(path: filename)
        return [.buildCommand(
            displayName: "Checking the models of \(target.name) and writing their TLA+",
            executable: try context.tool(named: "swifttla-export").url,
            arguments: ["--output", output.path, "--record", record.path, "--module", module.moduleName] + arguments + sources.map(\.path),
            inputFiles: sources + libraries,
            outputFiles: [record])]
    }
}
