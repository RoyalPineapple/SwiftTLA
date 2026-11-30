import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct QualifiedPropertyClaims {
    enum Step: String, CaseIterable { case stay }

    static var spec: TLASpec {
        #spec("QualifiedPropertyClaims") {
            let loop = Algorithm(label: "Loop", scoped: { scope in
                let value = scope.sharedVar(_name: "value", initial: 0)
                Do(Step.stay) {
                    Assign(value, to: value)
                    Goto(Step.stay)
                }
                Invariant("safe") { value == 0 }
                Reachable("reachable") { value == 0 }
                Always("always", value == 0)
                Eventually("eventually", value == 0)
                AlwaysEventually("recurring", value == 0)
                EventuallyAlways("stable", value == 0)
                LeadsTo("response", value == 0, value == 0)
            })
            loop
            let all = Validation(label: "All") {}
            all
        }
    }
}
