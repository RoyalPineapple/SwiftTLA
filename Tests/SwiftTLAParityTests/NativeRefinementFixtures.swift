import SwiftTLA
import SwiftTLAMacros

@TLAModel(refinementTarget: true, named: "AbstractPairCounter")
struct NativePairCounterTarget {
    var value: Pair<Int, Int> = Pair(first: 0, second: 0)

    @Action("advance") mutating func advance() throws {
        try require(value.first < 2)
        value = Pair(first: value.first + 1, second: 0)
    }

    @Constraint var admitted: Bool { value.first < 1 }
}

@TLAModel
struct NativeRefinementCounter {
    var count = 0

    @Action("advance") mutating func advance() throws {
        try require(count < 4)
        count += 1
    }

    @Refinement("Refines") var counter: NativePairCounterTarget.State {
        .init(value: Pair(first: count / 2, second: 0))
    }
}

@TLAModel(refinementTarget: true, named: "AbstractCounter")
struct NativeCounterTarget {
    var value = 0

    @Action("advance") mutating func advance() throws {
        try require(value < 2)
        value += 1
    }
}

@TLAModel
struct InvalidNativeRefinement {
    var count: Int = anyOf(0...1)

    @Action("advance") mutating func advance() throws {
        try require(count < 2)
        count += 2
    }

    @Invariant("BelowTwo") var belowTwo: Bool { count < 2 }
    @Temporal("ReachesFour") var reachesFour: TemporalProperty { .eventually(count == 4) }
    @Refinement("Refines") var counter: NativeCounterTarget.State { .init(value: count) }
}

@TLAModel(refinementTarget: true, named: "FairAbstractCounter")
struct FairNativeCounterTarget {
    var value = 0

    @Action("advance") mutating func advance() throws {
        try require(value < 2)
        value += 1
    }

    @Fairness var fairProgress: FairnessRule<Action> { .weak(.next) }
}

@TLAModel
struct FairNativeRefinement {
    var count = 0

    @Action("advance") mutating func advance() throws {
        try require(count < 2)
        count += 1
    }

    @Refinement("Refines") var counter: FairNativeCounterTarget.State { .init(value: count) }
}

@TLAModel
struct FairConcreteRefinement {
    var count = 0

    @Action("advance") mutating func advance() throws {
        try require(count < 2)
        count += 1
    }

    @Fairness var fairProgress: FairnessRule<Action> { .weak(.next) }
    @Refinement("Refines") var counter: FairNativeCounterTarget.State { .init(value: count) }
}

@TLAModel
struct StoppedConcreteRefinement {
    var count = 0

    @Action("advance") mutating func advance() throws {
        try require(count < 1)
        count += 1
    }

    @Fairness var fairProgress: FairnessRule<Action> { .weak(.next) }
    @Refinement("Refines") var counter: FairNativeCounterTarget.State { .init(value: count) }
}

@TLAModel(refinementTarget: true, named: "EnablednessAbstract")
struct EnablednessCounterTarget {
    var enabled = true

    @Action("advance") mutating func advance() throws {
        try require(enabled)
        enabled = false
    }

    @Fairness var fairProgress: FairnessRule<Action> { .weak(.next) }
}

@TLAModel
struct EnablednessNativeRefinement {
    var count = 0

    @Action("ready") mutating func ready() throws {
        try require(count < 1)
        count += 1
    }

    @Action("advance") mutating func advance() throws {
        try require(isEnabled(.action(.ready)))
        count += 1
    }

    @Fairness var fairProgress: FairnessRule<Action> { .weak(.next) }
    @Refinement("Refines") var counter: EnablednessCounterTarget.State {
        .init(enabled: isEnabled(.action(.advance)))
    }
}

@TLAModel(refinementTarget: true, named: "RejectedAbstractAssumption")
struct RejectedNativeCounterTarget {
    var value = 0

    @Action("disabled") mutating func disabled() throws { try require(false) }
    @Assumption var valid: Bool { false }
}

@TLAModel
struct RejectedAbstractAssumptionRefinement {
    var count = 0

    @Action("disabled") mutating func disabled() throws { try require(false) }
    @Refinement("Refines") var counter: RejectedNativeCounterTarget.State { .init(value: count) }
}

@TLAModel(refinementTarget: true, named: "UnrestrictedAbstract")
struct UnrestrictedNativeCounterTarget {
    var value = 0

    @Action("disabled") mutating func disabled() throws { try require(false) }
}

@TLAModel
struct RejectedConcreteAssumptionRefinement {
    var count = 0

    @Action("disabled") mutating func disabled() throws { try require(false) }
    @Assumption var valid: Bool { false }
    @Refinement("Refines") var counter: UnrestrictedNativeCounterTarget.State { .init(value: count) }
}
