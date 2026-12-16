import Foundation
import SwiftTLA
import SwiftTLACompiler

private let fixtureModelRegistrations: [PortModel] = [
    .init(id: "checking-postcondition", file: "ValidationModels/CheckingPostcondition.swift", scenarios: { try CheckingPostconditionModel.Machine.validationScenarios() }),
    .init(id: "counter", file: "ValidationModels/ConfiguredCounter.swift", scenarios: { try ConfiguredCounter.Machine.validationScenarios() }),
    .init(id: "configured-processes", file: "ValidationModels/ConfiguredProcesses.swift", scenarios: { try ConfiguredProcessMachine.Machine.validationScenarios() }),
    .init(id: "weakly-fair-processes", file: "ValidationModels/ConfiguredProcesses.swift", scenarios: { try WeaklyFairConfiguredProcessMachine.Machine.validationScenarios() }),
    .init(id: "strongly-fair-processes", file: "ValidationModels/ConfiguredProcesses.swift", scenarios: { try StronglyFairConfiguredProcessMachine.Machine.validationScenarios() }),
    .init(id: "recurring-population", file: "ValidationModels/RecurringPopulation.swift", scenarios: { try RecurringPopulation.Machine.validationScenarios() }),
    .init(id: "scoped-temporal-claims", file: "ValidationModels/ScopedTemporalClaims.swift",
          scenarios: { try ScopedTemporalClaims.Machine.validationScenarios() }),
    .init(id: "conditional-temporal-claims", file: "ValidationModels/ConditionalTemporalClaims.swift",
          scenarios: { ConditionalTemporalClaims.scenarios() }),
    .init(id: "transition-property-claims", file: "ValidationModels/TransitionPropertyClaims.swift",
          scenarios: { try TransitionPropertyClaims.scenarios() }),
    .init(id: "independent-atomic-steps", file: "ValidationModels/IndependentAtomicSteps.swift", scenarios: { IndependentAtomicSteps.scenarios() }),
    .init(id: "mixed-step-composition", file: "ValidationModels/MixedStepComposition.swift", scenarios: { try MixedStepComposition.Machine.validationScenarios() }),
    .init(id: "ordered-procedure-call", file: "ValidationModels/OrderedCallModel.swift", scenarios: { try OrderedCallModel.Machine.validationScenarios() }),
    .init(id: "recursive-step", file: "ValidationModels/RecursiveStep.swift", scenarios: { RecursiveStep.scenarios() }),
    .init(id: "parameterized-atomic-steps", file: "ValidationModels/ParameterizedAtomicSteps.swift",
          scenarios: { try ParameterizedAtomicSteps.scenarios() }),
    .init(id: "configured-dictionary-values", file: "ValidationModels/ConfiguredDictionaryValues.swift",
          scenarios: { try ConfiguredDictionaryValues.scenarios() }),
    .init(id: "nonempty-subset-selection", file: "ValidationModels/NonEmptySubsetSelection.swift",
          scenarios: { try NonEmptySubsetSelectionModel.scenarios() }),
    .init(id: "record-union-ordering", file: "ValidationModels/RecordUnionValues.swift", scenarios: { RecordUnionOrderingModel.scenarios() }),
    .init(id: "record-union-field-domains", file: "ValidationModels/RecordUnionValues.swift", scenarios: { RecordUnionFieldDomainModel.scenarios() }),
    .init(id: "record-union-sentinel", file: "ValidationModels/RecordUnionValues.swift", scenarios: { RecordUnionSentinelModel.scenarios() }),
    .init(id: "scoped-reachability-claims", file: "ValidationModels/ScopedReachabilityClaims.swift", scenarios: { try ScopedReachabilityClaims.Machine.validationScenarios() }),
    .init(id: "constant-state-claims", file: "ValidationModels/ConstantStateClaims.swift", scenarios: { ConstantStateClaims.scenarios() }),
    .init(id: "labelled-property-claims", file: "ValidationModels/LabelledPropertyClaims.swift", scenarios: { LabelledPropertyClaims.scenarios() }),
    .init(id: "refinement-counter", file: "ValidationModels/RefinementScenarioCounter.swift", scenarios: { try RefinementScenarioCounter.Machine.validationScenarios() }),
    .init(id: "parameterized-refinement-counter", file: "ValidationModels/ParameterizedRefinementCounter.swift",
          scenarios: { try ParameterizedRefinementCounter.scenarios() }),
    .init(id: "selected-checks", file: "ValidationModels/CheckSelectionModels.swift", scenarios: { try SelectedChecksModel.Machine.validationScenarios() }),
    .init(id: "unselected-predicates", file: "ValidationModels/CheckSelectionModels.swift", scenarios: { UnselectedPredicateModel.scenarios() })
]

