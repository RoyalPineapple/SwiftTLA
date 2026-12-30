import Foundation
@_exported import ParityModels
import SwiftTLA
import SwiftTLACheckedModel

private let fixtureModelRegistrations: [CorpusEntry] = [
    .init(id: "ordered-procedure-call", file: "ValidationModels/OrderedCallModel.swift", scenarios: { [OrderedCallChecks.complete] }),
    .init(id: "counter", file: "ValidationModels/ConfiguredCounter.swift", scenarios: { try ConfiguredCounter.scenarios() }),
    .init(id: "configured-processes", file: "ValidationModels/ConfiguredProcesses.swift", scenarios: { try ConfiguredProcessMachine.scenarios() }),
    .init(id: "weakly-fair-processes", file: "ValidationModels/ConfiguredProcesses.swift",
          scenarios: { try WeaklyFairConfiguredProcessMachine.scenarios() }),
    .init(id: "strongly-fair-processes", file: "ValidationModels/ConfiguredProcesses.swift",
          scenarios: { try StronglyFairConfiguredProcessMachine.scenarios() }),
    .init(id: "constant-state-claims", file: "ValidationModels/ConstantStateClaims.swift", scenarios: { ConstantStateClaims.scenarios() }),
    .init(id: "labelled-property-claims", file: "ValidationModels/LabelledPropertyClaims.swift", scenarios: { LabelledPropertyClaims.scenarios() }),
    .init(id: "parameterized-atomic-steps", file: "ValidationModels/ParameterizedAtomicSteps.swift",
          scenarios: { try ParameterizedAtomicSteps.scenarios() }),
    .init(id: "scoped-reachability-claims", file: "ValidationModels/ScopedReachabilityClaims.swift",
          scenarios: { try ScopedReachabilityClaims.scenarios() }),
    .init(id: "independent-atomic-steps", file: "ValidationModels/IndependentAtomicSteps.swift", scenarios: { IndependentAtomicSteps.scenarios() }),
    .init(id: "configured-dictionary-values", file: "ValidationModels/ConfiguredDictionaryValues.swift",
          scenarios: { try ConfiguredDictionaryValues.scenarios() }),
    .init(id: "nonempty-subset-selection", file: "ValidationModels/NonEmptySubsetSelection.swift",
          scenarios: { try NonEmptySubsetSelectionModel.scenarios() }),
    .init(id: "record-union-ordering", file: "ValidationModels/RecordUnionValues.swift", scenarios: { RecordUnionOrderingModel.scenarios() }),
    .init(id: "record-union-field-domains", file: "ValidationModels/RecordUnionValues.swift",
          scenarios: { RecordUnionFieldDomainModel.scenarios() }),
    .init(id: "record-union-sentinel", file: "ValidationModels/RecordUnionValues.swift", scenarios: { RecordUnionSentinelModel.scenarios() }),
    .init(id: "scoped-temporal-claims", file: "ValidationModels/ScopedTemporalClaims.swift",
          scenarios: { try ScopedTemporalClaims.scenarios() }),
    .init(id: "mixed-step-composition", file: "ValidationModels/MixedStepComposition.swift", scenarios: { MixedStepComposition.scenarios() }),
    .init(id: "recursive-step", file: "ValidationModels/RecursiveStep.swift", scenarios: { RecursiveStep.scenarios() }),
    .init(id: "refinement-counter", file: "ValidationModels/RefinementScenarioCounter.swift",
          scenarios: { try RefinementScenarioCounter.scenarios() }),
    .init(id: "parameterized-refinement-counter", file: "ValidationModels/ParameterizedRefinementCounter.swift",
          scenarios: { try ParameterizedRefinementCounter.scenarios() }),
    .init(id: "recurring-population", file: "ValidationModels/RecurringPopulation.swift", scenarios: { try RecurringPopulation.scenarios() }),
    .init(id: "conditional-temporal-claims", file: "ValidationModels/ConditionalTemporalClaims.swift",
          scenarios: { ConditionalTemporalClaims.scenarios() }),
    .init(id: "transition-property-claims", file: "ValidationModels/TransitionPropertyClaims.swift",
          scenarios: { try TransitionPropertyClaims.scenarios() }),
    .init(id: "selected-checks", file: "ValidationModels/CheckSelectionModels.swift", scenarios: { SelectedChecksModel.scenarios() }),
    .init(id: "unselected-predicates", file: "ValidationModels/CheckSelectionModels.swift", scenarios: { UnselectedPredicateModel.scenarios() })
]

