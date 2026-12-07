import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ConstantStateClaims {
    package struct Configuration {
        package let enabled: Bool
    }

    package struct State {
        package var value: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            let Loop = Algorithm {
                Do(Action.stay) {
                    Assign(state.value, to: state.value)
                    Goto(Action.stay)
                }
            }
            Loop
            Invariant("trueInvariant") { true }
            let falseInvariant = Invariant { false }
            Reachable("initialWitness") { true }
            let absentWitness = Reachable { false }
            let configuredWitness = Reachable { config.enabled }
            let Enabled = SwiftTLA.Validation { Bind(config.enabled, to: true) }
                .expect(falseInvariant, .violated)
                .expect(absentWitness, .violated)
            Enabled
            let Disabled = SwiftTLA.Validation { Bind(config.enabled, to: false) }
                .expect(falseInvariant, .violated)
                .expect(absentWitness, .violated)
                .expect(configuredWitness, .violated)
            Disabled
        }
    }
}
