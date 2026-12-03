import Foundation
import SwiftTLA
import SwiftTLANativeCompiler

private struct AssumptionModelRegistration: Sendable {
    let id: String
    let file: String
    let declaration: String
    let scenarios: @Sendable () throws -> [any AssumptionValidationScenario]
}

private let assumptionModels: [AssumptionModelRegistration] = [
    .init(id: "block-dag-test", file: "Examples/dag-consensus/BlockDAGAssumptions.swift", declaration: "BlockDAGAssumptions", scenarios: { try BlockDAGAssumptions.validationScenarios() }),
    .init(id: "reachability-assumptions", file: "Examples/MisraReachability/ReachabilityAssumptions.swift", declaration: "ReachabilityAssumptions", scenarios: { try ReachabilityAssumptions.validationScenarios() }),
    .init(id: "car-talk-puzzle", file: "Examples/CarTalkPuzzle/CarTalkPuzzle.swift", declaration: "CarTalkPuzzleModel", scenarios: { try CarTalkPuzzleModel.validationScenarios() }),
    .init(id: "print-values", file: "Examples/SpecifyingSystems/AsynchronousInterface/PrintValues.swift", declaration: "PrintValuesModel", scenarios: { try PrintValuesModel.validationScenarios() }),
    .init(id: "simple-math", file: "Examples/SpecifyingSystems/SimpleMath/SimpleMath.swift", declaration: "SimpleMathModel", scenarios: { try SimpleMathModel.validationScenarios() }),
    .init(id: "sums-even", file: "Examples/sums_even/SumsEven.swift", declaration: "SumsEvenModel", scenarios: { try SumsEvenModel.validationScenarios() }),
    .init(id: "stones", file: "Examples/Stones/Stones.swift", declaration: "StonesModel", scenarios: { try StonesModel.validationScenarios() })
]

func renderCorpusAssumptions(model id: String, validation name: String, root: URL) throws -> RenderedSpecification {
    guard let registration = assumptionModels.first(where: { $0.id == id }) else {
        throw EvidenceFormatError.invalidField(record: id, field: "assumption model source")
    }
    let directory = root.appendingPathComponent("Sources/UpstreamParity")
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
