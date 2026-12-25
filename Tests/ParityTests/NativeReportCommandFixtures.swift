import PortTestScope
import SwiftTLA
import UpstreamParity

private let diagnosticModels: [PortModel] = [
    .init(id: "report-history", file: "ValidationModels/ReportCommandModels.swift", scenarios: {
        typealias Scenario = CheckRequest<ReportCommandHistory.Machine>
        return [
            Scenario("byPhase", checking: [.historyBelowTwo], deadlock: nil, view: "phaseKey"),
            Scenario("full", checking: [.historyBelowTwo], deadlock: nil),
            Scenario("expected", checking: [], expectingViolations: [.historyBelowTwo], deadlock: nil),
            Scenario("required", checking: [.phaseIsBit], deadlock: nil),
        ]
    }),
    .init(id: "report-clock", file: "ValidationModels/ReportCommandModels.swift", scenarios: {
        ReportCommandClock.scenarios()
    }),
]

// The command decodes the complete published manifest before selecting a diagnostic scenario.
let nativeReportCommandCatalog = withPublishedPorts {
    let ports = PortCatalog.current
    return PortCatalog(modelDirectory: ports.modelDirectory, models: ports.models + diagnosticModels,
        assumptions: ports.assumptions, refinements: ports.refinements, sources: ports.sources,
        referenceRecords: ports.referenceRecords, referenceTuples: ports.referenceTuples,
        referenceConstants: ports.referenceConstants, referenceVariants: ports.referenceVariants,
        referenceValues: ports.referenceValues, referenceCounters: ports.referenceCounters,
        referencePrintedTuples: ports.referencePrintedTuples,
        unnamedReferenceActions: ports.unnamedReferenceActions, mergedReferenceActions: ports.mergedReferenceActions,
        referenceNextNames: ports.referenceNextNames)
}

extension ReportCommandClock {
    static func scenarios() -> [CheckRequest<Machine>] {
        [.init("midnight", checking: [.validTime], deadlock: nil, interactions: .init([
            .init("midnightRollover", sending: .tick,
                  from: .init(hour: 23, minute: 59, second: 59), toProduce: .init(hour: 0, minute: 0, second: 0))
        ]))]
    }
}

struct ExactReportCommandScenario: ModelValidationScenario {
    typealias Machine = ReportCommandHistory.Machine
    typealias Property = Machine.Property

    let base: CheckRequest<Machine>

    static var modelDeclarationName: String { CheckRequest<Machine>.modelDeclarationName }
    var name: String { base.name }
    var displayName: String { base.displayName }
    var compilationIdentity: String { base.compilationIdentity }
    var checking: ModelChecks<Property> {
        .init(properties: base.checking.properties, checkDeadlock: base.checking.checkDeadlock, stateComparison: .exact)
    }
    var behavior: ModelBehavior { base.behavior }
    var formalPropertyNames: [Property: String] { base.formalPropertyNames }
    var expectations: [Property: ValidationExpectation] { base.expectations }
    var deadlockExpectation: ValidationExpectation? { base.deadlockExpectation }

    func externalRunParameters() throws -> TLAStateProjection? { try base.externalRunParameters() }
    func initialMachines() throws -> [Machine] { try base.initialMachines() }
}
