// These configurations compare parallel jug moves with the variant that freezes moves.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/DieHard/DieHardest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum DieHardestParallelModel {
    package struct State {
        package var c1: [FormalString: Int]
        package var c2: [FormalString: Int]
        package var s1: Int = 0
        package var s2: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case nextParallel = "NextParallel"
        case nextParallelFreeze = "NextParallelFreeze"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "DieHardestParallel") { (scope: SpecificationScope) in
            Extends(.naturals)
            let Capacities = scope.parameter(as: [[FormalString: Int]].self,
                in: Set<[[FormalString: Int]]>([[["j1": 9, "j2": 10], ["j1": 1, "j2": 3]]]))
            let Goal = scope.parameter(as: Int.self, in: Set<Int>([2]))
            let Freeze = scope.parameter(as: Bool.self)
            let state = State.initially(in: scope,
                c1: .value(Dictionary<FormalString, Int>.mapping(over: Capacities[1].keys) { _ in 0 }),
                c2: .value(Dictionary<FormalString, Int>.mapping(over: Capacities[2].keys) { _ in 0 }))

            let firstStep = Macro {
                With(Capacities[1].keys, Set<Int>([0, 1, 2])) { j, operation in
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
            }
            let secondStep = Macro {
                With(Capacities[2].keys, Set<Int>([0, 1, 2])) { j, operation in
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
            }
            Do(Action.nextParallel, when: !Freeze) {
                firstStep()
                secondStep()
                state.s1.set(state.s1)
                state.s2.set(state.s2)
            }
            Do(Action.nextParallelFreeze, when: Freeze) {
                If(state.c1.keys.contains { j in state.c1[j] == Goal }) {
                    state.c1.set(state.c1)
                } else: { firstStep() }
                If(state.c2.keys.contains { j in state.c2[j] == Goal }) {
                    state.c2.set(state.c2)
                } else: { secondStep() }
                state.s1.set(state.s1)
                state.s2.set(state.s2)
            }
            Invariant("NotSolved") {
                !(state.c1.keys.contains { j in state.c1[j] == Goal }
                    && state.c2.keys.contains { j in state.c2[j] == Goal })
            }
        }
    }
}

package enum DieHardestParallelChecks {
    package typealias Run = DieHardestParallelModel.Machine.ValidationScenario

    package static var nextParallel: Run {
        get throws {
            try .run("NextParallel",
                     configuration: .init(Capacities: [["j1": 9, "j2": 10], ["j1": 1, "j2": 3]], Goal: 2, Freeze: false),
                     checking: [],
                     expectingViolations: [.NotSolved])
        }
    }

    package static var nextParallelFreeze: Run {
        get throws {
            try .run("NextParallelFreeze",
                     configuration: .init(Capacities: [["j1": 9, "j2": 10], ["j1": 1, "j2": 3]], Goal: 2, Freeze: true),
                     checking: [],
                     expectingViolations: [.NotSolved])
        }
    }

    package static var scenarios: [Run] { get throws { try [nextParallel, nextParallelFreeze] } }
}
