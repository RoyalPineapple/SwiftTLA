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

    /// A process's parent: none yet, or the process it adopted.
    package enum Parent: Hashable, Sendable {
        case none
        case node(Int)
    }

    /// A message from `sender` to `receiver`.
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

    var missingParent: Parent { Parent.none }
    var links: Set<Message> {
        Set(processes.flatMap { source in processes.map { destination in Message(sender: source, receiver: destination) } })
    }

    /// Upstream `nbrs \subseteq Proc \X Proc`: one entry for each process, and every neighbor a process.
    @Assumption var neighborsAreProcesses: Bool {
        Set(neighbors.keys) == processes && processes.allSatisfy { node in neighbors[node].isSubset(of: processes) }
    }

    @TLAName("Next") @Action mutating func takeSpanningTreeStep() throws {
        let node = try #oneOf(processes)
        let candidateParent = try #oneOf(processes)
        let incoming = Message(sender: candidateParent, receiver: node)
        if node != root && parent[node] == missingParent && messages.contains(incoming) {
            parent[node] = Parent.node(candidateParent)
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
            parent[node] == missingParent || processes.contains { candidate in
                parent[node] == Parent.node(candidate) && neighbors[node].contains(candidate)
            }
        }
        && Set(reported.keys) == processes
        && messages.isSubset(of: links)
    }

    @TLAName("SntMsg") @Invariant var sentByConnectedProcesses: Bool {
        processes.allSatisfy { node in
            node == root || parent[node] != missingParent || processes.allSatisfy { destination in
                !messages.contains(Message(sender: node, receiver: destination))
            }
        }
    }
}

package enum SpanningChecks {
    package typealias Run = SpanningModel.Machine.ValidationScenario

    package static var scenarios: [Run] {
        get throws {
            [
                .run("broadcast", configuration: .init(processes: [1, 2, 3], noParent: .none, root: 1,
                    neighbors: TotalMap([1: [2, 3], 2: [], 3: []])), checking: [.SntMsg], expectingViolations: [.TypeOK]),
                .run("TwoPeers", configuration: .init(processes: [7, 9], noParent: .none, root: 9,
                    neighbors: TotalMap([7: [9], 9: [7]])), checking: [.SntMsg, .TypeOK])
            ]
        }
    }
}
