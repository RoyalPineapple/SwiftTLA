import SwiftTLA
import SwiftTLAMacros

// Formal-boundary fixture: an invalid action exposes premature enabledness evaluation.
@TLAModel
struct GuardedEnabledness {
    var count: Int = 0

    @Action("divide") mutating func divide() { count = 1 / count }
    @Action("stay") mutating func stay() throws { try require(true) }
    @Action("guardedStay") mutating func guardedStay() throws { try require(count == 0 || isEnabled(.action(.divide))) }
    @Action("blocked") mutating func blocked() throws { try require(count > 0 && isEnabled(.action(.divide))) }

    @Constraint var admissibleCount: Bool { count == 0 || isEnabled(.action(.divide)) }
    @Invariant("guardedInvariant") var guardedInvariant: Bool { count == 0 || isEnabled(.action(.divide)) }
    @Invariant("demandedInvariant") var demandedInvariant: Bool { isEnabled(.action(.divide)) }
    @Reachable("guardedReachable") var guardedReachable: Bool { count == 0 || isEnabled(.action(.divide)) }
    @Reachable("demandedReachable") var demandedReachable: Bool { isEnabled(.action(.divide)) }

    @Temporal("stutter") var stutter: TemporalProperty { .alwaysStep(on: count) { before, after in isEnabled(.action(.divide)) } }
    @Temporal("guarded") var guarded: TemporalProperty { .always(count == 0 || isEnabled(.action(.divide))) }
    @Temporal("alternative") var alternative: TemporalProperty { .always(isEnabled(.action(.stay)) || isEnabled(.action(.divide))) }
    @Temporal("demanded") var demanded: TemporalProperty { .always(isEnabled(.action(.divide))) }
    @Temporal("transitive") var transitive: TemporalProperty { .always(isEnabled(.action(.guardedStay))) }
}

@TLAModel
struct EnablednessFailureHistory {
    var count: Int = 0
    var started: Bool = false

    @Action("divide") mutating func divide() {
        count = 1 / count
    }

    @Action("query") mutating func query() throws {
        started = true
        try require(isEnabled(.action(.divide)))
    }
}

/// `advance` adds a configured amount while the count is below 2, with weak fairness over all its amounts; `finish`
/// is enabled from 2 on, with strong fairness. The invariant states when each is enabled.
@TLAModel
struct BoundStepEnabledness {
    @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1, 2])])) package let choices: Set<Int>

    var count: Int = 0

    @Action("advance", fairness: .weak) mutating func advance(@In(\Self.choices) amount: Int) throws {
        try require(count < 2)
        count += amount
    }

    @Action("finish", fairness: .strong) mutating func finish() throws {
        try require(count >= 2)
    }

    @Invariant("Enabled") var enabledMatchesGuards: Bool {
        choices.contains { amount in isEnabled(.action(.advance(amount: amount))) } == (!choices.isEmpty && count < 2)
            && isEnabled(.action(.finish)) == (count >= 2)
    }

    @Temporal("Finished") var finished: TemporalProperty { .eventually(isEnabled(.action(.finish))) }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [.run("choicesValidation", label: "Choices", configuration: try .init(choices: [1, 2]),
              checking: Set(Machine.Property.allCases))]
    }
}
