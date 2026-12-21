import Foundation
import SwiftTLA
import SwiftTLAGateCore

extension PortCatalog.Sources {
    /// Check the exact Swift files that produced the registered machine. A stale
    /// root, shared declaration or linked target is a different compilation.
    func check(declaration: String, file: URL, directory: URL, resolve: (String) -> URL?) throws -> Gate.Result {
        let rootFile = file.standardizedFileURL
        func input(_ file: URL, in owner: String) throws -> (file: String, source: String) {
            let bytes = try Data(contentsOf: file)
            guard let source = String(data: bytes, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
            let key = owner + "/" + file.lastPathComponent
            guard SHA256.hex(bytes) == digests[key] else {
                if file == rootFile, !Gate.check(source: source, file: file.path).declarations.contains(where: { $0.record.name == declaration }) {
                    throw CompilationDiagnostic(code: .unknownReference, stage: .binding, path: file.path,
                        expected: declaration, actual: "no matching checked declaration", nextSafeAction: "Supply the model's source.")
                }
                throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .binding, path: file.path,
                    expected: "the source compiled into " + owner, actual: key, nextSafeAction: "Rebuild after changing the source.")
            }
            return (file.path, source)
        }

        var sources: [(file: String, source: String)] = []
        var visited = Set<String>()
        var pending = shared.map { directory.appendingPathComponent($0) } + [file]
        while let next = pending.popLast() {
            let path = next.standardizedFileURL
            guard visited.insert(path.path).inserted else { continue }
            let source = try input(path, in: module)
            sources.append(source)
            pending.append(contentsOf: Gate.dependencies(in: source.source).compactMap(resolve))
        }
        var linked: [String: [(file: String, source: String)]] = [:]
        for (owner, paths) in libraries {
            linked[owner] = try paths.map { try input(directory.appendingPathComponent($0).standardizedFileURL, in: owner) }
        }
        let result = Gate.check(sources: sources.sorted { $0.file < $1.file }, libraries: linked)
        guard result.declarations.contains(where: { $0.record.name == declaration && $0.model.span.file == file.standardizedFileURL.path }) else {
            throw EvidenceFormatError.invalidField(record: declaration, field: result.diagnostics.isEmpty
                ? "registered source declaration" : result.diagnostics.map(\.description).joined(separator: "\n"))
        }
        return result
    }
}
