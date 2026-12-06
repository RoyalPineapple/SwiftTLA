// Starting at zero, each step adds two and preserves evenness.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/LearnProofs/AddTwo.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct AddTwoModel: Sendable {
    package struct State {
        package var x = 0
    }

    package enum Action: String, CaseIterable, Sendable { case next = "Next" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "AddTwo") { state in
            Extends(.naturals)
            Do(Action.next) { state.x += 2 }
            Invariant("TypeOK") { state.x >= 0 }
            Invariant("Even") { state.x % 2 == 0 }
        }
    }
}
