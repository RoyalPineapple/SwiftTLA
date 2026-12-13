// Correct and faulty nodes add vertices to one block DAG. Both published configurations check the logs.
// https://github.com/tlaplus/Examples/tree/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/dag-consensus
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum SailfishConsensus {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case n1, n2, n3, n4
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package typealias Coordinate = OneOf<Member,Int>
    package typealias Vertex = [Coordinate]
    package typealias Edge = Pair<Vertex,Vertex>
    package struct Configuration {
        @TLADomain(Sequences(of: FormalSet<Member>([.n1, .n2, .n3, .n4]))) package let schedule: [Member]
    }

    package struct State {
        package var vs: FormalSet<Vertex>
        package var es: FormalSet<Edge> = FormalSet<Edge>()
        package var round: FormalDictionary<Member, Int>
        package var log: FormalDictionary<Member, [Vertex]>
    }

    package enum Action: Hashable, Sendable {
        case correctNode(node: Member)
        case byzantineNode
        @TLAName("Terminate") case terminate
    }
    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Sailfish") { (scope: SpecificationScope, config: Configuration.Fields) in
            let schedule = config.schedule
            let nodes = IntRange(1, through: schedule.count).mapping { i in schedule[i] }
            let correct = nodes.removing(Member.n1)
            let rounds = IntRange(1, through: 5)
            let gst = If(schedule.count == 3, then: 3, else: 6)
            let genesis = [Coordinate]()
            let state = State.initially(in: scope,
                vs: .value(FormalSet<Vertex>().inserting(genesis)),
                round: .value(FormalDictionary<Member,Int>.mapping(over: correct) { _ in 0 }),
                log: .value(FormalDictionary<Member,[Vertex]>.mapping(over: correct) { _ in [Vertex]() }))

            FormalDefinition("Round", taking: Vertex.self) { v -> Expr<Int> in
                If(v == genesis, then: 0, else: v[2].assuming(Int.self))
            }
            FormalDefinition("LeaderVertex", taking: Int.self) { r -> Expr<Vertex> in
                If(r > 0, then: Pair<Member, Int>.literal(schedule[(r - 1).modulo(schedule.count) + 1], r).assuming(Vertex.self), else: genesis)
            }
            FormalDefinition("Children", taking: Vertex.self) { v -> Expr<Set<Vertex>> in
                state.es.filter { e in e.first() == v }.mapping { e in e.second() }
            }
            FormalDefinition("Quorum", taking: FormalSet<Member>.self) { ids -> Expr<Bool> in
                If(schedule.count == 3, then: ids.contains(Member.n3) && ids.count >= 2, else: ids.count >= 3)
            }
            FormalDefinition("NoLeaderVoteQuorum", taking: Int.self, Member.self) { r, node -> Expr<Bool> in
                FormalCall(as: Bool.self, "Quorum", state.vs.filter { vertex in
                    FormalCall(as: Int.self, "Round", vertex) == r
                        && !FormalCall(as: FormalSet<Vertex>.self, "Children", vertex)
                            .contains(FormalCall(as: Vertex.self, "LeaderVertex", r - 1))
                }.mapping { vertex in vertex[1].assuming(Member.self) }.inserting(node))
            }
            FormalDefinition("Ancestors", taking: Vertex.self) { root -> Expr<FormalSet<Vertex>> in
                LetRec("Above", over: IntRange(0, through: 5), taking: Int.self, { above, k in
                    If(k == 0, then: FormalSet<Vertex>().inserting(root), else: above(k-1).flatMapping { vertex in
                        FormalCall(as: FormalSet<Vertex>.self, "Children", vertex).inserting(vertex)
                    })
                }, in: { above in above(5) })
            }
            FormalDefinition("ChosenVertex", taking: FormalSet<Vertex>.self) { group -> Expr<Vertex> in
                Select(from: group) { _ in true }
            }
            FormalDefinition("OrderSet", taking: FormalSet<Vertex>.self) { input -> Expr<[Vertex]> in
                LetRec("Order", over: Subsets(of: state.vs), taking: FormalSet<Vertex>.self, { order, rest in
                    If(rest.isEmpty, then: [Vertex](), else: order(rest.removing(FormalCall(as: Vertex.self, "ChosenVertex", rest)))
                        .appending(FormalCall(as: Vertex.self, "ChosenVertex", rest)))
                }, in: { order in order(input) })
            }
            FormalDefinition("EarlierRounds", taking: Vertex.self) { v -> Expr<Set<Int>> in
                (0..<FormalCall(as: Int.self, "Round", v)).filter { k in
                    FormalCall(as: FormalSet<Vertex>.self, "Ancestors", v).contains(FormalCall(as: Vertex.self, "LeaderVertex", k))
                }
            }
            FormalDefinition("Latest", taking: Set<Int>.self) { earlier -> Expr<Int> in
                Select(from: earlier) { k in earlier.allSatisfy { j in j <= k } }
            }
            FormalDefinition("PreviousLeader", taking: Vertex.self) { v -> Expr<Vertex> in
                FormalCall(as: Vertex.self, "LeaderVertex", FormalCall(as: Int.self, "Latest", FormalCall(as: Set<Int>.self, "EarlierRounds", v)))
            }
            FormalDefinition("Linearize", taking: Vertex.self) { root -> Expr<[Vertex]> in
                LetRec("Walk", over: state.vs, taking: Vertex.self, { walk, v in
                    If(v == genesis, then: [Vertex](), else: walk(FormalCall(as: Vertex.self, "PreviousLeader", v))
                        .concatenating(FormalCall(as: [Vertex].self, "OrderSet",
                            FormalCall(as: FormalSet<Vertex>.self, "Ancestors", v).subtracting(FormalCall(as: FormalSet<Vertex>.self, "Ancestors",
                                FormalCall(as: Vertex.self, "PreviousLeader", v))).removing(v))).appending(v))
                }, in: { walk in walk(root) })
            }
            Do(Action.Label.correctNode, over: correct) { node in
                If(state.round[node] == 0) {
                    let v = Pair<Member, Int>.literal(node, 1).assuming(Vertex.self)
                    state.vs.insert(v); state.es.insert(Pair<Vertex,Vertex>.literal(v,genesis)); state.round[node].set(1)
                } else: {
                    With(rounds.filter { r in r > state.round[node] }) { r in
                        With(Subsets(of: state.vs.filter { v in FormalCall(as: Int.self, "Round", v) == r-1 })) { delivered in
                            let ids = delivered.mapping { v in v[1].assuming(Member.self) }
                            let prev = FormalCall(as: Vertex.self, "LeaderVertex", r-1)
                            let earlier = FormalCall(as: Vertex.self, "LeaderVertex", r-2)
                            let v = Pair<Member, Int>.literal(node, r).assuming(Vertex.self)
                            Guard(FormalCall(as: Bool.self, "Quorum", ids) && (r < gst || correct.isSubset(of: ids)))
                            Guard(!delivered.contains(prev) || FormalCall(as: FormalSet<Vertex>.self, "Children", prev).contains(earlier)
                                || FormalCall(as: Bool.self, "Quorum", delivered.filter { x in
                                    !FormalCall(as: FormalSet<Vertex>.self, "Children", x).contains(earlier)
                                }.mapping { x in x[1].assuming(Member.self) }))
                            Guard(v != FormalCall(as: Vertex.self, "LeaderVertex", r) || delivered.contains(prev)
                                || FormalCall(as: Bool.self, "NoLeaderVoteQuorum", r, node))
                            If(r > 2 && FormalCall(as: Bool.self, "Quorum", delivered.filter { x in
                                FormalCall(as: FormalSet<Vertex>.self, "Children", x).contains(earlier)
                            }.mapping { x in x[1].assuming(Member.self) })) {
                                state.log[node].set(FormalCall(as: [Vertex].self, "Linearize", earlier))
                            }
                            state.round[node].set(r); state.vs.insert(v)
                            state.es.formUnion(delivered.mapping { x in Pair<Vertex,Vertex>.literal(v,x) })
                        }
                    }
                }
            }
            Do(Action.Label.byzantineNode, over: FormalSet<Member>([.n1])) { node in
                With(rounds) { r in
                    let v = Pair<Member, Int>.literal(node, r).assuming(Vertex.self)
                    Guard(!state.vs.contains(v))
                    If(r == 1) {
                        state.vs.insert(v); state.es.insert(Pair<Vertex,Vertex>.literal(v,genesis))
                    } else: {
                        With(Subsets(of: state.vs.filter { x in FormalCall(as: Int.self,"Round",x) == r-1 })) { delivered in
                            Guard(FormalCall(as: Bool.self,"Quorum",delivered.mapping { x in x[1].assuming(Member.self) }))
                            Guard(v != FormalCall(as: Vertex.self, "LeaderVertex", r)
                                || delivered.contains(FormalCall(as: Vertex.self, "LeaderVertex", r - 1))
                                || FormalCall(as: Bool.self, "NoLeaderVoteQuorum", r, node))
                            state.vs.insert(v); state.es.formUnion(delivered.mapping { x in Pair<Vertex,Vertex>.literal(v,x) })
                        }
                    }
                }
            }
            Do(Action.Label.terminate, when: correct.allSatisfy { n in state.round[n] == 5 }) { Skip() }
            Constraint(correct.allSatisfy { n in state.round[n] >= 0 && state.round[n] <= 5 })
            Invariant("TypeOK") {
                state.vs.removing(genesis).allSatisfy { v in nodes.contains(v[1].assuming(Member.self)) && FormalCall(as: Int.self,"Round",v) > 0
                    && FormalCall(as: FormalSet<Vertex>.self,"Children",v).allSatisfy { c in FormalCall(as: Int.self,"Round",c) == FormalCall(as: Int.self,"Round",v)-1 } }
                state.es.allSatisfy { e in state.vs.contains(e.first()) && state.vs.contains(e.second()) }
                correct.allSatisfy { n in state.round[n] >= 0 }
            }
            Invariant("Agreement") {
                correct.allSatisfy { a in correct.allSatisfy { b in
                    IntRange(1, through: state.log[a].count).allSatisfy { i in i > state.log[b].count || state.log[a][i] == state.log[b][i] }
                } }
            }
            Invariant("Liveness") {
                rounds.allSatisfy { r in r < gst || schedule[(r - 1).modulo(schedule.count) + 1] == Member.n1 || correct.allSatisfy { n in
                    state.round[n] < r+2 || IntRange(1, through: state.log[n].count).contains { i in state.log[n][i] == FormalCall(as: Vertex.self,"LeaderVertex",r) }
                } }
            }
        }
    }
}

package enum SailfishConsensusChecks {
    package typealias Run = SailfishConsensus.Machine.ValidationScenario

    package static var threeNodes: Run {
        get throws {
            try .run("ThreeNodes",
                     configuration: .init(schedule: [.n1, .n2, .n3]),
                     checking: [.TypeOK, .Agreement, .Liveness])
        }
    }

    package static var fourNodes: Run {
        get throws {
            try .run("FourNodes",
                     configuration: .init(schedule: [.n1, .n2, .n3, .n4]),
                     checking: [.TypeOK, .Agreement, .Liveness])
        }
    }

    package static var scenarios: [Run] { get throws { try [threeNodes, fourNodes] } }
}
