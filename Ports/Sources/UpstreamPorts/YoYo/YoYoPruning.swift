// Nodes elect the smallest identity by sending values downstream and replies upstream.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/YoYo/YoYoPruning.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum YoYoPruningModel {
    package enum Direction: String, CaseIterable, Sendable {
        case down, up
        package static var defaultValue: Self { .down }
    }

    package enum Reply: String, CaseIterable, Sendable {
        case yes, no
        package static var defaultValue: Self { .no }
    }

    package struct Down: Hashable, Sendable {
        package let phase: Direction
        package let sndr: Int
        package let val: Int
    }
    package struct Up: Hashable, Sendable {
        package let phase: Direction
        package let sndr: Int
        package let reply: Reply
        package let prune: Bool
    }
    package typealias Message = OneOf<Down, Up>
    package struct Configuration {
        @TLAName("Nodes") package let nodes: Set<Int>
        @TLAName("Edges") package let edges: Set<Set<Int>>
    }

    package struct State {
        @TLAName("phase") package var phases: [Int: FormalString]
        package var incoming: [Int: Set<Int>]
        package var outgoing: [Int: Set<Int>]
        package var mailbox: [Int: FormalSet<Message>]
        package var active: [Int: Bool]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("DownSource") case sendFromSource(node: Int)
        @TLAName("DownOther") case forwardDownstream(node: Int)
        @TLAName("UpSource") case receiveAtSource(node: Int)
        @TLAName("UpOther") case replyUpstream(node: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCYoYoPruning") { (scope: SpecificationScope, config: Configuration.Fields) in
            let nodes = config.nodes
            let edges = config.edges
            Assume(!nodes.isEmpty)
            Assume(edges.allSatisfy { edge in
                (edge.count == 1 || edge.count == 2) && edge.isSubset(of: nodes)
            })
            // Every nontrivial cut must have an edge to its complement.
            let cuts = Subsets(of: nodes).filter { side in !side.isEmpty && side != nodes }
            Assume(cuts.allSatisfy { side in
                edges.contains { edge in !edge.intersection(side).isEmpty && !edge.isSubset(of: side) }
            })
            let neighbors = Dictionary<Int, Set<Int>>.mapping(over: nodes) { n in
                nodes.filter { m in edges.contains(Set<Int>().inserting(n).inserting(m)) }
            }
            let state = State.initially(in: scope,
                phases: .value(Dictionary<Int, FormalString>.mapping(over: nodes) { _ in "down" }),
                incoming: .value(Dictionary<Int, Set<Int>>.mapping(over: nodes) { n in neighbors[n].filter { m in m < n } }),
                outgoing: .value(Dictionary<Int, Set<Int>>.mapping(over: nodes) { n in neighbors[n].filter { m in m > n } }),
                mailbox: .value(Dictionary<Int, FormalSet<Message>>.mapping(over: nodes) { _ in FormalSet<Message>() }),
                active: .value(Dictionary<Int, Bool>.mapping(over: nodes) { _ in true }))
            FormalDefinition("Sender", taking: Message.self) { msg -> Expr<Int> in
                If(msg.recordFields.contains("val"), then: msg.assuming(Down.self).sndr, else: msg.assuming(Up.self).sndr)
            }
            FormalDefinition("Minimum", taking: Set<Int>.self) { values -> Expr<Int> in
                Select(from: values) { x in values.allSatisfy { y in x <= y } }
            }
            let downSource = Do(Action.Label.sendFromSource, over: nodes) { node in
                Guard(state.active[node] && state.phases[node] == "down")
                Guard(state.incoming[node].isEmpty && !state.outgoing[node].isEmpty)
                let msg = Message.first(Down.expression(phase: Direction.down, sndr: node, val: node))
                state.mailbox.set(Dictionary<Int, FormalSet<Message>>.mapping(over: nodes) { m in
                    If(state.outgoing[node].contains(m), then: state.mailbox[m].inserting(msg), else: state.mailbox[m])
                })
                state.phases[node].set("up")
            }
            let downOther = Do(Action.Label.forwardDownstream, over: nodes) { node in
                Guard(state.active[node] && state.phases[node] == "down")
                Guard(!state.incoming[node].isEmpty)
                let downMsgs = state.mailbox[node].filter { msg in msg.recordFields.contains("val") }
                Guard(downMsgs.mapping { msg in msg.assuming(Down.self).sndr } == state.incoming[node])
                let value = FormalCall(as: Int.self, "Minimum", downMsgs.mapping { msg in msg.assuming(Down.self).val })
                let msg = Message.first(Down.expression(phase: Direction.down, sndr: node, val: value))
                state.mailbox.set(Dictionary<Int, FormalSet<Message>>.mapping(over: nodes) { m in
                    If(state.outgoing[node].contains(m), then: state.mailbox[m].inserting(msg), else: state.mailbox[m])
                })
                state.phases[node].set("up")
            }
            let upSource = Do(Action.Label.receiveAtSource, over: nodes) { node in
                Guard(state.active[node] && state.phases[node] == "up")
                Guard(state.incoming[node].isEmpty && !state.outgoing[node].isEmpty)
                let upMsgs = state.mailbox[node].filter { msg in msg.recordFields.contains("reply") }
                let rejected = upMsgs.filter { msg in msg.assuming(Up.self).reply == Reply.no }.mapping { msg in msg.assuming(Up.self).sndr }
                Guard(upMsgs.mapping { msg in msg.assuming(Up.self).sndr } == state.outgoing[node])
                let pruned = upMsgs.filter { msg in msg.assuming(Up.self).prune }.mapping { msg in msg.assuming(Up.self).sndr }
                Let(rejected) { no in
                    state.outgoing[node].set(state.outgoing[node].subtracting(no.union(pruned)))
                    state.incoming[node].set(no.subtracting(pruned))
                    state.mailbox[node].set(state.mailbox[node].subtracting(upMsgs))
                }
                state.phases[node].set("down")
            }
            let upOther = Do(Action.Label.replyUpstream, over: nodes) { node in
                Guard(state.active[node] && state.phases[node] == "up")
                Guard(!state.incoming[node].isEmpty)
                let upMsgs = state.mailbox[node].filter { msg in msg.recordFields.contains("reply") }
                let rejected = upMsgs.filter { msg in msg.assuming(Up.self).reply == Reply.no }.mapping { msg in msg.assuming(Up.self).sndr }
                Guard(upMsgs.mapping { msg in msg.assuming(Up.self).sndr } == state.outgoing[node])
                let pruned = upMsgs.filter { msg in msg.assuming(Up.self).prune }.mapping { msg in msg.assuming(Up.self).sndr }
                let downMsgs = state.mailbox[node].filter { msg in
                    msg.recordFields.contains("val") && state.incoming[node].contains(FormalCall(as: Int.self, "Sender", msg))
                }
                let values = downMsgs.mapping { msg in msg.assuming(Down.self).val }
                let minimum = FormalCall(as: Int.self, "Minimum", values)
                let best = downMsgs.filter { msg in msg.assuming(Down.self).val == minimum }.mapping { msg in msg.assuming(Down.self).sndr }
                let lone = state.outgoing[node].isEmpty && state.incoming[node].count == 1
                let choices = Functions(from: values, to: state.incoming[node]).filter { keep in
                    values.allSatisfy { v in downMsgs.contains(Message.first(Down.expression(phase: Direction.down, sndr: keep[v], val: v))) }
                }
                With(choices) { keep in
                    let wasLone = lone
                    Let(state.incoming[node]) { previous in
                        let nextIncoming = If(rejected.isEmpty, then: If(wasLone, then: Set<Int>(), else: Set<Int>().inserting(keep[minimum])), else: rejected.subtracting(pruned))
                        let nextOutgoing = If(rejected.isEmpty, then: state.outgoing[node].subtracting(pruned).union(values.removing(minimum).mapping { v in keep[v] }), else: state.outgoing[node].subtracting(rejected.union(pruned)).union(values.mapping { v in keep[v] }))
                        state.mailbox.set(Dictionary<Int, FormalSet<Message>>.mapping(over: nodes) { m in
                            let reply = If(rejected.isEmpty && best.contains(m), then: Reply.yes, else: Reply.no)
                            return If(previous.contains(m),
                                then: state.mailbox[m].inserting(Message.second(Up.expression(phase: Direction.up, sndr: node, reply: reply, prune: (rejected.isEmpty && wasLone) || m != keep[Select(from: downMsgs) { msg in msg.assuming(Down.self).sndr == m }.assuming(Down.self).val]))),
                                else: If(m == node, then: state.mailbox[m].subtracting(upMsgs.union(downMsgs)), else: state.mailbox[m]))
                        })
                        state.incoming[node].set(nextIncoming)
                        state.outgoing[node].set(nextOutgoing)
                    }
                    state.active[node].set(!wasLone)
                }
                state.phases[node].set("down")
            }
            WeakFairnessNext()
            let downDomain = nodes.flatMapping { s in nodes.mapping { v in
                Message.first(Down.expression(phase: Direction.down, sndr: s, val: v))
            } }
            let replies = Set<Reply>([.yes, .no])
            let upDomain = nodes.flatMapping { s in replies.flatMapping { r in Set<Bool>([true, false]).mapping { b in Message.second(Up.expression(phase: Direction.up, sndr: s, reply: r, prune: b)) } } }
            let messages = downDomain.union(upDomain)
            Invariant("TypeOK") {
                state.active.keys == nodes
                state.phases.keys == nodes && state.incoming.keys == nodes && state.outgoing.keys == nodes && state.mailbox.keys == nodes
                nodes.allSatisfy { node in
                    Set<FormalString>(["down", "up"]).contains(state.phases[node]) && state.incoming[node].isSubset(of: neighbors[node])
                        && state.outgoing[node].isSubset(of: neighbors[node]) && state.mailbox[node].isSubset(of: messages)
                        && state.mailbox[node].allSatisfy { msg in
                            let sender = FormalCall(as: Int.self, "Sender", msg)
                            let down = msg.recordFields.contains("val")
                            return If(down, then: state.outgoing[sender].contains(node), else: state.outgoing[node].contains(sender))
                                && state.mailbox[node].allSatisfy { other in
                                    other.recordFields.contains("val") != down || FormalCall(as: Int.self, "Sender", other) != sender || other == msg
                                }
                        }
                }
            }
            Invariant("NeighborInv") {
                nodes.allSatisfy { node in nodes.allSatisfy { m in
                    let toM = Message.second(Up.expression(phase: Direction.up, sndr: node, reply: Reply.no, prune: false))
                    let toN = Message.second(Up.expression(phase: Direction.up, sndr: m, reply: Reply.no, prune: false))
                    return state.outgoing[node].contains(m) == (state.incoming[m].contains(node)
                        || (state.outgoing[m].contains(node) && (state.mailbox[m].contains(toM) || state.mailbox[node].contains(toN)))
                        || (!state.incoming[m].contains(node) && !state.outgoing[m].contains(node) && replies.contains { r in state.mailbox[node].contains(Message.second(Up.expression(phase: Direction.up, sndr: m, reply: r, prune: true))) }))
                } }
            }
            let leader = FormalCall(as: Int.self, "Minimum", nodes)
            let terminated = nodes.allSatisfy { node in
                If(node == leader, then: state.incoming[node].isEmpty && state.outgoing[node].isEmpty, else: !state.active[node]) && state.mailbox[node].isEmpty
            }
            let enabled = nodes.contains { node in downSource.isEnabled(for: node) || downOther.isEnabled(for: node)
                    || upSource.isEnabled(for: node) || upOther.isEnabled(for: node) }
            Invariant("FinishIffTerminated") { !enabled == terminated }
            Eventually("Liveness", terminated)
        }
    }
}

package enum YoYoPruningChecks {
    package typealias Run = YoYoPruningModel.Machine.ValidationScenario

    package static let upstream = check("Upstream", .init(nodes: [1, 2, 3, 4, 5], edges: [[1, 2], [1, 5], [3, 4], [3, 5], [4, 5]]))
    package static let threeNodes = check("ThreeNodes", .init(nodes: [2, 5, 9], edges: [[2, 5], [5, 9]]))
    package static let scenarios = [upstream, threeNodes]

    private static func check(_ name: String, _ configuration: YoYoPruningModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TypeOK, .NeighborInv, .FinishIffTerminated, .Liveness], deadlock: nil)
    }
}
