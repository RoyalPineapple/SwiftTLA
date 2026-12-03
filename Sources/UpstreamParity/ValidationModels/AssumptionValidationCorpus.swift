import Foundation
import SwiftTLA
import SwiftTLANativeCompiler

private var assumptionModels: [PortAssumptions] { PortCatalog.current.assumptions }

func renderCorpusAssumptions(model id: String, validation name: String, root: URL) throws -> RenderedSpecification {
    guard let registration = assumptionModels.first(where: { $0.id == id }) else {
        throw EvidenceFormatError.invalidField(record: id, field: "assumption model source")
    }
    let directory = root.appendingPathComponent(PortCatalog.current.modelDirectory)
    let model = try CompiledModel(contentsOf: directory.appendingPathComponent(registration.file), declarationNamed: registration.declaration)
    return try model.render(validation: name)
}

func renderCorpusAssumptions(caseID: String, validation: String) throws -> RenderedSpecification {
    let root = try RetainedFiles.projectRoot(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    let url = root.appendingPathComponent("Verification/FiniteGraph/cases.json")
    let cases = try JSONDecoder().decode(FiniteGraphManifest.self, from: Data(contentsOf: url)).cases
    guard let entry = cases.first(where: { $0.id == caseID && $0.scenario == validation && hasAssumptionValidationRegistration($0.sourceModel.rawValue) }) else {
        throw EvidenceFormatError.invalidField(record: caseID, field: "authored assumption validation")
    }
    return try renderCorpusAssumptions(model: entry.sourceModel.rawValue, validation: validation, root: root)
}

func hasAssumptionValidationRegistration(_ id: String) -> Bool {
    assumptionModels.contains { $0.id == id }
}

func assumptionValidationScenarios(for id: String) throws -> [any AssumptionValidationScenario]? {
    guard let model = assumptionModels.first(where: { $0.id == id }) else { return nil }
    return try model.scenarios()
}

package func assumptionValidationScenarios() throws -> [(id: String, scenario: any AssumptionValidationScenario)] {
    let root = try RetainedFiles.projectRoot(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
        from: Data(contentsOf: root.appendingPathComponent("Verification/FiniteGraph/cases.json")))
    return try manifest.cases.compactMap { declaration in
        guard let scenario = try declaration.resolveAssumptionScenario() else { return nil }
        return (declaration.id, scenario)
    }
}
