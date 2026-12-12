import Foundation
import SwiftTLA
import SwiftTLANativeCompiler

private var assumptionModels: [PortAssumptions] { PortCatalog.current.assumptions }

func renderCorpusAssumptions(model id: String, validation name: String, root: URL) throws -> RenderedSpecification {
    var batch = CorpusRenderBatch(root: root)
    return try batch.renderAssumptions(model: id, validation: name)
}

func renderCorpusAssumptions(caseID: String, validation: String) throws -> RenderedSpecification {
    let root = try RetainedFiles.projectRoot(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    var batch = CorpusRenderBatch(root: root)
    return try batch.renderAssumptions(caseID: caseID, validation: validation)
}

extension CorpusRenderBatch {
    mutating func renderAssumptions(caseID: String, validation: String) throws -> RenderedSpecification {
        let url = root.appendingPathComponent("Verification/FiniteGraph/cases.json")
        let cases = try JSONDecoder().decode(FiniteGraphManifest.self, from: Data(contentsOf: url)).cases
        guard let entry = cases.first(where: {
            $0.id == caseID && $0.scenario == validation && hasAssumptionValidationRegistration($0.sourceModel.rawValue)
        }) else {
            throw EvidenceFormatError.invalidField(record: caseID, field: "authored assumption validation")
        }
        return try renderAssumptions(model: entry.sourceModel.rawValue, validation: validation)
    }
}

func hasAssumptionValidationRegistration(_ id: String) -> Bool {
    assumptionModels.contains { $0.id == id }
}

func assumptionValidationScenarios(for id: String) throws -> [any AssumptionValidationScenario]? {
    guard let model = assumptionModels.first(where: { $0.id == id }) else { return nil }
    return try model.scenarios()
}

package func assumptionValidationScenarios(caseID: String? = nil) throws -> [(id: String, scenario: any AssumptionValidationScenario)] {
    let root = try RetainedFiles.projectRoot(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
        from: Data(contentsOf: root.appendingPathComponent("Verification/FiniteGraph/cases.json")))
    return try manifest.cases.compactMap { declaration in
        guard caseID == nil || declaration.id == caseID,
              let scenario = try declaration.resolveAssumptionScenario() else { return nil }
        return (declaration.id, scenario)
    }
}
