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

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ChangRoberts") { (model: SpecificationScope) in
            Extends(.naturals, .sequences)
            let nodeCount = model.parameter(tlaName: "N", as: Int.self, in: Int.all)
            let nodeIDs = model.parameter(tlaName: "Id", as: [Int].self, in: Sequences(of: Int.all))
            let nodes = IntRange(1, through: nodeCount)
            Assume(nodeCount > 0 && nodeIDs.count == nodeCount
                && nodes.allSatisfy { node in nodeIDs[node] >= 0
                    && nodes.allSatisfy { other in node == other || nodeIDs[node] != nodeIDs[other] }
                })

            let ring = State.initially(in: model,
                messages: .value(Dictionary<Int, Set<Int>>.mapping(over: nodes) { _ in Set<Int>() }),
                initiator: .oneOf(Functions(from: nodes, to: Bool.all)),
                state: .value(Dictionary<Int, ProcessState>.mapping(over: nodes) { node in
                    If(State.initial(\.initiator)[node], then: ProcessState.candidate, else: ProcessState.lost)
                }))
            Algorithm("ChangRoberts") {
                Each(nodes, fairness: .weak) { node in
                    let successor = If(node == nodeCount, then: 1, else: node + 1)
                    Do(Action.Label.sendIDIfInitiator) {
                        If(ring.initiator[node]) {
                            ring.messages[successor].set(ring.messages[successor].inserting(nodeIDs[node]))
                        }
                    }
                    Loop(Action.Label.processIncomingID) {
                        With(ring.messages[node]) { candidate in
                            ring.messages[node].set(ring.messages[node].removing(candidate))
                            // The smaller ID survives a contest. A node that has already lost relays every ID it receives.
                            If(ring.state[node] == ProcessState.lost || candidate < nodeIDs[node]) {
                                ring.messages[successor].set(ring.messages[successor].inserting(candidate))
                                If(ring.state[node] != ProcessState.lost) {
                                    ring.state[node].set(ProcessState.lost)
                                }
                            } else: {
                                // Seeing its own ID again tells this contender that the ID made it all the way around the ring.
                                If(candidate == nodeIDs[node]) {
                                    ring.state[node].set(ProcessState.won)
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
                                nodes.contains { owner in message == nodeIDs[owner] }
                            }
                    }
                }
                Invariant("Correctness") {
                    nodes.allSatisfy { node in
                        ring.state[node] != ProcessState.won || (ring.initiator[node]
                            && nodes.allSatisfy { other in
                                other == node || (ring.state[other] == ProcessState.lost
                                    && (!ring.initiator[other] || nodeIDs[other] > nodeIDs[node]))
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

    package static var mcChangRoberts: Run {
        get throws {
            try .run("MCChangRoberts",
                     configuration: .init(nodeCount: 3, nodeIDs: [1, 2, 3]),
                     checking: [.TypeOK, .Correctness, .Liveness],
                     deadlock: nil)
        }
    }

    package static var apChangRoberts: Run {
        get throws {
            try .run("APChangRoberts",
                     configuration: .init(nodeCount: 3, nodeIDs: [3, 1, 2]),
                     checking: [.TypeOK, .Correctness],
                     deadlock: nil,
                     behavior: .initialAndNext)
        }
    }

    package static var scenarios: [Run] { get throws { try [mcChangRoberts, apChangRoberts] } }
}
