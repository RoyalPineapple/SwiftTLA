// This variant of the parallel jug puzzle applies the published global freeze rule.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/DieHard/DieHardest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum DieHardestGlobalFreezeModel {
    package struct Configuration {
        @TLAName("Capacities") @TLADomain(Set<[[FormalString: Int]]>([[["j1": 9, "j2": 10], ["j1": 1, "j2": 3]]])) package let capacities: [[FormalString: Int]]
        @TLAName("Goal") @TLADomain(Set<Int>([2])) package let goal: Int
    }

    package struct State {
        package var c1: [FormalString: Int]
        package var c2: [FormalString: Int]
        package var s1: Int = 0
        package var s2: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case nextParallelGlobalFreeze = "NextParallelGlobalFreeze"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "DieHardestGlobalFreeze") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals)
            let capacities = config.capacities
            let goal = config.goal
            let firstFreeze = scope.checkingRegister(as: Int.self, initial: 999)
            let secondFreeze = scope.checkingRegister(as: Int.self, initial: 999)
            let state = State.initially(in: scope,
                c1: .value(Dictionary<FormalString, Int>.mapping(over: capacities[1].keys) { _ in 0 }),
                c2: .value(Dictionary<FormalString, Int>.mapping(over: capacities[2].keys) { _ in 0 }))

            Do(Action.nextParallelGlobalFreeze) {
                If(scope.checkingLevel >= firstFreeze) {
                    state.c1.set(state.c1)
                } else: {
                    With(capacities[1].keys, Set<Int>([0, 1, 2])) { j, operation in
                        If(operation == 0) {
                            state.c1[j].set(capacities[1][j])
                        }.ElseIf(operation == 1) {
                            state.c1[j].set(0)
                        } else: {
                            With(capacities[1].keys) { k in
                                Guard(j != k)
                                If(state.c1[j] < capacities[1][k] - state.c1[k]) {
                                    let amount = state.c1[j]
                                    state.c1[j].set(0)
                                    state.c1[k] += amount
                                } else: {
                                    let amount = capacities[1][k] - state.c1[k]
                                    state.c1[j].set(state.c1[j] - amount)
                                    state.c1[k].set(capacities[1][k])
                                }
                            }
                        }
                    }
                }
                If(scope.checkingLevel >= secondFreeze) {
                    state.c2.set(state.c2)
                } else: {
                    With(capacities[2].keys, Set<Int>([0, 1, 2])) { j, operation in
                        If(operation == 0) {
                            state.c2[j].set(capacities[2][j])
                        }.ElseIf(operation == 1) {
                            state.c2[j].set(0)
                        } else: {
                            With(capacities[2].keys) { k in
                                Guard(j != k)
                                If(state.c2[j] < capacities[2][k] - state.c2[k]) {
                                    let amount = state.c2[j]
                                    state.c2[j].set(0)
                                    state.c2[k] += amount
                                } else: {
                                    let amount = capacities[2][k] - state.c2[k]
                                    state.c2[j].set(state.c2[j] - amount)
                                    state.c2[k].set(capacities[2][k])
                                }
                            }
                        }
                    }
                }
                Guard(!(state.c1.keys.contains { j in state.c1[j] == goal } && firstFreeze == 999)
                    || firstFreeze.set(scope.checkingLevel + 1))
                Guard(!(state.c2.keys.contains { j in state.c2[j] == goal } && secondFreeze == 999)
                    || secondFreeze.set(scope.checkingLevel + 1))
                state.s1.set(state.s1)
                state.s2.set(state.s2)
            }
            Invariant("NotSolved") {
                !(state.c1.keys.contains { j in state.c1[j] == goal }
                    && state.c2.keys.contains { j in state.c2[j] == goal })
            }
        }
    }
}

package enum DieHardestGlobalFreezeChecks {
    package typealias Run = DieHardestGlobalFreezeModel.Machine.ValidationScenario

    package static var nextParallelGlobalFreeze: Run {
        get throws {
            try .run("NextParallelGlobalFreeze",
                     configuration: .init(capacities: [["j1": 9, "j2": 10], ["j1": 1, "j2": 3]], goal: 2),
                     checking: [],
                     expectingViolations: [.NotSolved],
                     checkingMode: .decisiveCounterexample)
        }
    }
}
