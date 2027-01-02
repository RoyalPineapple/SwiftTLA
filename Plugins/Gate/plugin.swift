import Foundation
import PackagePlugin

/// Runs the gate on every Swift file of the target at each build, and writes each model's TLA+
/// module and configuration into the build folder.
///
///     .target(name: "MyModels", plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")])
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
            if case .target(let input) = dependency, input.name == "SwiftTLACheckedModel" {
                arguments += ["--comparison-root", context.package.directoryURL.path]
                continue
            }
            guard case .target(let target) = dependency, let source = target as? SourceModuleTarget,
                  !["SwiftTLA", "SwiftTLAMacros", "SwiftTLADeclarations", "SwiftTLATesting"].contains(source.name) else { continue }
            for file in source.sourceFiles(withSuffix: "swift") {
                libraries.append(file.url)
                arguments += ["--library-source", source.moduleName, file.url.path]
            }
        }
        // `#check` compiles the target's SIL for its purity scan, which needs the C modules its dependencies bring.
        for case let clang as ClangSourceModuleTarget in module.recursiveTargetDependencies {
            if let headers = clang.publicHeadersDirectoryURL { arguments += ["--c-include", headers.path] }
        }
        let output = context.pluginWorkDirectoryURL.appending(path: "Exported")
        // Publish the typed operations and reductions only after every input passes.
        // Swift requires distinct source basenames within a module, even across directories.
        let names = Set(sources.map { $0.lastPathComponent.lowercased() })
        var filename = "SwiftTLABindings.swift"
        var next = 2
        while names.contains(filename.lowercased()) {
            filename = "SwiftTLABindings\(next).swift"
            next += 1
        }
        let bindings = context.pluginWorkDirectoryURL.appending(path: filename)
        return [.buildCommand(
            displayName: "Checking the models of \(target.name) and writing their TLA+",
            executable: try context.tool(named: "swifttla-export").url,
            arguments: ["--replace-target", "--output", output.path, "--emit-swift", bindings.path, "--module", module.moduleName]
                + arguments + sources.map(\.path),
            inputFiles: sources + libraries,
            outputFiles: [bindings])]
    }
}
