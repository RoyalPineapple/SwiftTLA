import Foundation
import UpstreamParity
import SwiftTLA

private struct Manifest: Codable {
    let schema: String
    let swiftTLASHA: String
    let cases: [Case]

    struct Case: Codable {
        let id: String
        let module: String
        let files: [File]

        struct File: Codable {
            let path: String
            let sha256: String
        }
    }
}

private enum ExportError: Error, CustomStringConvertible {
    case usage
    case outputExists(String)

    var description: String {
        switch self {
        case .usage:
            return "Usage: tlc-validate oracle export-pluscal --output <directory> --swift-tla-sha <sha> <case-id> ..."
        case .outputExists(let path):
            return "Output directory already exists: \(path)"
        }
    }
}

private func write(_ data: Data, relativePath: String, under root: URL) throws -> Manifest.Case.File {
    let destination = root.appendingPathComponent(relativePath)
    try FileManager.default.createDirectory(
        at: destination.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try data.write(to: destination, options: Data.WritingOptions.atomic)
    return .init(path: relativePath, sha256: SHA256.hex(data))
}

private func write(_ text: String, relativePath: String, under root: URL) throws -> Manifest.Case.File {
    try write(Data(text.utf8), relativePath: relativePath, under: root)
}

func exportPlusCal(_ args: [String]) throws {
    guard args.count >= 5, args[0] == "--output", args[2] == "--swift-tla-sha",
          !args[3].isEmpty else { throw ExportError.usage }
    let output = URL(fileURLWithPath: args[1]).standardizedFileURL
    let ids = args.dropFirst(4)
    guard Set(ids).count == ids.count else { throw ExportError.usage }
    let root = try RetainedFiles.projectRoot(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    let registry = try decode(FiniteGraphManifest.self, at: root.appendingPathComponent("Verification/FiniteGraph/cases.json"))
    guard !FileManager.default.fileExists(atPath: output.path) else {
        throw ExportError.outputExists(output.path)
    }
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

    var exported = Set<String>()
    let cases = try ids.map { caseID -> Manifest.Case in
        guard let port = registry.cases.first(where: { $0.id == caseID }) else { throw ExportError.usage }
        let rendered = try port.renderModel(root: root)
        let bundle = rendered.tlaBundle
        let id = bundle.root.name.lowercased() + "-upstream-port"
        guard exported.insert(id).inserted else { throw ExportError.usage }
        let plusCalBundle = try rendered.plusCalBundle()

        var files = [Manifest.Case.File]()
        files.append(try write(bundle.root.tla, relativePath: "\(id)/swift/\(bundle.root.name).tla", under: output))
        files.append(try write(bundle.cfg, relativePath: "\(id)/swift/\(bundle.root.name).cfg", under: output))
        for imported in bundle.imports {
            files.append(try write(imported.tla, relativePath: "\(id)/imports/\(imported.name).tla", under: output))
        }
        files.append(try write(plusCalBundle.root.tla, relativePath: "\(id)/pluscal/\(plusCalBundle.root.name).tla", under: output))
        files.append(try write(plusCalBundle.cfg, relativePath: "\(id)/pluscal/\(bundle.root.name).cfg", under: output))
        return .init(id: id, module: bundle.root.name, files: files.sorted { $0.path < $1.path })
    }

    let manifest = Manifest(schema: "CanonicalCorpusExport", swiftTLASHA: args[3], cases: cases)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(manifest)
    try data.write(
        to: output.appendingPathComponent("manifest.json"),
        options: Data.WritingOptions.atomic
    )
}
