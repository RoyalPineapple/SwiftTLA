import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OrderedCheckingEffects {
    enum Step: String, CaseIterable { case advance }

    static var spec: TLASpec {
        #spec("OrderedCheckingEffects") { scope in
            let visits = scope.checkingRegister(as: Int.self, initial: 0)
            let observedLevel = scope.checkingRegister(as: Int.self, initial: 0)
            let value = scope.sharedVar(initial: 0)
            Do(Step.advance) {
                Guard(observedLevel.set(scope.checkingLevel))
                With(IntRange(1, through: 2)) { selected in
                    Guard(visits.set(visits * 10 + selected))
                    Guard(selected == 2)
                    Assign(value, to: visits)
                }
            }
        }
    }
}

@TLAModel
struct BranchCheckingEffects {
    enum Step: String, CaseIterable { case advance }

    static var spec: TLASpec {
        #spec("BranchCheckingEffects") { scope in
            let visits = scope.checkingRegister(as: Int.self, initial: 0)
            let left = scope.sharedVar(initial: 0)
            let right = scope.sharedVar(initial: 0)
            Do(Step.advance) {
                Either {
                    left.set(1)
                    right.set(4)
                } or: {
                    left.set(3)
                    right.set(2)
                }
                Guard(visits.set(visits * 100 + left * 10 + right))
                Guard(left == 3)
            }
        }
    }
}
