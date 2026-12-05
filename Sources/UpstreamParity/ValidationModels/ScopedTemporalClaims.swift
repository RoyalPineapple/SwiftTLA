import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ScopedTemporalClaims {
    package enum Step: String, CaseIterable { case toggle }

    package static var spec: TLASpec {
        #spec { scope in
            let members = scope.parameter(as: Set<Int>.self, in: Set<Set<Int>>([Set<Int>([0, 1])]))
            let value = scope.sharedVar(initial: 0)
            let Toggle = Algorithm {
                Each(members, fairness: .weak, scoped: { member, process in
                    let visited = process.localVar(initial: false)
                    While(Step.toggle, true) {
                        Assign(value, to: 1 - value)
                        Assign(visited, to: true)
                    }
                    AlwaysEventually("Recurs", value == member)
                    EventuallyAlways("Settles", visited)
                })
                Always("Bounded", value >= 0 && value <= 1)
                LeadsTo("Responds", value == 0, value == 1)
            }
            Toggle
            Eventually("Started", value == 1)
            let All = Validation { Bind(members, to: Set<Int>([0, 1])) }
            All
        }
    }
}
