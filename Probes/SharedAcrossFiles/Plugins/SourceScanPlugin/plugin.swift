import Foundation
import PackagePlugin

/// Option 2: a build-tool plugin. It can SEE the source files of its target and of every target that
/// target depends on, and it can ADD generated Swift files to the target. It cannot remove or rewrite
/// the author's files, add attributes to their members, or add stored properties to their types.
@main
struct SourceScanPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        guard let module = target as? SourceModuleTarget else { return [] }
        var inputs: [URL] = module.sourceFiles(withSuffix: "swift").map(\.url)
        for dependency in module.recursiveTargetDependencies.compactMap({ $0 as? SourceModuleTarget }) {
            inputs += dependency.sourceFiles(withSuffix: "swift").map(\.url)
        }
        let output = context.pluginWorkDirectoryURL.appending(path: "VisibleSources.swift")
        return [.buildCommand(
            displayName: "Scanning \(inputs.count) source files visible to \(target.name)",
            executable: try context.tool(named: "SourceScanTool").url,
            arguments: [output.path] + inputs.map(\.path),
            inputFiles: inputs,
            outputFiles: [output])]
    }
}
