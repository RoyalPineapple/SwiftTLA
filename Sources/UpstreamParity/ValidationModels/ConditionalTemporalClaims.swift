import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ConditionalTemporalClaims {
    package enum Step: String, CaseIterable { case converge }

    package static var spec: TLASpec {
        #spec { scope in

            let Converge = Algorithm(fairness: .weak, scoped: { algorithm in
                let value = algorithm.sharedVar(initiallyIn: 0...1)
                Do(Step.converge) {
                    Assign(value, to: 2)
                    Goto(Step.converge)
                }
                Temporal("startsHere", .conditional(value == 0,
                    then: .all([.eventually(value == 0), .eventuallyAlways(value == 2),
                        (value == 0).leadsTo(value == 2)]),
                    else: .conditional(value == 1,
                        then: .eventually(value == 1), else: .always(false))))
                let missesOtherInitial = Temporal(.conditional(value == 0,
                    then: .eventually(value == 1), else: .eventually(value == 2)))
                Validation("mergedPaths", label: "Merged paths") {}.expect(missesOtherInitial, .violated)
            })
            Converge

        }
    }
}
