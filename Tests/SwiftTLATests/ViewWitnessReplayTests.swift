import Testing
@testable import SwiftTLA

struct ViewWitnessReplayTests {
    private typealias Run = ViewLassoCounter.Machine.ValidationScenario

    @Test("a quotient cycle cannot claim that a terminal concrete arrival repeats the start")
    func redirectedEdgeDoesNotProduceAFairLasso() throws {
        let run = Run.run("phaseOnly", checking: [.reachesEnd], deadlock: nil, view: .phaseOnly)
        let report = try run.checkReport(maximumStates: 4)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected the two-representative search to exhaust")
            return
        }

        var concrete = try ViewLassoCounter.Machine.makeMachine()
        let first = concrete.snapshot
        try concrete.send(.advance)
        let middle = concrete.snapshot
        let projectedClosingEdge = try #require(graph.transitions[middle]?.first)
        #expect(projectedClosingEdge.action == .advance)
        #expect(projectedClosingEdge.target == first)
        try concrete.send(projectedClosingEdge.action)
        #expect(concrete.state.phase == first.state.phase)
        #expect(concrete.state.history == 2)
        #expect(concrete.snapshot != projectedClosingEdge.target)
        #expect(try !concrete.isEnabled(.advance))
        #expect(try concrete.successors().isEmpty)

        let temporal = try #require(graph.temporalResults[.reachesEnd])
        #expect(temporal.status == .unavailable)
        #expect(temporal.reason.rawValue == "view-omitted-snapshots")
        #expect(temporal.witness == nil)
        #expect(report.searchIdentity == .view)
        #expect(report.selectionSummary == .undetermined)
        #expect(!report.description.contains("Repeat forever"))
    }

    @Test("complete and injective VIEW searches still establish progress")
    func concreteProgressIsPreserved() throws {
        let views: [Run.View?] = [nil, .includingHistory]
        for view in views {
            let run = Run.run("reachEnd", checking: [.reachesEnd], deadlock: nil, view: view)
            let graph = try run.explore(maximumStates: 4)
            #expect(graph.initialStates.count == 1)
            #expect(graph.transitions.count == 3)
            #expect(graph.temporalResults[.reachesEnd]?.status == .satisfied)
        }
    }

    @Test("an exact stuttering counterexample remains available with a merged VIEW")
    func concreteCounterexampleIsPreserved() throws {
        let run = Run.run("mayStutter", checking: [.reachesEnd], deadlock: nil,
            behavior: .initialAndNext, view: .phaseOnly)
        let initial = try ViewLassoCounter.Machine.makeMachine().snapshot
        let graph = try run.explore(maximumStates: 4)
        let temporal = try #require(graph.temporalResults[.reachesEnd])
        let witness = try #require(temporal.witness)
        #expect(temporal.status == .violated)
        #expect(witness.prefix == [initial])
        #expect(witness.cycle == [initial, initial])
        #expect(witness.cycleActions == [nil])
    }
}
