import PortTestScope
import SwiftTLA
import SwiftTLAMacros
import UpstreamParity

private let diagnosticModels: [PortModel] = [
    .init(id: "report-history", file: #filePath, scenarios: {
        typealias Scenario = ReportCommandHistory.Machine.ValidationScenario
        return [
            Scenario.run("byPhase", checking: [.historyBelowTwo], deadlock: nil, view: .phaseKey),
            Scenario.run("full", checking: [.historyBelowTwo], deadlock: nil),
            Scenario.run("expected", checking: [], expectingViolations: [.historyBelowTwo], deadlock: nil),
            Scenario.run("required", checking: [.phaseIsBit], deadlock: nil),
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
        unnamedReferenceActions: ports.unnamedReferenceActions)
}

@TLAModel
struct ReportCommandHistory {
    private(set) var phase = 0
    private(set) var history = 0

    @Action("advance") mutating func advance() throws {
        try require(history < 2)
        phase = 1 - phase
        history += 1
    }

    @Invariant("historyBelowTwo") var historyBelowTwo: Bool { history < 2 }
    @Invariant("historyAtZero") var historyAtZero: Bool { history == 0 }
    @Invariant("phaseIsBit") var phaseIsBit: Bool { phase == 0 || phase == 1 }
    @StateView("phaseKey") var phaseKey: Int { phase }
}

@TLAModel
struct ReportCommandClock {
    private(set) var hour = 23
    private(set) var minute = 59
    private(set) var second = 59

    @Action("tick") mutating func tick() throws {
        try require(minute == 59 && second == 59)
        hour = 23
        minute = 0
        second = 0
    }

    @Invariant("validTime") var validTime: Bool {
        (0...23).contains(hour) && (0...59).contains(minute) && (0...59).contains(second)
    }

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("midnight", checking: [.validTime], deadlock: nil, expectations: [
            .init("midnightRollover", sending: .tick,
                  from: .init(hour: 23, minute: 59, second: 59), toProduce: .init(hour: 0, minute: 0, second: 0))
        ])]
    }
}

struct ExactReportCommandScenario: ModelValidationScenario {
    typealias Machine = ReportCommandHistory.Machine
    typealias Property = Machine.Property

    let base: Machine.ValidationScenario

    static var modelDeclarationName: String { Machine.ValidationScenario.modelDeclarationName }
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
