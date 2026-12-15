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
        try ReportCommandClock.Machine.validationScenarios()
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
enum ReportCommandHistory {
    struct State {
        var phase: Int = 0
        var history: Int = 0
    }

    enum Action: String, CaseIterable, Sendable { case advance }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.advance, when: state.history < 2) {
                Assign(state.phase, to: 1 - state.phase)
                Assign(state.history, to: state.history + 1)
            }
            Invariant("historyBelowTwo") { state.history < 2 }
            Invariant("historyAtZero") { state.history == 0 }
            StateView("phaseKey", state.phase)
        }
    }
}

@TLAModel
enum ReportCommandClock {
    struct State {
        var hour: Int = 23
        var minute: Int = 59
        var second: Int = 59
    }

    enum Action: String, CaseIterable, Sendable { case tick }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.tick, when: state.minute == 59 && state.second == 59) {
                Assign(state.hour, to: 23)
                Assign(state.minute, to: 0)
                Assign(state.second, to: 0)
            }
            let validTime = Invariant {
                (0...23).contains(state.hour)
                (0...59).contains(state.minute)
                (0...59).contains(state.second)
            }
            let midnightRollover = Expect(sending: .tick,
                from: .init(hour: 23, minute: 59, second: 59),
                toProduce: .init(hour: 0, minute: 0, second: 0))
            Validation("midnight") { }.checking(only: [validTime, midnightRollover]).checkingDeadlock(false)
        }
    }
}
