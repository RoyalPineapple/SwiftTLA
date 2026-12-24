import SwiftTLA
import SwiftTLADeclarations

/// One state of the author's model, numbered from one in the order the check admits it. The engine models
/// number states this one way, so a state's number means the same on every wire.
@TLAShared
package struct StateID: Hashable, Sendable {
    package let number: Int
}

/// A finite graph whose nodes are numbered from one, as the engine models number them.
///
/// The edges that leave node `n` are positions `offsets[n] + 1` through `offsets[n + 1]` of `targets`, in order,
/// where positions also count from one. An edge may repeat and may lead to its own source.
@TLAShared
package struct NumberedGraph: Hashable, Sendable {
    package let count: Int
    /// One entry for each node and one more: the number of edges that leave earlier nodes.
    package let offsets: [Int]
    package let targets: [Int]
}

/// The operators the graph models share. Nodes and edge positions count from one. The bodies are ordinary Swift, so
/// they index the arrays from zero.
@TLALibrary
package enum EngineGraphs {
    /// One run of edges for each node, in node order, and every target is a node.
    package static func isGraph(_ graph: NumberedGraph) -> Bool {
        graph.count >= 0 && graph.offsets.count == graph.count + 1
            && graph.offsets[0] == 0 && graph.offsets[graph.count] == graph.targets.count
            && (0..<graph.count).allSatisfy { node in graph.offsets[node] <= graph.offsets[node + 1] }
            && (0..<graph.targets.count).allSatisfy { edge in
                graph.targets[edge] >= 1 && graph.targets[edge] <= graph.count
            }
    }

    /// The position of the first edge that leaves `node`. It is one more than `lastEdge` when no edge does.
    package static func firstEdge(of node: Int, in graph: NumberedGraph) -> Int {
        graph.offsets[node - 1] + 1
    }

    /// The position of the last edge that leaves `node`.
    package static func lastEdge(of node: Int, in graph: NumberedGraph) -> Int {
        graph.offsets[node]
    }

    /// The node that the edge at `edge` leads to.
    package static func target(of edge: Int, in graph: NumberedGraph) -> Int {
        graph.targets[edge - 1]
    }
}
