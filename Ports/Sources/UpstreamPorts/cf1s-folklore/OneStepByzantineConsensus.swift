// Correct processes propose a bit and decide after receiving a quorum. A process may become Byzantine.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/cf1s-folklore/cf1s_folklore.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum OneStepByzantineConsensusModel {
    package enum Phase: String, CaseIterable, Sendable {
        case v0 = "V0", v1 = "V1", s0 = "S0", s1 = "S1", d0 = "D0", d1 = "D1", u0 = "U0", u1 = "U1", byz = "BYZ"
    }

    package struct Configuration {
        @TLAName("N") @TLADomain(IntRange(1, through: 4)) package let processCount: Int
        @TLAName("T") @TLADomain(IntRange(0, through: 1)) package let faultTolerance: Int
        @TLAName("F") @TLADomain(IntRange(0, through: 1)) package let faultCount: Int
    }

    package struct State {
        package var pc: [Int: Phase]
        package var nSnt0: Int = 0
        package var nSnt1: Int = 0
        package var nSnt0F: Int = 0
        package var nSnt1F: Int = 0
        package var nFaulty: Int = 0
        package var nRcvd0: [Int: Int]
        package var nRcvd1: [Int: Int]
    }

    package enum Action: String, CaseIterable, Sendable {
        case next = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "cf1s_folklore") { (scope: SpecificationScope, config: Configuration.Fields) in
            let processCount = config.processCount
            let faultTolerance = config.faultTolerance
            let faultCount = config.faultCount
            Assume(processCount > 3 * faultTolerance && faultTolerance >= faultCount && faultCount >= 0)
            let processes = IntRange(1, through: processCount)
            let quorum = processCount - faultTolerance
            let state = State.initially(in: scope,
                pc: .oneOf(Functions(from: processes, to: Set<Phase>([.v0, .v1]))),
                nRcvd0: .value(Dictionary<Int, Int>.mapping(over: processes) { _ in 0 }),
                nRcvd1: .value(Dictionary<Int, Int>.mapping(over: processes) { _ in 0 }))

            Do(Action.next) {
                With(processes) { process in
                    Let(state.pc[process]) { phase in
                        Either {
                            When(state.nRcvd0[process] < state.nSnt0 + state.nSnt0F) { state.nRcvd0[process] += 1 }
                            When(state.nRcvd1[process] < state.nSnt1 + state.nSnt1F) { state.nRcvd1[process] += 1 }
                            When(phase == Phase.v0) {
                                state.pc[process].set(Phase.s0)
                                state.nSnt0 += 1
                            }
                            When(phase == Phase.v1) {
                                state.pc[process].set(Phase.s1)
                                state.nSnt1 += 1
                            }
                            When((phase == Phase.s0 || phase == Phase.s1) && state.nRcvd0[process] + state.nRcvd1[process] >= quorum) {
                                Either {
                                    When(state.nRcvd0[process] >= quorum) { state.pc[process].set(Phase.d0) }
                                    When(state.nRcvd1[process] >= quorum) { state.pc[process].set(Phase.d1) }
                                    When(state.nRcvd0[process] < quorum && state.nRcvd1[process] < quorum) {
                                        state.pc[process].set(If(phase == Phase.s0, then: Phase.u0, else: Phase.u1))
                                    }
                                }
                            }
                            // With at most one fault, the published V1 branch requires nSnt0F' to be both 0 and 1.
                            When(state.nFaulty < faultCount && phase != Phase.byz && phase != Phase.v1) {
                                state.pc[process].set(Phase.byz)
                                state.nFaulty += 1
                                state.nSnt0F.set(If(phase == Phase.v0, then: state.nSnt0F + 1, else: state.nSnt0F))
                            }
                            When(true) { Skip() }
                        }
                    }
                }
            }
            // Faulty is the only branch that increments the fault count.
            WeakFairnessNext(preserving: state.nFaulty)
            let counts = IntRange(0, through: processCount)
            let phases = Phase.all
            Invariant("TypeOK") {
                counts.contains(state.nSnt0) && counts.contains(state.nSnt1) && counts.contains(state.nSnt0F) && counts.contains(state.nSnt1F)
                state.nFaulty >= 0 && state.nFaulty <= faultCount
                state.pc.keys == processes && state.nRcvd0.keys == processes && state.nRcvd1.keys == processes
                processes.allSatisfy { process in
                    phases.contains(state.pc[process]) && counts.contains(state.nRcvd0[process]) && counts.contains(state.nRcvd1[process])
                }
            }
            let zeroOnly = processes.allSatisfy { process in
                state.pc[process] != Phase.u0 && state.pc[process] != Phase.u1 && state.pc[process] != Phase.d1
            }
            let oneOnly = processes.allSatisfy { process in
                state.pc[process] != Phase.u0 && state.pc[process] != Phase.u1 && state.pc[process] != Phase.d0
            }
            Temporal("OneStep0_Ltl", .conditional(processes.allSatisfy { process in state.pc[process] == Phase.v0 },
                then: .always(zeroOnly), else: .always(true)))
            Temporal("OneStep1_Ltl", .conditional(processes.allSatisfy { process in state.pc[process] == Phase.v1 },
                then: .eventually(oneOnly), else: .always(true)))
        }
    }
}

package enum OneStepByzantineConsensusChecks {
    package typealias Run = OneStepByzantineConsensusModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(processCount: 4, faultTolerance: 1, faultCount: 1),
                     checking: [.TypeOK, .OneStep0_Ltl, .OneStep1_Ltl])
        }
    }
}
