// A process relays ECHO on acceptance. A crash removes that process from the correct set.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/bcastFolklore/bcastFolklore.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum FolkloreBroadcastModel {
    package typealias Message = Pair<Int, FormalString>

    package enum Phase: String, CaseIterable, Sendable {
        case v0 = "V0", v1 = "V1", ac = "AC", cr = "CR"
    }

    package struct Configuration {
        @TLAName("N") package let processCount: Int
        @TLAName("T") package let threshold: Int
        @TLAName("F") package let faultLimit: Int
    }

    package struct State {
        @TLAName("Corr") package var correct: Set<Int>
        @TLAName("nCrashed") package var crashes: Int = 0
        @TLAName("pc") package var phases: [Int: Phase]
        @TLAName("rcvd") package var inboxes: [Int: Set<Message>]
        package var sent: Set<Message> = Set<Message>()
    }

    package enum Action: String, CaseIterable, Sendable {
        case deliverOrCrash = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "bcastFolklore") { (scope: SpecificationScope, config: Configuration.Fields) in
            Assume(config.processCount > 0 && config.threshold >= config.faultLimit && config.faultLimit >= 0
                && config.threshold <= (config.processCount - 1).integerDivided(by: 2))
            let processes = IntRange(1, through: config.processCount)
            let echo: FormalString = "ECHO"
            let state = State.initially(in: scope,
                correct: .value(processes),
                phases: .oneOf(Functions(from: processes, to: Set<Phase>([.v0, .v1]))),
                inboxes: .value(Dictionary<Int, Set<Message>>.mapping(over: processes) { _ in Set<Message>() }))

            Do(Action.deliverOrCrash) {
                With(state.correct) { process in
                    Guard(state.phases[process] != Phase.cr)
                    With(Subsets(of: state.sent)) { delivery in
                        Guard(state.inboxes[process].isSubset(of: delivery))
                        state.inboxes[process].set(delivery)
                        Either {
                            When(state.phases[process] == Phase.v1) {
                                state.phases[process].set(Phase.ac)
                                state.sent.insert(Pair<Int, FormalString>.literal(process, echo))
                            }
                            When((state.phases[process] == Phase.v0 || state.phases[process] == Phase.v1) && !delivery.isEmpty) {
                                state.phases[process].set(Phase.ac)
                                state.sent.insert(Pair<Int, FormalString>.literal(process, echo))
                            }
                            When(state.crashes < config.faultLimit) {
                                state.crashes += 1
                                state.phases[process].set(Phase.cr)
                                state.correct.remove(process)
                            }
                            When(true) { Skip() }
                        }
                    }
                }
            }
            WeakFairnessNext(preserving: state.crashes)
            let messages = processes.mapping { p in Pair<Int, FormalString>.literal(p, echo) }
            Invariant("TypeOK") {
                state.sent.isSubset(of: messages)
                state.phases.keys == processes && processes.allSatisfy { p in Phase.all.contains(state.phases[p]) }
                state.inboxes.keys == processes && processes.allSatisfy { p in state.inboxes[p].isSubset(of: messages) }
                IntRange(0, through: config.processCount).contains(state.crashes)
                state.correct.isSubset(of: processes)
            }
            let accepted = state.correct.contains { p in state.phases[p] == Phase.ac }
            let allAccepted = state.correct.allSatisfy { p in state.phases[p] == Phase.ac }
            Temporal("UnforgLtl", .conditional(state.correct.allSatisfy { p in state.phases[p] == Phase.v0 },
                                   then: .always(!accepted), else: .always(true)))
            Temporal("CorrLtl", .conditional(state.correct.allSatisfy { p in state.phases[p] == Phase.v1 },
                                 then: .eventually(accepted), else: .always(true)))
            LeadsTo("RelayLtl", accepted, allAccepted)
            // An unsent ECHO witnesses the published existential immediately. Once all are sent,
            // delivery to every correct process is permanent: received sets grow and correct only shrinks.
            let allSent = messages.isSubset(of: state.sent)
            let oneDeliveredToAll = messages.contains { message in
                state.correct.allSatisfy { p in state.inboxes[p].contains(message) }
            }
            LeadsTo("ReliableChan", allSent, oneDeliveredToAll)
        }
    }
}

package enum FolkloreBroadcastChecks {
    package typealias Run = FolkloreBroadcastModel.Machine.ValidationScenario

    package static let apalache: Run = .run("Apalache", configuration: .init(processCount: 4, threshold: 1, faultLimit: 1),
                                            checking: [.TypeOK])
    package static let upstream = run("Upstream", processCount: 4)
    package static let threeProcesses = run("ThreeProcesses", processCount: 3)
    package static let scenarios = [apalache, upstream, threeProcesses]

    private static func run(_ name: String, processCount: Int) -> Run {
        .run(name, configuration: .init(processCount: processCount, threshold: 1, faultLimit: 1),
             checking: [.TypeOK, .UnforgLtl, .CorrLtl, .RelayLtl, .ReliableChan])
    }
}
