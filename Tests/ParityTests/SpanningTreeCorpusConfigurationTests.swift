import PortRegistry
import PortTestScope
@testable import UpstreamParity
import SwiftTLA
import Testing
import UpstreamPorts

@Suite(PublishedPortsScope())
struct SpanningTreeCorpusConfigurationTests {
    @Test func graphInputsObeyThePublishedAssumptions() throws {
        func accepts(root: APSpanTreeModel.Node = .west, bound: Int = 2,
                     edges: Set<Set<APSpanTreeModel.Node>> = [[.east, .west]]) throws -> Bool {
            let machine = try APSpanTreeModel(configuredWith: .init(
                nodes: [.east, .west], root: root, maxCardinality: bound, edges: edges))
            return try machine.assumptionsHold()
        }

        #expect(try accepts())
        #expect(try !accepts(root: .n1))
        #expect(try !accepts(bound: 1))
        #expect(try !accepts(edges: [[.west]]))
        #expect(try !accepts(edges: [[.west, .n1]]))
    }

    @Test func relaxationKeepsEveryShorterDistance() throws {
        let graph = try APSpanTreeChecks.upstream.request.explore(maximumStates: 10)
        let distances = graph.transitions.keys.map { snapshot in
            let distance = snapshot.distanceFromRoot
            return [distance[.n1], distance[.n2], distance[.n3]]
        }
        #expect(Set(distances) == [[0, 3, 3], [0, 2, 3], [0, 1, 3], [0, 1, 2]])
        #expect(graph.transitions.values.flatMap { $0 }.count == 4)
    }

    @Test func twoPeersCanReportAndReplyInEitherOrder() throws {
        let peers = try #require(SpanningChecks.scenarios.first { $0.request.name == "TwoPeers" })
        let graph = try peers.request.explore(maximumStates: 10)
        #expect(graph.transitions.count == 6)
        // A report, reply or idle can follow either candidate parent choice. Only
        // receiving the root's message consumes that choice and preempts idle.
        enum Phase: Int { case start, sent, connected, reported, replied, done }
        var statePhase = graph.transitions.mapValues { _ in Phase.start }
        for state in graph.transitions.keys {
            let phase: Phase
            switch (state.messages.count, state.parent[7] == .node(9), state.reported[7]) {
            case (0, false, false): phase = .start
            case (1, false, false): phase = .sent
            case (1, true, false): phase = .connected
            case (1, true, true): phase = .reported
            case (2, true, false): phase = .replied
            case (2, true, true): phase = .done
            default:
                Issue.record("Unexpected state in the two-peer graph")
                return
            }
            statePhase[state] = phase
        }
        let expected: [Phase: [Phase]] = [
            .start: [.start, .start, .start, .start, .sent, .sent],
            .sent: [.sent, .sent, .sent, .connected],
            .connected: [.connected, .connected, .connected, .connected, .reported, .reported, .replied, .replied],
            .reported: [.reported, .reported, .reported, .reported, .done, .done],
            .replied: [.replied, .replied, .replied, .replied, .done, .done],
            .done: [.done, .done, .done, .done]
        ]
        #expect(Set(statePhase.values) == Set(expected.keys))
        for (state, row) in graph.transitions {
            let phase = try #require(statePhase[state])
            let targets = try row.map { edge in try #require(statePhase[edge.target]) }
            #expect(targets.sorted { $0.rawValue < $1.rawValue } == expected[phase])
        }
        #expect(graph.transitions.values.flatMap { $0 }.count == 34)
        #expect(graph.transitions.values.reduce(0) { $0 + Set($1.map(\.target)).count } == 12)
        #expect(graph.safetyViolations.isEmpty)
    }
}
