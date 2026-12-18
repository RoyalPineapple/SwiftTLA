// Check leaders, vertex coordinates, and the order obtained by linearizing the published six-vertex DAG.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/dag-consensus/BlockDagTest.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("BlockDagTest") @TLAModel
package struct BlockDAGAssumptions {
    package typealias Vertex = [Int]
    package typealias Edge = Pair<Vertex, Vertex>

    static let genesis = [Int]()
    static let a: Vertex = [1, 1]
    static let b: Vertex = [2, 1]
    static let c: Vertex = [1, 2]
    static let d: Vertex = [2, 2]
    static let e: Vertex = [1, 3]
    static let f: Vertex = [2, 3]
    static let vertices: Set<Vertex> = Set([genesis, a, b, c, d, e, f])
    static let edges: Set<Edge> = Set([
        Pair(first: a, second: genesis), Pair(first: b, second: genesis), Pair(first: c, second: b),
        Pair(first: d, second: a), Pair(first: e, second: d), Pair(first: e, second: b),
        Pair(first: e, second: c), Pair(first: f, second: d),
    ])
    static let nodes: Set<Int> = Set([1, 2])
    static let rounds = 1...3

    static func Leader(_ round: Int) -> Int { round == 2 ? 2 : 1 }
    static func Node(_ vertex: Vertex) -> Int { vertex[0] }
    static func Round(_ vertex: Vertex) -> Int { vertex.isEmpty ? 0 : vertex[1] }
    static func LeaderVertex(_ round: Int, _ genesis: Vertex) -> Vertex { round > 0 ? [Leader(round), round] : genesis }

    static func ChosenVertex(_ group: Set<Vertex>) -> Vertex { #choose(from: group) { _ in true } }

    static func OrderSet(_ input: Set<Vertex>) -> [Vertex] {
        func Order(_ rest: Set<Vertex>) -> [Vertex] {
            guard !rest.isEmpty else { return [] }
            let chosen = ChosenVertex(rest)
            return Order(rest.subtracting(Set([chosen]))) + [chosen]
        }
        return Order(input)
    }

    static func SubDag(_ root: Vertex, _ edges: Set<Edge>) -> Set<Vertex> {
        func Ancestors(_ depth: Int) -> Set<Vertex> {
            guard depth != 0 else { return Set([root]) }
            let previous = Ancestors(depth - 1)
            return previous.union(Set(edges.filter { edge in previous.contains(edge.first) }.map { edge in edge.second }))
        }
        return Ancestors(3)
    }

    static func EarlierRounds(_ graph: Set<Vertex>, _ round: Int, _ genesis: Vertex) -> Set<Int> {
        Set((0..<round).filter { candidate in graph.contains(LeaderVertex(candidate, genesis)) })
    }

    static func Latest(_ earlier: Set<Int>) -> Int {
        #choose(from: earlier) { candidate in earlier.allSatisfy { other in other <= candidate } }
    }

    static func PreviousLeader(_ graph: Set<Vertex>, _ round: Int, _ genesis: Vertex) -> Vertex {
        LeaderVertex(Latest(EarlierRounds(graph, round, genesis)), genesis)
    }

    static func PreviousInSubDag(_ root: Vertex, _ edges: Set<Edge>, _ genesis: Vertex) -> Vertex {
        PreviousLeader(SubDag(root, edges), Round(root), genesis)
    }

    static func Remaining(_ root: Vertex, _ edges: Set<Edge>, _ genesis: Vertex) -> Set<Vertex> {
        SubDag(root, edges).subtracting(SubDag(PreviousInSubDag(root, edges, genesis), edges)).subtracting(Set([root]))
    }

    static func Linearize(_ root: Vertex, _ edges: Set<Edge>, _ genesis: Vertex) -> [Vertex] {
        func Walk(_ vertex: Vertex) -> [Vertex] {
            vertex == genesis ? [] : Walk(PreviousInSubDag(vertex, edges, genesis))
                + OrderSet(Remaining(vertex, edges, genesis)) + [vertex]
        }
        return Walk(root)
    }

    static func IsPermutation(_ ordered: [Vertex], _ group: Set<Vertex>) -> Bool {
        Set(ordered) == group && ordered.count == group.count
    }

    @Assumption var positiveRounds: Bool { Self.rounds.allSatisfy { round in round > 0 } }

    @Assumption var leadersAreNodes: Bool {
        Self.rounds.allSatisfy { round in Self.nodes.contains(Self.Leader(round)) }
    }

    @Assumption var vertexCoordinates: Bool { Self.Node(Self.c) == 1 && Self.Round(Self.c) == 2 }

    @Assumption var leaderVertices: Bool {
        Self.LeaderVertex(1, Self.genesis) == Self.a && Self.LeaderVertex(2, Self.genesis) == Self.d && Self.LeaderVertex(3, Self.genesis) == Self.e
    }

    @Assumption var orderedFirstPair: Bool {
        let firstPair = Set([Self.a, Self.b])
        return Self.IsPermutation(Self.OrderSet(firstPair), firstPair)
    }

    @Assumption var previousLeaderForThirdRound: Bool { Self.PreviousLeader(Self.vertices, 3, Self.genesis) == Self.d }
    @Assumption var previousLeaderForSecondRound: Bool { Self.PreviousLeader(Self.vertices, 2, Self.genesis) == Self.a }
    @Assumption var previousLeaderForFirstRound: Bool { Self.PreviousLeader(Self.vertices, 1, Self.genesis) == Self.genesis }

    @Assumption var linearization: Bool {
        Self.Linearize(Self.e, Self.edges, Self.genesis) == [Self.a, Self.d] + Self.OrderSet(Set([Self.b, Self.c])) + [Self.e]
    }
}

package enum BlockDAGAssumptionsChecks {
    package typealias Run = BlockDAGAssumptions.ValidationScenario

    package static let published: Run = .init(name: "Upstream")
}
