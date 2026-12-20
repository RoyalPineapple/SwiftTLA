// Messages spread from a root through a network to build a spanning tree.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/spanning/spanning.tla

import SwiftTLA
import SwiftTLAMacros

@Fair
@TLAName("Spanning") @TLAModel
package struct SpanningModel {
    package enum MissingParent: CaseIterable {
        @TLAName("NoPrnt") case none
    }

    package enum Parent: Hashable, Sendable {
        case none
        case node(Int)
    }

    package struct Message: Hashable, Sendable {
        package let sender: Int
        package let receiver: Int
    }

    enum Move: CaseIterable {
        case send, report, idle
    }

    @TLAName("Proc") package let processes: Set<Int>
    @TLAName("NoPrnt") package let noParent: MissingParent
    package let root: Int
    package let neighbors: TotalMap<Int, Set<Int>>

    @TLAName("prnt") private(set) package var parent: TotalMap<Int, Parent>
    @TLAName("rpt") private(set) package var reported: TotalMap<Int, Bool>
    @TLAName("msg") private(set) package var messages: Set<Message> = []

    init(processes: Set<Int>, noParent: MissingParent, root: Int, neighbors: TotalMap<Int, Set<Int>>) {
        self.processes = processes
        self.noParent = noParent
        self.root = root
        self.neighbors = neighbors
        parent = TotalMap(keys: processes, repeating: Parent.none)
        reported = TotalMap(keys: processes, repeating: false)
    }

    @Assumption var neighborsAreProcesses: Bool {
        Set(neighbors.keys) == processes && neighbors.values.allSatisfy { $0.isSubset(of: processes) }
    }

    @TLAName("Next") @Action mutating func takeSpanningTreeStep() throws {
        let node = try #oneOf(processes)
        let candidateParent = try #oneOf(processes)
        let incoming = Message(sender: candidateParent, receiver: node)
        if node != root && parent[node] == Parent.none && messages.contains(incoming) {
            parent[node] = Parent.node(candidateParent)
        } else {
            let move = try #oneOf(Move.allCases)
            switch move {
            case .send:
                try #when(node == root || parent[node] != Parent.none)
                let destination = try #oneOf(neighbors[node])
                let link = Message(sender: node, receiver: destination)
                try #when(!messages.contains(link))
                messages.insert(link)
            case .report:
                try #when(parent[node] != Parent.none && !reported[node])
                reported[node] = true
            case .idle:
                break
            }
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        processes.allSatisfy { node in
            switch parent[node] {
            case .none: return true
            case .node(let candidate): return neighbors[node].contains(candidate)
            }
        }
        && Set(reported.keys) == processes
        && messages.allSatisfy { processes.contains($0.sender) && processes.contains($0.receiver) }
    }

    @TLAName("SntMsg") @Invariant var sentByConnectedProcesses: Bool {
        messages.allSatisfy { message in
            message.sender == root || parent[message.sender] != Parent.none
        }
    }
}
