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
    var phase = 0
    var history = 0

    @Action("advance") mutating func advance() {
        require(history < 2)
        phase = 1 - phase
        history += 1
    }

    @Invariant("historyBelowTwo") var historyBelowTwo: Bool { history < 2 }
    @Invariant("historyAtZero") var historyAtZero: Bool { history == 0 }
    @StateView("phaseKey") var phaseKey: Int { phase }
}

@TLAModel
struct ReportCommandClock {
    var hour = 23
    var minute = 59
    var second = 59

    @Action("tick") mutating func tick() {
        require(minute == 59 && second == 59)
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
