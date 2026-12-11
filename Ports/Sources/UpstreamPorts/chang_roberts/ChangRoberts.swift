// Ring processes forward candidate identifiers until a process recognizes its own and becomes
// leader.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/chang_roberts/ChangRoberts.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/chang_roberts/ChangRoberts.tla.
@TLAModel
package enum ChangRobertsModel {
    package enum ProcessState: String, CaseIterable, FiniteTLAValueDomain {
        case candidate = "cand"
        case lost
        case won

        package static var defaultValue: Self { .candidate }
        package static let finiteValues = allCases
    }

    package struct State {
        @TLAName("msgs") package var messages: [Int: Set<Int>]
        package var initiator: [Int: Bool]
        package var state: [Int: ProcessState]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("n0") case sendIDIfInitiator(process: Int)
        @TLAName("n1") case processIncomingID(process: Int)
        case Terminating
    }

    package struct Configuration {
        @TLAName("N") package let nodeCount: Int
        @TLAName("Id") package let nodeIDs: [Int]
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ChangRoberts") { (model: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals, .sequences)
            let nodes = IntRange(1, through: config.nodeCount)
            Assume(config.nodeCount > 0 && config.nodeIDs.count == config.nodeCount
                && nodes.allSatisfy { node in config.nodeIDs[node] >= 0
                    && nodes.allSatisfy { other in node == other || config.nodeIDs[node] != config.nodeIDs[other] }
                })

            let ring = State.initially(in: model,
                messages: .value(Dictionary<Int, Set<Int>>.mapping(over: nodes) { _ in Set<Int>() }),
                initiator: .oneOf(Functions(from: nodes, to: Bool.all)),
                state: .value(Dictionary<Int, ProcessState>.mapping(over: nodes) { node in
                    If(State.initial(\.initiator)[node], then: ProcessState.candidate, else: ProcessState.lost)
                }))
            Algorithm("ChangRoberts") {
                Each(nodes, fairness: .weak) { node in
                    let successor = If(node == config.nodeCount, then: 1, else: node + 1)
                    Do(Action.Label.sendIDIfInitiator) {
                        If(ring.initiator[node]) {
                            ring.messages[successor].set(ring.messages[successor].inserting(config.nodeIDs[node]))
                        }
                    }
                    Loop(Action.Label.processIncomingID) {
                        With(ring.messages[node]) { candidate in
                            // A step assigns `msgs` once, as a PlusCal label does: the receive and the relay are one write.
                            Let(ring.messages.updating(node, to: ring.messages[node].removing(candidate))) {
                                (received: WithValue<[Int: Set<Int>]>) in
                                // The smaller ID survives a contest. A node that has already lost relays every ID it receives.
                                If(ring.state[node] == ProcessState.lost || candidate < config.nodeIDs[node]) {
                                    ring.messages.set(received.updating(successor, to: received[successor].inserting(candidate)))
                                    If(ring.state[node] != ProcessState.lost) {
                                        ring.state[node].set(ProcessState.lost)
                                    }
                                } else: {
                                    ring.messages.set(received.expr)
                                    // Seeing its own ID again tells this contender that the ID made it all the way around the ring.
                                    If(candidate == config.nodeIDs[node]) {
                                        ring.state[node].set(ProcessState.won)
                                    }
                                }
                            }
                        }
                    }
                }

                Invariant("TypeOK") {
                    ring.messages.keys == nodes && ring.initiator.keys == nodes && ring.state.keys == nodes
                    nodes.allSatisfy { node in
                        Set<ProcessState>([.candidate, .lost, .won]).contains(ring.state[node])
                            && ring.messages[node].allSatisfy { message in
                                nodes.contains { owner in message == config.nodeIDs[owner] }
                            }
                    }
                }
                Invariant("Correctness") {
                    nodes.allSatisfy { node in
                        ring.state[node] != ProcessState.won || (ring.initiator[node]
                            && nodes.allSatisfy { other in
                                other == node || (ring.state[other] == ProcessState.lost
                                    && (!ring.initiator[other] || config.nodeIDs[other] > config.nodeIDs[node]))
                            })
                    }
                }
                let hasCandidate = nodes.contains { node in ring.state[node] == ProcessState.candidate }
                let hasWinner = nodes.contains { node in ring.state[node] == ProcessState.won }
                Temporal("Liveness", .conditional(hasCandidate, then: .eventually(hasWinner), else: .always(true)))
            }
        }
    }
}

package enum ChangRobertsChecks {
    package typealias Run = ChangRobertsModel.Machine.ValidationScenario

    package static let mcChangRoberts = ring("MCChangRoberts", [1, 2, 3])
    package static let twoNodes = ring("TwoNodes", [1, 2])

    private static func ring(_ name: String, _ nodeIDs: [Int]) -> Run {
        .run(name, configuration: .init(nodeCount: nodeIDs.count, nodeIDs: nodeIDs),
             checking: [.TypeOK, .Correctness, .Liveness], deadlock: nil)
    }

    package static let apChangRoberts = Run.run("APChangRoberts",
        configuration: .init(nodeCount: 3, nodeIDs: [3, 1, 2]),
        checking: [.TypeOK, .Correctness], deadlock: nil, behavior: .initialAndNext)

    package static let scenarios = [mcChangRoberts, apChangRoberts, twoNodes]
}
