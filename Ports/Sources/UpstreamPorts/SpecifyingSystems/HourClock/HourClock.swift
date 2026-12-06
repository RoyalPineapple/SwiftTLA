// A clock can start at any hour and wraps from twelve to one on a tick.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/HourClock/HourClock.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct HourClockModel: Sendable {
    package struct State {
        package var hr: Int
    }

    package enum Action: String, CaseIterable, Sendable { case tick = "HCnxt" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "HourClock", initially: .init(hr: 1...12)) { state in
            Algorithm("Clock") {
                Loop(Action.tick) {
                    If(state.hr != 12) {
                        state.hr += 1
                    } else: {
                        state.hr.set(1)
                    }
                }
                Invariant("HCini") { (1...12).contains(state.hr) }
            }
            Validation("Upstream") {}
        }
    }
}
