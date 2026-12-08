// Two water jugs can be filled, emptied, or poured into each other to measure a target quantity.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/DieHard/DieHard.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum DieHardModel {
    package struct State {
        package var big = 0
        package var small = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case fillSmallJug = "FillSmallJug"
        case fillBigJug = "FillBigJug"
        case emptySmallJug = "EmptySmallJug"
        case emptyBigJug = "EmptyBigJug"
        case smallToBig = "SmallToBig"
        case bigToSmall = "BigToSmall"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "DieHard") { state in
            Extends(.naturals)
            Do(Action.fillSmallJug) { state.small.set(3) }
            Do(Action.fillBigJug) { state.big.set(5) }
            Do(Action.emptySmallJug) { state.small.set(0) }
            Do(Action.emptyBigJug) { state.big.set(0) }
            Do(Action.smallToBig) {
                If(state.big + state.small <= 5) {
                    state.big += state.small
                    state.small.set(0)
                } else: {
                    state.small.set(state.small - (5 - state.big))
                    state.big.set(5)
                }
            }
            Do(Action.bigToSmall) {
                If(state.big + state.small <= 3) {
                    state.small.set(state.big + state.small)
                    state.big.set(0)
                } else: {
                    state.big.set(state.big - (3 - state.small))
                    state.small.set(3)
                }
            }
            Invariant("TypeOK") {
                (0...5).contains(state.big)
                (0...3).contains(state.small)
            }
            Invariant("NotSolved") { state.big != 4 }
        }
    }
}

package enum DieHardChecks {
    package typealias Run = DieHardModel.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        checking: [.TypeOK],
        expectingViolations: [.NotSolved])

    package static let scenarios = [upstream]
}
