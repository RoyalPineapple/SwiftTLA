import Foundation
import SwiftTLA
import SwiftTLACheckedModel

extension ComparisonArtifact {
    /// Verify the bytes selected by the native binary before decoding any IR.
    static func read(_ input: (path: String, digest: String), declaration: String, file: String,
                     root: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)) throws -> Self {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(input.path)), SHA256.hex(data) == input.digest else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .binding, path: input.path,
                expected: input.digest, actual: "missing or changed comparison input",
                nextSafeAction: "Rebuild the comparison target with SwiftTLAGate.")
        }
        let artifact = try JSONDecoder().decode(Self.self, from: data)
        guard artifact.declaration == declaration, !artifact.inputs.isEmpty,
              artifact.model.span.file.hasSuffix("/" + file) else {
            throw CompilationDiagnostic(code: .unknownReference, stage: .binding, path: input.path,
                expected: declaration, actual: artifact.declaration, nextSafeAction: "Select the artifact for this registration.")
        }
        return artifact
    }
}
