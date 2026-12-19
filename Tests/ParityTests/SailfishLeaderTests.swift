import PortTestScope
import PortRegistry
import SwiftTLA
import Testing
@testable import UpstreamPorts

@Suite(PublishedPortsScope())
struct SailfishLeaderTests {
    @Test("a Byzantine round-five leader needs the previous leader or a quorum of no-leader votes")
    func leaderVote() throws {
        typealias Node = SailfishConsensus.Member
        typealias Vertex = SailfishConsensus.Vertex
        func vertex(_ node: Node, _ round: Int) -> Vertex { .block(node: node, round: round) }

        // Reach four complete rounds through the machine, delivering every available predecessor.
        let scenario = try SailfishConsensusChecks.fourNodes.request
        var machine = try #require(try scenario.initialMachines().first)
        let nodes: [Node] = [.n1, .n2, .n3, .n4]
        for round in 1...4 {
            for node in nodes {
                let action: SailfishConsensus.Action = node == .n1 ? .byzantineNode : .correctNode(node: node)
                let edgeCount = machine.state.es.count + (round == 1 ? 1 : nodes.count)
                let next = try machine.successors(for: action)
                machine = try #require(next.first {
                    $0.state.vs.contains(vertex(node, round)) && $0.state.es.count == edgeCount
                })
            }
        }

        // The schedule rotates back to n1. Omitting n4 still supplies three vertices,
        // so the ordinary delivery quorum alone cannot distinguish these choices.
        func citesPreviousLeader(_ node: Node, _ successor: SailfishConsensus.Machine) -> Bool {
            successor.state.es.contains(.init(source: vertex(node, 5), target: vertex(.n4, 4)))
        }
        let first = try machine.successors(for: .byzantineNode)
        #expect(first.contains { citesPreviousLeader(.n1, $0) })
        #expect(!first.contains { !citesPreviousLeader(.n1, $0) })

        for node in [Node.n2, .n3] {
            let next = try machine.successors(for: .correctNode(node: node))
            machine = try #require(next.first { !citesPreviousLeader(node, $0) })
        }
        // Two earlier votes plus n1's own vote now allow the very same omission.
        let voted = try machine.successors(for: .byzantineNode)
        #expect(voted.contains { !citesPreviousLeader(.n1, $0) })
    }
}
