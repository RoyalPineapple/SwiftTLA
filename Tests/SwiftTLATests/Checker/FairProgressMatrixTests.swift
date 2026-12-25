@_spi(Checking) import SwiftTLA
import Testing
import UpstreamParity

struct FairProgressMatrixTests {
    private typealias Model = FairProgressMatrix
    private typealias Machine = Model.Machine

    private enum Verdict {
        case safetyViolation, unfairStutterAllowed, reachesEnd, noFairRun

        var observed: ValidationExpectation? {
            switch self {
            case .safetyViolation, .unfairStutterAllowed: .violated
            case .reachesEnd: .satisfied
            case .noFairRun: nil
            }
        }

        var tlc: TLCExecutionOutcome {
            switch self {
            case .safetyViolation: .safetyViolation
            case .unfairStutterAllowed: .livenessViolation
            case .reachesEnd, .noFairRun: .completed
            }
        }
    }

    // Only one action can advance. The other actions are always disabled, so their
    // fairness clauses impose nothing. Every path to 3 visits 1. At an excluded
    // 2 -> 3 edge the advance remains enabled, so neither WF nor SF allows waiting.
    private func forEachCase(_ visit: (Model.Configuration, Machine.Property, Verdict, String) throws -> Void) throws {
        let limits = [(3, 3), (2, 3), (3, 2)]
        let claims: [Machine.Property] = [.avoidOne, .alwaysAvoidOne, .reachEnd, .startToEnd, .returnToEnd, .stayAtEnd]
        var visited = Set<String>()
        for rule in 0...2 {
            for (states, edges) in limits {
                let config = Model.Configuration(rule: rule, stateLimit: states, edgeLimit: edges)
                let canFinish = states == 3 && edges == 3
                for claim in claims {
                    let expected: Verdict
                    if claim == .avoidOne || claim == .alwaysAvoidOne {
                        expected = .safetyViolation
                    } else if rule == 0 {
                        expected = .unfairStutterAllowed
                    } else {
                        expected = canFinish ? .reachesEnd : .noFairRun
                    }
                    let label = "rule-\(rule)-states-\(states)-edges-\(edges)-\(claim)"
                    try #require(visited.insert(label).inserted, "Repeated selection \(label)")
                    try visit(config, claim, expected, label)
                }
            }
        }
        #expect(visited.count == 54)
    }

    @Test("The native report distinguishes safety, fair progress, infinite stutter and absent fair runs")
    func nativeSelections() throws {
        try forEachCase { config, claim, expected, label in
            let machine = try Machine.makeMachine(configuration: config)
            let report = try machine.checkReport(properties: [claim], checkDeadlock: false, maximumStates: 5)
            let result = try #require(report.propertyResults[claim], "\(label)")
            #expect(result.observed == expected.observed, "\(label)")
            switch expected {
            case .safetyViolation, .unfairStutterAllowed:
                #expect(report.selectionSummary == .failed, "\(label)")
            case .reachesEnd:
                #expect(report.selectionSummary == .metWithinScope, "\(label)")
            case .noFairRun:
                #expect(result.temporalReason == .noFairBehavior, "\(label)")
                #expect(report.selectionSummary == .undetermined, "\(label)")
            }
        }
    }

    @Test("TLC checks each matrix property by itself so safety cannot mask liveness",
          .enabled(if: pinnedTLCIsInstalled))
    func formalSelections() throws {
        try forEachCase { config, claim, expected, label in
            let name = try #require(Machine.formalPropertyNames[claim])
            let scenario = CheckRequest<Machine>("matrix", configuration: config, checking: [claim], deadlock: nil)
            let rendered = try checkedScenario(scenario, in: "FairProgressMatrixFixtures.swift")
            try #require(rendered.checkNames == [name])
            let bundle = rendered.tlaBundle
            let run = try pinnedTLCRun(bundle: bundle, id: label)
            #expect(run.outcome == expected.tlc, "\(label): \(run.output)")
        }
    }
}
