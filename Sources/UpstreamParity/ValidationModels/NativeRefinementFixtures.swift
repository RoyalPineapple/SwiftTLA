import SwiftTLA
import SwiftTLAMacros

@TLAName("AbstractPairCounter") @TLAModel(refinementTarget: true)
struct NativePairCounterTarget {
    private(set) var value: Pair<Int, Int> = Pair(first: 0, second: 0)

    @Action mutating func advance() throws {
        try #when(value.first < 2)
        value = Pair(first: value.first + 1, second: 0)
    }

    @Constraint var admitted: Bool { value.first < 1 }
}

@TLAModel
struct NativeRefinementCounter {
    private(set) var count = 0

    @Action mutating func advance() throws {
        try #when(count < 4)
        count += 1
    }

    @TLAName("Refines") @Refinement var counter: NativePairCounterTarget {
        NativePairCounterTarget(value: Pair(first: count / 2, second: 0))
    }
}

@TLAName("AbstractCounter") @TLAModel(refinementTarget: true)
struct NativeCounterTarget {
    private(set) var value = 0

    @Action mutating func advance() throws {
        try #when(value < 2)
        value += 1
    }
}

@TLAModel
struct InvalidNativeRefinement {
    private(set) var count: Int = #anyOf(0...1)

    @Action mutating func advance() throws {
        try #when(count < 2)
        count += 2
    }

    @TLAName("BelowTwo") @Invariant var belowTwo: Bool { count < 2 }
    @TLAName("ReachesFour") @Temporal var reachesFour: TemporalProperty { .eventually(count == 4) }
    @TLAName("Refines") @Refinement var counter: NativeCounterTarget { NativeCounterTarget(value: count) }
}

@Fair
@TLAName("FairAbstractCounter") @TLAModel(refinementTarget: true)
struct FairNativeCounterTarget {
    private(set) var value = 0

    @Action mutating func advance() throws {
        try #when(value < 2)
        value += 1
    }
}

@TLAModel
struct FairNativeRefinement {
    private(set) var count = 0

    @Action mutating func advance() throws {
        try #when(count < 2)
        count += 1
    }

    @TLAName("Refines") @Refinement var counter: FairNativeCounterTarget { FairNativeCounterTarget(value: count) }
}

@Fair
@TLAModel
struct FairConcreteRefinement {
    private(set) var count = 0

    @Action mutating func advance() throws {
        try #when(count < 2)
        count += 1
    }

    @TLAName("Refines") @Refinement var counter: FairNativeCounterTarget { FairNativeCounterTarget(value: count) }
}

@Fair
@TLAModel
struct StoppedConcreteRefinement {
    private(set) var count = 0

    @Action mutating func advance() throws {
        try #when(count < 1)
        count += 1
    }

    @TLAName("Refines") @Refinement var counter: FairNativeCounterTarget { FairNativeCounterTarget(value: count) }
}

@Fair
@TLAName("EnablednessAbstract") @TLAModel(refinementTarget: true)
struct EnablednessCounterTarget {
    private(set) var enabled = true

    @Action mutating func advance() throws {
        try #when(enabled)
        enabled = false
    }
}

@Fair
@TLAModel
struct EnablednessNativeRefinement {
    private(set) var count = 0

    @Action mutating func ready() throws {
        try #when(count < 1)
        count += 1
    }

    @Action mutating func advance() throws {
        try #when(isEnabled(.action(.ready)))
        count += 1
    }

    @TLAName("Refines") @Refinement var counter: EnablednessCounterTarget {
        EnablednessCounterTarget(enabled: isEnabled(.action(.advance)))
    }
}

@TLAName("RejectedAbstractAssumption") @TLAModel(refinementTarget: true)
struct RejectedNativeCounterTarget {
    private(set) var value = 0

    @Action mutating func disabled() throws { try #when(false) }
    @Assumption var valid: Bool { false }
}

@TLAModel
struct RejectedAbstractAssumptionRefinement {
    private(set) var count = 0

    @Action mutating func disabled() throws { try #when(false) }
    @TLAName("Refines") @Refinement var counter: RejectedNativeCounterTarget { RejectedNativeCounterTarget(value: count) }
}

@TLAName("UnrestrictedAbstract") @TLAModel(refinementTarget: true)
struct UnrestrictedNativeCounterTarget {
    private(set) var value = 0

    @Action mutating func disabled() throws { try #when(false) }
}

@TLAModel
struct RejectedConcreteAssumptionRefinement {
    private(set) var count = 0

    @Action mutating func disabled() throws { try #when(false) }
    @Assumption var valid: Bool { false }
    @TLAName("Refines") @Refinement var counter: UnrestrictedNativeCounterTarget { UnrestrictedNativeCounterTarget(value: count) }
}
