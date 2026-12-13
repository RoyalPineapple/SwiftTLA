// Starting at zero, each step adds two and preserves evenness.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/LearnProofs/AddTwo.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum AddTwoModel {
    package struct State {
        package var x = 0
    }

    package enum Action: String, CaseIterable, Sendable { case next = "Next" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "AddTwo") { state in
            Extends(.naturals)
            Do(Action.next) { state.x += 2 }
            Invariant("TypeOK") { state.x >= 0 }
            Invariant("Even") { state.x.modulo(2) == 0 }
        }
    }
}