private let comparisonFixtures: [CorpusEntry] = [
    .init(id: "string-literals", file: "ValidationModels/StringLiteralModel.swift", scenarios: {
        typealias Machine = StringLiteralModel
        return [CheckRequest<Machine>("StringLiterals", checking: Set(Machine.Property.allCases))]
    }),
    .init(id: "action-references", file: "ValidationModels/ActionReferencesModel.swift", scenarios: {
        typealias Machine = ActionReferencesModel
        return [CheckRequest<Machine>("ActionReferences", checking: Set(Machine.Property.allCases))]
    })
]
private var upstreamModelRegistrations: [CorpusEntry] { comparisonFixtures + PortCatalog.current.models }
private var modelRegistrations: [CorpusEntry] { fixtureModelRegistrations + upstreamModelRegistrations }

package struct CorpusRenderBatch {
    let root: URL
    private let comparisonRoot: URL
    private let catalog: PortCatalog
    private let registrations: [CorpusEntry]
    package init(root: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)) {
        self.root = root
        // An isolated host job receives the exact private tree paired with its validator.
        // Never consult the checkout for a missing file in that tree.
        comparisonRoot = ProcessInfo.processInfo.environment["SWIFTTLA_COMPARISON_ROOT"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        } ?? root
        catalog = PortCatalog.current
        registrations = fixtureModelRegistrations + comparisonFixtures + catalog.models
    }

    private func input(_ owner: Any.Type, declaration: String) throws -> (path: String, digest: String) {
        let comparison = (owner as? any CheckableModel.Type)?._comparisonInput ?? (owner as? any AssumptionModel.Type)?._comparisonInput
        guard let input = comparison else {
            throw EvidenceFormatError.invalidField(record: declaration, field: "compiled comparison input")
        }
        return input
    }

    /// The host packages only inputs named by this executable, without constructing
    /// a scenario or reading the original Swift files.
    package func comparisonInputs() throws -> [String: String] {
        var selected: [String: String] = [:]
        func select(_ owner: Any.Type, _ name: String) throws {
            let item = try input(owner, declaration: name)
            if let prior = selected.updateValue(item.digest, forKey: item.path), prior != item.digest {
                throw EvidenceFormatError.invalidField(record: name, field: "conflicting comparison input")
            }
        }
        for entry in registrations { try select(entry.owner, entry.declaration) }
        for entry in catalog.assumptions { try select(entry.owner, entry.declaration) }
        return selected
    }

    /// The concrete owner selects its own artifact. Scenario selection
    /// specializes that checked model without opening Swift files again.
    private func model(_ owner: Any.Type, declaration: String, file: String) throws -> CheckedModel {
        let artifact = try ComparisonArtifact.read(input(owner, declaration: declaration), declaration: declaration,
                                                   file: file, root: comparisonRoot)
        if let native = owner as? any CheckableModel.Type,
           native._swiftTLADeclaration?.digest != artifact.digest {
            throw EvidenceFormatError.invalidField(record: declaration, field: "compiled owner identity")
        }
        return artifact.model
    }

    mutating func renderAssumptions(model id: String, validation: String) throws -> any GraphSpecification {
        guard let entry = catalog.assumptions.first(where: { $0.id == id }) else {
            throw EvidenceFormatError.invalidField(record: id, field: "assumption model source")
        }
        let matches = try entry.scenarios().filter { $0.name == validation }
        guard matches.count == 1, let scenario = matches.first else {
            throw EvidenceFormatError.invalidField(record: id, field: "assumption validation selection")
        }
        guard scenario.modelDeclarationName == entry.declaration,
              !entry.compilationIdentity.isEmpty, scenario.compilationIdentity == entry.compilationIdentity else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .binding, path: scenario.name,
                expected: entry.declaration, actual: scenario.modelDeclarationName, nextSafeAction: "Supply an assumption run from this declaration.")
        }
        let checked = try model(entry.owner, declaration: entry.declaration, file: entry.file)
        return try CheckedGraphSpecification(checked: checked, identity: .init(value: entry.compilationIdentity), assumptions: scenario)
    }

    package mutating func render<Scenario: ModelValidationScenario>(_ scenario: Scenario) throws -> any GraphSpecification {
        let owner = Scenario.modelDeclarationName
        guard let entry = registrations.first(where: { $0.declaration == owner }),
              entry.machine == ObjectIdentifier(Scenario.Machine.self),
              !scenario.compilationIdentity.isEmpty, scenario.compilationIdentity == Scenario.Machine._compilationIdentity else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .binding, path: scenario.name,
                expected: owner, actual: String(reflecting: Scenario.Machine.self), nextSafeAction: "Supply a scenario from this model declaration.")
        }
        let checked = try model(entry.owner, declaration: owner, file: entry.file)
        return try CheckedGraphSpecification(checked: checked, declaration: owner, identity: .init(value: scenario.compilationIdentity),
                                             scenario: scenario)
    }
}

/// Native registration and the compiled comparison input must select the same declaration.
package func renderCorpusValidation<Scenario: ModelValidationScenario>(
    _ scenario: Scenario, rendered: (any GraphSpecification)? = nil,
    root: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
) throws -> any GraphSpecification {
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
