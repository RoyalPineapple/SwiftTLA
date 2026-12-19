import Foundation
import PackagePlugin

/// Runs the gate on every Swift file of the target at each build, and writes each model's TLA+
/// module and configuration into the build folder.
///
///     .target(name: "MyModels", plugins: [.plugin(name: "SwiftTLAModuleGate", package: "SwiftTLA")])
///
/// A refusal fails the build at the authored line. All the work is done by `swifttla-export`, a
/// plain command-line tool, so a build system without package plugins can run the same command.
@main struct SwiftTLAModuleGate: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        guard let module = target as? SourceModuleTarget else { return [] }
        let sources = module.sourceFiles(withSuffix: "swift").map(\.url)
        if sources.isEmpty { return [] }
        let output = context.pluginWorkDirectoryURL.appending(path: "Exported")
        // The tool writes this file last and only when nothing was refused. It is compiled into the
        // target, so the target itself carries the fact that its whole module went through the gate.
        let record = context.pluginWorkDirectoryURL.appending(path: "SwiftTLAModuleGateRecord.swift")
        return [.buildCommand(
            displayName: "Checking the models of \(target.name) and writing their TLA+",
            executable: try context.tool(named: "swifttla-export").url,
            arguments: ["--output", output.path, "--record", record.path] + sources.map(\.path),
            inputFiles: sources,
            outputFiles: [record])]
    }
}
