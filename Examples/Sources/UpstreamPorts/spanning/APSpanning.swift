// A node adopts a parent when it receives its first invitation.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/spanning/APspanning.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("APspanning") @TLAModel
package struct APSpanningModel {
    enum Move: CaseIterable {
        case send, report, idle
    }

    package struct Message: Hashable, Sendable {
        package let sender: String
        package let receiver: String
    }

    @TLAName("Proc") package let processes: Set<String>
    @TLAName("NoPrnt") package let noParent: String
    package let root: String
    package let neighbors: TotalMap<String, Set<String>>

    @TLAName("prnt") private(set) package var parent: TotalMap<String, String>
    @TLAName("rpt") private(set) package var reported: TotalMap<String, Bool>
    @TLAName("msg") private(set) package var messages: Set<Message> = []

    init(processes: Set<String>, noParent: String, root: String, neighbors: TotalMap<String, Set<String>>) {
        self.processes = processes
        self.noParent = noParent
        self.root = root
        self.neighbors = neighbors
        parent = TotalMap(keys: processes, repeating: noParent)
        reported = TotalMap(keys: processes, repeating: false)
    }

    @Assumption var distinctNoParent: Bool { !processes.contains(noParent) }
    @Assumption var neighborsAreProcesses: Bool {
        Set(neighbors.keys) == processes && neighbors.values.allSatisfy { $0.isSubset(of: processes) }
    }

    @TLAName("Next") @Action mutating func takeSpanningTreeStep() throws {
        let node = try #oneOf(processes)
        let candidateParent = try #oneOf(processes)
        let incoming = Message(sender: candidateParent, receiver: node)
        if node != root && parent[node] == noParent && messages.contains(incoming) {
            parent[node] = candidateParent
        } else {
            let move = try #oneOf(Move.allCases)
            switch move {
            case .send:
                try #when(node == root || parent[node] != noParent)
                let destination = try #oneOf(neighbors[node])
                let link = Message(sender: node, receiver: destination)
                try #when(!messages.contains(link))
                messages.insert(link)
            case .report:
                try #when(parent[node] != noParent && !reported[node])
                reported[node] = true
            case .idle:
                break
            }
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        processes.allSatisfy { node in
            parent[node] == noParent || neighbors[node].contains(parent[node])
        }
        && Set(reported.keys) == processes
        && messages.allSatisfy { processes.contains($0.sender) && processes.contains($0.receiver) }
    }
}
