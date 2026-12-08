// Check leaders, vertex coordinates, and the order obtained by linearizing the published six-vertex DAG.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/dag-consensus/BlockDagTest.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BlockDAGAssumptions {
    package typealias Vertex = [Int]
    package typealias Edge = Pair<Vertex,Vertex>
    package static var spec: TLASpec {
        #spec("BlockDagTest") { _ in
            let genesis = [Int]()
            let a = [1, 1]
            let b = [2, 1]
            let c = [1, 2]
            let d = [2, 2]
            let e = [1, 3]
            let f = [2, 3]
            let vertices = Set<Vertex>([genesis,a,b,c,d,e,f])
            let edges = Set<Edge>().inserting(Pair<Vertex,Vertex>.literal(a,genesis)).inserting(Pair<Vertex,Vertex>.literal(b,genesis))
                .inserting(Pair<Vertex,Vertex>.literal(c,b)).inserting(Pair<Vertex,Vertex>.literal(d,a)).inserting(Pair<Vertex,Vertex>.literal(e,d))
                .inserting(Pair<Vertex,Vertex>.literal(e,b)).inserting(Pair<Vertex,Vertex>.literal(e,c)).inserting(Pair<Vertex,Vertex>.literal(f,d))
            let nodes = Set<Int>([1, 2])
            let rounds = IntRange(1, through: 3)
            FormalDefinition("Leader", taking: Int.self) { round -> Expr<Int> in
                If(round == 2, then: 2, else: 1)
            }
            FormalDefinition("Node", taking: Vertex.self) { vertex -> Expr<Int> in vertex[1] }
            FormalDefinition("Round", taking: Vertex.self) { vertex -> Expr<Int> in
                If(vertex.isEmpty, then: 0, else: vertex[2])
            }
            FormalDefinition("LeaderVertex", taking: Int.self) { r -> Expr<Vertex> in
                If(r > 0, then: [Int]().appending(FormalCall(as: Int.self, "Leader", r)).appending(r), else: genesis)
            }
            FormalDefinition("ChosenVertex", taking: Set<Vertex>.self) { group -> Expr<Vertex> in
                Select(from: group) { _ in true }
            }
            FormalDefinition("OrderSet", taking: Set<Vertex>.self) { input -> Expr<[Vertex]> in
                LetRec("Order", over: Subsets(of: vertices), taking: Set<Vertex>.self, { order, rest in
                    If(rest.isEmpty, then: [Vertex](), else: order(rest.removing(FormalCall(as: Vertex.self, "ChosenVertex", rest)))
                        .appending(FormalCall(as: Vertex.self, "ChosenVertex", rest)))
                }, in: { order in order(input) })
            }
            FormalDefinition("SubDag", taking: Vertex.self) { root -> Expr<Set<Vertex>> in
                LetRec("Ancestors", over: IntRange(0, through: 3), taking: Int.self, { ancestors, k in
                    If(k == 0, then: Set<Vertex>().inserting(root), else: ancestors(k - 1).union(edges.filter { edge in
                        ancestors(k - 1).contains(edge.first())
                    }.mapping { edge in edge.second() }))
                }, in: { ancestors in ancestors(3) })
            }
            FormalDefinition("EarlierRounds", taking: Set<Vertex>.self, Int.self) { graph, round -> Expr<Set<Int>> in
                (0..<round).filter { k in graph.contains(FormalCall(as: Vertex.self, "LeaderVertex", k)) }
            }
            FormalDefinition("Latest", taking: Set<Int>.self) { earlier -> Expr<Int> in
                Select(from: earlier) { k in earlier.allSatisfy { j in j <= k } }
            }
            FormalDefinition("PreviousLeader", taking: Set<Vertex>.self, Int.self) { graph, round -> Expr<Vertex> in
                FormalCall(as: Vertex.self, "LeaderVertex", FormalCall(as: Int.self, "Latest",
                    FormalCall(as: Set<Int>.self, "EarlierRounds", graph, round)))
            }
            FormalDefinition("PreviousInSubDag", taking: Vertex.self) { root -> Expr<Vertex> in
                FormalCall(as: Vertex.self, "PreviousLeader", FormalCall(as: Set<Vertex>.self, "SubDag", root),
                    FormalCall(as: Int.self, "Round", root))
            }
            FormalDefinition("Remaining", taking: Vertex.self) { root -> Expr<Set<Vertex>> in
                FormalCall(as: Set<Vertex>.self, "SubDag", root).subtracting(FormalCall(as: Set<Vertex>.self,
                    "SubDag", FormalCall(as: Vertex.self, "PreviousInSubDag", root))).removing(root)
            }
            FormalDefinition("Linearize", taking: Vertex.self) { root -> Expr<[Vertex]> in
                LetRec("Walk", over: vertices, taking: Vertex.self, { walk, vertex in
                    If(vertex == genesis, then: [Vertex](), else: walk(FormalCall(as: Vertex.self, "PreviousInSubDag", vertex))
                        .concatenating(FormalCall(as: [Vertex].self, "OrderSet", FormalCall(as: Set<Vertex>.self, "Remaining", vertex)))
                        .appending(vertex))
                }, in: { walk in walk(root) })
            }
            FormalDefinition("IsPermutation", taking: [Vertex].self, Set<Vertex>.self) { ordered, group -> Expr<Bool> in
                IntRange(1, through: ordered.count).mapping { index in ordered[index] } == group
                    && ordered.count == group.count
            }
            let firstPair = Set<Vertex>([a,b])
            let ordered = FormalCall(as: [Vertex].self, "OrderSet", firstPair)
            Assume(rounds.allSatisfy { round in round > 0 })
            Assume(rounds.allSatisfy { round in nodes.contains(FormalCall(as: Int.self, "Leader", round)) })
            Assume(FormalCall(as: Int.self, "Node", c) == 1 && FormalCall(as: Int.self, "Round", c) == 2)
            Assume(FormalCall(as: Vertex.self, "LeaderVertex", 1) == a
                && FormalCall(as: Vertex.self, "LeaderVertex", 2) == d
                && FormalCall(as: Vertex.self, "LeaderVertex", 3) == e)
            Assume(FormalCall(as: Bool.self, "IsPermutation", ordered, firstPair))
            Assume(FormalCall(as: Vertex.self, "PreviousLeader", vertices, 3) == d)
            Assume(FormalCall(as: Vertex.self, "PreviousLeader", vertices, 2) == a)
            Assume(FormalCall(as: Vertex.self, "PreviousLeader", vertices, 1) == genesis)
            let linear = FormalCall(as: [Vertex].self, "Linearize", e)
            Assume(linear == [Vertex]([a,d]).concatenating(FormalCall(as: [Vertex].self, "OrderSet", Set<Vertex>([b,c]))).appending(e))
        }
    }
}

package enum BlockDAGAssumptionsChecks {
    package typealias Run = BlockDAGAssumptions.ValidationScenario

    package static let published: Run = .init(name: "Upstream")
}
