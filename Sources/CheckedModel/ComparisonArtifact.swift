/// Serialized once by the same whole-target read that emitted the native
/// binding. The digest of this file is compiled into the concrete owner.
/// Inputs include the entire target and the libraries supplied to the gate.
package struct ComparisonArtifact: Codable {
    package let declaration: String
    package let digest: String
    package let inputs: String
    package let outputs: [String: String]
    package let model: Model

    package init(declaration: String, digest: String, inputs: String, outputs: [String: String], model: Model) {
        self.declaration = declaration
        self.digest = digest
        self.inputs = inputs
        self.outputs = outputs
        self.model = model
    }
}
