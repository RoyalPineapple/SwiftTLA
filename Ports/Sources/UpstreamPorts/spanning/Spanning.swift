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

    package typealias Parent = OneOf<Int, MissingParent>

    enum Move: CaseIterable {
        case send, report, idle
    }

    @TLAName("Proc") package let processes: Set<Int>
    @TLAName("NoPrnt") package let noParent: MissingParent
    package let root: Int
    package let neighbors: [Int: Set<Int>]

    @TLAName("prnt") private(set) package var parent: [Int: Parent]
    @TLAName("rpt") private(set) package var reported: [Int: Bool]
    @TLAName("msg") private(set) package var messages: Set<Pair<Int, Int>> = []

    init(processes: Set<Int>, noParent: MissingParent, root: Int, neighbors: [Int: Set<Int>]) {
        self.processes = processes
        self.noParent = noParent
        self.root = root
        self.neighbors = neighbors
        parent = Dictionary(uniqueKeysWithValues: processes.map { node in (node, OneOf<Int, MissingParent>.second(noParent)) })
        reported = Dictionary(uniqueKeysWithValues: processes.map { node in (node, false) })
    }

    var missingParent: Parent { OneOf<Int, MissingParent>.second(noParent) }
    var links: Set<Pair<Int, Int>> {
        Set(processes.flatMap { source in processes.map { destination in Pair(first: source, second: destination) } })
    }

    /// Upstream `nbrs \subseteq Proc \X Proc`: one entry for each process, and every neighbor a process.
    @Assumption var neighborsAreProcesses: Bool {
        Set(neighbors.keys) == processes && processes.allSatisfy { node in neighbors[node]!.isSubset(of: processes) }
    }

    @TLAName("Next") @Action mutating func takeSpanningTreeStep() throws {
        let node = try #oneOf(processes)
        let candidateParent = try #oneOf(processes)
        let incoming = Pair(first: candidateParent, second: node)
        if node != root && parent[node]! == missingParent && messages.contains(incoming) {
            parent[node] = OneOf<Int, MissingParent>.first(candidateParent)
        } else {
            let move = try #oneOf(Move.allCases)
            switch move {
            case .send:
                try #when(node == root || parent[node]! != missingParent)
                let destination = try #oneOf(processes)
                let link = Pair(first: node, second: destination)
                try #when(neighbors[node]!.contains(destination) && !messages.contains(link))
                messages.insert(link)
            case .report:
                try #when(parent[node]! != missingParent && !reported[node]!)
                reported[node] = true
            case .idle:
                break
            }
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        processes.allSatisfy { node in
            parent[node]! == missingParent || processes.contains { candidate in
                parent[node]! == OneOf<Int, MissingParent>.first(candidate) && neighbors[node]!.contains(candidate)
            }
        }
        && Set(reported.keys) == processes && processes.allSatisfy { process in Set([true, false]).contains(reported[process]!) }
        && messages.isSubset(of: links)
    }

    @TLAName("SntMsg") @Invariant var sentByConnectedProcesses: Bool {
        processes.allSatisfy { node in
            node == root || parent[node]! != missingParent || processes.allSatisfy { destination in
                !messages.contains(Pair(first: node, second: destination))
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
                    neighbors: [1: [2, 3], 2: [], 3: []]), checking: [.SntMsg], expectingViolations: [.TypeOK]),
                .run("TwoPeers", configuration: .init(processes: [7, 9], noParent: .none, root: 9,
                    neighbors: [7: [9], 9: [7]]), checking: [.SntMsg, .TypeOK])
            ]
        }
    }
}
