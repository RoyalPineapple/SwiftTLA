import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum RefinementScenarioCounter {
    package enum Action: String, CaseIterable, Sendable { case advance }
    package struct Configuration {
        @TLADomain(IntRange(1, through: 2)) package let stride: Int
    }
    package struct State { package var count = 0 }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            let abstract = TLASpec("UnitCounter") {
                let value = Var<Int>("value")
                Variable(value, 0)
                let UnitLoop = Algorithm {
                    While(Action.advance, true) {
                        Guard(value < 2)
                        Assign(value, to: value + 1)
                    }
                }
                UnitLoop
            }
            let Loop = Algorithm {
                While(Action.advance, true) {
                    Guard(state.count < 2)
                    Assign(state.count, to: state.count + config.stride)
                }
                Invariant("bounded") { state.count <= 3 }
            }
            Loop
            let target = Instance("Target", of: abstract)
            target
            let UnitSteps = Refinement(instance: target,
                mappings: [.init(Var<Int>("value"), from: StateExpr.variable("count"))],
                label: "Unit-step behavior")
            UnitSteps
            let unitSteps = SwiftTLA.Validation(label: "Unit steps") { Bind(config.stride, to: 1) }
                .expectDeadlock(.violated)
            unitSteps
            let skippedStep = SwiftTLA.Validation(label: "Skipped step") { Bind(config.stride, to: 2) }
                .expect(UnitSteps, .violated)
                .expectDeadlock(.violated)
            skippedStep
        }
    }
}
