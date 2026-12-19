// Nodes elect the smallest identity by sending values downstream and replies upstream.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/YoYo/YoYoAllGraphs.tla

import SwiftTLA
import SwiftTLAMacros

@Fair
@TLAName("YoYoAllGraphs") @TLAModel
package struct YoYoAllGraphsModel {
    package enum Direction: String, CaseIterable, Sendable {
        case down, up
    }

    package enum Reply: String, CaseIterable, Sendable {
        case yes, no
        package static var defaultValue: Self { .no }
    }

    /// A message tagged by its `phase`: a value sent downstream, or a reply sent upstream.
    @TLATag("phase")
    package enum Message: Hashable, Sendable {
        @TLAName("down") case down(sndr: Int, val: Int)
        @TLAName("up") case up(sndr: Int, reply: Reply, prune: Bool)
    }
    @TLAName("N") package let nodeCount: Int

    @TLAName("phase") private(set) package var phases: TotalMap<Int, Direction>
    private(set) package var incoming: TotalMap<Int, Set<Int>>
    private(set) package var outgoing: TotalMap<Int, Set<Int>>
    private(set) package var mailbox: TotalMap<Int, Set<Message>>
    private(set) package var active: TotalMap<Int, Bool>

    init(nodeCount: Int) {
        self.nodeCount = nodeCount
        phases = TotalMap(keys: 1...nodeCount, repeating: Direction.down)
        incoming = #anyOf(Self.orientations(for: nodeCount))
        outgoing = Self.reverse(incoming, count: nodeCount)
        mailbox = TotalMap(keys: 1...nodeCount, repeating: Set<Message>())
        active = TotalMap(keys: 1...nodeCount, repeating: true)
    }

    var nodes: Set<Int> { Set(1...nodeCount) }
    @Assumption var validPopulation: Bool { nodeCount > 0 }

    static func orientations(for count: Int) -> Set<TotalMap<Int, Set<Int>>> {
        let nodes = Set(1...count)
        let edges = Set.all(subsetsOf: nodes).filter { $0.count == 2 }
        let cuts = Set.all(subsetsOf: nodes).filter { !$0.isEmpty && $0 != nodes }
        let connected = Set.all(subsetsOf: edges).filter { graph in
            cuts.allSatisfy { side in graph.contains { edge in edge.intersection(side).count == 1 } }
        }
        return Set(connected.map { graph in Self.orient(nodes, edges: graph, towardLarger: true) })
    }

    static func reverse(_ incoming: TotalMap<Int, Set<Int>>, count: Int) -> TotalMap<Int, Set<Int>> {
        TotalMap(keys: 1...count) { node in
            Set((1...count).filter { peer in incoming[peer].contains(node) })
        }
    }

    static func orient(_ nodes: Set<Int>, edges: Set<Set<Int>>, towardLarger: Bool) -> TotalMap<Int, Set<Int>> {
        TotalMap(keys: nodes) { node in
            nodes.filter { peer in
                (towardLarger ? peer < node : peer > node) && edges.contains(Set([peer, node]))
            }
        }
    }

    static func downMessage(from sender: Int, value: Int) -> Message {
        Message.down(sndr: sender, val: value)
    }

    static func upMessage(from sender: Int, reply: Reply, prune: Bool) -> Message {
        Message.up(sndr: sender, reply: reply, prune: prune)
    }

    static func isDown(_ message: Message) -> Bool {
        if case .down = message { true } else { false }
    }

    static func sender(of message: Message) -> Int {
        switch message {
        case .down(let sndr, _): sndr
        case .up(let sndr, _, _): sndr
        }
    }

    /// The values that the down messages among `messages` carry.
    static func values(of messages: Set<Message>) -> Set<Int> {
        Set(messages.compactMap { message -> Int? in
            if case let .down(_, val) = message { return val }
            return nil
        })
    }

    /// The senders of the up messages among `messages` that answer `no`.
    static func rejecting(_ messages: Set<Message>) -> Set<Int> {
        Set(messages.compactMap { message -> Int? in
            if case let .up(sndr, reply, _) = message, reply == .no { return sndr }
            return nil
        })
    }

    /// The senders of the up messages among `messages` that ask to prune their edge.
    static func pruning(_ messages: Set<Message>) -> Set<Int> {
        Set(messages.compactMap { message -> Int? in
            if case let .up(sndr, _, prune) = message, prune { return sndr }
            return nil
        })
    }

    static func minimum(_ values: Set<Int>) -> Int {
        #choose(from: values) { value in values.allSatisfy { value <= $0 } }
    }

    /// The value that `sender` proposed: each sender has at most one down message among the proposals.
    static func value(from sender: Int, in proposals: Set<Message>) -> Int {
        let proposed = Set(proposals.compactMap { message -> Int? in
            if case let .down(sndr, val) = message, sndr == sender { return val }
            return nil
        })
        return #choose(from: proposed) { _ in true }
    }

    static func deliver(_ message: Message, to targets: Set<Int>, mailbox: TotalMap<Int, Set<Message>>, nodes: Set<Int>)
        -> TotalMap<Int, Set<Message>> {
        TotalMap(keys: nodes) { recipient in
            targets.contains(recipient) ? mailbox[recipient].union([message]) : mailbox[recipient]
        }
    }

    @TLAName("DownSource") @Action mutating func sendFromSource(@In(\Self.nodes) node: Int) throws {
        try #when(active[node] && phases[node] == .down)
        try #when(incoming[node].isEmpty && !outgoing[node].isEmpty)
        mailbox = Self.deliver(Self.downMessage(from: node, value: node), to: outgoing[node], mailbox: mailbox, nodes: nodes)
        phases[node] = .up
    }

    @TLAName("DownOther") @Action mutating func forwardDownstream(@In(\Self.nodes) node: Int) throws {
        try #when(active[node] && phases[node] == .down)
        try #when(!incoming[node].isEmpty)
        let proposals = mailbox[node].filter { message in Self.isDown(message) }
        try #when(Set(proposals.map { Self.sender(of: $0) }) == incoming[node])
        let value = Self.minimum(Self.values(of: proposals))
        mailbox = Self.deliver(Self.downMessage(from: node, value: value), to: outgoing[node], mailbox: mailbox, nodes: nodes)
        phases[node] = .up
    }

    @TLAName("UpSource") @Action mutating func receiveAtSource(@In(\Self.nodes) node: Int) throws {
        try #when(active[node] && phases[node] == .up)
        try #when(incoming[node].isEmpty && !outgoing[node].isEmpty)
        let replies = mailbox[node].filter { !Self.isDown($0) }
        let rejected = Self.rejecting(replies)
        try #when(Set(replies.map { Self.sender(of: $0) }) == outgoing[node])
        let pruned = Self.pruning(replies)
        outgoing[node] = outgoing[node].subtracting(rejected.union(pruned))
        incoming[node] = rejected.subtracting(pruned)
        mailbox[node] = mailbox[node].subtracting(replies)
        phases[node] = .down
    }

    @TLAName("UpOther") @Action mutating func replyUpstream(@In(\Self.nodes) node: Int) throws {
        try #when(active[node] && phases[node] == .up)
        try #when(!incoming[node].isEmpty)
        let replies = mailbox[node].filter { !Self.isDown($0) }
        let rejected = Self.rejecting(replies)
        try #when(Set(replies.map { Self.sender(of: $0) }) == outgoing[node])
        let previous = incoming[node]
        let proposals = mailbox[node].filter { message in Self.isDown(message) && previous.contains(Self.sender(of: message)) }
        let values = Self.values(of: proposals)
        let minimum = Self.minimum(values)
        let best = Set(proposals.compactMap { message -> Int? in
            if case let .down(sndr, val) = message, val == minimum { return sndr }
            return nil
        })
        let pruned = Self.pruning(replies)
        let lone = outgoing[node].isEmpty && previous.count == 1
        let keep = try #oneOf(TotalMap.all(from: values, to: previous).filter { assignment in
            values.allSatisfy { value in proposals.contains(Self.downMessage(from: assignment[value], value: value)) }
        })
        let nextIncoming = rejected.isEmpty
            ? (lone ? Set<Int>() : Set([keep[minimum]])) : rejected.subtracting(pruned)
        let nextOutgoing = rejected.isEmpty
            ? outgoing[node].subtracting(pruned).union(Set(values.subtracting([minimum]).map { keep[$0] }))
            : outgoing[node].subtracting(rejected.union(pruned)).union(Set(values.map { keep[$0] }))
        let accepted = rejected.isEmpty
        let consumed = replies.union(proposals)
        mailbox = TotalMap(keys: nodes) { recipient in
            previous.contains(recipient)
                ? mailbox[recipient].union([Self.upMessage(from: node,
                    reply: accepted && best.contains(recipient) ? Reply.yes : Reply.no,
                    prune: (accepted && lone) || recipient != keep[Self.value(from: recipient, in: proposals)])])
                : (recipient == node ? mailbox[recipient].subtracting(consumed) : mailbox[recipient])
        }
        incoming[node] = nextIncoming
        outgoing[node] = nextOutgoing
        active[node] = !lone
        phases[node] = .down
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(active.keys) == nodes && Set(phases.keys) == nodes && Set(incoming.keys) == nodes
            && Set(outgoing.keys) == nodes && Set(mailbox.keys) == nodes && nodes.allSatisfy { node in
                incoming[node].isSubset(of: nodes) && outgoing[node].isSubset(of: nodes)
                && mailbox[node].allSatisfy { message in
                    Self.validMessage(message, at: node, nodes: nodes, outgoing: outgoing, messages: mailbox[node])
                }
            }
    }

    static func validMessage(_ message: Message, at node: Int, nodes: Set<Int>, outgoing: TotalMap<Int, Set<Int>>,
                             messages: Set<Message>) -> Bool {
        let from = Self.sender(of: message)
        let down = Self.isDown(message)
        let valid = nodes.contains(from) && Self.carriesNode(message, nodes: nodes)
        return valid && (down ? outgoing[from].contains(node) : outgoing[node].contains(from))
            && messages.allSatisfy { other in
                Self.isDown(other) != down || Self.sender(of: other) != from || other == message
            }
    }

    /// A down message carries a node's identity; a reply carries no value to test.
    static func carriesNode(_ message: Message, nodes: Set<Int>) -> Bool {
        switch message {
        case .down(_, let val): nodes.contains(val)
        case .up: true
        }
    }

    @TLAName("NeighborInv") @Invariant var neighborInvariant: Bool {
        nodes.allSatisfy { node in nodes.allSatisfy { peer in
            outgoing[node].contains(peer) == (incoming[peer].contains(node)
                || (outgoing[peer].contains(node)
                    && (mailbox[peer].contains(Self.upMessage(from: node, reply: .no, prune: false))
                        || mailbox[node].contains(Self.upMessage(from: peer, reply: .no, prune: false))))
                    || (!incoming[peer].contains(node) && !outgoing[peer].contains(node) && Reply.allCases.contains { reply in
                        mailbox[node].contains(Self.upMessage(from: peer, reply: reply, prune: true))
                    }))
        } }
    }

    var leader: Int { 1 }
    var terminated: Bool {
        nodes.allSatisfy { node in
            (node == leader ? incoming[node].isEmpty && outgoing[node].isEmpty : !active[node]) && mailbox[node].isEmpty
        }
    }

    /// Whether some action can step: TLA+ `ENABLED Next`.
    var canStep: Bool {
        nodes.contains { node in
            isEnabled(.action(.sendFromSource(node: node))) || isEnabled(.action(.forwardDownstream(node: node)))
                || isEnabled(.action(.receiveAtSource(node: node))) || isEnabled(.action(.replyUpstream(node: node)))
        }
    }

    @TLAName("FinishIffTerminated") @Invariant var finishMatchesTermination: Bool { !canStep == terminated }
    @TLAName("Liveness") @Temporal var liveness: TemporalProperty { .eventually(terminated) }
}

package enum YoYoAllGraphsChecks {
    package typealias Run = YoYoAllGraphsModel.Machine.ValidationScenario

    package static let upstream = check("Upstream", .init(nodeCount: 5))
    package static let threeNodes = check("ThreeNodes", .init(nodeCount: 3))
    package static let scenarios = [upstream, threeNodes]

    private static func check(_ name: String, _ configuration: YoYoAllGraphsModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TypeOK, .NeighborInv, .FinishIffTerminated, .Liveness], deadlock: nil)
    }
}
