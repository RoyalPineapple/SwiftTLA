// Removing two beans and replacing them according to their colors constrains the color of the
// final bean.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/CoffeeCan/CoffeeCan.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum CoffeeCanModel {
    package struct Can: Hashable, Sendable {
        package let black: Int
        package let white: Int
    }
    package struct Configuration: Sendable {
        @TLAName("MaxBeanCount") package let maximumBeans: Int
    }

    package struct State { package var can: Can }

    package enum Action: String, CaseIterable, Sendable {
        case pickSameColorWhite = "PickSameColorWhite"
        case pickSameColorBlack = "PickSameColorBlack"
        case pickDifferentColor = "PickDifferentColor"
        case termination = "Termination"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "CoffeeCan") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals)
            Assume(config.maximumBeans >= 1)
            let cans = IntRange(0, through: config.maximumBeans).flatMapping { black in
                IntRange(0, through: config.maximumBeans).mapping { white in
                    Can.expression(black: black, white: white)
                }
            }
            let validCans = cans.filter { value in
                IntRange(1, through: config.maximumBeans).contains(value.black + value.white)
            }
            let state = State.initially(in: scope, can: .oneOf(validCans))
            let beanCount = state.can.black + state.can.white

            Do(Action.pickSameColorWhite, when: beanCount > 1 && state.can.white >= 2) {
                state.can.black += 1
                state.can.white.set(state.can.white - 2)
            }
            Do(Action.pickSameColorBlack, when: beanCount > 1 && state.can.black >= 2) {
                state.can.black.set(state.can.black - 1)
            }
            Do(Action.pickDifferentColor, when: beanCount > 1 && state.can.black >= 1 && state.can.white >= 1) {
                state.can.black.set(state.can.black - 1)
            }
            let Termination = Do(Action.termination, when: beanCount == 1) { Skip() }
            WeakFairnessNext()

            Invariant("TypeInvariant") {
                state.can.black >= 0 && state.can.black <= config.maximumBeans
                    && state.can.white >= 0 && state.can.white <= config.maximumBeans
            }
            Temporal("MonotonicDecrease", .alwaysStep(on: state.can) { before, after in
                after.black + after.white < before.black + before.white
            })
            Eventually("EventuallyTerminates", Termination.enabled)
            Temporal("LoopInvariant", .alwaysStep(on: state.can) { before, after in
                (before.white.modulo(2) == 0) == (after.white.modulo(2) == 0)
            })
            Temporal("TerminationHypothesis", .conditional(state.can.white.modulo(2) == 0,
                then: .eventually(state.can.black == 1 && state.can.white == 0),
                else: .eventually(state.can.black == 0 && state.can.white == 1)))
        }
    }
}

package enum CoffeeCanChecks {
    package typealias Run = CoffeeCanModel.Machine.ValidationScenario

    private static func fair(maximumBeans: Int) -> Run {
        .run("CoffeeCan\(maximumBeans)Beans", configuration: .init(maximumBeans: maximumBeans),
                 checking: [.TypeInvariant, .MonotonicDecrease, .EventuallyTerminates, .LoopInvariant, .TerminationHypothesis])
    }

    package static let twoBeans = Run.run("TwoBeans", configuration: .init(maximumBeans: 2), checking: [.TypeInvariant])

    package static let ap = Run.run("APCoffeeCan", configuration: .init(maximumBeans: 5), checking: [.TypeInvariant])

    package static let scenarios = [fair(maximumBeans: 100), fair(maximumBeans: 1000), fair(maximumBeans: 3000), twoBeans, ap]
}
