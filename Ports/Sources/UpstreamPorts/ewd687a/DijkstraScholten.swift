// An active process sends work. A passive process releases its last parent acknowledgment once its children finish.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/ewd687a/EWD687a.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum DijkstraScholtenModel {
    package enum Node: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case leader = "Leader", p1 = "P1", p2 = "P2", p3 = "P3"
        package static let finiteValues = allCases
        package static var defaultValue: Self { .leader }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package struct Configuration {
        @TLAName("Procs") package let processes: FormalSet<Node>
        @TLAName("Leader") package let leader: Node
        @TLAName("Edges") @TLADomain(Subsets(of: Sequences(of: Node.all, lengths: IntRange(2, through: 2)).assuming(FormalSet<[Node]>.self)))
        package let edges: FormalSet<[Node]>
        @TLAName("MaxCounter") package let counterLimit: Int
    }

    package struct State {
        package var active: FormalDictionary<Node, Bool>
        @TLAName("msgs") package var messages: FormalDictionary<[Node], Int>
        @TLAName("acks") package var acknowledgments: FormalDictionary<[Node], Int>
        @TLAName("sentUnacked") package var awaitingAcknowledgment: FormalDictionary<[Node], Int>
        @TLAName("rcvdUnacked") package var awaitingReply: FormalDictionary<[Node], Int>
        @TLAName("upEdge") package var parentEdge: FormalDictionary<Node, [Node]>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("SendMsg") case sendMessage(process: Node)
        @TLAName("SendAck") case sendAcknowledgment(process: Node)
        @TLAName("RcvMsg") case receiveMessage(process: Node)
        @TLAName("RcvAck") case receiveAcknowledgment(process: Node)
        @TLAName("Idle") case becomeIdle(process: Node)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "EWD687a") { (scope: SpecificationScope, config: Configuration.Fields) in
            let nodes = config.processes
            let leader = config.leader
            let edges = config.edges
            let others = nodes.removing(leader)
            Assume(nodes.contains(leader))
            Assume(edges.allSatisfy { edge in
                nodes.contains(edge.at(1)) && others.contains(edge.at(2)) && edge.at(1) != edge.at(2)
            })
            let zero = FormalDictionary<[Node], Int>.mapping(over: edges) { _ in 0 }
            let state = State.initially(in: scope,
                active: .value(FormalDictionary<Node, Bool>.mapping(over: nodes) { node in node == leader }),
                messages: .value(zero), acknowledgments: .value(zero),
                awaitingAcknowledgment: .value(zero), awaitingReply: .value(zero),
                parentEdge: .value(FormalDictionary<Node, [Node]>.mapping(over: others) { _ in [Node]() }))

            FormalDefinition("Neutral", taking: Node.self) { process -> Expr<Bool> in
                !state.active[process] && edges.allSatisfy { e in
                    (e.at(2) != process || state.awaitingReply[e] == 0) && (e.at(1) != process || state.awaitingAcknowledgment[e] == 0)
                }
            }
            let send = Do(Action.Label.sendMessage, over: nodes) { process in
                Guard(state.active[process])
                With(nodes) { peer in
                    let e = [Node]().appending(process).appending(peer)
                    Guard(edges.contains(e))
                    state.awaitingAcknowledgment[e].set(state.awaitingAcknowledgment[e] + 1)
                    state.messages[e].set(state.messages[e] + 1)
                }
            }
            let acknowledge = Do(Action.Label.sendAcknowledgment, over: nodes) { process in
                With(nodes) { peer in
                    let e = [Node]().appending(peer).appending(process)
                    Guard(edges.contains(e))
                    Guard(state.awaitingReply[e] > 0)
                    let neutralAfterAck = state.awaitingReply[e] == 1 && !state.active[process] && edges.allSatisfy { d in
                        (d.at(2) != process || d == e || state.awaitingReply[d] == 0) && (d.at(1) != process || state.awaitingAcknowledgment[d] == 0)
                    }
                    Guard(e != state.parentEdge[process] || state.awaitingReply[e] > 1 || neutralAfterAck)
                    // The predicate computes neutrality after the ack from the old counters.
                    state.parentEdge.set(If(neutralAfterAck, then: state.parentEdge.updating(process, to: [Node]()), else: state.parentEdge))
                    state.awaitingReply[e].set(state.awaitingReply[e] - 1)
                    state.acknowledgments[e].set(state.acknowledgments[e] + 1)
                }
            }
            let receive = Do(Action.Label.receiveMessage, over: nodes) { process in
                With(nodes) { peer in
                    let e = [Node]().appending(peer).appending(process)
                    Guard(edges.contains(e))
                    Guard(state.messages[e] > 0)
                    state.parentEdge.set(If(FormalCall(as: Bool.self, "Neutral", process),
                        then: state.parentEdge.updating(process, to: e), else: state.parentEdge))
                    state.messages[e].set(state.messages[e] - 1)
                    state.awaitingReply[e].set(state.awaitingReply[e] + 1)
                    state.active[process].set(true)
                }
            }
            let confirmed = Do(Action.Label.receiveAcknowledgment, over: nodes) { process in
                With(nodes) { peer in
                    let e = [Node]().appending(process).appending(peer)
                    Guard(edges.contains(e))
                    Guard(state.acknowledgments[e] > 0)
                    state.acknowledgments[e].set(state.acknowledgments[e] - 1)
                    state.awaitingAcknowledgment[e].set(state.awaitingAcknowledgment[e] - 1)
                }
            }
            let idle = Do(Action.Label.becomeIdle, over: nodes) { process in Guard(state.active[process]); state.active[process].set(false) }
            WeakFairness(anyOf: [send, acknowledge, receive, confirmed, idle])
            Constraint(edges.allSatisfy { e in
                state.messages[e] < config.counterLimit && state.acknowledgments[e] < config.counterLimit && state.awaitingAcknowledgment[e] < config.counterLimit && state.awaitingReply[e] < config.counterLimit
            })
            Invariant("TypeOK") {
                state.active.keys == nodes && state.parentEdge.keys == others && state.messages.keys == edges && state.acknowledgments.keys == edges
                state.awaitingAcknowledgment.keys == edges && state.awaitingReply.keys == edges
                edges.allSatisfy { e in state.messages[e] >= 0 && state.acknowledgments[e] >= 0 && state.awaitingAcknowledgment[e] >= 0 && state.awaitingReply[e] >= 0 }
                others.allSatisfy { process in state.parentEdge[process].isEmpty || (edges.contains(state.parentEdge[process]) && state.parentEdge[process].at(2) == process) }
            }
            Invariant("CountersConsistent") { edges.allSatisfy { e in state.awaitingAcknowledgment[e] == state.awaitingReply[e] + state.acknowledgments[e] + state.messages[e] } }
            let attached = others.filter { process in !state.parentEdge[process].isEmpty }
            Invariant("TreeWithRoot") {
                attached.allSatisfy { process in !FormalCall(as: Bool.self, "Neutral", process) && (state.parentEdge[process].at(1) == leader || attached.contains(state.parentEdge[process].at(1))) }
                // Each attached node has one parent. Every nonempty subset needs a parent outside it to reach the root.
                Subsets(of: attached).allSatisfy { subset in subset.isEmpty || subset.contains { process in !subset.contains(state.parentEdge[process].at(1)) } }
            }
            let rootIdle = FormalCall(as: Bool.self, "Neutral", leader)
            Invariant("DT1Inv") { !rootIdle || others.allSatisfy { process in FormalCall(as: Bool.self, "Neutral", process) } }
            let done = nodes.allSatisfy { process in !state.active[process] } && edges.allSatisfy { e in state.messages[e] == 0 }
            LeadsTo("DT2", done, rootIdle)
        }
    }
}

