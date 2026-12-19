// An active process sends work. A passive process releases its last parent acknowledgment once its children finish.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd687a/EWD687a.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("EWD687a") @TLAModel
package struct DijkstraScholtenModel {
    package enum Node: CaseIterable {
        @TLAName("Leader") case leader
        @TLAName("P1") case p1
        @TLAName("P2") case p2
        @TLAName("P3") case p3
    }
    @TLAName("Procs") package let processes: Set<Node>
    @TLAName("Leader") package let leader: Node
    @TLAName("Edges")
    package let edges: Set<[Node]>
    @TLAName("MaxCounter") package let counterLimit: Int

    private(set) package var active: [Node: Bool]
    @TLAName("msgs") private(set) package var messages: [[Node]: Int]
    @TLAName("acks") private(set) package var acknowledgments: [[Node]: Int]
    @TLAName("sentUnacked") private(set) package var awaitingAcknowledgment: [[Node]: Int]
    @TLAName("rcvdUnacked") private(set) package var awaitingReply: [[Node]: Int]
    @TLAName("upEdge") private(set) package var parentEdge: [Node: [Node]]

    init(processes: Set<Node>, leader: Node, edges: Set<[Node]>, counterLimit: Int) {
        self.processes = processes
        self.leader = leader
        self.edges = edges
        self.counterLimit = counterLimit
        active = Dictionary(uniqueKeysWithValues: processes.map { node in (node, node == leader) })
        messages = Dictionary(uniqueKeysWithValues: edges.map { edge in (edge, 0) })
        acknowledgments = Dictionary(uniqueKeysWithValues: edges.map { edge in (edge, 0) })
        awaitingAcknowledgment = Dictionary(uniqueKeysWithValues: edges.map { edge in (edge, 0) })
        awaitingReply = Dictionary(uniqueKeysWithValues: edges.map { edge in (edge, 0) })
        parentEdge = Dictionary(uniqueKeysWithValues: processes.subtracting(Set([leader])).map { node in (node, [Node]()) })
    }

    var others: Set<Node> { processes.subtracting(Set([leader])) }
    @Assumption var validLeader: Bool { processes.contains(leader) }
    @Assumption var validEdges: Bool {
        edges.allSatisfy { edge in processes.contains(edge[0]) && others.contains(edge[1]) && edge[0] != edge[1] }
    }

    static func neutral(_ node: Node, active: [Node: Bool], edges: Set<[Node]>,
                        awaitingReply: [[Node]: Int], awaitingAcknowledgment: [[Node]: Int]) -> Bool {
        !active[node]! && edges.allSatisfy { edge in
            (edge[1] != node || awaitingReply[edge]! == 0) && (edge[0] != node || awaitingAcknowledgment[edge]! == 0)
        }
    }

    @TLAName("SendMsg") @Action mutating func sendMessage(@In(\Self.processes) process: Node) throws {
        try #when(active[process]!)
        let peer = try #oneOf(processes)
        let edge = [process, peer]
        try #when(edges.contains(edge))
        awaitingAcknowledgment[edge] = awaitingAcknowledgment[edge]! + 1
        messages[edge] = messages[edge]! + 1
    }

    @TLAName("SendAck") @Action mutating func sendAcknowledgment(@In(\Self.processes) process: Node) throws {
        let peer = try #oneOf(processes)
        let edge = [peer, process]
        try #when(edges.contains(edge))
        try #when(awaitingReply[edge]! > 0)
        // Test neutrality after the acknowledgment using the pre-step counters.
        let neutralAfterAck = awaitingReply[edge]! == 1 && !active[process]! && edges.allSatisfy { other in
            (other[1] != process || other == edge || awaitingReply[other]! == 0)
                && (other[0] != process || awaitingAcknowledgment[other]! == 0)
        }
        try #when(edge != parentEdge[process]! || awaitingReply[edge]! > 1 || neutralAfterAck)
        if neutralAfterAck { parentEdge[process] = [Node]() }
        awaitingReply[edge] = awaitingReply[edge]! - 1
        acknowledgments[edge] = acknowledgments[edge]! + 1
    }

    @TLAName("RcvMsg") @Action mutating func receiveMessage(@In(\Self.processes) process: Node) throws {
        let peer = try #oneOf(processes)
        let edge = [peer, process]
        try #when(edges.contains(edge))
        try #when(messages[edge]! > 0)
        if Self.neutral(process, active: active, edges: edges,
                        awaitingReply: awaitingReply, awaitingAcknowledgment: awaitingAcknowledgment) {
            parentEdge[process] = edge
        }
        messages[edge] = messages[edge]! - 1
        awaitingReply[edge] = awaitingReply[edge]! + 1
        active[process] = true
    }

    @TLAName("RcvAck") @Action mutating func receiveAcknowledgment(@In(\Self.processes) process: Node) throws {
        let peer = try #oneOf(processes)
        let edge = [process, peer]
        try #when(edges.contains(edge))
        try #when(acknowledgments[edge]! > 0)
        acknowledgments[edge] = acknowledgments[edge]! - 1
        awaitingAcknowledgment[edge] = awaitingAcknowledgment[edge]! - 1
    }

    @TLAName("Idle") @Action mutating func becomeIdle(@In(\Self.processes) process: Node) throws {
        try #when(active[process]!)
        active[process] = false
    }

    @Fairness var progress: FairnessRule<Action> {
        .weak(anyOf: [.sendMessage, .sendAcknowledgment, .receiveMessage, .receiveAcknowledgment, .becomeIdle])
    }

    @Constraint var boundedCounters: Bool {
        edges.allSatisfy { edge in
            messages[edge]! < counterLimit && acknowledgments[edge]! < counterLimit
                && awaitingAcknowledgment[edge]! < counterLimit && awaitingReply[edge]! < counterLimit
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(active.keys) == processes && Set(parentEdge.keys) == others && Set(messages.keys) == edges
            && Set(acknowledgments.keys) == edges && Set(awaitingAcknowledgment.keys) == edges && Set(awaitingReply.keys) == edges
            && edges.allSatisfy { edge in
                messages[edge]! >= 0 && acknowledgments[edge]! >= 0 && awaitingAcknowledgment[edge]! >= 0 && awaitingReply[edge]! >= 0
            }
            && others.allSatisfy { node in
                parentEdge[node]!.isEmpty || (edges.contains(parentEdge[node]!) && parentEdge[node]![1] == node)
            }
    }

    @TLAName("CountersConsistent") @Invariant var countersConsistent: Bool {
        edges.allSatisfy { edge in awaitingAcknowledgment[edge]! == awaitingReply[edge]! + acknowledgments[edge]! + messages[edge]! }
    }

    var attached: Set<Node> { others.filter { node in !parentEdge[node]!.isEmpty } }
    var rootIdle: Bool {
        Self.neutral(leader, active: active, edges: edges, awaitingReply: awaitingReply, awaitingAcknowledgment: awaitingAcknowledgment)
    }
    var terminated: Bool {
        processes.allSatisfy { node in !active[node]! } && edges.allSatisfy { edge in messages[edge]! == 0 }
    }

    @TLAName("TreeWithRoot") @Invariant var treeWithRoot: Bool {
        attached.allSatisfy { node in
            !Self.neutral(node, active: active, edges: edges, awaitingReply: awaitingReply, awaitingAcknowledgment: awaitingAcknowledgment)
                && (parentEdge[node]![0] == leader || attached.contains(parentEdge[node]![0]))
        }
        // Every nonempty subset of attached nodes needs a parent outside it: following parents reaches the root.
        && Self.rooted(Set<Node>(), attached: attached, parentEdge: parentEdge, leader: leader, remaining: attached.count) == attached
    }

    /// The attached nodes whose parent chain reaches `leader` in at most `remaining` more steps than `reached`. A chain
    /// that reaches the leader at all does so in `attached.count` steps; one that never does stays in a subset of
    /// attached nodes whose parents are all inside it.
    static func rooted(
        _ reached: Set<Node>, attached: Set<Node>, parentEdge: [Node: [Node]], leader: Node, remaining: Int
    ) -> Set<Node> {
        remaining == 0 ? reached : Self.rooted(attached.filter { node in
            parentEdge[node]![0] == leader || reached.contains(parentEdge[node]![0])
        }, attached: attached, parentEdge: parentEdge, leader: leader, remaining: remaining - 1)
    }

    @TLAName("DT1Inv") @Invariant var dt1: Bool {
        !rootIdle || others.allSatisfy { node in
            Self.neutral(node, active: active, edges: edges, awaitingReply: awaitingReply, awaitingAcknowledgment: awaitingAcknowledgment)
        }
    }
    @TLAName("DT2") @Temporal var dt2: TemporalProperty { .leadsTo(terminated, rootIdle) }
}

package enum DijkstraScholtenChecks {
    package typealias Run = DijkstraScholtenModel.Machine.ValidationScenario

    package static var counters: Run {
        get throws {
            .run("Counters",
                     configuration: .init(processes: [.leader, .p1, .p2, .p3], leader: .leader, edges: [[.leader, .p1], [.p1, .p2], [.p2, .p1], [.p2, .p3]], counterLimit: 3),
                     checking: [.TypeOK, .CountersConsistent, .TreeWithRoot, .DT1Inv, .DT2],
                     deadlock: nil)
        }
    }

    package static var twoProcesses: Run {
        get throws {
            .run("TwoProcesses",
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
            .run("UnfairTwoProcesses",
                     configuration: .init(processes: [.leader, .p3], leader: .leader, edges: [[.leader, .p3]], counterLimit: 4),
                     checking: [.TypeOK, .CountersConsistent, .TreeWithRoot, .DT1Inv],
                     expectingViolations: [.DT2],
                     deadlock: nil,
                     behavior: .initialAndNext)
        }
    }
}
