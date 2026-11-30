import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ConstantStateClaims {
    package enum Step: String, CaseIterable { case stay }

    package static var spec: TLASpec {
        #spec { scope in
            let enabled = scope.parameter(as: Bool.self)
            let Loop = Algorithm(scoped: { algorithm in
                let value = algorithm.sharedVar(initial: 0)
                Do(Step.stay) {
                    Assign(value, to: value)
                    Goto(Step.stay)
                }
            })
            Loop
            Invariant("trueInvariant") { true }
            let falseInvariant = Invariant { false }
            Reachable("initialWitness") { true }
            let absentWitness = Reachable { false }
            let configuredWitness = Reachable { enabled }
            let Enabled = Validation { Bind(enabled, to: true) }
                .expect(falseInvariant, .violated)
                .expect(absentWitness, .violated)
            Enabled
            let Disabled = Validation { Bind(enabled, to: false) }
                .expect(falseInvariant, .violated)
                .expect(absentWitness, .violated)
                .expect(configuredWitness, .violated)
            Disabled
        }
    }
}
