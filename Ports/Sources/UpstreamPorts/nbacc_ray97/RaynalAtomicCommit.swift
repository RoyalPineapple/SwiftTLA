// A process receives messages and a fresh failure-detector reading in the same atomic step.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/nbacc_ray97/nbacc_ray97.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum RaynalAtomicCommitModel {
    package typealias Message = Pair<Int, FormalString>

    package enum Phase: String, CaseIterable, Sendable {
        case yes = "YES", no = "NO", sent = "SENT", commit = "COMMIT", abort = "ABORT", crash = "CRASH"
    }

    package struct Configuration {
        @TLAName("N") package let processCount: Int
    }

    package struct State {
        @TLAName("pc") package var phases: [Int: Phase]
        package var sent: Set<Message> = Set<Message>()
        @TLAName("rcvd") package var inboxes: [Int: Set<Message>]
        @TLAName("fd") package var suspectsFailure: [Int: Bool]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Step") case advance(process: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "nbacc_ray97") { (scope: SpecificationScope, config: Configuration.Fields) in
            Assume(config.processCount >= 0)
            let processes = IntRange(1, through: config.processCount)
            let yes: FormalString = "YES"
            let no: FormalString = "NO"
            let votes = Set<Phase>([.yes, .no])
            let state = State.initially(in: scope,
                phases: .oneOf(Functions(from: processes, to: votes)),
                inboxes: .value(Dictionary<Int, Set<Message>>.mapping(over: processes) { _ in Set<Message>() }),
                suspectsFailure: .oneOf(Functions(from: processes, to: Bool.all)))

            Do(Action.Label.advance, over: processes) { process in
                Let(state.phases[process]) { phase in
                    Let(state.inboxes[process]) { previouslyReceived in
                        With(Bool.all) { suspected in
                            With(Subsets(of: state.sent)) { incoming in
                                let received = previouslyReceived.union(incoming)
                                Either {
                                    When(phase != Phase.crash) { state.phases[process].set(Phase.crash) }
                                    When(phase == Phase.yes) {
                                        state.phases[process].set(Phase.sent)
                                        state.sent.insert(Pair<Int, FormalString>.literal(process, yes))
                                    }
                                    When(phase == Phase.no) {
                                        state.phases[process].set(Phase.sent)
                                        state.sent.insert(Pair<Int, FormalString>.literal(process, no))
                                    }
                                    // A NO vote is read from the old inbox; the YES test uses the new inbox.
                                    When(phase == Phase.sent && (suspected || processes.contains { sender in
                                        previouslyReceived.contains(Pair<Int, FormalString>.literal(sender, no))
                                    })) { state.phases[process].set(Phase.abort) }
                                    When(phase == Phase.sent && !suspected && processes.allSatisfy { sender in
                                        received.contains(Pair<Int, FormalString>.literal(sender, yes))
                                    }) { state.phases[process].set(Phase.commit) }
                                    When(true) { Skip() }
                                }
                                state.inboxes[process].set(received)
                                state.suspectsFailure[process].set(suspected)
                            }
                        }
                    }
                }
            }
            let crashed = processes.filter { process in state.phases[process] == Phase.crash }
            WeakFairnessNext(on: state.phases, preserving: crashed)

            let messages = processes.mapping { p in Pair<Int, FormalString>.literal(p, yes) }
                .union(processes.mapping { p in Pair<Int, FormalString>.literal(p, no) })
            let phases = Phase.all
            Invariant("TypeOK") {
                state.sent.isSubset(of: messages)
                Functions(from: processes, to: phases).contains(state.phases)
                Functions(from: processes, to: Subsets(of: messages)).contains(state.inboxes)
                Functions(from: processes, to: Bool.all).contains(state.suspectsFailure)
            }
        }
    }
}

package enum RaynalAtomicCommitChecks {
    package typealias Run = RaynalAtomicCommitModel.Machine.ValidationScenario

    package static let upstream: Run = .run("Upstream", configuration: .init(processCount: 2), checking: [.TypeOK])
    package static let oneProcess: Run = .run("OneProcess", configuration: .init(processCount: 1), checking: [.TypeOK])
}
