import SwiftTLA
import SwiftTLAMacros

/// Four states and four edges; nothing to violate, fail or reach.
@TLAModel
struct SearchAgreementDiamond {
    private(set) var left: Int = 0
    private(set) var right: Int = 0

    @Action mutating func raiseLeft() throws {
        try require(left == 0)
        left = 1
    }

    @Action mutating func raiseRight() throws {
        try require(right == 0)
        right = 1
    }
}

/// The initial state has a harmless first successor and a violating second successor.
@TLAModel
struct SearchAgreementLimitBeforeViolation {
    private(set) var value: Int = 0

    @Action mutating func stepToOne() throws {
        try require(value == 0)
        value = 1
    }

    @Action mutating func stepToTwo() throws {
        try require(value == 0)
        value = 2
    }

    @TLAName("BelowTwo") @Invariant var belowTwo: Bool { value < 2 }
    @TLAName("FirstSuccessor") @Reachable var firstSuccessor: Bool { value == 1 }
    @TLAName("Never") @Reachable var never: Bool { value == 3 }
}

/// A two-state cycle returns to the initial state at behavior length three.
@TLAModel
struct SearchAgreementLevelBoundedCycle {
    private(set) var value: Int = 0

    @Action mutating func flip() {
        value = 1 - value
    }

    @TLAName("BeforeThirdLevel") @Invariant var beforeThirdLevel: Bool { Checking.level < 3 }
}

/// Two of the three states match the reachability goal.
@TLAModel
struct SearchAgreementRepeatedGoal {
    private(set) var value: Int = 0

    @Action mutating func advance() throws {
        try require(value < 2)
        value += 1
    }

    @TLAName("Positive") @Reachable var positive: Bool { value > 0 }
}

/// Three complete states that a view on `phase` merges into two.
@TLAModel
struct SearchAgreementViewedCounter {
    private(set) var phase: Int = 0
    private(set) var history: Int = 0

    @Action mutating func advance() throws {
        try require(history < 2)
        phase = 1 - phase
        history += 1
    }

    @StateView var byPhase: Int { phase }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [.run("byPhase", checking: [], view: .byPhase)]
    }
}

/// A view on `phase` merges the third complete state into the first. The state that breaks
/// `historyBelowTwo` is therefore never a new view state; `phaseStaysZero` breaks in the second state.
@TLAModel
struct SearchAgreementViewedInvariants {
    private(set) var phase: Int = 0
    private(set) var history: Int = 0

    @Action mutating func advance() throws {
        try require(history < 2)
        phase = 1 - phase
        history += 1
    }

    @Invariant var historyBelowTwo: Bool { history < 2 }
    @Invariant var phaseStaysZero: Bool { phase == 0 }

    @StateView var byPhase: Int { phase }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("merged", checking: [.historyBelowTwo], deadlock: nil, view: .byPhase),
            .run("separate", checking: [.phaseStaysZero], deadlock: nil, view: .byPhase)
        ]
    }
}
