// Nodes elect the smallest identity by sending values downstream and replies upstream.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/YoYo/YoYoNoPruning.tla

import SwiftTLA
import SwiftTLAMacros

@Fair
@TLAName("MCYoYoNoPruning") @TLAModel
package struct YoYoNoPruningModel {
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
        @TLAName("up") case up(sndr: Int, reply: Reply)
    }
    @TLAName("Nodes") package let nodes: Set<Int>
    @TLAName("Edges") package let edges: Set<Set<Int>>

    @TLAName("phase") private(set) package var phases: TotalMap<Int, Direction>
    private(set) package var incoming: TotalMap<Int, Set<Int>>
    private(set) package var outgoing: TotalMap<Int, Set<Int>>
    private(set) package var mailbox: TotalMap<Int, Set<Message>>

    init(nodes: Set<Int>, edges: Set<Set<Int>>) {
        self.nodes = nodes
        self.edges = edges
        phases = TotalMap(keys: nodes, repeating: Direction.down)
        incoming = Self.orient(nodes, edges: edges, towardLarger: true)
        outgoing = Self.orient(nodes, edges: edges, towardLarger: false)
        mailbox = TotalMap(keys: nodes, repeating: Set<Message>())
    }

    @Assumption var nonemptyPopulation: Bool { !nodes.isEmpty }
    @Assumption var validEdges: Bool {
        edges.allSatisfy { edge in (edge.count == 1 || edge.count == 2) && edge.isSubset(of: nodes) }
    }
    // Every nontrivial cut must have an edge to its complement.
    @Assumption var connected: Bool {
        Set.all(subsetsOf: nodes).filter { !$0.isEmpty && $0 != nodes }.allSatisfy { side in
            edges.contains { edge in !edge.intersection(side).isEmpty && !edge.isSubset(of: side) }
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

    static func upMessage(from sender: Int, reply: Reply) -> Message {
        Message.up(sndr: sender, reply: reply)
    }

    static func isDown(_ message: Message) -> Bool {
        if case .down = message { true } else { false }
    }

    static func sender(of message: Message) -> Int {
        switch message {
        case .down(let sndr, _): sndr
        case .up(let sndr, _): sndr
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
            if case let .up(sndr, reply) = message, reply == .no { return sndr }
            return nil
        })
    }

    static func minimum(_ values: Set<Int>) -> Int {
        #choose(from: values) { value in values.allSatisfy { value <= $0 } }
    }

    static func deliver(_ message: Message, to targets: Set<Int>, mailbox: TotalMap<Int, Set<Message>>, nodes: Set<Int>)
        -> TotalMap<Int, Set<Message>> {
        TotalMap(keys: nodes) { recipient in
            targets.contains(recipient) ? mailbox[recipient].union([message]) : mailbox[recipient]
        }
    }

    @TLAName("DownSource") @Action mutating func sendFromSource(@In(\Self.nodes) node: Int) throws {
        try #when(phases[node] == .down)
        try #when(incoming[node].isEmpty)
        mailbox = Self.deliver(Self.downMessage(from: node, value: node), to: outgoing[node], mailbox: mailbox, nodes: nodes)
        phases[node] = .up
    }

    @TLAName("DownOther") @Action mutating func forwardDownstream(@In(\Self.nodes) node: Int) throws {
        try #when(phases[node] == .down)
        try #when(!incoming[node].isEmpty)
        let proposals = mailbox[node].filter { message in Self.isDown(message) }
        try #when(Set(proposals.map { Self.sender(of: $0) }) == incoming[node])
        let value = Self.minimum(Self.values(of: proposals))
        mailbox = Self.deliver(Self.downMessage(from: node, value: value), to: outgoing[node], mailbox: mailbox, nodes: nodes)
        phases[node] = .up
    }

    @TLAName("UpSource") @Action mutating func receiveAtSource(@In(\Self.nodes) node: Int) throws {
        try #when(phases[node] == .up)
        try #when(incoming[node].isEmpty)
        let replies = mailbox[node].filter { !Self.isDown($0) }
        let rejected = Self.rejecting(replies)
        try #when(Set(replies.map { Self.sender(of: $0) }) == outgoing[node])
        outgoing[node] = outgoing[node].subtracting(rejected)
        incoming[node] = rejected
        mailbox[node] = mailbox[node].subtracting(replies)
        phases[node] = .down
    }

    @TLAName("UpOther") @Action mutating func replyUpstream(@In(\Self.nodes) node: Int) throws {
        try #when(phases[node] == .up)
        try #when(!incoming[node].isEmpty)
        let replies = mailbox[node].filter { !Self.isDown($0) }
        let rejected = Self.rejecting(replies)
        try #when(Set(replies.map { Self.sender(of: $0) }) == outgoing[node])
        let previous = incoming[node]
        let proposals = mailbox[node].filter { message in Self.isDown(message) && previous.contains(Self.sender(of: message)) }
        let minimum = Self.minimum(Self.values(of: proposals))
        let best = Set(proposals.compactMap { message -> Int? in
            if case let .down(sndr, val) = message, val == minimum { return sndr }
            return nil
        })
        let nextIncoming = rejected.isEmpty ? best : rejected
        let nextOutgoing = rejected.isEmpty
            ? outgoing[node].union(previous.subtracting(best)) : outgoing[node].subtracting(rejected).union(previous)
        let accepted = rejected.isEmpty
        let consumed = replies.union(proposals)
        mailbox = TotalMap(keys: nodes) { recipient in
            previous.contains(recipient)
                ? mailbox[recipient].union([Self.upMessage(from: node,
                    reply: accepted && best.contains(recipient) ? Reply.yes : Reply.no)])
                : (recipient == node ? mailbox[recipient].subtracting(consumed) : mailbox[recipient])
        }
        incoming[node] = nextIncoming
        outgoing[node] = nextOutgoing
        phases[node] = .down
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(phases.keys) == nodes && Set(incoming.keys) == nodes
            && Set(outgoing.keys) == nodes && Set(mailbox.keys) == nodes && nodes.allSatisfy { node in
                incoming[node].union(outgoing[node]).allSatisfy { peer in edges.contains(Set([node, peer])) }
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
                    && (mailbox[peer].contains(Self.upMessage(from: node, reply: .no))
                        || mailbox[node].contains(Self.upMessage(from: peer, reply: .no)))))
        } }
    }

    var sources: Set<Int> { nodes.filter { node in incoming[node].isEmpty } }
    var leader: Int { Self.minimum(nodes) }
    var stable: Bool {
        sources == Set([leader]) && nodes.allSatisfy { node in
            mailbox[node].allSatisfy { message in
                switch message {
                case .down(_, let val): val == leader
                case .up(_, let reply): reply == .yes
                }
            }
        }
    }

    @TLAName("NoNewSource") @Temporal var noNewSource: TemporalProperty {
        .alwaysStep(on: sources) { before, after in after.isSubset(of: before) }
    }
    @TLAName("Liveness") @Temporal var liveness: TemporalProperty { .eventuallyAlways(stable) }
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