package enum DijkstraScholtenChecks {
    package typealias Run = DijkstraScholtenModel.Machine.ValidationScenario

    package static var counters: Run {
        get throws {
            try .run("Counters",
                     configuration: .init(processes: [.leader, .p1, .p2, .p3], leader: .leader, edges: [[.leader, .p1], [.p1, .p2], [.p2, .p1], [.p2, .p3]], counterLimit: 3),
                     checking: [.TypeOK, .CountersConsistent, .TreeWithRoot, .DT1Inv, .DT2],
                     deadlock: nil)
        }
    }

    package static var twoProcesses: Run {
        get throws {
            try .run("TwoProcesses",
                     configuration: .init(processes: [.leader, .p3], leader: .leader, edges: [[.leader, .p3]], counterLimit: 4),
                     checking: [.TypeOK, .CountersConsistent, .TreeWithRoot, .DT1Inv, .DT2],
                     deadlock: nil)
        }
    }

    // Must-fail check for DT2 (Terminated ~> neutral(Leader)) and the hand-written Neutral helper,
    // which TreeWithRoot and DT1Inv also use. INIT/NEXT drops fairness. Leader sends to P3, P3 receives
    // and goes idle, then Leader goes idle: no process is active and msgs is all zero, so upstream
    // Terminated holds, but sentUnacked[<<Leader, P3>>] = 1, so neutral(Leader) is false. Stuttering there
    // forever violates DT2.
    package static var unfairTwoProcesses: Run {
        get throws {
            try .run("UnfairTwoProcesses",
                     configuration: .init(processes: [.leader, .p3], leader: .leader, edges: [[.leader, .p3]], counterLimit: 4),
                     checking: [.TypeOK, .CountersConsistent, .TreeWithRoot, .DT1Inv],
                     expectingViolations: [.DT2],
                     deadlock: nil,
                     behavior: .initialAndNext)
        }
    }
}
