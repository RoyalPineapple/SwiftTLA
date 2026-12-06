import SwiftTLA
import SwiftTLAMacros

// Formal-boundary fixture: an invalid action exposes premature enabledness evaluation.
@TLAModel
struct GuardedEnabledness {
    enum Step: String, CaseIterable { case divide, stay, guardedStay, blocked }

    static var spec: TLASpec {
        #spec("GuardedEnabledness") { scope in
            let count = scope.sharedVar(initial: 0)
            let divide = Do(Step.divide) { Assign(count, to: 1 / count) }
            let stay = Do(Step.stay) { Skip() }
            let guardedStay = Do(Step.guardedStay) {
                Guard(count == 0 || divide.enabled)
            }
            let blocked = Do(Step.blocked) {
                Guard(count > 0 && divide.enabled)
            }
            divide
            stay
            guardedStay
            blocked
            Constraint(count == 0 || divide.enabled)
            Invariant("guardedInvariant") { count == 0 || divide.enabled }
            Invariant("demandedInvariant") { divide.enabled }
            Reachable("guardedReachable") { count == 0 || divide.enabled }
            Reachable("demandedReachable") { divide.enabled }
            Temporal("stutter", .alwaysStep(on: count) { before, after in divide.enabled })
            Temporal("guarded", .always(count == 0 || divide.enabled))
            Temporal("alternative", .always(stay.enabled || divide.enabled))
            Temporal("demanded", .always(divide.enabled))
            Temporal("transitive", .always(guardedStay.enabled))
        }
    }
}

@TLAModel
struct BoundStepEnabledness {
    enum Step: String, CaseIterable { case advance, finish }

    static var spec: TLASpec {
        #spec("BoundStepEnabledness") { scope in
            let choices = scope.parameter(as: Set<Int>.self,
                in: Set<Set<Int>>([Set<Int>([]), Set<Int>([1, 2])]))
            let count = scope.sharedVar(initial: 0)
            let advance = Do(Step.advance, over: choices) { amount in
                Guard(count < 2)
                Assign(count, to: count + amount)
            }
            let finish = Do(Step.finish, when: count >= 2) { Skip() }
            WeakFairness(advance)
            StrongFairness(finish)
            Invariant("Enabled") {
                advance.enabled == (!choices.isEmpty && count < 2)
                    && finish.enabled == (count >= 2)
            }
            Temporal("Finished", .eventually(finish.enabled))
            let choicesValidation = Validation(label: "Choices") { Bind(choices, to: Set<Int>([1, 2])) }
            choicesValidation
        }
    }
}
