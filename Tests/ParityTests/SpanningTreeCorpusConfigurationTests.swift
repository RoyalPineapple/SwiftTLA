import PortRegistry
import PortTestScope
@testable import UpstreamParity
import SwiftTLA
import Testing
import UpstreamPorts

@Suite(PublishedPortsScope())
struct SpanningTreeCorpusConfigurationTests {
    @Test func graphInputsObeyThePublishedAssumptions() throws {
        func accepts(root: String = "west", bound: Int = 2,
                     edges: Set<Set<String>> = [["east", "west"]]) throws -> Bool {
            let machine = try APSpanTreeModel.Machine.makeMachine(configuration: .init(
                nodes: ["east", "west"], root: root, maxCardinality: bound, edges: edges))
            return try machine.assumptionsHold()
        }

        #expect(try accepts())
        #expect(try !accepts(root: "north"))
        #expect(try !accepts(bound: 1))
        #expect(try !accepts(edges: [["west"]]))
        #expect(try !accepts(edges: [["west", "north"]]))
    }

    @Test func relaxationKeepsEveryShorterDistance() throws {
        let graph = try APSpanTreeChecks.upstream.request.explore(maximumStates: 10)
        let distances = graph.transitions.keys.map { snapshot in
            let distance = snapshot.state.distanceFromRoot
            return [distance["n1_OF_NODE"], distance["n2_OF_NODE"], distance["n3_OF_NODE"]]
        }
        #expect(Set(distances) == [[0, 3, 3], [0, 2, 3], [0, 1, 3], [0, 1, 2]])
        #expect(graph.transitions.values.flatMap { $0 }.count == 4)
    }

    @Test func twoPeersCanReportAndReplyInEitherOrder() throws {
        let peers = try #require(SpanningChecks.scenarios.first { $0.request.name == "TwoPeers" })
        let graph = try peers.request.explore(maximumStates: 10)
        #expect(graph.transitions.count == 6)
        #expect(graph.transitions.values.flatMap { $0 }.count == 12)
        #expect(graph.safetyViolations.isEmpty)
    }
}
