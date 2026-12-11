import Foundation
import PackagePlugin

/// The build-tool plugin of the probe: one command per target expands all of its model files together,
/// so shared declarations of the same target reach every model. Inputs: `*.swifttla` (models, which the
/// Swift compiler does not compile) and `*.tlatypes` (shared types). Outputs: one `.swift` per model and
/// `SharedTypes.swift`.
@main
struct GenerateModelsPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        guard let module = target as? SourceModuleTarget else { return [] }
        let files = module.sourceFiles.map(\.url)
        let models = files.filter { $0.pathExtension == "swifttla" }.sorted { $0.path < $1.path }
        let types = files.filter { $0.pathExtension == "tlatypes" }.sorted { $0.path < $1.path }
        guard !models.isEmpty else { return [] }
        let directory = context.pluginWorkDirectoryURL
        var outputs = models.map { directory.appending(path: $0.deletingPathExtension().lastPathComponent + ".swift") }
        if !types.isEmpty { outputs.append(directory.appending(path: "SharedTypes.swift")) }
        return [.buildCommand(
            displayName: "Generating \(models.count) models of \(target.name)",
            executable: try context.tool(named: "GenerateModels").url,
            arguments: ["--out", directory.path] + types.flatMap { ["--types", $0.path] } + models.map(\.path),
            inputFiles: models + types,
            outputFiles: outputs)]
    }
}
