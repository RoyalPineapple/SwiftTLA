/// The condition under which a piece of Swift runs without trapping, as TLA+ over the state
/// before the step. `nil` means it cannot trap, so nothing is written for it.
///
/// Swift evaluates in order and skips: the right side of `&&`, the arm of a conditional that is
/// not taken, a statement after a `#when` that refused. A trap in skipped code never happens.
/// These functions are the only place that knowledge lives. Each one puts a part's condition
/// under exactly the test Swift makes before it evaluates that part.
enum Defined {
    /// Every part is evaluated.
    static func all(_ parts: [TLA?]) -> TLA? {
        let present = parts.compactMap { $0 }
        guard let first = present.first else { return nil }
        var condition = present.dropFirst().reduce(first) { .infix(.and, $0, $1) }
        if let last = present.last, present.count > 1, present.contains(where: { $0.failure != nil }) {
            condition.failure = present.dropLast().reversed().reduce(last.failure) { later, earlier in
                OrderedFailure.either(earlier, later, earlier.failure)
            }
        }
        return condition
    }

    /// The part is evaluated only when `condition` holds.
    static func when(_ condition: TLA, _ part: TLA?) -> TLA? {
        part.map { .infix(.implies, condition, $0).reporting($0.failure) }
    }

    /// The part is evaluated only when `condition` does not hold.
    static func unless(_ condition: TLA, _ part: TLA?) -> TLA? {
        part.map { .infix(.or, condition, $0).reporting($0.failure) }
    }

    /// One of two parts is evaluated, by `condition`.
    static func either(_ condition: TLA, _ yes: TLA?, _ no: TLA?) -> TLA? {
        switch (yes, no) {
        case (nil, nil): nil
        case (let yes?, nil): when(condition, yes)
        case (nil, let no?): unless(condition, no)
        case (let yes?, let no?): .ifThenElse(condition, yes, no).reporting(OrderedFailure.either(condition, yes.failure, no.failure))
        }
    }

    /// The part reads a `let` that holds `value`.
    static func binding(_ name: TLAName, _ value: TLA, _ part: TLA?) -> TLA? {
        part.map { .letIn(name, value, $0).reporting($0.failure?.binding(name, value)) }
    }

    /// A nondeterministic pick explores every member. A successful alternative
    /// contributes a transition, a failing one contributes a report.
    static func choices(_ variable: TLAName, in domain: TLA, _ part: TLA?) -> TLA? {
        guard let part, let failure = part.failure else { return forEach(variable, in: domain, part) }
        if case .unordered = failure { return forEach(variable, in: domain, part) }
        let reports = TLA.ifThenElse(part, .set([]), failure.reports)
        let all = TLA.prefix(.bigUnion, .map(reports, variable, in: domain))
        return TLA.quantified(.forAll, variable, in: domain, part).reporting(.alternatives(all.syntax))
    }

    /// The part is evaluated for members of `domain`. Swift may stop early, in an order a set
    /// does not fix, so the condition asks for every member.
    static func forEach(_ variable: TLAName, in domain: TLA, _ part: TLA?) -> TLA? {
        part.map { .quantified(.forAll, variable, in: domain, $0).reporting($0.failure == nil ? nil : .unordered) }
    }
}
