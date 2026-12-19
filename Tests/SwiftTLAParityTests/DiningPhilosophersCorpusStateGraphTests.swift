import PortTestScope
import PortRegistry
import UpstreamPorts
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(.serialized, PublishedPortsScope())
struct DiningPhilosophersCorpusStateGraphTests {
    @Test("native Dining Philosophers checks every upstream NP=5 claim with explicit fairness")
    func checksNativeClaims() throws {
        let scenario = DiningPhilosophersChecks.fiveSeats.request
        let graph = try scenario.explore(maximumStates: 50_000)
        #expect(graph.transitions.count == 67)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.deadlockedStates.isEmpty)
        #expect(graph.temporalResults[.NobodyStarves]?.status == .satisfied)
        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.tlaBundle.cfg.contains("NobodyStarves"))
        let fairness = try #require(rendered.tlaBundle.tla.split(separator: "\n").first { $0.contains("WF_<<") })
        let frame = try #require(fairness.firstMatch(of: #/WF_<<([^>]+)>>/#))
        #expect(frame.output.1.split(separator: ", ").sorted() == ["forks", "pc", "philosopher"])
        #expect(fairness.contains(#"\A _process \in 1..NP: "#))
        #expect(fairness.contains(#"(Loop(_process) \/ Think(_process) \/ Eat(_process))"#))
        #expect(try rendered.plusCalBundle().tla.contains("fair process"))
    }

    @Test("every Dining Philosophers graph edge replays through application dispatch")
    func dispatchMatchesCompleteGraph() throws {
        let scenario = DiningPhilosophersChecks.fiveSeats.request
        let initialMachines = try scenario.initialMachines()
        try #require(initialMachines.count == 1)
        let initial = try #require(initialMachines.first)
        let graph = try scenario.explore(maximumStates: 67)
        #expect(graph.initialStates == [initial.snapshot])
        for (source, edges) in graph.transitions {
            var machine = initial
            for step in try graph.trace(to: source).dropFirst() {
                try machine.step(#require(step.action))
                #expect(machine.snapshot == step.state)
            }
            #expect(machine.snapshot == source)
            #expect(try Set(machine.enabledActions()) == Set(edges.map(\.action)))
            for edge in edges {
                var successor = machine
                try successor.step(edge.action)
                #expect(successor.snapshot == edge.target)
            }
        }
        #expect(throws: ExplorationError.stateLimitExceeded(66)) {
            try scenario.explore(maximumStates: 66)
        }
    }
}
