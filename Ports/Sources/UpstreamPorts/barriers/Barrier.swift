// Processes arrive at a barrier and are released together.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/barriers/Barrier.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct BarrierModel {
    package struct State {
        @TLAName("pc") package var locations: [Int: String]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("b0") case arrive(process: Int)
        @TLAName("b1") case release
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Barrier") { (scope: SpecificationScope) in
            Extends(.integers)
            let processCount = scope.parameter(tlaName: "N", as: Int.self, in: Int.all)
            let processes = IntRange(1, through: processCount)
            let state = State.initially(in: scope, locations: .value(Dictionary<Int, String>.mapping(over: processes) { _ in "b0" }))

            Do(Action.Label.arrive, over: processes) { process in
                Guard(state.locations[process] == "b0")
                state.locations[process].set("b1")
            }
            Do(Action.Label.release) {
                Guard(processes.allSatisfy { process in state.locations[process] == "b1" })
                state.locations.set(Dictionary<Int, String>.mapping(over: processes) { _ in "b0" })
            }

            let typeOK = Invariant("TypeOK") {
                state.locations.keys == processes
                processes.allSatisfy { process in state.locations[process] == "b0" || state.locations[process] == "b1" }
            }
            let releaseTogether = Temporal("BarrierProperty", .alwaysStep(on: state.locations) { before, after in
                processes.allSatisfy { p in
                    processes.allSatisfy { q in
                        before[p] != "b0" || before[q] != "b1" || after[q] == "b1"
                    }
                }
            })

            Validation("APBarrier") { Bind(processCount, to: 6) }.checking(only: [typeOK])
            Validation("TwoProcessSafety") { Bind(processCount, to: 2) }.checking(only: [typeOK])
            Validation("TwoProcessRelease") { Bind(processCount, to: 2) }.checking(only: [typeOK, releaseTogether])
            Validation("Barrier") { Bind(processCount, to: 6) }.checking(only: [typeOK, releaseTogether])
        }
    }
}
