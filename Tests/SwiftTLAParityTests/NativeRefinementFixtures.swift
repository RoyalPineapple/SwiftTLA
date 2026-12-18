import SwiftTLA
import SwiftTLAMacros

@TLAModel(refinementTarget: true, named: "AbstractPairCounter")
struct NativePairCounterTarget {
    private(set) var value: Pair<Int, Int> = Pair(first: 0, second: 0)

    @Action mutating func advance() throws {
        try require(value.first < 2)
        value = Pair(first: value.first + 1, second: 0)
    }

    @Constraint var admitted: Bool { value.first < 1 }
}

@TLAModel
struct NativeRefinementCounter {
    private(set) var count = 0

    @Action mutating func advance() throws {
        try require(count < 4)
        count += 1
    }

    @TLAName("Refines") @Refinement var counter: NativePairCounterTarget.State {
        .init(value: Pair(first: count / 2, second: 0))
    }
}

@TLAModel(refinementTarget: true, named: "AbstractCounter")
struct NativeCounterTarget {
    private(set) var value = 0

    @Action mutating func advance() throws {
        try require(value < 2)
        value += 1
    }
}

@TLAModel
struct InvalidNativeRefinement {
    private(set) var count: Int = anyOf(0...1)

    @Action mutating func advance() throws {
        try require(count < 2)
        count += 2
    }

    @TLAName("BelowTwo") @Invariant var belowTwo: Bool { count < 2 }
    @TLAName("ReachesFour") @Temporal var reachesFour: TemporalProperty { .eventually(count == 4) }
    @TLAName("Refines") @Refinement var counter: NativeCounterTarget.State { .init(value: count) }
}

@Fair
@TLAModel(refinementTarget: true, named: "FairAbstractCounter")
struct FairNativeCounterTarget {
    private(set) var value = 0

    @Action mutating func advance() throws {
        try require(value < 2)
        value += 1
    }
}

@TLAModel
struct FairNativeRefinement {
    private(set) var count = 0

    @Action mutating func advance() throws {
        try require(count < 2)
        count += 1
    }

    @TLAName("Refines") @Refinement var counter: FairNativeCounterTarget.State { .init(value: count) }
}

@Fair
@TLAModel
struct FairConcreteRefinement {
    private(set) var count = 0

    @Action mutating func advance() throws {
        try require(count < 2)
        count += 1
    }

    @TLAName("Refines") @Refinement var counter: FairNativeCounterTarget.State { .init(value: count) }
}

@Fair
@TLAModel
struct StoppedConcreteRefinement {
    private(set) var count = 0

    @Action mutating func advance() throws {
        try require(count < 1)
        count += 1
    }

    @TLAName("Refines") @Refinement var counter: FairNativeCounterTarget.State { .init(value: count) }
}

@Fair
@TLAModel(refinementTarget: true, named: "EnablednessAbstract")
struct EnablednessCounterTarget {
    private(set) var enabled = true

    @Action mutating func advance() throws {
        try require(enabled)
        enabled = false
    }
}

@Fair
@TLAModel
struct EnablednessNativeRefinement {
    private(set) var count = 0

    @Action mutating func ready() throws {
        try require(count < 1)
        count += 1
    }

    @Action mutating func advance() throws {
        try require(isEnabled(.action(.ready)))
        count += 1
    }

    @TLAName("Refines") @Refinement var counter: EnablednessCounterTarget.State {
        .init(enabled: isEnabled(.action(.advance)))
    }
}

@TLAModel(refinementTarget: true, named: "RejectedAbstractAssumption")
struct RejectedNativeCounterTarget {
    private(set) var value = 0

    @Action mutating func disabled() throws { try require(false) }
    @Assumption var valid: Bool { false }
}

@TLAModel
struct RejectedAbstractAssumptionRefinement {
    private(set) var count = 0

    @Action mutating func disabled() throws { try require(false) }
    @TLAName("Refines") @Refinement var counter: RejectedNativeCounterTarget.State { .init(value: count) }
}

@TLAModel(refinementTarget: true, named: "UnrestrictedAbstract")
struct UnrestrictedNativeCounterTarget {
    private(set) var value = 0

    @Action mutating func disabled() throws { try require(false) }
}

@TLAModel
struct RejectedConcreteAssumptionRefinement {
    private(set) var count = 0

    @Action mutating func disabled() throws { try require(false) }
    @Assumption var valid: Bool { false }
    @TLAName("Refines") @Refinement var counter: UnrestrictedNativeCounterTarget.State { .init(value: count) }
}
