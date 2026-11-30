import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct First {
    static var spec: TLASpec {
        #spec("First") { scope in
            let count = scope.sharedVar(_name: "count", initial: 0)
            Invariant("Safe") { count == 0 }
        }
    }
}

@TLAModel
struct Second {
    static var spec: TLASpec {
        #spec("Second") { scope in
            let count = scope.sharedVar(_name: "count", initial: 0)
            Invariant("Safe") { count == 0 }
        }
    }
}

let foreignProperty: First.Property = Second.Property.Safe
let stringProperty: First.Property = "Safe"
let missingProperty: First.Property = .Missing

let excessArguments = Eventually("TooMany", true, false)
let missingArgument = LeadsTo("TooFew", true)
let wrongPredicate = Eventually("WrongType", 1)
let undefinedProperty = Eventually()

let wrongReachabilityPredicate = Reachable("WrongType") { 1 }
let undefinedReachability = Reachable()

let invalidLabels = #spec("InvalidLabels") {
    Invariant("empty", label: "") { true }
    Reachable("interpolated", label: "Goal \(1)") { true }
}

let invalidRefinementLabels = #spec("InvalidRefinementLabels") {
    let target = Instance("Target", of: TLASpec("Abstract") {})
    target
    let empty = Refinement(instance: target, mappings: [], label: "")
    let interpolated = Refinement(instance: target, mappings: [], label: "Claim \(1)")
    empty
    interpolated
}

let undefinedComposedProperty = Temporal()
let wrongConditionalGuard = Temporal("Invalid", .conditional(1, then: .always(true), else: .always(false)))
let wrongConditionalBranch = Temporal("Invalid", .conditional(true, then: .eventually(1), else: .always(false)))
let wrongComposedArity = Temporal("Invalid", .always(true), .always(false))
let rawComposedPredicate = Temporal("Invalid", TemporalCondition<StateExpr>.always(.bool(true)))
