// Correct processes relay ECHO messages after a threshold and accept after a second threshold.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/bcastByz/bcastByz.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ByzantineBroadcastModel {
    package typealias Message = Pair<Int, FormalString>

    package enum Phase: String, CaseIterable, Sendable {
        case v0 = "V0", v1 = "V1", se = "SE", ac = "AC"
    }

    package struct Configuration {
        @TLAName("N") package let processCount: Int
        @TLAName("T") package let threshold: Int
        @TLAName("F") package let faultLimit: Int
        package let noBroadcast: Bool
    }

    package struct State {
        @TLAName("Corr") package var correct: Set<Int>
        @TLAName("Faulty") package var faulty: Set<Int>
        @TLAName("pc") package var phases: [Int: Phase]
        @TLAName("rcvd") package var inboxes: [Int: Set<Message>]
        package var sent: Set<Message> = Set<Message>()
    }

    package enum Action: String, CaseIterable, Sendable {
        case deliverOrRelay = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "bcastByz") { (scope: SpecificationScope, config: Configuration.Fields) in
            Assume(config.processCount > 0 && config.threshold >= config.faultLimit && config.faultLimit >= 0
                && config.threshold <= (config.processCount - 1).integerDivided(by: 3))
            let processes = IntRange(1, through: config.processCount)
            let echo: FormalString = "ECHO"
            let initialPhases = If(config.noBroadcast, then: Set<Phase>([.v0]), else: Set<Phase>([.v0, .v1]))
            let state = State.initially(in: scope,
                correct: .oneOf(Subsets(of: processes).filter { members in members.count == config.processCount - config.faultLimit }),
                faulty: .value(processes.subtracting(State.initial(\.correct))),
                phases: .oneOf(Functions(from: processes, to: initialPhases)),
                inboxes: .value(Dictionary<Int, Set<Message>>.mapping(over: processes) { _ in Set<Message>() }))
            let byzantineMessages = state.faulty.mapping { p in Pair<Int, FormalString>.literal(p, echo) }

            Do(Action.deliverOrRelay) {
                Either {
                    When(true) { Skip() }
                    When(true) {
                        let relay = config.processCount - 2 * config.threshold
                        let accept = config.processCount - config.threshold
                        With(state.correct) { p in
                            let current = state.phases[p]
                            let previouslyReceived = state.inboxes[p]
                            With(Subsets(of: state.sent.union(byzantineMessages))) { incoming in
                                let received = previouslyReceived.union(incoming)
                                Either {
                                    When(current == Phase.v1 || (current == Phase.v0 && received.count >= relay && received.count < accept)) {
                                        state.inboxes[p].set(received)
                                        state.phases[p].set(Phase.se)
                                        state.sent.insert(Pair<Int, FormalString>.literal(p, echo))
                                    }
                                    When(current != Phase.ac && received.count >= accept) {
                                        state.inboxes[p].set(received)
                                        state.phases[p].set(Phase.ac)
                                        state.sent.set(If(current == Phase.se, then: state.sent, else: state.sent.inserting(Pair<Int, FormalString>.literal(p, echo))))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            // A delivery can come solely from correct senders exactly when it adds no faulty message.
            let receivedFromFaulty = Dictionary<Int, Set<Message>>.mapping(over: state.correct) { receiver in
                state.inboxes[receiver].intersection(byzantineMessages)
            }
            WeakFairnessNext(preserving: receivedFromFaulty)
            let messages = processes.mapping { p in Pair<Int, FormalString>.literal(p, echo) }
            Invariant("TypeOK") {
                state.phases.keys == processes && processes.allSatisfy { p in Phase.all.contains(state.phases[p]) }
                state.correct.isSubset(of: processes) && state.faulty.isSubset(of: processes) && state.sent.isSubset(of: messages)
                state.inboxes.keys == processes && processes.allSatisfy { p in state.inboxes[p].isSubset(of: state.sent.union(byzantineMessages)) }
            }
            Invariant("FCConstraints") {
                state.correct.isSubset(of: processes) && state.faulty.isSubset(of: processes)
                state.correct.union(state.faulty) == processes && state.faulty == processes.subtracting(state.correct)
                state.correct.count >= config.processCount - config.threshold && state.faulty.count <= config.threshold
                byzantineMessages.isSubset(of: messages) && byzantineMessages.count == state.faulty.count
            }
            let allAccept = state.correct.allSatisfy { p in state.phases[p] == Phase.ac }
            let someAccept = state.correct.contains { p in state.phases[p] == Phase.ac }
            Temporal("CorrLtl", .conditional(state.correct.allSatisfy { p in state.phases[p] == Phase.v1 }, then: .eventually(allAccept), else: .always(true)))
            Temporal("RelayLtl", .leadsTo(someAccept, allAccept))
            Temporal("UnforgLtl", .conditional(state.correct.allSatisfy { p in state.phases[p] == Phase.v0 }, then: .always(!someAccept), else: .always(true)))
            Invariant("Unforg") { !someAccept }
        }
    }
}

package enum ByzantineBroadcastChecks {
    package typealias Run = ByzantineBroadcastModel.Machine.ValidationScenario

    package static let broadcast = broadcast("Broadcast", processCount: 4, threshold: 1, faultLimit: 1)
    package static let noBroadcast = noBroadcast("NoBroadcast", processCount: 10, threshold: 3, faultLimit: 2)
    package static let smallBroadcast = broadcast("SmallBroadcast", processCount: 3, threshold: 0, faultLimit: 0)
    package static let smallNoBroadcast = noBroadcast("SmallNoBroadcast", processCount: 4, threshold: 1, faultLimit: 1)

    private static func broadcast(_ name: String, processCount: Int, threshold: Int, faultLimit: Int) -> Run {
        .run(name, configuration: .init(processCount: processCount, threshold: threshold, faultLimit: faultLimit, noBroadcast: false),
             checking: [.TypeOK, .FCConstraints, .CorrLtl, .RelayLtl, .UnforgLtl])
    }

    private static func noBroadcast(_ name: String, processCount: Int, threshold: Int, faultLimit: Int) -> Run {
        .run(name, configuration: .init(processCount: processCount, threshold: threshold, faultLimit: faultLimit, noBroadcast: true),
             checking: [.TypeOK, .FCConstraints, .Unforg, .CorrLtl, .RelayLtl], behavior: .initialAndNext)
    }

    package static let scenarios = [broadcast, noBroadcast, smallBroadcast, smallNoBroadcast]
}
