import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct First {
    private(set) var count = 0
    @Action mutating func step() { count += 1 }
    @TLAName("Safe") @Invariant var safe: Bool { count >= 0 }
}

@TLAModel
struct Second {
    private(set) var count = 0
    @Action mutating func step() { count += 1 }
    @TLAName("Safe") @Invariant var safe: Bool { count >= 0 }
}

let foreignProperty: First.Machine.Property = Second.Machine.Property.Safe
let stringProperty: First.Machine.Property = "Safe"
let missingProperty: First.Machine.Property = .Missing

let excessArguments: TemporalProperty = .eventually(true, false)
let missingArgument: TemporalProperty = .leadsTo(true)
let wrongPredicate: TemporalProperty = .eventually(1)

@TLAModel
struct UndefinedTemporalProperty {
    private(set) var count = 0
    @Action mutating func step() { count += 1 }
    @TLAName("Undefined") @Temporal private(set) var temporal: TemporalProperty
}

@TLAModel
struct WrongReachabilityPredicate {
    private(set) var count = 0
    @Action mutating func step() { count += 1 }
    @TLAName("WrongType") @Reachable var reachable: Bool { 1 }
}

@TLAModel
struct UndefinedReachability {
    private(set) var count = 0
    @Action mutating func step() { count += 1 }
    @TLAName("Undefined") @Reachable private(set) var reachable: Bool
}

@TLAModel
struct EmptyInvariantLabel {
    private(set) var count = 0
    @Action mutating func step() { count += 1 }
    @TLAName(label: "") @TLAName("Empty") @Invariant var empty: Bool { true }
}

@TLAModel
struct InterpolatedReachabilityLabel {
    private(set) var count = 0
    @Action mutating func step() { count += 1 }
    @TLAName(label: "Goal \(1)") @TLAName("Interpolated") @Reachable var interpolated: Bool { true }
}

@TLAModel(refinementTarget: true)
struct AbstractLabelTarget {
    private(set) var value = 0
    @Action mutating func stay() {}
}

@TLAModel
struct EmptyRefinementLabel {
    private(set) var count = 0
    @Action mutating func step() { count += 1 }
    @TLAName(label: "") @TLAName("Empty") @Refinement var abstract: AbstractLabelTarget { AbstractLabelTarget(value: count) }
}

@TLAModel
struct InterpolatedRefinementLabel {
    private(set) var count = 0
    @Action mutating func step() { count += 1 }
    @TLAName(label: "Claim \(1)") @TLAName("Interpolated") @Refinement var abstract: AbstractLabelTarget { AbstractLabelTarget(value: count) }
}

@TLAModel
struct UndefinedComposedProperty {
    private(set) var count = 0
    @Action mutating func step() { count += 1 }
    @TLAName("Undefined") @Temporal var temporal: TemporalProperty { .conditional(true, then: .always(true)) }
}

let wrongConditionalGuard: TemporalProperty = .conditional(1, then: .always(true), else: .always(false))
let wrongConditionalBranch: TemporalProperty = .conditional(true, then: .eventually(1), else: .always(false))
let wrongComposedArity: TemporalProperty = .conditional(true, then: .always(true), else: .always(false), .always(true))
let rawComposedPredicate: TemporalProperty = TemporalCondition<StateExpr>.always(.bool(true))
