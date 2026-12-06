// This variant of the parallel jug puzzle applies the published global freeze rule.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/DieHard/DieHardest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum DieHardestGlobalFreezeModel {
    package enum Step: String, CaseIterable { case nextParallelGlobalFreeze = "NextParallelGlobalFreeze" }

    package static var spec: TLASpec {
        #spec("DieHardestGlobalFreeze") { scope in
            Extends(.naturals)
            let Capacities = scope.parameter(as: [[String: Int]].self,
                in: Set<[[String: Int]]>([[["j1": 9, "j2": 10], ["j1": 1, "j2": 3]]]))
            let Goal = scope.parameter(as: Int.self, in: Set<Int>([2]))
            let firstFreeze = scope.checkingRegister(as: Int.self, initial: 999)
            let secondFreeze = scope.checkingRegister(as: Int.self, initial: 999)
            let c1 = scope.sharedVar(initial: Dictionary<String, Int>.mapping(over: Capacities[1].keys) { _ in 0 })
            let c2 = scope.sharedVar(initial: Dictionary<String, Int>.mapping(over: Capacities[2].keys) { _ in 0 })
            let s1 = scope.sharedVar(initial: 0)
            let s2 = scope.sharedVar(initial: 0)

            Do(Step.nextParallelGlobalFreeze) {
                If(scope.checkingLevel >= firstFreeze) {
                    c1.set(c1)
                } else: {
                    With(Capacities[1].keys, Set<Int>([0, 1, 2])) { j, operation in
                        If(operation == 0) {
                            c1[j].set(Capacities[1][j])
                        }.ElseIf(operation == 1) {
                            c1[j].set(0)
                        } else: {
                            With(Capacities[1].keys) { k in
                                Guard(j != k)
                                If(c1[j] < Capacities[1][k] - c1[k]) {
                                    let amount = c1[j]
                                    c1[j].set(0)
                                    c1[k] += amount
                                } else: {
                                    let amount = Capacities[1][k] - c1[k]
                                    c1[j].set(c1[j] - amount)
                                    c1[k].set(Capacities[1][k])
                                }
                            }
                        }
                    }
                }
                If(scope.checkingLevel >= secondFreeze) {
                    c2.set(c2)
                } else: {
                    With(Capacities[2].keys, Set<Int>([0, 1, 2])) { j, operation in
                        If(operation == 0) {
                            c2[j].set(Capacities[2][j])
                        }.ElseIf(operation == 1) {
                            c2[j].set(0)
                        } else: {
                            With(Capacities[2].keys) { k in
                                Guard(j != k)
                                If(c2[j] < Capacities[2][k] - c2[k]) {
                                    let amount = c2[j]
                                    c2[j].set(0)
                                    c2[k] += amount
                                } else: {
                                    let amount = Capacities[2][k] - c2[k]
                                    c2[j].set(c2[j] - amount)
                                    c2[k].set(Capacities[2][k])
                                }
                            }
                        }
                    }
                }
                Guard(!(c1.keys.contains { j in c1[j] == Goal } && firstFreeze == 999)
                    || firstFreeze.set(scope.checkingLevel + 1))
                Guard(!(c2.keys.contains { j in c2[j] == Goal } && secondFreeze == 999)
                    || secondFreeze.set(scope.checkingLevel + 1))
                s1.set(s1)
                s2.set(s2)
            }
            Invariant("NotSolved") {
                !(c1.keys.contains { j in c1[j] == Goal }
                    && c2.keys.contains { j in c2[j] == Goal })
            }
        }
    }
}

package enum DieHardestGlobalFreezeChecks {
    package typealias Run = DieHardestGlobalFreezeModel.Machine.ValidationScenario

    package static var nextParallelGlobalFreeze: Run {
        get throws {
            try .run("NextParallelGlobalFreeze",
                     configuration: .init(Capacities: [["j1": 9, "j2": 10], ["j1": 1, "j2": 3]], Goal: 2),
                     checking: [],
                     expectingViolations: [.NotSolved],
                     checkingMode: .decisiveCounterexample)
        }
    }

    package static var scenarios: [Run] { get throws { try [nextParallelGlobalFreeze] } }
}
