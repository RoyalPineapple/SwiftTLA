@_spi(Checking) @testable import SwiftTLA
import Testing

struct PublicActionVerdictModelTests {
    @Test("the engine checks every pairing of expected and observed action outcome and rollback evidence")
    func allInteractionOutcomes() throws {
        for expected in PublicActionVerdict.Kind.allCases where expected != .invalidStart {
            for observed in PublicActionVerdict.Kind.allCases {
                for matches in [false, true] {
                    for unchanged in [false, true] {
                        let verdict: PublicActionVerdict.Verdict
                        if observed == .invalidStart {
                            verdict = .invalidStart
                        } else if !matches || expected != observed {
                            verdict = .failed
                        } else {
                            switch expected {
                            case .state: verdict = .passed
                            case .noSuccessor, .ambiguous, .evaluationFailure: verdict = unchanged ? .passed : .failed
                            case .invalidStart, .unsupported: verdict = .failed
                            }
                        }
                        var machine = try PublicActionVerdict.Machine.makeMachine()
                        try machine.send(.inspect(expected: expected, observed: observed, matches: matches, unchanged: unchanged))
                        #expect(machine.state.verdict == verdict)
                        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
                    }
                }
            }
        }
        let report = try CheckRequest<PublicActionVerdict.Machine>("interactions",
            checking: Set(PublicActionVerdict.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        #expect(report.selectionSummary == .metWithinScope)
    }
}
