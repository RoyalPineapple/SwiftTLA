import SwiftTLA
import SwiftTLAMacros

/// An action over records built from a configured integer range and an enumeration.
@TLAModel
enum RecordArgumentOverConfiguredRange {
    struct Configuration: Sendable {
        let limit: Int
    }

    struct State {
        var current = 1
        var accepted = 0
        var rejected = 0
    }

    enum Action: Hashable, Sendable {
        enum Verdict: String, CaseIterable, Sendable { case accepted, rejected }

        struct Report: Hashable, Sendable {
            let attempt: Int
            let verdict: Verdict
        }

        case advance
        case complete(report: Report)
    }

    static let spec: TLASpec = #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
        let attempts = IntRange(1, through: config.limit)
        let reports = attempts.flatMapping { attempt in
            Set<Action.Verdict>([.accepted, .rejected]).mapping { verdict in
                Action.Report.expression(attempt: attempt, verdict: verdict)
            }
        }
        Do(Action.Label.advance, when: state.current < config.limit) {
            state.current.set(state.current + 1)
        }
        Do(Action.Label.complete, over: reports) { report in
            Guard(report.attempt == state.current)
            If(report.verdict == Action.Verdict.accepted) {
                state.accepted.set(report.attempt)
            } else: {
                state.rejected.set(report.attempt)
            }
        }
    }
}
