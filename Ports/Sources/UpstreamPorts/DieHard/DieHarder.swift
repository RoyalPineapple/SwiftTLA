// The jug puzzle uses a set of jugs with different capacities and permits a pour between two
// jugs.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/DieHard/DieHarder.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum DieHarderModel {
    package struct State {
        package var contents: [FormalString: Int]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("FillJug") case fillJug(j: FormalString)
        @TLAName("EmptyJug") case emptyJug(j: FormalString)
        @TLAName("JugToJug") case jugToJug(j: FormalString, k: FormalString)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "DieHarder") { (scope: SpecificationScope) in
            Extends(.naturals)
            let Jug = scope.parameter(as: Set<FormalString>.self, in: Set<Set<FormalString>>([
                Set<FormalString>(["j1", "j2"]), Set<FormalString>(["small_OF_JUG", "big_OF_JUG"])
            ]))
            let Capacity = scope.parameter(as: [FormalString: Int].self,
                in: Functions(from: Jug, to: Set<Int>([3, 5])))
            let Goal = scope.parameter(as: Int.self, in: Set<Int>([4]))
            let state = State.initially(in: scope,
                contents: .value(Dictionary<FormalString, Int>.mapping(over: Jug) { _ in 0 }))
            Assume(Capacity.keys == Jug && Goal >= 0 && Jug.allSatisfy { j in Capacity[j] > 0 })
            Do(Action.Label.fillJug, over: Jug) { j in state.contents[j].set(Capacity[j]) }
            Do(Action.Label.emptyJug, over: Jug) { j in state.contents[j].set(0) }
            Do(Action.Label.jugToJug, over: Jug, Jug) { j, k in
                Guard(j != k)
                If(state.contents[j] < Capacity[k] - state.contents[k]) {
                    let amountPoured = state.contents[j]
                    state.contents[j].set(0)
                    state.contents[k] += amountPoured
                } else: {
                    let amountPoured = Capacity[k] - state.contents[k]
                    state.contents[j].set(state.contents[j] - amountPoured)
                    state.contents[k].set(Capacity[k])
                }
            }
            Invariant("TypeOK") { state.contents.keys == Jug && Jug.allSatisfy { j in state.contents[j] >= 0 } }
            Invariant("NotSolved") { Jug.allSatisfy { j in state.contents[j] != Goal } }
        }
    }
}

package enum DieHarderChecks {
    package typealias Run = DieHarderModel.Machine.ValidationScenario

    package static var mcDieHarder: Run {
        get throws {
            try .run("MCDieHarder",
                     configuration: .init(Jug: ["j1", "j2"], Capacity: ["j1": 3, "j2": 5], Goal: 4),
                     checking: [.TypeOK],
                     expectingViolations: [.NotSolved])
        }
    }

    package static var apDieHarder: Run {
        get throws {
            try .run("APDieHarder",
                     configuration: .init(Jug: ["small_OF_JUG", "big_OF_JUG"], Capacity: ["small_OF_JUG": 3, "big_OF_JUG": 5], Goal: 4),
                     checking: [.TypeOK])
        }
    }

    package static var scenarios: [Run] { get throws { try [mcDieHarder, apDieHarder] } }
}
