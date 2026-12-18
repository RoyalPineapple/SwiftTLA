// Ring processes forward candidate identifiers until a process recognizes its own and becomes
// leader.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/chang_roberts/ChangRoberts.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/chang_roberts/ChangRoberts.tla.
@TLAName("ChangRoberts") @TLAModel
package struct ChangRobertsModel {
    package enum ProcessState: String, CaseIterable {
        case candidate = "cand"
        case lost
        case won
    }

    @TLAName("N") package let nodeCount: Int
    @TLAName("Id") package let nodeIDs: [Int]

    @TLAName("msgs") private(set) package var messages: [Int: Set<Int>]
    @TLAName("initiator") private(set) package var initiators: [Int: Bool]
    @TLAName("state") private(set) package var status: [Int: ProcessState]

    init(nodeCount: Int, nodeIDs: [Int]) {
        self.nodeCount = nodeCount
        self.nodeIDs = nodeIDs
        messages = Dictionary(uniqueKeysWithValues: (1...nodeCount).map { node in (node, Set<Int>()) })
        initiators = #anyOf(Dictionary.all(from: 1...nodeCount, to: [true, false]))
        status = initiators.mapValues { $0 ? ProcessState.candidate : ProcessState.lost }
    }

    var nodes: ClosedRange<Int> { 1...nodeCount }
    @Assumption var validIdentities: Bool {
        nodeCount > 0 && nodeIDs.count == nodeCount && nodes.allSatisfy { node in
            nodeIDs[node - 1] >= 0 && nodes.allSatisfy { other in
                node == other || nodeIDs[node - 1] != nodeIDs[other - 1]
            }
        }
    }

    @TLAName("ChangRoberts") @Process
    private static func electLeader(@In(\Self.nodes) process: Int) async throws {
        try await sendIDIfInitiator(process)
        while true { try await processIncomingID(process) }
    }

    @TLAName("n0") @Step private mutating func sendIDIfInitiator(_ process: Int) {
        if initiators[process]! {
            let successor = process == nodeCount ? 1 : process + 1
            messages[successor] = messages[successor]!.union([nodeIDs[process - 1]])
        }
    }

    @TLAName("n1") @Step private mutating func processIncomingID(_ process: Int) throws {
        let candidate = try #oneOf(messages[process]!)
        let ownID = nodeIDs[process - 1]
        let remaining = messages[process]!.subtracting(Set([candidate]))
        if status[process]! == .lost || candidate < ownID {
            let successor = process == nodeCount ? 1 : process + 1
            // Self-relay removes and reinserts the same member in this turn.
            if successor != process {
                messages = Dictionary(uniqueKeysWithValues: nodes.map { node in
                    (node, node == process ? remaining
                        : (node == successor ? messages[node]!.union(Set([candidate])) : messages[node]!))
                })
            }
            if status[process]! != .lost { status[process] = .lost }
        } else {
            messages[process] = remaining
            if candidate == ownID { status[process] = .won }
        }
    }

    @Fairness func progress(@In(\Self.nodes) process: Int) -> FairnessRule<Action> {
        .weak(anyOf: [.sendIDIfInitiator(process: process), .processIncomingID(process: process)])
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(messages.keys) == Set(nodes) && Set(initiators.keys) == Set(nodes) && Set(status.keys) == Set(nodes)
            && nodes.allSatisfy { node in
                messages[node]!.allSatisfy { message in nodes.contains { owner in message == nodeIDs[owner - 1] } }
            }
    }

    @TLAName("Correctness") @Invariant var correctness: Bool {
        nodes.allSatisfy { node in
            status[node]! != .won || (initiators[node]! && nodes.allSatisfy { other in
                other == node || (status[other]! == .lost && (!initiators[other]! || nodeIDs[other - 1] > nodeIDs[node - 1]))
            })
        }
    }

    var hasCandidate: Bool { nodes.contains { node in status[node]! == .candidate } }
    var hasWinner: Bool { nodes.contains { node in status[node]! == .won } }
    @TLAName("Liveness") @Temporal var liveness: TemporalProperty {
        .conditional(hasCandidate, then: .eventually(hasWinner), else: .always(true))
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
