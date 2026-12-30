import Foundation
import SwiftTLA
import SwiftTLACheckedModel

extension ComparisonArtifact {
    /// Verify the bytes selected by the native binary before decoding any IR.
    static func read(_ input: (path: String, digest: String), declaration: String, file: String,
                     root: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)) throws -> Self {
        let url = root.appendingPathComponent(input.path)
        let data = try verified(url, digest: input.digest)
        let artifact = try JSONDecoder().decode(Self.self, from: data)
        guard artifact.declaration == declaration, !artifact.inputs.isEmpty,
              artifact.model.span.file.hasSuffix("/" + file) else {
            throw CompilationDiagnostic(code: .unknownReference, stage: .binding, path: input.path,
                expected: declaration, actual: artifact.declaration, nextSafeAction: "Select the artifact for this registration.")
        }
        let folder = url.deletingLastPathComponent().resolvingSymlinksInPath()
        guard !artifact.outputs.isEmpty || artifact.model.checkedOnlyInHolder else {
            throw EvidenceFormatError.invalidField(record: declaration, field: "compiled comparison outputs")
        }
        for (name, digest) in artifact.outputs {
            let item = folder.appendingPathComponent(name)
            guard !name.split(separator: "/", omittingEmptySubsequences: false).contains(where: {
                $0.isEmpty || $0 == "." || $0 == ".."
            }), item.resolvingSymlinksInPath().path == item.path else {
                throw EvidenceFormatError.invalidField(record: declaration, field: "comparison output path")
            }
            _ = try verified(item, digest: digest)
        }
        return artifact
    }

    private static func verified(_ url: URL, digest: String) throws -> Data {
        guard let data = try? Data(contentsOf: url), SHA256.hex(data) == digest else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .binding, path: url.path,
                expected: digest, actual: "missing or changed comparison input",
                nextSafeAction: "Rebuild the comparison target with SwiftTLAGate.")
        }
        return data
    }
}
