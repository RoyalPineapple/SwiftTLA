import SwiftTLA
import SwiftTLAMacros

/// An action over records built from a configured integer range and an enumeration.
@TLAModel
struct RecordArgumentOverConfiguredRange {
    enum Verdict: String, CaseIterable, Sendable { case accepted, rejected }

    struct Report: Hashable, Sendable {
        let attempt: Int
        let verdict: Verdict
    }

    let limit: Int
    private(set) var current = 1
    private(set) var accepted = 0
    private(set) var rejected = 0

    var attempts: ClosedRange<Int> { 1...limit }

    var reports: Set<Report> {
        Set(attempts.flatMap { attempt in
            [
                RecordArgumentOverConfiguredRange.Report(attempt: attempt, verdict: Verdict.accepted),
                RecordArgumentOverConfiguredRange.Report(attempt: attempt, verdict: Verdict.rejected)
            ]
        })
    }

    @Action("advance") mutating func advance() throws {
        try require(current < limit)
        current += 1
    }

    @Action("complete") mutating func complete(@In(\Self.reports) report: Report) throws {
        try require(report.attempt == current)
        if report.verdict == Verdict.accepted {
            accepted = report.attempt
        } else {
            rejected = report.attempt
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
    private(set) var last: Report = Report(attempt: 0, verdict: Verdict.notOffered)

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
///
/// The domains are computed properties that the compiler reads as formal sets; the machine decides membership from
/// them and never calls them in Swift, so a configured `limit` of 0 gives empty ranges and a `skip` of 0 fails the
/// division in `failingUnionDomain` as an evaluation failure.
@TLAModel
struct ArgumentDomainShapes {
    enum Verdict: String, CaseIterable, Sendable { case accepted, rejected }

    struct Report: Hashable, Sendable {
        let attempt: Int
        let verdict: Verdict
    }

    struct Span: Hashable, Sendable {
        let first: Int
        let second: Int
    }

    let limit: Int
    let skip: Int
    let wide: Bool

    private(set) var last = 0

    var attempts: ClosedRange<Int> { 1...limit }
    var belowOne: ClosedRange<Int> { -2...0 }
    var unionDomain: Set<Int> { Set(1...limit).union(Set([-3, 40])) }
    // The right operand fails for a zero `skip`, whichever value is tested.
    var failingUnionDomain: Set<Int> { Set(1...limit).union(Set(1...(6 / skip))) }
    var conditionalDomain: Set<Int> { wide ? Set(1...limit) : Set(2...3) }
    var filteredDomain: Set<Int> { Set(1...limit).filter { value in value != skip } }
    var differenceDomain: Set<Int> { Set(1...limit).subtracting(Set(skip...skip)).intersection(Set(0...4)) }
    var reports: Set<Report> {
        Set(attempts.flatMap { attempt in
            [
                ArgumentDomainShapes.Report(attempt: attempt, verdict: Verdict.accepted),
                ArgumentDomainShapes.Report(attempt: attempt, verdict: Verdict.rejected)
            ]
        })
    }
    var acceptedReports: Set<Report> {
        Set(attempts.map { attempt in ArgumentDomainShapes.Report(attempt: attempt, verdict: Verdict.accepted) })
    }
    var rejectedBelowOne: Set<Report> {
        Set(belowOne.map { attempt in ArgumentDomainShapes.Report(attempt: attempt, verdict: Verdict.rejected) })
    }
    var nestedReports: Set<Report> { reports.filter { report in report.attempt != skip }.union(rejectedBelowOne) }
    var spans: Set<Span> {
        Set(attempts.flatMap { first in
            Set(1...first).map { second in ArgumentDomainShapes.Span(first: first, second: second) }
        })
    }
    // The check cannot give these two domains' binders back from the value, so it builds the domain.
    var doubledDomain: Set<Int> { Set(attempts.map { value in value + value }) }
    var repeatedSpans: Set<Span> { Set(attempts.map { value in ArgumentDomainShapes.Span(first: value, second: value) }) }

    @Action("inRange") mutating func inRange(@In(\Self.attempts) value: Int) { last = 1 }
    @Action("inUnion") mutating func inUnion(@In(\Self.unionDomain) value: Int) { last = 2 }

    // Asks whether the one recorded number is an argument of `inUnion`.
    @Action("probeUnion") mutating func probeUnion() throws {
        try require(isEnabled(.action(.inUnion(value: last))))
        last = 12
    }

    @Action("inFailingUnion") mutating func inFailingUnion(@In(\Self.failingUnionDomain) value: Int) { last = 13 }
    @Action("inConditional") mutating func inConditional(@In(\Self.conditionalDomain) value: Int) { last = 3 }
    @Action("inFiltered") mutating func inFiltered(@In(\Self.filteredDomain) value: Int) { last = 4 }
    @Action("inDifference") mutating func inDifference(@In(\Self.differenceDomain) value: Int) { last = 5 }
    @Action("report") mutating func report(@In(\Self.reports) report: Report) { last = 6 }
    @Action("acceptedReport") mutating func acceptedReport(@In(\Self.acceptedReports) report: Report) { last = 7 }
    @Action("nestedReport") mutating func nestedReport(@In(\Self.nestedReports) report: Report) { last = 8 }
    @Action("span") mutating func span(@In(\Self.spans) span: Span) { last = 9 }
    @Action("doubled") mutating func doubled(@In(\Self.doubledDomain) value: Int) { last = 10 }
    @Action("repeated") mutating func repeated(@In(\Self.repeatedSpans) span: Span) { last = 11 }
}
