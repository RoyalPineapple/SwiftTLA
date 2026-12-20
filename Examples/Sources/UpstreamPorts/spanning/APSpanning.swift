// Processes broadcast messages along graph edges to build a spanning tree in the Apalache
// variant.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/spanning/APspanning.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("APspanning") @TLAModel
package struct APSpanningModel {
    enum Move: CaseIterable {
        case send, report, idle
    }

    /// A message from `sender` to `receiver`.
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

    var missingParent: String { noParent }
    var links: Set<Message> {
        Set(processes.flatMap { source in processes.map { destination in Message(sender: source, receiver: destination) } })
    }

    @Assumption var distinctNoParent: Bool { !processes.contains(noParent) }
    @Assumption var neighborsAreProcesses: Bool {
        Set(neighbors.keys) == processes && processes.allSatisfy { node in neighbors[node].isSubset(of: processes) }
    }

    @TLAName("Next") @Action mutating func takeSpanningTreeStep() throws {
        let node = try #oneOf(processes)
        let candidateParent = try #oneOf(processes)
        let incoming = Message(sender: candidateParent, receiver: node)
        if node != root && parent[node] == missingParent && messages.contains(incoming) {
            parent[node] = candidateParent
        } else {
            let move = try #oneOf(Move.allCases)
            switch move {
            case .send:
                try #when(node == root || parent[node] != missingParent)
                let destination = try #oneOf(processes)
                let link = Message(sender: node, receiver: destination)
                try #when(neighbors[node].contains(destination) && !messages.contains(link))
                messages.insert(link)
            case .report:
                try #when(parent[node] != missingParent && !reported[node])
                reported[node] = true
            case .idle:
                break
            }
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        processes.allSatisfy { node in
            parent[node] == missingParent || neighbors[node].contains(parent[node])
        }
        && Set(reported.keys) == processes
        && messages.isSubset(of: links)
    }
}
