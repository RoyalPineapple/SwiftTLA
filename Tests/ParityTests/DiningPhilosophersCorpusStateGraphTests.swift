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
        let tla = rendered.tlaBundle.tla
        #expect(tla.contains("vars == <<forks, philosopher, position>>"))
        #expect(tla.contains("seats == [lowerBound |-> 1, upperBound |-> NP]"))
        let spec = try #require(tla.split(separator: "\n").first { $0.hasPrefix("Spec == ") })
        // PlusCal's `fair process` promises fairness to the whole process, one promise for each philosopher.
        #expect(spec.contains(
            #"(\A process \in seats.lowerBound..seats.upperBound : WF_vars(Loop(process) \/ Think(process) \/ Eat(process)))"#))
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
