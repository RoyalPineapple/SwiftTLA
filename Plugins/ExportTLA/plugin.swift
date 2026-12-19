import Foundation
import PackagePlugin

/// `swift package export-tla --output Exported Sources/MyModels`
///
/// Runs `swifttla-export` on the given files or folders. See that tool for the arguments.
@main struct ExportTLA: CommandPlugin {
    func performCommand(context: PluginContext, arguments: [String]) async throws {
        let tool = try context.tool(named: "swifttla-export")
        let process = Process()
        process.executableURL = tool.url
        process.arguments = arguments
        process.currentDirectoryURL = context.package.directoryURL
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw Failed(status: process.terminationStatus) }
    }

    struct Failed: Error, CustomStringConvertible {
        let status: Int32
        var description: String { "swifttla-export failed with status \(status)" }
    }
}
