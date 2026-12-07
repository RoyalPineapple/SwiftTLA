// Nodes elect the smallest identity by sending values downstream and replies upstream.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/YoYo/YoYoNoPruning.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum YoYoNoPruningModel {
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
    }

    package enum Action: Hashable, Sendable {
        @TLAName("DownSource") case sendFromSource(node: Int)
        @TLAName("DownOther") case forwardDownstream(node: Int)
        @TLAName("UpSource") case receiveAtSource(node: Int)
        @TLAName("UpOther") case replyUpstream(node: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCYoYoNoPruning") { (scope: SpecificationScope, config: Configuration.Fields) in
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
                mailbox: .value(Dictionary<Int, FormalSet<Message>>.mapping(over: nodes) { _ in FormalSet<Message>() }))
            FormalDefinition("Sender", taking: Message.self) { msg -> Expr<Int> in
                If(msg.recordFields.contains("val"), then: msg.assuming(Down.self).sndr, else: msg.assuming(Up.self).sndr)
            }
            FormalDefinition("Minimum", taking: Set<Int>.self) { values -> Expr<Int> in
                Select(from: values) { x in values.allSatisfy { y in x <= y } }
            }
            Do(Action.Label.sendFromSource, over: nodes) { node in
                Guard(state.phases[node] == "down")
                Guard(state.incoming[node].isEmpty)
                let msg = Message.first(Down.expression(phase: Direction.down, sndr: node, val: node))
                state.mailbox.set(Dictionary<Int, FormalSet<Message>>.mapping(over: nodes) { m in
                    If(state.outgoing[node].contains(m), then: state.mailbox[m].inserting(msg), else: state.mailbox[m])
                })
                state.phases[node].set("up")
            }
            Do(Action.Label.forwardDownstream, over: nodes) { node in
                Guard(state.phases[node] == "down")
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
            Do(Action.Label.receiveAtSource, over: nodes) { node in
                Guard(state.phases[node] == "up")
                Guard(state.incoming[node].isEmpty)
                let upMsgs = state.mailbox[node].filter { msg in msg.recordFields.contains("reply") }
                let rejected = upMsgs.filter { msg in msg.assuming(Up.self).reply == Reply.no }.mapping { msg in msg.assuming(Up.self).sndr }
                Guard(upMsgs.mapping { msg in msg.assuming(Up.self).sndr } == state.outgoing[node])

                Let(rejected) { no in
                    state.outgoing[node].set(state.outgoing[node].subtracting(no))
                    state.incoming[node].set(no)
                    state.mailbox[node].set(state.mailbox[node].subtracting(upMsgs))
                }
                state.phases[node].set("down")
            }
            Do(Action.Label.replyUpstream, over: nodes) { node in
                Guard(state.phases[node] == "up")
                Guard(!state.incoming[node].isEmpty)
                let upMsgs = state.mailbox[node].filter { msg in msg.recordFields.contains("reply") }
                let rejected = upMsgs.filter { msg in msg.assuming(Up.self).reply == Reply.no }.mapping { msg in msg.assuming(Up.self).sndr }
                Guard(upMsgs.mapping { msg in msg.assuming(Up.self).sndr } == state.outgoing[node])

                let downMsgs = state.mailbox[node].filter { msg in
                    msg.recordFields.contains("val") && state.incoming[node].contains(FormalCall(as: Int.self, "Sender", msg))
                }
                let values = downMsgs.mapping { msg in msg.assuming(Down.self).val }
                let minimum = FormalCall(as: Int.self, "Minimum", values)
                let best = downMsgs.filter { msg in msg.assuming(Down.self).val == minimum }.mapping { msg in msg.assuming(Down.self).sndr }
                Let(state.incoming[node]) { previous in
                    Let(If(rejected.isEmpty, then: best, else: rejected)) { nextIncoming in
                        Let(If(rejected.isEmpty, then: state.outgoing[node].union(previous.subtracting(best)), else: state.outgoing[node].subtracting(rejected).union(previous))) { nextOutgoing in
                            state.mailbox.set(Dictionary<Int, FormalSet<Message>>.mapping(over: nodes) { m in
                                let reply = If(rejected.isEmpty && best.contains(m), then: Reply.yes, else: Reply.no)
                                return If(previous.contains(m),
                                    then: state.mailbox[m].inserting(Message.second(Up.expression(phase: Direction.up, sndr: node, reply: reply))),
                                    else: If(m == node, then: state.mailbox[m].subtracting(upMsgs.union(downMsgs)), else: state.mailbox[m]))
                            })
                            state.incoming[node].set(nextIncoming)
                            state.outgoing[node].set(nextOutgoing)
                        }
                    }
                }
                state.phases[node].set("down")
            }
            WeakFairnessNext()
            let downDomain = nodes.flatMapping { s in nodes.mapping { v in
                Message.first(Down.expression(phase: Direction.down, sndr: s, val: v))
            } }
            let replies = Set<Reply>([.yes, .no])
            let upDomain = nodes.flatMapping { s in replies.mapping { r in Message.second(Up.expression(phase: Direction.up, sndr: s, reply: r)) } }
            let messages = downDomain.union(upDomain)
            Invariant("TypeOK") {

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
                    let toM = Message.second(Up.expression(phase: Direction.up, sndr: node, reply: Reply.no))
                    let toN = Message.second(Up.expression(phase: Direction.up, sndr: m, reply: Reply.no))
                    return state.outgoing[node].contains(m) == (state.incoming[m].contains(node)
                        || (state.outgoing[m].contains(node) && (state.mailbox[m].contains(toM) || state.mailbox[node].contains(toN))))
                } }
            }
            let sources = nodes.filter { node in state.incoming[node].isEmpty }
            Temporal("NoNewSource", .alwaysStep(on: sources) { before, after in after.isSubset(of: before) })
            let leader = FormalCall(as: Int.self, "Minimum", nodes)
            let stable = sources == Set<Int>().inserting(leader) && nodes.allSatisfy { node in
                state.mailbox[node].allSatisfy { msg in If(msg.recordFields.contains("val"),
                    then: msg.assuming(Down.self).val == leader, else: msg.assuming(Up.self).reply == Reply.yes) }
            }
            EventuallyAlways("Liveness", stable)
        }
    }
}

package enum YoYoNoPruningChecks {
    package typealias Run = YoYoNoPruningModel.Machine.ValidationScenario

    package static let upstream = check("Upstream", .init(nodes: [1, 2, 3, 4, 5], edges: [[1, 2], [1, 5], [3, 4], [3, 5], [4, 5]]))
    package static let threeNodes = check("ThreeNodes", .init(nodes: [2, 5, 9], edges: [[2, 5], [5, 9]]))
    package static let scenarios = [upstream, threeNodes]

    private static func check(_ name: String, _ configuration: YoYoNoPruningModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TypeOK, .NeighborInv, .NoNewSource, .Liveness])
    }
}
