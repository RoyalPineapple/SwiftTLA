// Ring processes forward candidate identifiers until a process recognizes its own and becomes
// leader.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/chang_roberts/ChangRoberts.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("ChangRoberts") @TLAModel
package struct ChangRobertsModel {
    package enum ProcessState: String, CaseIterable {
        case candidate = "cand"
        case lost
        case won
    }

    @TLAName("N") package let nodeCount: Int
    @TLAName("Id") package let nodeIDs: [Int]

    @TLAName("msgs") private(set) package var messages: TotalMap<Int, Set<Int>>
    @TLAName("initiator") private(set) package var initiators: TotalMap<Int, Bool>
    @TLAName("state") private(set) package var status: TotalMap<Int, ProcessState>

    init(nodeCount: Int, nodeIDs: [Int]) {
        self.nodeCount = nodeCount
        self.nodeIDs = nodeIDs
        messages = TotalMap(keys: 1...nodeCount, repeating: Set<Int>())
        initiators = #anyOf(TotalMap.all(from: 1...nodeCount, to: [true, false]))
        status = initiators.mapValues { $0 ? ProcessState.candidate : ProcessState.lost }
    }

    var nodes: ClosedRange<Int> { 1...nodeCount }

    /// Upstream's `Id[node]`: Swift arrays count from 0, TLA+ sequences from 1.
    func id(of node: Int) -> Int { nodeIDs[node - 1] }

    /// Upstream's `succ`: the next node along the ring.
    func successor(of node: Int) -> Int { node == nodeCount ? 1 : node + 1 }

    @Assumption var validIdentities: Bool {
        nodeCount > 0 && nodeIDs.count == nodeCount && nodes.allSatisfy { node in
            id(of: node) >= 0 && nodes.allSatisfy { other in node == other || id(of: node) != id(of: other) }
        }
    }

    @TLAName("ChangRoberts") @Process
    private static func electLeader(@In(\Self.nodes) process: Int) async throws {
        try await sendIDIfInitiator(process)
        while true { try await processIncomingID(process) }
    }

    @TLAName("n0") @Step private mutating func sendIDIfInitiator(_ process: Int) {
        if initiators[process] {
            messages[successor(of: process)].insert(id(of: process))
        }
    }

    @TLAName("n1") @Step private mutating func processIncomingID(_ process: Int) throws {
        let candidate = try #oneOf(messages[process])
        let remaining = messages[process].subtracting([candidate])
        if status[process] == .lost || candidate < id(of: process) {
            let next = successor(of: process)
            // One assignment to `messages` per step: with one node the ID leaves and comes back, so nothing changes.
            if next != process {
                messages = TotalMap(keys: nodes) { node in
                    node == process ? remaining : (node == next ? messages[node].union([candidate]) : messages[node])
                }
            }
            status[process] = .lost
        } else {
            messages[process] = remaining
            if candidate == id(of: process) { status[process] = .won }
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(messages.keys) == Set(nodes) && Set(initiators.keys) == Set(nodes) && Set(status.keys) == Set(nodes)
            && nodes.allSatisfy { node in
                messages[node].allSatisfy { message in nodes.contains { owner in message == id(of: owner) } }
            }
    }

    @TLAName("Correctness") @Invariant var correctness: Bool {
        nodes.allSatisfy { node in
            status[node] != .won || (initiators[node] && nodes.allSatisfy { other in
                other == node || (status[other] == .lost && (!initiators[other] || id(of: other) > id(of: node)))
            })
        }
    }

    var hasCandidate: Bool { nodes.contains { node in status[node] == .candidate } }
    var hasWinner: Bool { nodes.contains { node in status[node] == .won } }
    @TLAName("Liveness") @Temporal var liveness: TemporalProperty {
        .conditional(hasCandidate, then: .eventually(hasWinner), else: .always(true))
    }
}
