// This configuration checks the interleaved actions of the multi-jug puzzle.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/DieHard/DieHardest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum DieHardestModel {
    package struct State {
        package var c1: [FormalString: Int]
        package var c2: [FormalString: Int]
        package var s1: Int = 0
        package var s2: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case nextInterleaved = "NextInterleaved"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "DieHardest") { (scope: SpecificationScope) in
            Extends(.naturals)
            let Capacities = scope.parameter(as: [[FormalString: Int]].self,
                in: Set<[[FormalString: Int]]>([[["j1": 5, "j2": 3], ["j1": 5, "j2": 3, "j3": 3]]]))
            let Goal = scope.parameter(as: Int.self, in: Set<Int>([4]))
            let state = State.initially(in: scope,
                c1: .value(Dictionary<FormalString, Int>.mapping(over: Capacities[1].keys) { _ in 0 }),
                c2: .value(Dictionary<FormalString, Int>.mapping(over: Capacities[2].keys) { _ in 0 }))

            Do(Action.nextInterleaved) {
                With(Set<Int>([1, 2]), Set<Int>([0, 1, 2])) { copy, operation in
                    If(copy == 1) {
                        With(Capacities[1].keys) { j in
                            If(operation == 0) {
                                state.c1[j].set(Capacities[1][j])
                            }.ElseIf(operation == 1) {
                                state.c1[j].set(0)
                            } else: {
                                With(Capacities[1].keys) { k in
                                    Guard(j != k)
                                    If(state.c1[j] < Capacities[1][k] - state.c1[k]) {
                                        let amount = state.c1[j]
                                        state.c1[j].set(0)
                                        state.c1[k] += amount
                                    } else: {
                                        let amount = Capacities[1][k] - state.c1[k]
                                        state.c1[j].set(state.c1[j] - amount)
                                        state.c1[k].set(Capacities[1][k])
                                    }
                                }
                            }
                        }
                        state.s1 += 1
                    } else: {
                        With(Capacities[2].keys) { j in
                            If(operation == 0) {
                                state.c2[j].set(Capacities[2][j])
                            }.ElseIf(operation == 1) {
                                state.c2[j].set(0)
                            } else: {
                                With(Capacities[2].keys) { k in
                                    Guard(j != k)
                                    If(state.c2[j] < Capacities[2][k] - state.c2[k]) {
                                        let amount = state.c2[j]
                                        state.c2[j].set(0)
                                        state.c2[k] += amount
                                    } else: {
                                        let amount = Capacities[2][k] - state.c2[k]
                                        state.c2[j].set(state.c2[j] - amount)
                                        state.c2[k].set(Capacities[2][k])
                                    }
                                }
                            }
                        }
                        state.s2 += 1
                    }
                }
            }
            Invariant("NotSolved") {
                !(state.c1.keys.contains { j in state.c1[j] == Goal }
                    && state.c2.keys.contains { j in state.c2[j] == Goal })
            }
        }
    }
}

package enum DieHardestChecks {
    package typealias Run = DieHardestModel.Machine.ValidationScenario

    package static var mcDieHardest: Run {
        get throws {
            try .run("MCDieHardest",
                     configuration: .init(Capacities: [["j1": 5, "j2": 3], ["j1": 5, "j2": 3, "j3": 3]], Goal: 4),
                     checking: [],
                     expectingViolations: [.NotSolved],
                     checkingMode: .decisiveCounterexample)
        }
    }
}
