// Processes flood a graph and collect replies along parent links to build an echo tree.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/echo/Echo.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Echo") @TLAModel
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

    /// A node's parent: none yet, upstream's `NoNode`, or the neighbor it first heard from.
    package enum Parent: Hashable, Sendable {
        @TLAName("NoNode") case noNode
        case node(NodeID)
    }

    /// A directed edge of the relation `R`.
    package struct Edge: Hashable, Sendable {
        package let from: NodeID
        package let to: NodeID
    }

    @TLAName("Node") package let nodes: Set<NodeID>
    package let initiator: NodeID
    @TLAName("R")
    package let edges: Set<Edge>

    private(set) package var inbox: TotalMap<NodeID, Set<Message>>
    private(set) var parent: TotalMap<NodeID, Parent>
    private(set) var children: TotalMap<NodeID, Set<NodeID>>
    @TLAName("rcvd") private(set) var received: TotalMap<NodeID, Int>
    @TLAName("nbrs") private(set) var neighbors: TotalMap<NodeID, Set<NodeID>>

    init(nodes: Set<NodeID>, initiator: NodeID, edges: Set<Edge>) {
        self.nodes = nodes
        self.initiator = initiator
        self.edges = edges
        inbox = TotalMap(keys: nodes) { node in Set<Message>() }
        parent = TotalMap(keys: nodes) { node in Parent.noNode }
        children = TotalMap(keys: nodes) { node in Set<NodeID>() }
        received = TotalMap(keys: nodes) { node in 0 }
        neighbors = TotalMap(keys: nodes) { node in Self.adjacentNodes(of: node, in: nodes, edges: edges) }
    }

    @Assumption var validInitiator: Bool { nodes.contains(initiator) }

    @Assumption var irreflexiveRelation: Bool {
        nodes.allSatisfy { node in !edges.contains(Edge(from: node, to: node)) }
    }

    @Assumption var symmetricRelation: Bool {
        edges.allSatisfy { edge in edges.contains(Edge(from: edge.to, to: edge.from)) }
    }

    @Assumption var connectedRelation: Bool {
        nodes.allSatisfy { from in
            Self.reachable(from: Set([from]), in: nodes, edges: edges, remaining: nodes.count) == nodes
        }
    }

    private static func adjacentNodes(of node: NodeID, in nodes: Set<NodeID>, edges: Set<Edge>) -> Set<NodeID> {
        nodes.filter { neighbor in edges.contains(Edge(from: neighbor, to: node)) }
    }

    private static func reachable(
        from reached: Set<NodeID>, in nodes: Set<NodeID>, edges: Set<Edge>, remaining: Int
    ) -> Set<NodeID> {
        remaining == 0 ? reached : Self.reachable(from: nodes.filter { next in
            reached.contains(next) || reached.contains { from in edges.contains(Edge(from: from, to: next)) }
        }, in: nodes, edges: edges, remaining: remaining - 1)
    }

    @TLAName("Echo") @Process
    private static func echo(@In(\Self.nodes) id: NodeID) async throws {
        try await startBroadcast(id)
        try await receiveUntilAllNeighborsReply(id)
        try await acknowledgeParent(id)
    }

    @TLAName("n0")
    @Step private mutating func startBroadcast(_ id: NodeID) {
        if id == initiator {
            inbox = Self.multicast(Message(kind: .message, sndr: id), to: neighbors[id], in: inbox)
        }
    }

    @TLAName("n1")
    @Step private mutating func receiveUntilAllNeighborsReply(_ id: NodeID) throws -> Progress<Void> {
        if received[id] < neighbors[id].count {
            let message = try #oneOf(inbox[id])
            // Built whole so that this step assigns inbox once.
            let networkAfterReceive = TotalMap(keys: inbox.keys) { node in
                node == id ? inbox[node].subtracting([message]) : inbox[node]
            }
            if id != initiator && received[id] == 0 {
                assert(message.kind == .message)
                parent[id] = Parent.node(message.sndr)
                let destinations = neighbors[id].subtracting([message.sndr])
                inbox = Self.multicast(Message(kind: .message, sndr: id), to: destinations, in: networkAfterReceive)
            } else {
                inbox = networkAfterReceive
            }
            received[id] += 1
            if message.kind == .acknowledgement {
                children[id].insert(message.sndr)
            }
            return .pending
        } else {
            return .completed()
        }
    }

    @TLAName("n2")
    @Step private mutating func acknowledgeParent(_ id: NodeID) {
        if id != initiator {
            assert(parent[id] != Parent.noNode && neighbors[id].contains { neighbor in parent[id] == Parent.node(neighbor) })
            // The assertion above rules out `noNode`, so its arm is never taken.
            let destination = switch parent[id] {
            case .node(let node): node
            case .noNode: id
            }
            inbox[destination].insert(Message(kind: .acknowledgement, sndr: id))
        }
    }

    private static func multicast(
        _ message: Message, to destinations: Set<NodeID>, in network: TotalMap<NodeID, Set<Message>>
    ) -> TotalMap<NodeID, Set<Message>> {
        TotalMap(keys: network.keys) { node in
            destinations.contains(node) ? network[node].union([message]) : network[node]
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(inbox.keys) == nodes && nodes.allSatisfy { node in
            let source = parent[node]
            return (source == Parent.noNode || nodes.contains { candidate in source == Parent.node(candidate) })
                && children[node].isSubset(of: nodes)
                && received[node] >= 0 && received[node] <= neighbors[node].count
                && neighbors[node] == Self.adjacentNodes(of: node, in: nodes, edges: edges)
                && inbox[node].allSatisfy { message in nodes.contains(message.sndr) && neighbors[node].contains(message.sndr) }
        }
    }

    @TLAName("AncestorProperties") @Invariant var ancestorProperties: Bool {
        !nodes.allSatisfy { node in position[node] == .finished } || nodes.allSatisfy { node in
            (node == initiator || Self.isAncestor(initiator, of: node, in: parent, nodes: nodes, remaining: nodes.count))
                && !Self.isAncestor(node, of: node, in: parent, nodes: nodes, remaining: nodes.count)
        }
    }

    private static func isAncestor(
        _ ancestor: NodeID, of node: NodeID, in parent: TotalMap<NodeID, Parent>, nodes: Set<NodeID>, remaining: Int
    ) -> Bool {
        switch parent[node] {
        case .noNode: false
        case .node(let entry):
            remaining > 0 && (entry == ancestor || (nodes.contains(entry)
                && Self.isAncestor(ancestor, of: entry, in: parent, nodes: nodes, remaining: remaining - 1)))
        }
    }
}

package enum EchoChecks {
    package typealias Run = EchoModel.Machine.ValidationScenario

    package static var mcEcho: Run {
        get throws {
            .run("MCEcho", configuration: .init(nodes: [.a, .b, .c], initiator: .a, edges: [
                .init(from: .a, to: .b), .init(from: .b, to: .a),
                .init(from: .a, to: .c), .init(from: .c, to: .a),
                .init(from: .b, to: .c), .init(from: .c, to: .b)
            ]), checking: [.TypeOK, .AncestorProperties, .__pcal_assert_0, .__pcal_assert_1])
        }
    }
}
