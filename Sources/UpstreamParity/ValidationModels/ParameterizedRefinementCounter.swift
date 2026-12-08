import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ParameterizedRefinementCounter {
    package struct Configuration {
        @TLADomain(IntRange(1, through: 2)) package let limit: Int
    }

    package struct State {
        package var count: Int
    }

    package enum Action: String, CaseIterable, Sendable {
        case advance
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ParameterizedRefinementCounter") { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope,
                count: .value(config.limit + 1))

            let abstract = TLASpec("ParameterizedAbstractCounter") {
                let abstractValue = Var<Int>("abstractValue")
                Parameter("Limit")
                let abstractLimit = Var<Int>("Limit")
                Variable(abstractValue, abstractLimit)
                SwiftTLA.Action("advance") {
                    abstractValue.becomes(abstractValue + 1).when(abstractValue < abstractLimit + 1)
                }
            }

            Do(Action.advance, when: state.count < config.limit + 2) {
                Assign(state.count, to: state.count + 1)
            }
            let target = Instance("Target", of: abstract)
            target
            let Refines = Refinement(instance: target, mappings: [
                .init(FormalModuleParameter("Limit"), from: config.limit + 1),
                .init(Var<Int>("abstractValue"), from: state.count)
            ])
            Refines
            let limitOne = SwiftTLA.Validation(label: "Limit one") { Bind(config.limit, to: 1) }
                .expectDeadlock(.violated)
            limitOne
            let limitTwo = SwiftTLA.Validation(label: "Limit two") { Bind(config.limit, to: 2) }
                .expectDeadlock(.violated)
            limitTwo
        }
    }
}
