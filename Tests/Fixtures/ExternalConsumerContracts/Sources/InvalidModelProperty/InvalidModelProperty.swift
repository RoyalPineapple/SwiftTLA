import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct First {
    private(set) var count = 0
    @Action("step") mutating func step() { count += 1 }
    @Invariant("Safe") var safe: Bool { count >= 0 }
}

@TLAModel
struct Second {
    private(set) var count = 0
    @Action("step") mutating func step() { count += 1 }
    @Invariant("Safe") var safe: Bool { count >= 0 }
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
    @Action("step") mutating func step() { count += 1 }
    @Temporal("Undefined") private(set) var temporal: TemporalProperty
}

@TLAModel
struct WrongReachabilityPredicate {
    private(set) var count = 0
    @Action("step") mutating func step() { count += 1 }
    @Reachable("WrongType") var reachable: Bool { 1 }
}

@TLAModel
struct UndefinedReachability {
    private(set) var count = 0
    @Action("step") mutating func step() { count += 1 }
    @Reachable("Undefined") private(set) var reachable: Bool
}

@TLAModel
struct EmptyInvariantLabel {
    private(set) var count = 0
    @Action("step") mutating func step() { count += 1 }
    @TLAName(label: "") @Invariant("Empty") var empty: Bool { true }
}

@TLAModel
struct InterpolatedReachabilityLabel {
    private(set) var count = 0
    @Action("step") mutating func step() { count += 1 }
    @TLAName(label: "Goal \(1)") @Reachable("Interpolated") var interpolated: Bool { true }
}

@TLAModel(refinementTarget: true)
struct AbstractLabelTarget {
    private(set) var value = 0
    @Action("stay") mutating func stay() {}
}

@TLAModel
struct EmptyRefinementLabel {
    private(set) var count = 0
    @Action("step") mutating func step() { count += 1 }
    @TLAName(label: "") @Refinement("Empty") var abstract: AbstractLabelTarget.State { .init(value: count) }
}

@TLAModel
struct InterpolatedRefinementLabel {
    private(set) var count = 0
    @Action("step") mutating func step() { count += 1 }
    @TLAName(label: "Claim \(1)") @Refinement("Interpolated") var abstract: AbstractLabelTarget.State { .init(value: count) }
}

@TLAModel
struct UndefinedComposedProperty {
    private(set) var count = 0
    @Action("step") mutating func step() { count += 1 }
    @Temporal("Undefined") var temporal: TemporalProperty { .conditional(true, then: .always(true)) }
}

let wrongConditionalGuard: TemporalProperty = .conditional(1, then: .always(true), else: .always(false))
let wrongConditionalBranch: TemporalProperty = .conditional(true, then: .eventually(1), else: .always(false))
let wrongComposedArity: TemporalProperty = .conditional(true, then: .always(true), else: .always(false), .always(true))
let rawComposedPredicate: TemporalProperty = TemporalCondition<StateExpr>.always(.bool(true))
