// Removing two beans and replacing them according to their colors constrains the color of the
// final bean.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/CoffeeCan/CoffeeCan.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct CoffeeCanModel: Sendable {
    package struct Can: Hashable, Sendable {
        package let black: Int
        package let white: Int
    }
    package struct State { package var can: Can }

    package enum Action: String, CaseIterable, Sendable {
        case pickSameColorWhite = "PickSameColorWhite"
        case pickSameColorBlack = "PickSameColorBlack"
        case pickDifferentColor = "PickDifferentColor"
        case termination = "Termination"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CoffeeCan") { (scope: SpecificationScope) in
            Extends(.naturals)
            let maximumBeans = scope.parameter(tlaName: "MaxBeanCount", as: Int.self, in: Int.all)
            Assume(maximumBeans >= 1)
            let cans = IntRange(0, through: maximumBeans).flatMapping { black in
                IntRange(0, through: maximumBeans).mapping { white in
                    Can.expression(black: black, white: white)
                }
            }
            let validCans = cans.filter { value in
                IntRange(1, through: maximumBeans).contains(value.black + value.white)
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

            let typeInvariant = Invariant("TypeInvariant") {
                state.can.black >= 0 && state.can.black <= maximumBeans
                    && state.can.white >= 0 && state.can.white <= maximumBeans
            }
            Temporal("MonotonicDecrease", .alwaysStep(on: state.can) { before, after in
                after.black + after.white < before.black + before.white
            })
            Eventually("EventuallyTerminates", Termination.enabled)
            Temporal("LoopInvariant", .alwaysStep(on: state.can) { before, after in
                (before.white % 2 == 0) == (after.white % 2 == 0)
            })
            Temporal("TerminationHypothesis", .conditional(state.can.white % 2 == 0,
                then: .eventually(state.can.black == 1 && state.can.white == 0),
                else: .eventually(state.can.black == 0 && state.can.white == 1)))

            Validation("CoffeeCan100Beans") { Bind(maximumBeans, to: 100) }
            Validation("CoffeeCan1000Beans") { Bind(maximumBeans, to: 1000) }
            Validation("CoffeeCan3000Beans") { Bind(maximumBeans, to: 3000) }
            Validation("TwoBeans") { Bind(maximumBeans, to: 2) }.checking(only: [typeInvariant])
            Validation("APCoffeeCan") { Bind(maximumBeans, to: 5) }.checking(only: [typeInvariant])
        }
    }
}
