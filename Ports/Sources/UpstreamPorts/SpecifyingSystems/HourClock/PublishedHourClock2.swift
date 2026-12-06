// The modular clock step is checked against the original twelve-hour clock.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/HourClock/HourClock2.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum PublishedHourClock2Model {
    package struct State {
        package var hr: Int
    }

    package enum Action: String, CaseIterable, Sendable { case tick = "HCnxt" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "PublishedHourClock2", initially: .init(hr: 1...12)) { state in
            Do(Action.tick) {
                state.hr.set(If(state.hr != 12, then: state.hr + 1, else: 1))
            }

            let moduloClock = Instance(of: HourClock2Model.Machine.self) {}
            let HC2 = Refinement(instance: moduloClock, behavior: .initialAndNext) {
                Map(\.hr, from: state.hr)
            }
        }
    }
}

package enum PublishedHourClock2Checks {
    package typealias Run = PublishedHourClock2Model.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        checking: [.HC2])

    package static let scenarios = [upstream]
}