private let fixtureRefinementSources = [
    "ParameterizedAbstractCounter": "ValidationModels/ParameterizedRefinementCounter.swift"
]

private let comparisonFixtures: [PortModel] = [
    .init(id: "string-literals", file: "ValidationModels/StringLiteralModel.swift", scenarios: {
        typealias Machine = StringLiteralModel.Machine
        return [Machine.ValidationScenario.run("StringLiterals", checking: Set(Machine.Property.allCases))]
    }),
    .init(id: "action-references", file: "ValidationModels/ActionReferencesModel.swift", scenarios: {
        typealias Machine = ActionReferencesModel.Machine
        return [Machine.ValidationScenario.run("ActionReferences", checking: Set(Machine.Property.allCases))]
    })
]
private var upstreamModelRegistrations: [PortModel] { comparisonFixtures + PortCatalog.current.models }
private var modelRegistrations: [PortModel] { fixtureModelRegistrations + upstreamModelRegistrations }

package struct CorpusRenderBatch {
    let root: URL
    private let catalog: PortCatalog
    private let registrations: [PortModel]
    private struct Input: Hashable {
        let file: URL
        let declaration: String
        let withImports: Bool
    }
    private var models: [Input: (bytes: Data, model: CompiledModel)] = [:]

    package init(root: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)) {
        self.root = root
        catalog = PortCatalog.current
        registrations = fixtureModelRegistrations + comparisonFixtures + catalog.models
    }

    private mutating func compile(_ file: URL, declaration: String, withImports: Bool) throws -> CompiledModel {
        let key = Input(file: file, declaration: declaration, withImports: withImports)
        let bytes = try Data(contentsOf: file)
        if let prior = models[key], prior.bytes == bytes { return prior.model }
        guard let source = String(data: bytes, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        let model = try CompiledModel(source: source, declarationNamed: declaration, fileName: file.path,
            linked: withImports ? catalog.linked : TLAStandardLibrary.linked)
        models[key] = (bytes, model)
        return model
    }

    private mutating func loadRegisteredModel(_ name: String) throws -> CompiledModel {
        let declaration = name.hasSuffix(".Machine") ? String(name.dropLast(".Machine".count)) : name
        let file = registrations.first { $0.declaration == declaration }?.file
            ?? fixtureRefinementSources[declaration]
            ?? catalog.refinements[declaration]
        guard let file else { throw EvidenceFormatError.invalidField(record: name, field: "authored model source") }
        let directory: URL
        if file.hasPrefix("ValidationModels/") {
            let local = root.appendingPathComponent("Sources/UpstreamParity")
            directory = FileManager.default.fileExists(atPath: local.appendingPathComponent(file).path)
                ? local : URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        } else {
            directory = root.appendingPathComponent(catalog.modelDirectory)
        }
        return try compile(directory.appendingPathComponent(file), declaration: declaration, withImports: true)
    }

    mutating func renderAssumptions(model id: String, validation: String) throws -> RenderedSpecification {
        guard let entry = catalog.assumptions.first(where: { $0.id == id }) else {
            throw EvidenceFormatError.invalidField(record: id, field: "assumption model source")
        }
        let file = root.appendingPathComponent(catalog.modelDirectory).appendingPathComponent(entry.file)
        let matches = try entry.scenarios().filter { $0.name == validation }
        guard matches.count == 1, let scenario = matches.first else {
            throw EvidenceFormatError.invalidField(record: id, field: "assumption validation selection")
        }
        return try compile(file, declaration: entry.declaration, withImports: false).render(validation: scenario)
    }

    package mutating func render<Scenario: ModelValidationScenario>(_ scenario: Scenario) throws -> RenderedSpecification {
        let owner = Scenario.modelDeclarationName
        let compiled = try loadRegisteredModel(owner)
        var pending = compiled.refinementTargetNames
        var targets: [String: CompiledModel] = [:]
        while let name = pending.popLast() {
            guard targets[name] == nil else { continue }
            let target = try loadRegisteredModel(name)
            targets[name] = target
            pending.append(contentsOf: target.refinementTargetNames)
        }
        return try compiled.render(validation: scenario, linking: Array(targets.values))
    }
}

