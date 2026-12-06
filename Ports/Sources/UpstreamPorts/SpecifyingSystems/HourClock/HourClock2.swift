// This clock computes the next hour with modular arithmetic in the Apalache example.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/HourClock/APHourClock2.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct HourClock2Model: ParameterlessGeneratedModel {
    package struct State {
        package var hr: Int
    }

    package enum Action: String, CaseIterable, Sendable { case tick = "HCnxt2" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "HourClock2", initially: .init(hr: 1...12)) { state in
            Algorithm("Clock") {
                Loop(Action.tick) {
                    state.hr.set(state.hr % 12 + 1)
                }
                Invariant("HCini") { (1...12).contains(state.hr) }
            }
            Validation("apUpstream", label: "AP Upstream") {}
        }
    }
}
