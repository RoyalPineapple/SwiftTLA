import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// An action over records built from a configured integer range and an enumeration.
@TLAModel(.fixture)
enum RecordArgumentOverConfiguredRange {
    @_FixtureConfiguration struct Configuration: Sendable {
        let limit: Int
    }

    @_FixtureState struct State {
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

/// The finite record alternatives inside CameraWorkflow's mapped completion domain.
@TLAModel
struct RecordAlternativesOverConfiguredRange {
    enum Verdict: String, CaseIterable, Sendable {
        case accepted, rejected, notOffered
    }

    struct Report: Hashable, Sendable {
        let attempt: Int
        let verdict: Verdict
    }

    let limit: Int
    var last: Report = Report(attempt: 0, verdict: Verdict.notOffered)

    var attempts: ClosedRange<Int> { 1...limit }

    var reports: Set<Report> {
        Set(attempts.flatMap { attempt in
            [
                RecordAlternativesOverConfiguredRange.Report(attempt: attempt, verdict: Verdict.accepted),
                RecordAlternativesOverConfiguredRange.Report(attempt: attempt, verdict: Verdict.rejected)
            ]
        })
    }

    @Action("complete") mutating func complete(@In(\Self.reports) report: Report) {
        last = report
    }
}

/// One action for each shape of domain that holds an integer range. Each action records its own number.
@TLAModel(.fixture)
enum ArgumentDomainShapes {
    @_FixtureConfiguration struct Configuration: Sendable {
        let limit: Int
        let skip: Int
        let wide: Bool
    }

    @_FixtureState struct State {
        var last = 0
    }

    enum Action: Hashable, Sendable {
        enum Verdict: String, CaseIterable, Sendable { case accepted, rejected }

        struct Report: Hashable, Sendable {
            let attempt: Int
            let verdict: Verdict
        }

        struct Span: Hashable, Sendable {
            let first: Int
            let second: Int
        }

        case inRange(value: Int), inUnion(value: Int), inConditional(value: Int), inFiltered(value: Int)
        case inDifference(value: Int), inFailingUnion(value: Int)
        case report(report: Report), acceptedReport(report: Report), nestedReport(report: Report)
        case span(span: Span)
        case doubled(value: Int), repeated(span: Span)
        case probeUnion
    }

    static let spec: TLASpec = #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
        let attempts = IntRange(1, through: config.limit)
        let reports = attempts.flatMapping { attempt in
            Set<Action.Verdict>([.accepted, .rejected]).mapping { verdict in
                Action.Report.expression(attempt: attempt, verdict: verdict)
            }
        }
        let rejectedBelowOne = IntRange(-2, through: 0).mapping { attempt in
            Action.Report.expression(attempt: attempt, verdict: Action.Verdict.rejected)
        }

        Do(Action.Label.inRange, over: attempts) { value in state.last.set(1) }
        let inUnion = Do(Action.Label.inUnion, over: attempts.union(Set<Int>([-3, 40]))) { value in state.last.set(2) }
        // Asks whether the one recorded number is an argument of `inUnion`.
        Do(Action.Label.probeUnion) {
            Guard(inUnion.isEnabled(for: state.last))
            state.last.set(12)
        }
        // The right operand fails for a zero `skip`, whichever value is tested.
        Do(Action.Label.inFailingUnion, over: attempts.union(IntRange(1, through: 6 / config.skip))) { value in
            state.last.set(13)
        }
        Do(Action.Label.inConditional,
           over: If(config.wide, then: attempts, else: IntRange(2, through: 3))) { value in state.last.set(3) }
        Do(Action.Label.inFiltered, over: attempts.filtering { $0 != config.skip }) { value in state.last.set(4) }
        Do(Action.Label.inDifference,
           over: attempts.subtracting(IntRange(config.skip, through: config.skip)).intersection(IntRange(0, through: 4))) { value in
            state.last.set(5)
        }
        Do(Action.Label.report, over: reports) { report in state.last.set(6) }
        Do(Action.Label.acceptedReport, over: attempts.mapping { attempt in
            Action.Report.expression(attempt: attempt, verdict: Action.Verdict.accepted)
        }) { report in state.last.set(7) }
        Do(Action.Label.nestedReport,
           over: reports.filtering { $0.attempt != config.skip }.union(rejectedBelowOne)) { report in state.last.set(8) }
        Do(Action.Label.span, over: attempts.flatMapping { first in
            IntRange(1, through: first).mapping { second in
                Action.Span.expression(first: first, second: second)
            }
        }) { span in state.last.set(9) }
        // The check cannot give these two domains' binders back from the value, so it builds the domain.
        Do(Action.Label.doubled, over: attempts.mapping { $0 + $0 }) { value in state.last.set(10) }
        Do(Action.Label.repeated, over: attempts.mapping { value in
            Action.Span.expression(first: value, second: value)
        }) { span in state.last.set(11) }
    }
}
