// This clock computes the next hour with modular arithmetic in the Apalache example.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/HourClock/APHourClock2.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(refinementTarget: true)
package enum HourClock2Model {
    package struct State {
        package var hr: Int
    }

    package enum Action: String, CaseIterable, Sendable { case tick = "HCnxt2" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "HourClock2", initially: .init(hr: 1...12)) { state in
            Algorithm("Clock") {
                Loop(Action.tick) {
                    state.hr.set(state.hr.modulo(12) + 1)
                }
                Invariant("HCini") { (1...12).contains(state.hr) }
            }
        }
    }
}

package enum HourClock2Checks {
    package typealias Run = HourClock2Model.Machine.ValidationScenario

    package static let apUpstream = Run.run("apUpstream",
        label: "AP Upstream",
        checking: [.HCini])

    package static let scenarios = [apUpstream]
}
