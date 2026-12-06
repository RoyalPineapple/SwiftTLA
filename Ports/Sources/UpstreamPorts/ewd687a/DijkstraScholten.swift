// An active process sends work. A passive process releases its last parent acknowledgment once its children finish.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/ewd687a/EWD687a.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum DijkstraScholtenModel {
    package enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case leader = "Leader", p1 = "P1", p2 = "P2", p3 = "P3"
        package static let finiteValues = allCases
        package static var defaultValue: Self { .leader }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    private enum Step: String, CaseIterable {
        case send = "SendMsg", acknowledge = "SendAck", receive = "RcvMsg", confirmed = "RcvAck", idle = "Idle"
    }
    package static var spec: TLASpec {
        #spec("EWD687a") { scope in
            let allNodes = Node.all.assuming(Set<Node>.self)
            let nodes = scope.parameter(tlaName: "Procs", as: Set<Node>.self, in: Subsets(of: allNodes))
            let leader = scope.parameter(tlaName: "Leader", as: Node.self, in: allNodes)
            let bounded = Set<[Node]>([[.leader, .p1], [.p1, .p2], [.p2, .p1], [.p2, .p3]])
            let edges = scope.parameter(tlaName: "Edges", as: Set<[Node]>.self, in: Set<Set<[Node]>>([bounded]))
            let maxCounter = scope.parameter(tlaName: "MaxCounter", as: Int.self, in: 1...3)
            let others = nodes.removing(leader)
            let zero = Dictionary<Array<Node>, Int>.mapping(over: edges) { _ in 0 }
            let active = scope.sharedVar(initial: Dictionary<Node, Bool>.mapping(over: nodes) { p in p == leader })
            let msgs = scope.sharedVar(initial: zero)
            let acks = scope.sharedVar(initial: zero)
            let sentUnacked = scope.sharedVar(initial: zero)
            let rcvdUnacked = scope.sharedVar(initial: zero)
            let upEdge = scope.sharedVar(initial: Dictionary<Node, [Node]>.mapping(over: others) { _ in [Node]() })

            FormalDefinition("Neutral", taking: Node.self) { p -> Expr<Bool> in
                !active[p] && edges.allSatisfy { e in
                    (e.at(2) != p || rcvdUnacked[e] == 0) && (e.at(1) != p || sentUnacked[e] == 0)
                }
            }
            let send = Do(Step.send, over: nodes) { p in
                Guard(active[p])
                With(nodes) { q in
                    let e = [Node]().appending(p).appending(q)
                    Guard(edges.contains(e))
                    sentUnacked[e].set(sentUnacked[e] + 1)
                    msgs[e].set(msgs[e] + 1)
                }
            }
            let acknowledge = Do(Step.acknowledge, over: nodes) { p in
                With(nodes) { q in
                    let e = [Node]().appending(q).appending(p)
                    Guard(edges.contains(e))
                    Guard(rcvdUnacked[e] > 0)
                    let neutralAfterAck = rcvdUnacked[e] == 1 && !active[p] && edges.allSatisfy { d in
                        (d.at(2) != p || d == e || rcvdUnacked[d] == 0) && (d.at(1) != p || sentUnacked[d] == 0)
                    }
                    Guard(e != upEdge[p] || rcvdUnacked[e] > 1 || neutralAfterAck)
                    // The predicate computes neutrality after the ack from the old counters.
                    upEdge.set(If(neutralAfterAck, then: upEdge.updating(p, to: [Node]()), else: upEdge))
                    rcvdUnacked[e].set(rcvdUnacked[e] - 1)
                    acks[e].set(acks[e] + 1)
                }
            }
            let receive = Do(Step.receive, over: nodes) { p in
                With(nodes) { q in
                    let e = [Node]().appending(q).appending(p)
                    Guard(edges.contains(e))
                    Guard(msgs[e] > 0)
                    upEdge.set(If(FormalCall(as: Bool.self, "Neutral", p),
                        then: upEdge.updating(p, to: e), else: upEdge))
                    msgs[e].set(msgs[e] - 1)
                    rcvdUnacked[e].set(rcvdUnacked[e] + 1)
                    active[p].set(true)
                }
            }
            let confirmed = Do(Step.confirmed, over: nodes) { p in
                With(nodes) { q in
                    let e = [Node]().appending(p).appending(q)
                    Guard(edges.contains(e))
                    Guard(acks[e] > 0)
                    acks[e].set(acks[e] - 1)
                    sentUnacked[e].set(sentUnacked[e] - 1)
                }
            }
            let idle = Do(Step.idle, over: nodes) { p in Guard(active[p]); active[p].set(false) }
            WeakFairness(anyOf: [send, acknowledge, receive, confirmed, idle])
            Constraint(edges.allSatisfy { e in
                msgs[e] < maxCounter && acks[e] < maxCounter && sentUnacked[e] < maxCounter && rcvdUnacked[e] < maxCounter
            })
            Invariant("TypeOK") {
                active.keys == nodes && upEdge.keys == others && msgs.keys == edges && acks.keys == edges
                sentUnacked.keys == edges && rcvdUnacked.keys == edges
                edges.allSatisfy { e in msgs[e] >= 0 && acks[e] >= 0 && sentUnacked[e] >= 0 && rcvdUnacked[e] >= 0 }
                others.allSatisfy { p in upEdge[p].isEmpty || (edges.contains(upEdge[p]) && upEdge[p].at(2) == p) }
            }
            let counters = Invariant("CountersConsistent") { edges.allSatisfy { e in sentUnacked[e] == rcvdUnacked[e] + acks[e] + msgs[e] } }
            let attached = others.filter { p in !upEdge[p].isEmpty }
            Invariant("TreeWithRoot") {
                attached.allSatisfy { p in !FormalCall(as: Bool.self, "Neutral", p) && (upEdge[p].at(1) == leader || attached.contains(upEdge[p].at(1))) }
                // Each attached node has one parent. Every nonempty subset needs a parent outside it to reach the root.
                Subsets(of: attached).allSatisfy { subset in subset.isEmpty || subset.contains { p in !subset.contains(upEdge[p].at(1)) } }
            }
            let rootIdle = FormalCall(as: Bool.self, "Neutral", leader)
            Invariant("DT1Inv") { !rootIdle || others.allSatisfy { p in FormalCall(as: Bool.self, "Neutral", p) } }
            let done = nodes.allSatisfy { p in !active[p] } && edges.allSatisfy { e in msgs[e] == 0 }
            let DT2 = LeadsTo(done, rootIdle)
        }
    }
}

package enum DijkstraScholtenChecks {
    package typealias Run = DijkstraScholtenModel.Machine.ValidationScenario

    package static var counters: Run {
        get throws {
            try .run("Counters",
                     configuration: .init(nodes: [.leader, .p1, .p2, .p3], leader: .leader, edges: [[.leader, .p1], [.p1, .p2], [.p2, .p1], [.p2, .p3]], maxCounter: 3),
                     checking: [.TypeOK, .CountersConsistent, .TreeWithRoot, .DT1Inv, .DT2],
                     deadlock: nil)
        }
    }

    package static var scenarios: [Run] { get throws { try [counters] } }
}
