import Foundation
@_exported import ParityModels
import SwiftTLA
import SwiftTLACompiler
import SwiftTLAGateCore

private let checkedFixtures: [PortModel] = [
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

private let fixtureModelRegistrations: [PortModel] = checkedFixtures + [
    .init(id: "ordered-procedure-call", file: "ValidationModels/OrderedCallModel.swift", scenarios: { [OrderedCallChecks.complete] })
]

private let fixtureRefinementSources = [
    "ParameterizedAbstractCounter": "ValidationModels/ParameterizedRefinementCounter.swift",
    "RefinementUnitCounter": "ValidationModels/RefinementScenarioCounter.swift"
]

private let comparisonFixtures: [PortModel] = [
    .init(id: "string-literals", file: "ValidationModels/StringLiteralModel.swift", scenarios: {
        typealias Machine = StringLiteralModel.Machine
        return [CheckRequest<Machine>("StringLiterals", checking: Set(Machine.Property.allCases))]
    }),
    .init(id: "action-references", file: "ValidationModels/ActionReferencesModel.swift", scenarios: {
        typealias Machine = ActionReferencesModel.Machine
        return [CheckRequest<Machine>("ActionReferences", checking: Set(Machine.Property.allCases))]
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
    private struct AuthoredModel {
        let file: URL
        let source: String
        let model: CompiledModel
    }
    private var models: [Input: AuthoredModel] = [:]

    package init(root: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)) {
        self.root = root
        catalog = PortCatalog.current
        registrations = fixtureModelRegistrations + comparisonFixtures + catalog.models
    }

    private mutating func compile(_ file: URL, declaration: String, withImports: Bool) throws -> AuthoredModel {
        let key = Input(file: file, declaration: declaration, withImports: withImports)
        let bytes = try Data(contentsOf: file)
        if let prior = models[key], bytes.elementsEqual(prior.source.utf8) { return prior }
        guard let source = String(data: bytes, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        let model = try CompiledModel(source: source, declarationNamed: declaration, fileName: file.path,
            linked: withImports ? catalog.linked : TLAStandardLibrary.linked)
        let authored = AuthoredModel(file: file, source: source, model: model)
        models[key] = authored
        return authored
    }

    private func registeredURL(_ name: String) -> URL? {
        let declaration = name.hasSuffix(".Machine") ? String(name.dropLast(".Machine".count)) : name
        let file = registrations.first { $0.declaration == declaration }?.file
            ?? fixtureRefinementSources[declaration]
            ?? catalog.refinements[declaration]
        guard let file else { return nil }
        let directory: URL
        if file.hasPrefix("ValidationModels/") {
            let local = root.appendingPathComponent("Sources/UpstreamParity")
            directory = FileManager.default.fileExists(atPath: local.appendingPathComponent(file).path)
                ? local : URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        } else {
            directory = root.appendingPathComponent(catalog.modelDirectory)
        }
        return directory.appendingPathComponent(file)
    }

    private mutating func loadRegisteredModel(_ name: String) throws -> AuthoredModel {
        guard let file = registeredURL(name) else { throw EvidenceFormatError.invalidField(record: name, field: "authored model source") }
        let declaration = name.hasSuffix(".Machine") ? String(name.dropLast(".Machine".count)) : name
        return try compile(file, declaration: declaration, withImports: true)
    }

    mutating func renderAssumptions(model id: String, validation: String) throws -> any GraphSpecification {
        guard let entry = catalog.assumptions.first(where: { $0.id == id }) else {
            throw EvidenceFormatError.invalidField(record: id, field: "assumption model source")
        }
        let file = root.appendingPathComponent(catalog.modelDirectory).appendingPathComponent(entry.file)
        let matches = try entry.scenarios().filter { $0.name == validation }
        guard matches.count == 1, let scenario = matches.first else {
            throw EvidenceFormatError.invalidField(record: id, field: "assumption validation selection")
        }
        guard let sources = catalog.sources, scenario.modelDeclarationName == entry.declaration,
              !entry.compilationIdentity.isEmpty, scenario.compilationIdentity == entry.compilationIdentity else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .binding, path: scenario.name,
                expected: entry.declaration, actual: scenario.modelDeclarationName, nextSafeAction: "Supply an assumption run from this declaration.")
        }
        let result = try sources.check(declaration: entry.declaration, file: file,
            directory: root.appendingPathComponent(catalog.modelDirectory), resolve: registeredURL)
        return try CheckedGraphSpecification(result: result, identity: .init(value: entry.compilationIdentity), assumptions: scenario)
    }

    private mutating func inputs(for owner: String) throws -> (root: AuthoredModel, targets: [AuthoredModel]) {
        let authored = try loadRegisteredModel(owner)
        var pending = authored.model.refinementTargetNames
        var targets: [String: AuthoredModel] = [:]
        while let name = pending.popLast() {
            guard targets[name] == nil else { continue }
            let target = try loadRegisteredModel(name)
            targets[name] = target
            pending.append(contentsOf: target.model.refinementTargetNames)
        }
        return (authored, Array(targets.values))
    }

    mutating func renderChecked<Scenario: ModelValidationScenario>(_ scenario: Scenario) throws -> CheckedGraphSpecification {
        let owner = Scenario.modelDeclarationName
        guard let entry = registrations.first(where: { $0.declaration == owner }),
              let file = registeredURL(owner), entry.machine == ObjectIdentifier(Scenario.Machine.self),
              !scenario.compilationIdentity.isEmpty, scenario.compilationIdentity == Scenario.Machine._compilationIdentity else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .binding, path: scenario.name,
                expected: owner, actual: String(reflecting: Scenario.Machine.self), nextSafeAction: "Supply a scenario from this model declaration.")
        }
        let sources: PortCatalog.Sources
        let directory: URL
        if entry.file.hasPrefix("ValidationModels/") {
            sources = .init(module: "ParityModels", digests: SwiftTLAGateRecord()._inputs_ParityModels)
            directory = file.deletingLastPathComponent()
        } else {
            guard let inputs = catalog.sources else { throw EvidenceFormatError.invalidField(record: owner, field: "port sources") }
            sources = inputs
            directory = root.appendingPathComponent(catalog.modelDirectory)
        }
        let result = try sources.check(declaration: owner, file: file, directory: directory, resolve: registeredURL)
        return try CheckedGraphSpecification(result: result, identity: .init(value: scenario.compilationIdentity), scenario: scenario)
    }

    package mutating func render<Scenario: ModelValidationScenario>(_ scenario: Scenario) throws -> any GraphSpecification {
        let owner = Scenario.modelDeclarationName
        if (checkedFixtures + comparisonFixtures).contains(where: { $0.declaration == owner }) {
            return try renderChecked(scenario)
        }
        let (authored, targets) = try inputs(for: owner)
        return try authored.model.render(validation: scenario, linking: targets.map(\.model))
    }
}

/// The native registration and the source file select the same declaration independently.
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
