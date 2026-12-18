// Processes flood a graph and collect replies along parent links to build an echo tree.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/echo/Echo.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "Echo")
package struct EchoModel {
    package enum NodeID: String, CaseIterable, Sendable {
        case a, b, c
    }

    package enum MessageKind: String, CaseIterable, Sendable {
        case message = "m"
        case acknowledgement = "c"
    }

    package struct Message: Hashable, Sendable {
        package let kind: MessageKind
        package let sndr: NodeID
    }

    package enum NoNode: CaseIterable, Sendable {
        @TLAName("NoNode") case value
    }

    typealias Parent = OneOf<NodeID, NoNode>

    @TLAName("Node") package let nodes: Set<NodeID>
    @TLADomain(from: \Self.nodes, { nodes in nodes })
    package let initiator: NodeID
    @TLAName("R")
    @TLADomain(from: \Self.nodes, { nodes in
        Subsets(of: nodes.flatMapping { (from: WithValue<NodeID>) in
            nodes.mapping { (to: WithValue<NodeID>) in Pair<NodeID, NodeID>.literal(from, to) }
        }.assuming(Set<Pair<NodeID, NodeID>>.self))
    })
    package let edges: Set<Pair<NodeID, NodeID>>

    private(set) package var inbox: [NodeID: Set<Message>]
    @Control private(set) var parent: [NodeID: Parent]
    @Control private(set) var children: [NodeID: Set<NodeID>]
    @Control @TLAName("rcvd") private(set) var received: [NodeID: Int]
    @Control @TLAName("nbrs") private(set) var neighbors: [NodeID: Set<NodeID>]

    init(nodes: Set<NodeID>, initiator: NodeID, edges: Set<Pair<NodeID, NodeID>>) {
        self.nodes = nodes
        self.initiator = initiator
        self.edges = edges
        inbox = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, Set<Message>()) })
        parent = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, Parent.second(NoNode.value)) })
        children = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, Set<NodeID>()) })
        received = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, 0) })
        neighbors = Dictionary(uniqueKeysWithValues: nodes.map { node in
            (node, Self.adjacentNodes(of: node, in: nodes, edges: edges))
        })
    }

    @Assumption var validInitiator: Bool { nodes.contains(initiator) }

    @Assumption var irreflexiveRelation: Bool {
        nodes.allSatisfy { node in !edges.contains(Pair(first: node, second: node)) }
    }

    @Assumption var symmetricRelation: Bool {
        edges.allSatisfy { edge in edges.contains(Pair(first: edge.second, second: edge.first)) }
    }

    @Assumption var connectedRelation: Bool {
        nodes.allSatisfy { from in
            Self.reachable(from: Set([from]), in: nodes, edges: edges, remaining: nodes.count) == nodes
        }
    }

    private static func adjacentNodes(of node: NodeID, in nodes: Set<NodeID>, edges: Set<Pair<NodeID, NodeID>>) -> Set<NodeID> {
        nodes.filter { neighbor in edges.contains(Pair(first: neighbor, second: node)) }
    }

    private static func reachable(
        from reached: Set<NodeID>, in nodes: Set<NodeID>, edges: Set<Pair<NodeID, NodeID>>, remaining: Int
    ) -> Set<NodeID> {
        remaining == 0 ? reached : Self.reachable(from: nodes.filter { next in
            reached.contains(next) || reached.contains { from in edges.contains(Pair(first: from, second: next)) }
        }, in: nodes, edges: edges, remaining: remaining - 1)
    }

    @Process("Echo")
    private static func echo(@In(\Self.nodes) id: NodeID) async throws {
        try await startBroadcast(id)
        try await receiveUntilAllNeighborsReply(id)
        try await acknowledgeParent(id)
    }

    @TLAName("n0")
    private mutating func startBroadcast(_ id: NodeID) {
        if id == initiator {
            let message = Message(kind: MessageKind.message, sndr: id)
            inbox = Self.multicast(message, to: neighbors[id]!, in: inbox)
        }
    }

    @TLAName("n1")
    private mutating func receiveUntilAllNeighborsReply(_ id: NodeID) throws -> Progress<Void> {
        if received[id]! < neighbors[id]!.count {
            let message = try oneOf(inbox[id]!)
            let networkAfterReceive = Dictionary(uniqueKeysWithValues: inbox.keys.map { node in
                (node, node == id ? inbox[node]!.subtracting(Set([message])) : inbox[node]!)
            })
            if id != initiator && received[id]! == 0 {
                assert(message.kind == .message)
                parent[id] = Parent.first(message.sndr)
                let forwarded = Message(kind: MessageKind.message, sndr: id)
                let destinations = neighbors[id]!.subtracting(Set([message.sndr]))
                inbox = Self.multicast(forwarded, to: destinations, in: networkAfterReceive)
            } else {
                inbox = networkAfterReceive
            }
            received[id] = received[id]! + 1
            if message.kind == .acknowledgement {
                children[id]!.insert(message.sndr)
            }
            return .pending
        } else {
            return .completed()
        }
    }

    @TLAName("n2")
    private mutating func acknowledgeParent(_ id: NodeID) {
        if id != initiator {
            assert(parent[id]! != Parent.second(NoNode.value) && neighbors[id]!.contains(parent[id]!.firstValue!))
            let destination = parent[id]!.firstValue!
            inbox[destination]!.insert(Message(kind: MessageKind.acknowledgement, sndr: id))
        }
    }

    private static func multicast(
        _ message: Message, to destinations: Set<NodeID>, in network: [NodeID: Set<Message>]
    ) -> [NodeID: Set<Message>] {
        Dictionary(uniqueKeysWithValues: network.keys.map { node in
            (node, destinations.contains(node) ? network[node]!.union(Set([message])) : network[node]!)
        })
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(inbox.keys) == nodes && nodes.allSatisfy { node in
            let source = parent[node]!
            return (source == Parent.second(NoNode.value) || nodes.contains { candidate in source == Parent.first(candidate) })
                && children[node]!.isSubset(of: nodes)
                && received[node]! >= 0 && received[node]! <= neighbors[node]!.count
                && neighbors[node]! == Self.adjacentNodes(of: node, in: nodes, edges: edges)
                && inbox[node]!.allSatisfy { message in
                    (message.kind == .message || message.kind == .acknowledgement)
                        && nodes.contains(message.sndr) && neighbors[node]!.contains(message.sndr)
                }
        }
    }

    @TLAName("AncestorProperties") @Invariant var ancestorProperties: Bool {
        !nodes.allSatisfy { node in position[node] == .finished } || nodes.allSatisfy { node in
            (node == initiator || Self.isAncestor(initiator, of: node, in: parent, nodes: nodes, remaining: nodes.count))
                && !Self.isAncestor(node, of: node, in: parent, nodes: nodes, remaining: nodes.count)
        }
    }

    private static func isAncestor(
        _ ancestor: NodeID, of node: NodeID, in parent: [NodeID: Parent], nodes: Set<NodeID>, remaining: Int
    ) -> Bool {
        let entry = parent[node]!
        return remaining > 0 && entry != Parent.second(NoNode.value)
            && (entry.firstValue! == ancestor || (nodes.contains(entry.firstValue!)
                && Self.isAncestor(ancestor, of: entry.firstValue!, in: parent, nodes: nodes, remaining: remaining - 1)))
    }
}

package enum EchoChecks {
    package typealias Run = EchoModel.Machine.ValidationScenario

    package static var mcEcho: Run {
        get throws {
            try .run("MCEcho", configuration: .init(nodes: [.a, .b, .c], initiator: .a, edges: [
                .init(first: .a, second: .b), .init(first: .b, second: .a),
                .init(first: .a, second: .c), .init(first: .c, second: .a),
                .init(first: .b, second: .c), .init(first: .c, second: .b)
            ]), checking: [.TypeOK, .AncestorProperties, .__pcal_assert_0, .__pcal_assert_1])
        }
    }
}
