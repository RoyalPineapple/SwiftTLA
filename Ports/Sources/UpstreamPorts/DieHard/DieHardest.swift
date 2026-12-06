// This configuration checks the interleaved actions of the multi-jug puzzle.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/DieHard/DieHardest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum DieHardestModel {
    package enum Step: String, CaseIterable { case nextInterleaved = "NextInterleaved" }

    package static var spec: TLASpec {
        #spec("DieHardest") { scope in
            Extends(.naturals)
            let Capacities = scope.parameter(as: [[String: Int]].self,
                in: Set<[[String: Int]]>([[["j1": 5, "j2": 3], ["j1": 5, "j2": 3, "j3": 3]]]))
            let Goal = scope.parameter(as: Int.self, in: Set<Int>([4]))
            let c1 = scope.sharedVar(initial: Dictionary<String, Int>.mapping(over: Capacities[1].keys) { _ in 0 })
            let c2 = scope.sharedVar(initial: Dictionary<String, Int>.mapping(over: Capacities[2].keys) { _ in 0 })
            let s1 = scope.sharedVar(initial: 0)
            let s2 = scope.sharedVar(initial: 0)

            Do(Step.nextInterleaved) {
                With(Set<Int>([1, 2]), Set<Int>([0, 1, 2])) { copy, operation in
                    If(copy == 1) {
                        With(Capacities[1].keys) { j in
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
                        s1 += 1
                    } else: {
                        With(Capacities[2].keys) { j in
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
                        s2 += 1
                    }
                }
            }
            Invariant("NotSolved") {
                !(c1.keys.contains { j in c1[j] == Goal }
                    && c2.keys.contains { j in c2[j] == Goal })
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

    package static var scenarios: [Run] { get throws { try [mcDieHardest] } }
}