/// The native registration and the source file select the same declaration independently.
package func renderCorpusValidation<Scenario: ModelValidationScenario>(_ scenario: Scenario,
    rendered: RenderedSpecification? = nil, root: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)) throws -> RenderedSpecification {
    if let rendered {
        guard let selection = rendered.compiledValidation, selection.name == scenario.name,
              selection.model.value == scenario.compilationIdentity,
              case .compiled = rendered.tlaBundle.provenance else {
            throw EvidenceFormatError.invalidField(record: scenario.name, field: "compiled validation identity")
        }
        return rendered
    }
    var batch = CorpusRenderBatch(root: root)
    return try batch.render(scenario)
}

func hasUpstreamModelValidationRegistration(_ id: String) -> Bool {
    upstreamModelRegistrations.contains { $0.id == id }
}

package func modelValidationScenarios(for id: String) throws -> [any ModelValidationScenario]? {
    guard let registration = modelRegistrations.first(where: { $0.id == id }) else { return nil }
    return try registration.scenarios()
}

package func modelValidationScenarios(caseID: String? = nil) throws -> [(id: String, scenario: any ModelValidationScenario)] {
    let root = try RetainedFiles.projectRoot(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
        from: Data(contentsOf: root.appendingPathComponent("Verification/FiniteGraph/cases.json")))
    if let caseID, let entry = manifest.cases.first(where: { $0.id == caseID }) {
        guard let scenario = try entry.resolveScenario() else { return [] }
        return [(caseID, scenario)]
    }
    let models = modelRegistrations.filter { model in
        caseID.map { $0.hasPrefix("diagnostic-\(model.id)-") } ?? true
    }
    let resolved = try models.flatMap { model in
        let scenarios = try model.scenarios()
        guard !scenarios.isEmpty else {
            throw EvidenceFormatError.invalidField(record: model.id, field: "no scenarios")
        }
        return try scenarios.flatMap { scenario in
            let caseIDs = manifest.cases.compactMap { declaration -> String? in
                guard declaration.sourceModel.rawValue == model.id,
                      declaration.scenario == scenario.name else { return nil }
                if case .assumptionsOnly = declaration.comparisonMode { return nil }
                return declaration.id
            }
            if !caseIDs.isEmpty {
                return caseIDs.map { (id: $0, scenario: scenario) }
            }
            let diagnosticID = "diagnostic-\(model.id)-\(scenario.name.lowercased())"
            guard diagnosticID.range(of: "^[a-z0-9_-]+$", options: .regularExpression) != nil else {
                throw EvidenceFormatError.invalidField(record: model.id, field: "scenario ID")
            }
            return [(id: diagnosticID, scenario: scenario)]
        }
    }
    guard Set(resolved.map(\.id)).count == resolved.count else {
        throw EvidenceFormatError.invalidField(record: "model validation scenarios", field: "duplicate case ID")
    }
    return caseID.map { id in resolved.filter { $0.id == id } } ?? resolved
}
