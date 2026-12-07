import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum First {
    struct State { var count = 0 }
    static var spec: TLASpec {
        #spec(State.self) { state in
            Invariant("Safe") { state.count == 0 }
        }
    }
}

@TLAModel
enum Second {
    struct State { var count = 0 }
    static var spec: TLASpec {
        #spec(State.self) { state in
            Invariant("Safe") { state.count == 0 }
        }
    }
}

let foreignProperty: First.Machine.Property = Second.Machine.Property.Safe
let stringProperty: First.Machine.Property = "Safe"
let missingProperty: First.Machine.Property = .Missing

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
