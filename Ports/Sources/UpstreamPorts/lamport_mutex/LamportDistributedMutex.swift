// Processes order requests by Lamport timestamps and acknowledge them over pairwise FIFO links.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/lamport_mutex/LamportMutex.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum LamportDistributedMutexModel {
    package enum MessageKind: String, TLAValueType {
        case request = "req", acknowledgement = "ack", release = "rel"
        package static var defaultValue: Self { .request }
    }

    package struct Message: Hashable, Sendable {
        package let type: MessageKind
        package let clock: Int
    }

    package struct State {
        @TLAName("clock") package var clocks: [Int: Int]
        @TLAName("req") package var requests: [Int: [Int: Int]]
        @TLAName("ack") package var acknowledgements: [Int: Set<Int>]
        package var network: [Int: [Int: [Message]]]
        @TLAName("crit") package var inCriticalSection: Set<Int> = Set<Int>()
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Request") case request(requester: Int)
        @TLAName("ReceiveRequest") case receiveRequest(receiver: Int, sender: Int)
        @TLAName("ReceiveAck") case receiveAcknowledgement(receiver: Int, sender: Int)
        @TLAName("Enter") case enter(requester: Int)
        @TLAName("Exit") case exit(requester: Int)
        @TLAName("ReceiveRelease") case receiveRelease(receiver: Int, sender: Int)
    }

    package struct Configuration {
        @TLAName("N") package let processCount: Int
        @TLAName("maxClock") package let maximumClock: Int
        @TLAName("MaxNat") package let maximumNatural: Int
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCLamportMutex") { (scope: SpecificationScope, config: Configuration.Fields) in
            let processes = IntRange(1, through: config.processCount)
            let naturals = IntRange(0, through: config.maximumNatural)
            Assume(config.maximumNatural >= 0)
            Assume(naturals.contains(config.processCount))
            Assume(naturals.contains(config.maximumClock))
            let timestamps = IntRange(1, through: config.maximumNatural)
            let messages = timestamps.mapping { time in Message.expression(type: MessageKind.request, clock: time) }
                .inserting(Message.expression(type: MessageKind.acknowledgement, clock: 0))
                .inserting(Message.expression(type: MessageKind.release, clock: 0))
            let emptyRequests = Dictionary<Int, Int>.mapping(over: processes) { _ in 0 }
            let emptyLinks = Dictionary<Int, [Message]>.mapping(over: processes) { _ in [Message]() }
            let state = State.initially(in: scope,
                clocks: .value(Dictionary<Int, Int>.mapping(over: processes) { _ in 1 }),
                requests: .value(Dictionary<Int, [Int: Int]>.mapping(over: processes) { _ in emptyRequests }),
                acknowledgements: .value(Dictionary<Int, Set<Int>>.mapping(over: processes) { _ in Set<Int>() }),
                network: .value(Dictionary<Int, [Int: [Message]]>.mapping(over: processes) { _ in emptyLinks }))
            let broadcast = Macro { (sender: MacroParameter<Int>, message: MacroParameter<Message>) in
                state.network[sender].set(Dictionary<Int, [Message]>.mapping(over: processes) { recipient in
                    If(sender == recipient, then: state.network[sender][recipient], else: state.network[sender][recipient].appending(message))
                })
            }

            Do(Action.Label.request, over: processes) { requester in
                Guard(state.requests[requester][requester] == 0)
                state.requests[requester].set(state.requests[requester].updating(requester, to: state.clocks[requester]))
                broadcast(requester, Message.expression(type: MessageKind.request, clock: state.clocks[requester]))
                state.acknowledgements[requester].set(Set<Int>().inserting(requester))
            }
            Do(Action.Label.receiveRequest, over: processes, processes) { receiver, sender in
                Guard(receiver != sender && !state.network[sender][receiver].isEmpty)
                Let(state.network[sender][receiver].head()) { message in
                    Guard(message.type == MessageKind.request)
                    state.requests[receiver].set(state.requests[receiver].updating(sender, to: message.clock))
                    state.clocks[receiver].set(If(message.clock > state.clocks[receiver], then: message.clock, else: state.clocks[receiver]) + 1)
                    let incoming = state.network[sender].updating(receiver, to: state.network[sender][receiver].tail())
                    let outgoing = state.network[receiver].updating(sender, to: state.network[receiver][sender].appending(Message.expression(type: MessageKind.acknowledgement, clock: 0)))
                    state.network.set(state.network.updating(sender, to: incoming).updating(receiver, to: outgoing))
                }
            }
            Do(Action.Label.receiveAcknowledgement, over: processes, processes) { receiver, sender in
                Guard(receiver != sender && !state.network[sender][receiver].isEmpty)
                Guard(state.network[sender][receiver].head().type == MessageKind.acknowledgement)
                state.acknowledgements[receiver].set(state.acknowledgements[receiver].inserting(sender))
                state.network[sender].set(state.network[sender].updating(receiver, to: state.network[sender][receiver].tail()))
            }
            Do(Action.Label.enter, over: processes) { requester in
                Guard(state.acknowledgements[requester] == processes)
                Guard(processes.allSatisfy { peer in
                    peer == requester || state.requests[requester][peer] == 0 || state.requests[requester][requester] < state.requests[requester][peer]
                        || (state.requests[requester][requester] == state.requests[requester][peer] && requester < peer)
                })
                state.inCriticalSection.insert(requester)
            }
            Do(Action.Label.exit, over: processes) { requester in
                Guard(state.inCriticalSection.contains(requester))
                state.inCriticalSection.remove(requester)
                broadcast(requester, Message.expression(type: MessageKind.release, clock: 0))
                state.requests[requester].set(state.requests[requester].updating(requester, to: 0))
                state.acknowledgements[requester].set(Set<Int>())
            }
            Do(Action.Label.receiveRelease, over: processes, processes) { receiver, sender in
                Guard(receiver != sender && !state.network[sender][receiver].isEmpty)
                Guard(state.network[sender][receiver].head().type == MessageKind.release)
                state.requests[receiver].set(state.requests[receiver].updating(sender, to: 0))
                state.network[sender].set(state.network[sender].updating(receiver, to: state.network[sender][receiver].tail()))
            }

            Constraint(processes.allSatisfy { process in state.clocks[process] <= config.maximumClock })
            Invariant("TypeOK") {
                state.inCriticalSection.isSubset(of: processes) && state.clocks.keys == processes && state.requests.keys == processes
                    && state.acknowledgements.keys == processes && state.network.keys == processes
                processes.allSatisfy { sender in
                    timestamps.contains(state.clocks[sender]) && state.acknowledgements[sender].isSubset(of: processes)
                        && state.requests[sender].keys == processes && state.network[sender].keys == processes
                        && processes.allSatisfy { receiver in
                            naturals.contains(state.requests[sender][receiver]) && IntRange(1, through: state.network[sender][receiver].count).allSatisfy { position in
                                messages.contains(state.network[sender][receiver][position])
                            }
                        }
                }
            }
            Invariant("BoundedNetwork") {
                processes.allSatisfy { sender in processes.allSatisfy { receiver in state.network[sender][receiver].count <= 3 } }
            }
            Invariant("Mutex") { state.inCriticalSection.count <= 1 }
        }
    }
}

package enum LamportDistributedMutexChecks {
    package typealias Run = LamportDistributedMutexModel.Machine.ValidationScenario

    package static let upstream = run("Upstream", .init(processCount: 3, maximumClock: 6, maximumNatural: 7))
    package static let twoProcesses = run("TwoProcesses", .init(processCount: 2, maximumClock: 3, maximumNatural: 4))

    private static func run(_ name: String, _ configuration: LamportDistributedMutexModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TypeOK, .BoundedNetwork, .Mutex])
    }
}
