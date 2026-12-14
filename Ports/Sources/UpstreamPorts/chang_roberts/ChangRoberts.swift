// Ring processes forward candidate identifiers until a process recognizes its own and becomes
// leader.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/chang_roberts/ChangRoberts.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/chang_roberts/ChangRoberts.tla.
@TLAModel
package enum ChangRobertsModel {
    package enum ProcessState: String, CaseIterable {
        case candidate = "cand"
        case lost
        case won
    }

    package struct State {
        @TLAName("msgs") package var messages: [Int: Set<Int>]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("n0") case sendIDIfInitiator(process: Int)
        @TLAName("n1") case processIncomingID(process: Int)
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
                messages: .value(Dictionary<Int, Set<Int>>.mapping(over: nodes) { _ in Set<Int>() }))
            Algorithm("ChangRoberts") {
                Each(nodes, fairness: .weak) { (node: ProcessIdentifier<Int>, process: ProcessScope) in
                    let initiator: LocalVariable<Bool> = process.localVar(in: Bool.all)
                    let state: LocalVariable<ProcessState> = process.localVar(
                        initial: If(initiator, then: ProcessState.candidate, else: ProcessState.lost))
                    let initiators = initiator.family(for: Int.self)
                    let states = state.family(for: Int.self)
                    let successor = If(node == config.nodeCount, then: 1, else: node + 1)
                    Do(Action.Label.sendIDIfInitiator) {
                        If(initiator) {
                            ring.messages[successor].set(ring.messages[successor].inserting(config.nodeIDs[node]))
                        }
                    }
                    Loop(Action.Label.processIncomingID) {
                        With(ring.messages[node]) { candidate in
                            // A step assigns `msgs` once, as a PlusCal label does: the receive and the relay are one write.
                            Let(ring.messages.updating(node, to: ring.messages[node].removing(candidate))) {
                                (received: WithValue<[Int: Set<Int>]>) in
                                // The smaller ID survives a contest. A node that has already lost relays every ID it receives.
                                If(state == ProcessState.lost || candidate < config.nodeIDs[node]) {
                                    ring.messages.set(received.updating(successor, to: received[successor].inserting(candidate)))
                                    If(state != ProcessState.lost) {
                                        state.set(ProcessState.lost)
                                    }
                                } else: {
                                    ring.messages.set(received.expr)
                                    // Seeing its own ID again tells this contender that the ID made it all the way around the ring.
                                    If(candidate == config.nodeIDs[node]) {
                                        state.set(ProcessState.won)
                                    }
                                }
                            }
                        }
                    }

                    Invariant("TypeOK") {
                        ring.messages.keys == nodes && initiators.keys == nodes && states.keys == nodes
                        nodes.allSatisfy { node in
                            ProcessState.all.contains(states[node])
                                && ring.messages[node].allSatisfy { message in
                                    nodes.contains { owner in message == config.nodeIDs[owner] }
                                }
                        }
                    }
                    Invariant("Correctness") {
                        nodes.allSatisfy { node in
                            states[node] != ProcessState.won || (initiators[node]
                                && nodes.allSatisfy { other in
                                    other == node || (states[other] == ProcessState.lost
                                        && (!initiators[other] || config.nodeIDs[other] > config.nodeIDs[node]))
                                })
                        }
                    }
                    let hasCandidate = nodes.contains { node in states[node] == ProcessState.candidate }
                    let hasWinner = nodes.contains { node in states[node] == ProcessState.won }
                    Temporal("Liveness", .conditional(hasCandidate, then: .eventually(hasWinner), else: .always(true)))
                }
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
