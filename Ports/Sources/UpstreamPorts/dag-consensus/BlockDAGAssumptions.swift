// Check leaders, vertex coordinates, and the order obtained by linearizing the published six-vertex DAG.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/dag-consensus/BlockDagTest.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("BlockDagTest") @TLAModel
package struct BlockDAGAssumptions {
    package typealias Vertex = [Int]
    /// A DAG edge from a vertex to one of the vertices it references.
    package struct Edge: Hashable, Sendable {
        package let source: Vertex
        package let target: Vertex
    }

    static let genesis = [Int]()
    static let a: Vertex = [1, 1]
    static let b: Vertex = [2, 1]
    static let c: Vertex = [1, 2]
    static let d: Vertex = [2, 2]
    static let e: Vertex = [1, 3]
    static let f: Vertex = [2, 3]
    static let vertices: Set<Vertex> = Set([genesis, a, b, c, d, e, f])
    static let edges: Set<Edge> = Set([
        Edge(source: a, target: genesis), Edge(source: b, target: genesis), Edge(source: c, target: b),
        Edge(source: d, target: a), Edge(source: e, target: d), Edge(source: e, target: b),
        Edge(source: e, target: c), Edge(source: f, target: d),
    ])
    static let nodes: Set<Int> = Set([1, 2])
    static let rounds = 1...3

    @TLAName("Leader") static func leader(ofRound round: Int) -> Int { round == 2 ? 2 : 1 }
    @TLAName("Node") static func node(of vertex: Vertex) -> Int { vertex[0] }
    @TLAName("Round") static func round(of vertex: Vertex) -> Int { vertex.isEmpty ? 0 : vertex[1] }
    @TLAName("LeaderVertex") static func leaderVertex(_ round: Int, _ genesis: Vertex) -> Vertex {
        round > 0 ? [leader(ofRound: round), round] : genesis
    }

    @TLAName("ChosenVertex") static func anyVertex(_ group: Set<Vertex>) -> Vertex { #choose(from: group) { _ in true } }

    @TLAName("OrderSet") static func orderSet(_ input: Set<Vertex>) -> [Vertex] {
        func order(_ rest: Set<Vertex>) -> [Vertex] {
            guard !rest.isEmpty else { return [] }
            let chosen = anyVertex(rest)
            return order(rest.subtracting([chosen])) + [chosen]
        }
        return order(input)
    }

    @TLAName("SubDag") static func subDag(_ root: Vertex, _ edges: Set<Edge>) -> Set<Vertex> {
        func ancestors(_ depth: Int) -> Set<Vertex> {
            guard depth != 0 else { return Set([root]) }
            let previous = ancestors(depth - 1)
            return previous.union(Set(edges.filter { edge in previous.contains(edge.source) }.map { edge in edge.target }))
        }
        return ancestors(3)
    }

    @TLAName("EarlierRounds") static func earlierRounds(_ graph: Set<Vertex>, _ round: Int, _ genesis: Vertex) -> Set<Int> {
        Set((0..<round).filter { candidate in graph.contains(leaderVertex(candidate, genesis)) })
    }

    @TLAName("Latest") static func latest(_ earlier: Set<Int>) -> Int {
        #choose(from: earlier) { candidate in earlier.allSatisfy { candidate >= $0 } }
    }

    @TLAName("PreviousLeader") static func previousLeader(_ graph: Set<Vertex>, _ round: Int, _ genesis: Vertex) -> Vertex {
        leaderVertex(latest(earlierRounds(graph, round, genesis)), genesis)
    }

    @TLAName("PreviousInSubDag") static func previousInSubDag(_ root: Vertex, _ edges: Set<Edge>, _ genesis: Vertex) -> Vertex {
        previousLeader(subDag(root, edges), round(of: root), genesis)
    }

    @TLAName("Remaining") static func remaining(_ root: Vertex, _ edges: Set<Edge>, _ genesis: Vertex) -> Set<Vertex> {
        subDag(root, edges).subtracting(subDag(previousInSubDag(root, edges, genesis), edges)).subtracting([root])
    }

    @TLAName("Linearize") static func linearize(_ root: Vertex, _ edges: Set<Edge>, _ genesis: Vertex) -> [Vertex] {
        func walk(_ vertex: Vertex) -> [Vertex] {
            vertex == genesis ? [] : walk(previousInSubDag(vertex, edges, genesis))
                + orderSet(remaining(vertex, edges, genesis)) + [vertex]
        }
        return walk(root)
    }

    @TLAName("IsPermutation") static func isPermutation(_ ordered: [Vertex], _ group: Set<Vertex>) -> Bool {
        Set(ordered) == group && ordered.count == group.count
    }

    @Assumption var positiveRounds: Bool { Self.rounds.allSatisfy { round in round > 0 } }

    @Assumption var leadersAreNodes: Bool {
        Self.rounds.allSatisfy { round in Self.nodes.contains(Self.leader(ofRound: round)) }
    }

    @Assumption var vertexCoordinates: Bool { Self.node(of: Self.c) == 1 && Self.round(of: Self.c) == 2 }

    @Assumption var leaderVertices: Bool {
        Self.leaderVertex(1, Self.genesis) == Self.a && Self.leaderVertex(2, Self.genesis) == Self.d
            && Self.leaderVertex(3, Self.genesis) == Self.e
    }

    @Assumption var orderedFirstPair: Bool {
        let firstPair = Set([Self.a, Self.b])
        return Self.isPermutation(Self.orderSet(firstPair), firstPair)
    }

    @Assumption var previousLeaderForThirdRound: Bool { Self.previousLeader(Self.vertices, 3, Self.genesis) == Self.d }
    @Assumption var previousLeaderForSecondRound: Bool { Self.previousLeader(Self.vertices, 2, Self.genesis) == Self.a }
    @Assumption var previousLeaderForFirstRound: Bool { Self.previousLeader(Self.vertices, 1, Self.genesis) == Self.genesis }

    @Assumption var linearization: Bool {
        Self.linearize(Self.e, Self.edges, Self.genesis) == [Self.a, Self.d] + Self.orderSet(Set([Self.b, Self.c])) + [Self.e]
    }
}

package enum BlockDAGAssumptionsChecks {
    package typealias Run = BlockDAGAssumptions.ValidationScenario

    package static let published: Run = .init(name: "Upstream")
}
