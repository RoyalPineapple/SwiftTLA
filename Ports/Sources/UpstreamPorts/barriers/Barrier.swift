// Processes arrive at a barrier and are released together.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/barriers/Barrier.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BarrierModel {
    package enum Location: String, TLAValueType {
        case arriving = "b0"
        case waiting = "b1"
        package static var defaultValue: Self { .arriving }
    }

    package struct State {
        @TLAName("pc") package var locations: [Int: Location]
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
            let state = State.initially(in: scope, locations: .value(Dictionary<Int, Location>.mapping(over: processes) { _ in Location.arriving }))

            Do(Action.Label.arrive, over: processes) { process in
                Guard(state.locations[process] == Location.arriving)
                state.locations[process].set(Location.waiting)
            }
            Do(Action.Label.release) {
                Guard(processes.allSatisfy { process in state.locations[process] == Location.waiting })
                state.locations.set(Dictionary<Int, Location>.mapping(over: processes) { _ in Location.arriving })
            }

            Invariant("TypeOK") {
                state.locations.keys == processes
                processes.allSatisfy { process in state.locations[process] == Location.arriving || state.locations[process] == Location.waiting }
            }
            Temporal("BarrierProperty", .alwaysStep(on: state.locations) { before, after in
                processes.allSatisfy { p in
                    processes.allSatisfy { q in
                        before[p] != Location.arriving || before[q] != Location.waiting || after[q] == Location.waiting
                    }
                }
            })

        }
    }
}

package enum BarrierChecks {
    package typealias Run = BarrierModel.Machine.ValidationScenario

    package static var safety: Run { get throws { try run("APBarrier", processCount: 6, checking: [.TypeOK]) } }
    package static var twoProcessSafety: Run { get throws { try run("TwoProcessSafety", processCount: 2, checking: [.TypeOK]) } }
    package static var twoProcessRelease: Run { get throws { try run("TwoProcessRelease", processCount: 2, checking: [.TypeOK, .BarrierProperty]) } }
    package static var release: Run { get throws { try run("Barrier", processCount: 6, checking: [.TypeOK, .BarrierProperty]) } }

    private static func run(_ name: String, processCount: Int, checking: Set<BarrierModel.Machine.Property>) throws -> Run {
        try .run(name, configuration: .init(processCount: processCount), checking: checking)
    }
}
