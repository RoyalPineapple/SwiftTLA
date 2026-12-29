/// Conformance emitted only for comparison targets. Ordinary applications never
/// need the compiler or a path into the host build directory.
package protocol ComparisonInput {
    static var _comparisonInput: (path: String, digest: String) { get }
}

/// Serialized once by the same whole-target read that emitted the native
/// binding. The digest of this file is compiled into the concrete owner.
/// Inputs include the entire target and the libraries supplied to the gate.
package struct ComparisonArtifact: Codable {
    package let declaration: String
    package let digest: String
    package let inputs: String
    package let model: Model

    package init(declaration: String, digest: String, inputs: String, model: Model) {
        self.declaration = declaration
        self.digest = digest
        self.inputs = inputs
        self.model = model
    }
}
