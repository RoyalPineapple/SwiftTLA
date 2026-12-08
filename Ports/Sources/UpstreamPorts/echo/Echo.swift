// Processes flood a graph and collect replies along parent links to build an echo tree.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/echo/Echo.tla

import SwiftTLA
import SwiftTLAMacros

/// The bounded three-node Echo spanning-tree algorithm from the upstream
/// TLA+ Examples repository.
///
/// A record is the message on the network. The `inbox` finite function gives
/// every node its own set of messages, while each `Each(Node)` body is an
/// independently scheduled PlusCal process.
@TLAModel
package enum EchoModel {
    package enum NodeID: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case a, b, c

        package static let finiteValues = allCases
        package static var defaultValue: Self { .a }
        package var tlaValue: TLAValue { .string(rawValue) }
    }

    package enum MessageKind: String, CaseIterable {
        case message = "m"
        case acknowledgement = "c"
    }

    package struct Message: Hashable, Sendable, FormalCollectionElement {
        package let kind: MessageKind
        package let sndr: NodeID
    }

    package enum NoNode: String, TLAValueType {
        case value = "NoNode"

        package static var defaultValue: Self { .value }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct Configuration {
        @TLAName("Node") @TLADomain(Subsets(of: NodeID.all.assuming(FormalSet<NodeID>.self)))
        package let nodes: FormalSet<NodeID>
        @TLADomain(from: \Configuration.nodes, { nodes in nodes })
        package let initiator: NodeID
        @TLAName("R")
        @TLADomain(from: \Configuration.nodes, { nodes in
            Subsets(of: nodes.flatMapping { (from: WithValue<NodeID>) in
                nodes.mapping { (to: WithValue<NodeID>) in Pair<NodeID, NodeID>.literal(from, to) }
            }.assuming(FormalSet<Pair<NodeID, NodeID>>.self))
        })
        package let edges: FormalSet<Pair<NodeID, NodeID>>
    }

    package struct State {
        package var inbox: [NodeID: FormalSet<Message>]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("n0") case startBroadcast(process: NodeID)
        @TLAName("n1") case receiveUntilAllNeighborsReply(process: NodeID)
        @TLAName("n2") case acknowledgeParent(process: NodeID)
        @TLAName("Terminating") case terminated
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Echo") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.finiteSets)
            let Node = config.nodes
            let initiator = config.initiator
            let pairs = Node.flatMapping { (from: WithValue<NodeID>) in
                Node.mapping { (to: WithValue<NodeID>) in Pair<NodeID, NodeID>.literal(from, to) }
            }
            let R = config.edges
            Assume(Node.contains(initiator))
            Assume(Node.allSatisfy { node in !R.contains(Pair<NodeID, NodeID>.literal(node, node)) })
            Assume(pairs.allSatisfy { edge in
                R.contains(edge) == R.contains(Pair<NodeID, NodeID>.literal(edge.second(), edge.first()))
            })
            Assume(LetRec("echoConnectedPath", taking: Triple<NodeID, NodeID, Int>.self,
                { (path: LocalRecursion<Triple<NodeID, NodeID, Int>, Bool>,
                   endpoints: WithValue<Triple<NodeID, NodeID, Int>>) in
                    endpoints.first() == endpoints.second()
                        || (endpoints.third() > 0 && Node.contains { next in
                            R.contains(Pair<NodeID, NodeID>.literal(endpoints.first(), next))
                                && path(Triple<NodeID, NodeID, Int>.literal(
                                    next, endpoints.second(), endpoints.third() - 1))
                        })
                }, in: { path in
                    Node.allSatisfy { from in
                        Node.allSatisfy { to in
                            path(Triple<NodeID, NodeID, Int>.literal(from, to, Node.count))
                        }
                    }
                }))

            let state = State.initially(in: scope,
                inbox: .value(Dictionary<NodeID, FormalSet<Message>>.mapping(over: Node) { _ in FormalSet<Message>() }))

            Algorithm("Echo") {
                Each(Node) { (selfID: ProcessIdentifier<NodeID>, scope: ProcessScope) in
                    let parent: LocalVariable<OneOf<NodeID, NoNode>> = scope.localVar(
                        initial: OneOf<NodeID, NoNode>.second(NoNode.value)
                    )
                    let children: LocalVariable<FormalSet<NodeID>> = scope.localVar(initial: FormalSet<NodeID>())
                    let rcvd: LocalVariable<Int> = scope.localVar(initial: 0)
                    let nbrs: LocalVariable<FormalSet<NodeID>> = scope.localVar(
                        initial: Node.filter { neighbor in
                            R.contains(Pair<NodeID, NodeID>.literal(neighbor, selfID))
                        }
                    )

                    Do(Action.Label.startBroadcast) {
                        If(selfID == initiator) {
                            state.inbox.set(
                                Dictionary<NodeID, FormalSet<Message>>.mapping(over: Node) { (destination: WithValue<NodeID>) -> Expr<FormalSet<Message>> in
                                    If(nbrs.expr.contains(destination),
                                       then: state.inbox[destination].inserting(Message.expression(kind: MessageKind.message, sndr: selfID)),
                                       else: state.inbox[destination])
                                }
                            )
                        }
                    }

                    While(Action.Label.receiveUntilAllNeighborsReply, rcvd.expr < nbrs.expr.count) {
                        With(state.inbox[selfID]) { (message: WithValue<Message>) in
                            Let(state.inbox.updating(selfID, to: state.inbox[selfID].removing(message))) { (networkAfterReceive: WithValue<[NodeID: FormalSet<Message>]>) in
                                If(selfID != initiator && rcvd.expr == 0) {
                                    Assert(message.kind == .message)
                                    parent.set(OneOf<NodeID, NoNode>.first(message.sndr))
                                    state.inbox.set(
                                        Dictionary<NodeID, FormalSet<Message>>.mapping(over: Node) { (destination: WithValue<NodeID>) -> Expr<FormalSet<Message>> in
                                            If(nbrs.expr.removing(message.sndr).contains(destination),
                                               then: networkAfterReceive[destination].inserting(Message.expression(kind: MessageKind.message, sndr: selfID)),
                                               else: networkAfterReceive[destination])
                                        }
                                    )
                                } else: {
                                    state.inbox.set(networkAfterReceive.expr)
                                }
                                rcvd += 1
                                If(message.kind == .acknowledgement) {
                                    children.insert(message.sndr)
                                }
                            }
                        }
                    }

                    Do(Action.Label.acknowledgeParent) {
                        If(selfID != initiator) {
                            let destination = parent.expr.assuming(NodeID.self)
                            Assert(nbrs.expr.contains(destination))
                            state.inbox.set(state.inbox.updating(destination, to: state.inbox[destination].inserting(
                                Message.expression(kind: MessageKind.acknowledgement, sndr: selfID)
                            )))
                        }
                    }

                    Invariant("TypeOK") {
                        parent == OneOf<NodeID, NoNode>.second(NoNode.value)
                            || Node.contains { node in
                                parent == OneOf<NodeID, NoNode>.first(node)
                            }
                        children.isSubset(of: Node)
                        rcvd >= 0 && rcvd <= nbrs.count
                        nbrs == Node.filter { neighbor in
                            R.contains(Pair<NodeID, NodeID>.literal(neighbor, selfID))
                        }
                        state.inbox.keys == Node.assuming(Set<NodeID>.self)
                        state.inbox[selfID].allSatisfy { message in
                            (message.kind == .message || message.kind == .acknowledgement)
                                && Node.contains(message.sndr)
                                && nbrs.contains(message.sndr)
                        }
                    }

                    let parents = parent.family(for: NodeID.self)
                    Invariant("AncestorProperties") {
                        !Node.allSatisfy { node in Finished(node) }
                            || LetRec("ancestor", taking: Triple<NodeID, NodeID, Int>.self,
                                { (ancestor: LocalRecursion<Triple<NodeID, NodeID, Int>, Bool>,
                                   path: WithValue<Triple<NodeID, NodeID, Int>>) in
                                    If(path.third() == 0, then: false, else:
                                        parents[path.first()] == OneOf<NodeID, NoNode>.first(path.second())
                                            || Node.contains { next in
                                                parents[path.first()] == OneOf<NodeID, NoNode>.first(next)
                                                    && ancestor(Triple<NodeID, NodeID, Int>.literal(
                                                        next, path.second(), path.third() - 1))
                                            })
                                }, in: { ancestor in
                                    Node.allSatisfy { node in
                                        node == initiator || ancestor(Triple<NodeID, NodeID, Int>.literal(
                                            node, initiator, Node.count))
                                    }
                                        && Node.allSatisfy { node in
                                            !ancestor(Triple<NodeID, NodeID, Int>.literal(
                                                node, node, Node.count))
                                        }
                                })
                    }
                }
            }
        }
    }
}

package enum EchoChecks {
    package typealias Run = EchoModel.Machine.ValidationScenario

    package static var mcEcho: Run {
        get throws {
            try .run("MCEcho",
                     configuration: .init(nodes: [.a, .b, .c], initiator: .a, edges: [.init(first: .a, second: .b), .init(first: .b, second: .a), .init(first: .a, second: .c), .init(first: .c, second: .a), .init(first: .b, second: .c), .init(first: .c, second: .b)]),
                     checking: [.TypeOK, .AncestorProperties, .__pcal_assert_0, .__pcal_assert_1])
        }
    }
}
