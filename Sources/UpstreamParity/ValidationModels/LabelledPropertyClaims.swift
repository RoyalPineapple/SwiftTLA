import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct LabelledPropertyClaims {
    package enum Step: String, CaseIterable { case stay }

    package static var spec: TLASpec {
        #spec {

            let Loop = Algorithm(scoped: { scope in
                let value = scope.sharedVar(initial: 0)
                Do(Step.stay) {
                    Assign(value, to: value)
                    Goto(Step.stay)
                }
                let safe = Invariant(label: "Safety / progress") { value == 1 }
                let reachable = Reachable(label: "Safety / progress") { value == 0 }
                let always = Always(label: "Safety / progress", value == 0)
                let eventually = Eventually(label: "Safety / progress", value == 1)
                AlwaysEventually("recurring", label: "Safety / progress", value == 0)
                EventuallyAlways("stable", label: "Safety / progress", value == 0)
                LeadsTo("response", label: "Safety / progress", value == 0, value == 0)
                Validation("All", label: "Shared scenario") {}
                    .expect(safe, .violated)
                    .expect(eventually, .violated)
                Validation("Selected", label: "Shared scenario") {}.checking(only: [reachable, always])
            })
            Loop

        }
    }
}
