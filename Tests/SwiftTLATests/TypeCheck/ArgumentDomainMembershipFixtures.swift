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

    @Action mutating func advance() throws {
        try #when(current < limit)
        current += 1
    }

    @Action mutating func complete(@In(\Self.reports) report: Report) throws {
        try #when(report.attempt == current)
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

    @Action mutating func complete(@In(\Self.reports) report: Report) {
        last = report
    }
}

/// One action for each shape of domain that holds an integer range. Each action records its own number.
///
/// The domains are computed properties. The machine evaluates them on the author's struct, as Swift runs them, so each
/// range is half-open and a configured `limit` of 0 gives empty ranges; a `skip` of 0 divides by zero in
/// `failingUnionDomain`, which stops the program.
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

    var attempts: Range<Int> { 1..<limit + 1 }
    var belowOne: ClosedRange<Int> { -2...0 }
    var unionDomain: Set<Int> { Set(attempts).union(Set([-3, 40])) }
    // The right operand divides by zero for a zero `skip`, whichever value is tested.
    var failingUnionDomain: Set<Int> { Set(attempts).union(Set(1..<6 / skip + 1)) }
    var conditionalDomain: Set<Int> { wide ? Set(attempts) : Set(2...3) }
    var filteredDomain: Set<Int> { Set(attempts).filter { value in value != skip } }
    var differenceDomain: Set<Int> { Set(attempts).subtracting(Set(skip...skip)).intersection(Set(0...4)) }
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

    @Action mutating func inRange(@In(\Self.attempts) value: Int) { last = 1 }
    @Action mutating func inUnion(@In(\Self.unionDomain) value: Int) { last = 2 }

    // Asks whether the one recorded number is an argument of `inUnion`.
    @Action mutating func probeUnion() throws {
        try #when(isEnabled(.action(.inUnion(value: last))))
        last = 12
    }

    @Action mutating func inFailingUnion(@In(\Self.failingUnionDomain) value: Int) { last = 13 }
    @Action mutating func inConditional(@In(\Self.conditionalDomain) value: Int) { last = 3 }
    @Action mutating func inFiltered(@In(\Self.filteredDomain) value: Int) { last = 4 }
    @Action mutating func inDifference(@In(\Self.differenceDomain) value: Int) { last = 5 }
    @Action mutating func report(@In(\Self.reports) report: Report) { last = 6 }
    @Action mutating func acceptedReport(@In(\Self.acceptedReports) report: Report) { last = 7 }
    @Action mutating func nestedReport(@In(\Self.nestedReports) report: Report) { last = 8 }
    @Action mutating func span(@In(\Self.spans) span: Span) { last = 9 }
    @Action mutating func doubled(@In(\Self.doubledDomain) value: Int) { last = 10 }
    @Action mutating func repeated(@In(\Self.repeatedSpans) span: Span) { last = 11 }
}

/// Actions whose `@In` domains list values out of order, more than once, or as a `Set`, whose order differs between
/// equal instances. The machine offers each value once, in the order of formal values.
@TLAModel
struct UnorderedArgumentDomains {
    enum Light: String, CaseIterable, Sendable { case red, amber, green }

    let sizes: Set<Int>
    private(set) var last = 0
    private(set) var light: Light = Light.red

    var largeSizes: Set<Int> { sizes.filter { size in size > 1 } }

    @Action mutating func repeated(@In([3, 1, 3, 2]) value: Int) { last = value }
    @Action mutating func sized(@In(\Self.largeSizes) size: Int) { last = size }
    @Action mutating func lit(@In([Light.green, Light.red]) light chosen: Light) { light = chosen }
    @Action mutating func pick(light chosen: Light) { light = chosen }
}

@TLAModel
struct MovingInputRange {
    let lower: Int
    private(set) var first = 1

    var domain: ClosedRange<Int> { lower...4 }

    @Action mutating func take(@In(\Self.domain) value: Int) throws {
        try #when(value >= first)
        first = value
    }
    @Action mutating func reset() { first = 1 }
}
