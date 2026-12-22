import PortTestScope
import SwiftTLA
import SwiftTLAMacros
import UpstreamParity

private let diagnosticModels: [PortModel] = [
    .init(id: "report-history", file: #filePath, scenarios: {
        typealias Scenario = CheckRequest<ReportCommandHistory.Machine>
        return [
            Scenario("byPhase", checking: [.historyBelowTwo], deadlock: nil, view: "phaseKey"),
            Scenario("full", checking: [.historyBelowTwo], deadlock: nil),
            Scenario("expected", checking: [], expectingViolations: [.historyBelowTwo], deadlock: nil),
            Scenario("required", checking: [.phaseIsBit], deadlock: nil),
        ]
    }),
    .init(id: "report-clock", file: #filePath, scenarios: {
        ReportCommandClock.scenarios()
    }),
]

// The command decodes the complete published manifest before selecting a diagnostic scenario.
let nativeReportCommandCatalog = withPublishedPorts {
    let ports = PortCatalog.current
    return PortCatalog(modelDirectory: ports.modelDirectory, models: ports.models + diagnosticModels,
        assumptions: ports.assumptions, refinements: ports.refinements, linked: ports.linked,
        referenceRecords: ports.referenceRecords, referenceTuples: ports.referenceTuples,
        referenceConstants: ports.referenceConstants, referenceVariants: ports.referenceVariants,
        referenceValues: ports.referenceValues,
        unnamedReferenceActions: ports.unnamedReferenceActions, referenceWithoutTerminating: ports.referenceWithoutTerminating)
}

@TLAModel
struct ReportCommandHistory {
    private(set) var phase = 0
    private(set) var history = 0

    @Action mutating func advance() throws {
        try #when(history < 2)
        phase = 1 - phase
        history += 1
    }

    @Invariant var historyBelowTwo: Bool { history < 2 }
    @Invariant var historyAtZero: Bool { history == 0 }
    @Invariant var phaseIsBit: Bool { phase == 0 || phase == 1 }
    @StateView var phaseKey: Int { phase }
}

@TLAModel
struct ReportCommandClock {
    private(set) var hour = 23
    private(set) var minute = 59
    private(set) var second = 59

    @Action mutating func tick() throws {
        try #when(minute == 59 && second == 59)
        hour = 23
        minute = 0
        second = 0
    }

    @Invariant var validTime: Bool {
        (0...23).contains(hour) && (0...59).contains(minute) && (0...59).contains(second)
    }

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
